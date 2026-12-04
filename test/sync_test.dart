import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:home_recipes/domain.dart';
import 'package:home_recipes/presets.dart';
import 'package:home_recipes/sync.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final account = DavAccount(
    directory: 'https://dav.example.test/recipes',
    user: 'recipe-user',
    password: 'test-password',
  );
  const veggie = 'favorite/preset/greens';
  const tofu = 'favorite/preset/tofu';
  const saved = {'value': true};

  test('只修改不同记录时，两边的改动都留下', () {
    final merged = mergeSnapshots(
      base: const Snapshot(),
      local: const Snapshot().set(veggie, saved),
      remote: const Snapshot().set(tofu, saved),
    );
    expect(merged.records[veggie]!.data, saved);
    expect(merged.records[tofu]!.data, saved);
    expect(
      merged.records.values.any((record) => record.conflictOf != null),
      isFalse,
    );
  });

  test('同一道菜在一端删除、另一端编辑，保留编辑副本', () {
    const key = 'recipe/egg';
    final recipe = recipesPreset.first;
    final base = const Snapshot().set(key, recipe.toJson());
    final edited = {...recipe.toJson(), 'name': '我家的蒸鸡蛋'};
    final merged = mergeSnapshots(
      base: base,
      local: base.set(key, edited),
      remote: base.set(key, null),
    );
    expect(merged.records[key]!.data, isNull);
    final copy = merged.records.values.singleWhere(
      (record) => record.conflictOf == key,
    );
    expect(copy.data, edited);
    final restored = Snapshot.fromJson(
      jsonDecode(jsonEncode(merged.toJson())) as Json,
    );
    expect(
      restored.records.values
          .singleWhere((item) => item.conflictOf == key)
          .data,
      edited,
    );
  });

  test('收到 412 时重新读取并合并，保留并发写入', () async {
    var server = const Snapshot();
    var version = 1;
    var reads = 0;
    var writes = 0;
    final client = MockClient((request) async {
      expect(request.url, account.document);
      expect(request.headers['authorization'], startsWith('Basic '));
      switch (request.method) {
        case 'GET':
          reads++;
          return http.Response(
            jsonEncode(server.toJson()),
            200,
            headers: {'etag': '"$version"'},
          );
        case 'PUT':
          writes++;
          if (writes == 1) {
            server = server.set(tofu, saved);
            version++;
          }
          if (request.headers['if-match'] != '"$version"') {
            return http.Response('', 412);
          }
          server = Snapshot.fromJson(jsonDecode(request.body) as Json);
          return http.Response('', 204);
        default:
          fail('Unexpected WebDAV verb');
      }
    });
    final resolved = await DavSync(client).exchange(
      account: account,
      base: const Snapshot(),
      local: const Snapshot().set(veggie, saved),
    );
    expect(reads, 2);
    expect(writes, 2);
    expect(server.records.keys, containsAll([tofu, veggie]));
    expect(resolved.sameRevisions(server), isTrue);
  });

  test('坚果云原样发送无引号 ETag，拒绝过期条件写入', () async {
    final nutstore = DavAccount(
      directory: 'https://dav.jianguoyun.com/dav/recipes',
      user: 'test',
      password: 'test',
    );
    var version = 0;
    var body = '';
    var realWrites = 0;
    final client = MockClient((request) async {
      if (request.url == nutstore.document) {
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode(const Snapshot().toJson()),
            200,
            headers: {'etag': 'raw-v20'},
          );
        }
        expect(request.method, 'PUT');
        expect(request.headers['if-match'], 'raw-v20');
        realWrites++;
        return http.Response('', 204);
      }
      expect(request.url.path, contains('home-recipes-check-'));
      switch (request.method) {
        case 'PUT':
          final create = request.headers['if-none-match'] == '*';
          if (create
              ? version != 0
              : request.headers['if-match'] != 'raw-v$version') {
            return http.Response('', 412);
          }
          body = request.body;
          version++;
          return http.Response('', 201, headers: {'etag': 'raw-v$version'});
        case 'GET':
          return http.Response(body, 200, headers: {'etag': 'raw-v$version'});
        case 'HEAD':
          return http.Response('', 200, headers: {'etag': 'raw-v$version'});
        case 'PROPFIND':
          return http.Response(_propertyXml(request.url, 'raw-v$version'), 207);
        case 'DELETE':
          return http.Response('', 204);
        default:
          fail('Unexpected method ${request.method}');
      }
    });
    final sync = DavSync(client);
    final report = await sync.probe(nutstore);
    expect(
      report.any((line) => line.startsWith('PROPFIND DAV:getetag：坚果云无引号')),
      isTrue,
    );
    expect(
      report.any((line) => line.contains('已过期的 If-Match）：HTTP 412')),
      isTrue,
    );
    await sync.exchange(
      account: nutstore,
      base: const Snapshot(),
      local: const Snapshot().set(veggie, saved),
    );
    expect(realWrites, 1);
  });

  test('GET 无 ETag 时，只合并用 PROPFIND 版本约束后读取的正文', () async {
    final concurrent = const Snapshot().set(tofu, saved);
    var writes = 0;
    final client = MockClient((request) async {
      switch (request.method) {
        case 'GET':
          final condition = request.headers['if-match'];
          if (condition == null) {
            return http.Response(jsonEncode(const Snapshot().toJson()), 200);
          }
          if (condition != '"new"') return http.Response('', 412);
          return http.Response(jsonEncode(concurrent.toJson()), 200);
        case 'HEAD':
          return http.Response('', 200, headers: {'etag': 'W/"weak"'});
        case 'PROPFIND':
          expect(request.headers['depth'], '0');
          return http.Response(_propertyXml(account.document, '"new"'), 207);
        case 'PUT':
          expect(request.headers['if-match'], '"new"');
          expect(
            Snapshot.fromJson(jsonDecode(request.body) as Json).records.keys,
            containsAll([tofu, veggie]),
          );
          writes++;
          return http.Response('', 204);
        default:
          fail('Unexpected method ${request.method}');
      }
    });
    await DavSync(client).exchange(
      account: account,
      base: const Snapshot(),
      local: const Snapshot().set(veggie, saved),
    );
    expect(writes, 1);
  });

  for (final tag in ['"head"', 'W/"weak"']) {
    test('拒绝在 ETag 为 $tag 且条件 GET 不受支持时写入', () async {
      final client = MockClient((request) async {
        switch (request.method) {
          case 'GET':
            return http.Response(
              jsonEncode(const Snapshot().toJson()),
              200,
              headers: {'etag': 'W/"weak"'},
            );
          case 'HEAD':
            return http.Response('', 200, headers: {'etag': tag});
          case 'PROPFIND':
            return http.Response(
              _propertyXml(account.document, 'W/"weak"'),
              207,
            );
          default:
            fail('Unexpected method ${request.method}');
        }
      });
      await expectLater(
        DavSync(client).exchange(
          account: account,
          base: const Snapshot(),
          local: const Snapshot().set(veggie, saved),
        ),
        throwsA(isA<DavException>()),
      );
    });
  }

  test('远端版本超前时停止，不用本地数据覆盖', () async {
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      expect(request.method, 'GET');
      return http.Response(
        '{"schema":100,"records":{}}',
        200,
        headers: {'etag': '"1"'},
      );
    });
    await expectLater(
      DavSync(client).exchange(
        account: account,
        base: const Snapshot(),
        local: const Snapshot().set(veggie, saved),
      ),
      throwsA(isA<DavException>()),
    );
    expect(requests, 1);
  });

  test('日常搭配排除忌口并优先收藏', () {
    final options = rankRecipes(
      recipes: recipesPreset,
      tastes: const Tastes(avoids: ['番茄']),
      favorites: {'preset/steamed-egg'},
      servings: 2,
      course: Course.main,
    );
    expect(options.first.id, 'preset/steamed-egg');
    expect(options.any((recipe) => recipe.name.contains('番茄')), isFalse);
  });
}

String _propertyXml(Uri resource, String tag) =>
    '<d:multistatus xmlns:d="DAV:">'
    '<d:response><d:href>/other.json</d:href><d:propstat>'
    '<d:prop><d:getetag>"incorrect"</d:getetag></d:prop>'
    '<d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>'
    '<d:response><d:href>${resource.path}</d:href>'
    '<d:propstat><d:prop><d:getetag>"incorrect"</d:getetag></d:prop>'
    '<d:status>HTTP/1.1 404 Not Found</d:status></d:propstat>'
    '<d:propstat><d:prop><d:getetag>$tag</d:getetag></d:prop>'
    '<d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>'
    '</d:multistatus>';
