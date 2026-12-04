import 'dart:async';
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
  final nutstore = DavAccount(
    directory: 'https://dav.jianguoyun.com/dav/recipes',
    user: 'recipe-user',
    password: 'test-password',
  );
  const veggie = 'favorite/preset/greens';
  const tofu = 'favorite/preset/tofu';
  const saved = {'value': true};

  test('坚果云重复创建返回 204 时只能显式初始化，日常同步 404 不创建', () async {
    final server = _DavServer(nutstore, ignoreCreateCondition: true);
    final sync = DavSync(MockClient(server.handle));
    final local = const Snapshot().set(veggie, saved);
    await expectLater(
      sync.exchange(account: nutstore, base: const Snapshot(), local: local),
      throwsA(isA<DavException>()),
    );
    await expectLater(sync.join(nutstore), throwsA(isA<DavException>()));
    expect(server.documentRequests.map((r) => r.method), ['GET', 'GET']);
    server.requests.clear();

    final capabilities = await sync.initialize(nutstore, local);
    expect(capabilities.conditionalCreate, isFalse);
    expect(
      capabilities.diagnostics.any((line) => line.contains('重复创建测试）：HTTP 204')),
      isTrue,
    );
    expect(server.documentRequests.map((r) => r.method), [
      'GET',
      'GET',
      'PUT',
      'GET',
    ]);
    final create = server.documentRequests.singleWhere(
      (r) => r.method == 'PUT',
    );
    expect(create.headers['if-none-match'], '*');
    expect(create.headers['if-match'], isNull);
    expect(server.snapshot!.sameRevisions(local), isTrue);

    server.requests.clear();
    await expectLater(
      sync.initialize(nutstore, const Snapshot()),
      throwsA(
        isA<DavException>().having((e) => e.message, 'message', contains('已有')),
      ),
    );
    expect(server.documentRequests.map((r) => r.method), ['GET']);
    expect(server.snapshot!.sameRevisions(local), isTrue);
    expect((await sync.join(nutstore)).conditionalCreate, isFalse);
  });

  test('即使没有本地改动，首台也会显式初始化空快照', () async {
    final server = _DavServer(account);
    final sync = DavSync(MockClient(server.handle));
    final capabilities = await sync.initialize(account, const Snapshot());
    expect(capabilities.conditionalCreate, isTrue);
    expect(server.snapshot!.records, isEmpty);
    expect((await sync.join(account)).conditionalCreate, isTrue);
  });

  test('首次初始化的第二次 GET 先看到另一设备已经创建时不写入', () async {
    final server = _DavServer(nutstore, ignoreCreateCondition: true);
    final other = const Snapshot().set(tofu, saved);
    var reads = 0;
    final sync = DavSync(
      MockClient((request) async {
        if (request.url == nutstore.document &&
            request.method == 'GET' &&
            ++reads == 2) {
          server.seed(other);
        }
        return server.handle(request);
      }),
    );
    await expectLater(
      sync.initialize(nutstore, const Snapshot()),
      throwsA(
        isA<DavException>().having((e) => e.message, 'message', contains('已有')),
      ),
    );
    expect(server.documentRequests.map((r) => r.method), ['GET', 'GET']);
    expect(server.snapshot!.sameRevisions(other), isTrue);
  });

  for (final provider in [account, nutstore]) {
    test('检测到 ${provider.directory.host} 在最后一次检查后才发生首次创建竞争', () async {
      final server = _DavServer(
        provider,
        ignoreCreateCondition: provider.isNutstore,
      );
      final other = const Snapshot().set(tofu, saved);
      final sync = DavSync(
        MockClient((request) async {
          if (request.url == provider.document && request.method == 'PUT') {
            server.seed(other);
          }
          return server.handle(request);
        }),
      );
      await expectLater(
        sync.initialize(provider, const Snapshot()),
        throwsA(
          isA<DavException>().having(
            (e) => e.message,
            'message',
            contains(provider.isNutstore ? '同时写入' : '已有'),
          ),
        ),
      );
      expect(server.documentRequests.map((r) => r.method), [
        'GET',
        'GET',
        'PUT',
      ]);
      if (!provider.isNutstore) {
        expect(server.snapshot!.sameRevisions(other), isTrue);
      }
    });
  }

  test('普通 WebDAV 未拒绝重复创建时仍拒绝连接', () async {
    final server = _DavServer(account, ignoreCreateCondition: true);
    server.seed(const Snapshot());
    final sync = DavSync(MockClient(server.handle));
    await expectLater(sync.join(account), throwsA(isA<DavException>()));
    expect(server.documentRequests, isEmpty);
  });

  test('坚果云仍须拒绝过期 If-Match', () async {
    final server = _DavServer(
      nutstore,
      ignoreCreateCondition: true,
      ignoreMatchCondition: true,
    );
    final sync = DavSync(MockClient(server.handle));
    await expectLater(
      sync.join(nutstore),
      throwsA(
        isA<DavException>().having(
          (e) => e.message,
          'message',
          contains('过期版本'),
        ),
      ),
    );
    expect(server.documentRequests, isEmpty);
  });

  for (final sameRecord in [false, true]) {
    test('两台坚果云设备并发修改${sameRecord ? '同一菜谱并保留冲突副本' : '不同菜谱并合并'}', () async {
      const eggKey = 'recipe/egg';
      const tofuKey = 'recipe/tofu';
      final egg = recipesPreset.first.toJson();
      final tofuData = recipesPreset[2].toJson();
      final base = const Snapshot().set(eggKey, egg).set(tofuKey, tofuData);
      final left = base.set(eggKey, {...egg, 'name': '第一台的蒸蛋'});
      final key = sameRecord ? eggKey : tofuKey;
      final right = base.set(key, {
        ...(sameRecord ? egg : tofuData),
        'name': '第二台的做法',
      });
      final server = _DavServer(nutstore, ignoreCreateCondition: true)
        ..seed(base);
      final ready = Completer<void>();
      final resume = Completer<void>();
      final requests = <http.Request>[];
      final a = DavSync(MockClient(server.handle));
      final b = DavSync(
        MockClient((request) async {
          if (request.url == nutstore.document) {
            requests.add(request);
            if (request.method == 'PUT' && !ready.isCompleted) {
              ready.complete();
              await resume.future;
            }
          }
          return server.handle(request);
        }),
      );
      await a.join(nutstore);
      await b.join(nutstore);
      requests.clear();
      final competing = b.exchange(account: nutstore, base: base, local: right);
      await ready.future;
      try {
        await a.exchange(account: nutstore, base: base, local: left);
      } finally {
        resume.complete();
      }
      final result = await competing;
      expect(requests.map((r) => r.method), [
        'GET',
        'PUT',
        'GET',
        'PUT',
        'GET',
      ]);
      expect(
        requests
            .where((r) => r.method == 'PUT')
            .map((r) => r.headers['if-match']),
        ['v1', 'v2'],
      );
      expect(server.rejectedDocumentWrites, 1);
      expect(server.snapshot!.sameRevisions(result), isTrue);
      expect(result.records[eggKey]!.data!['name'], '第一台的蒸蛋');
      if (sameRecord) {
        final copy = result.records.values.singleWhere(
          (record) => record.conflictOf == eggKey,
        );
        expect(copy.data!['name'], '第二台的做法');
      } else {
        expect(result.records[tofuKey]!.data!['name'], '第二台的做法');
      }
    });
  }

  test('更新提交后断网未收到响应，恢复连接重新 GET 且不重复 PUT', () async {
    final base = const Snapshot();
    final local = base.set(veggie, saved);
    final server = _DavServer(nutstore, ignoreCreateCondition: true)
      ..seed(base);
    var offline = false;
    final sync = DavSync(
      MockClient((request) async {
        if (offline) throw http.ClientException('offline');
        final response = await server.handle(request);
        if (request.url == nutstore.document && request.method == 'PUT') {
          offline = true;
          throw http.ClientException(
            'response lost after the server committed',
          );
        }
        return response;
      }),
    );
    await sync.join(nutstore);
    server.requests.clear();
    Future<Snapshot> retry() =>
        sync.exchange(account: nutstore, base: base, local: local);
    await expectLater(retry(), throwsA(isA<DavException>()));
    await expectLater(retry(), throwsA(isA<DavException>()));
    offline = false;
    expect((await retry()).sameRevisions(local), isTrue);
    expect(server.documentRequests.map((r) => r.method), ['GET', 'PUT', 'GET']);
    expect(server.snapshot!.sameRevisions(local), isTrue);
  });

  test('初始化写入后丢失响应，再次操作时可加入已有文件', () async {
    final local = const Snapshot().set(veggie, saved);
    final server = _DavServer(nutstore, ignoreCreateCondition: true);
    final sync = DavSync(
      MockClient((request) async {
        final response = await server.handle(request);
        if (request.url == nutstore.document && request.method == 'PUT') {
          throw http.ClientException('initial creation response lost');
        }
        return response;
      }),
    );
    await expectLater(
      sync.initialize(nutstore, local),
      throwsA(isA<DavException>()),
    );
    await expectLater(
      sync.initialize(nutstore, const Snapshot()),
      throwsA(
        isA<DavException>().having((e) => e.message, 'message', contains('已有')),
      ),
    );
    await sync.join(nutstore);
    expect(
      server.documentRequests.where((r) => r.method == 'PUT'),
      hasLength(1),
    );
    expect(server.snapshot!.sameRevisions(local), isTrue);
  });

  test('PUT 成功后 GET 仍返回旧 ETag 时，报告未确认同步', () async {
    final base = const Snapshot();
    final local = base.set(veggie, saved);
    final server = _DavServer(nutstore, ignoreCreateCondition: true)
      ..seed(base);
    http.Response? cached;
    var staleRead = false;
    final sync = DavSync(
      MockClient((request) async {
        if (request.url == nutstore.document &&
            request.method == 'GET' &&
            staleRead) {
          return cached!;
        }
        final response = await server.handle(request);
        if (request.url == nutstore.document) {
          if (request.method == 'GET') cached = response;
          if (request.method == 'PUT') staleRead = true;
        }
        return response;
      }),
    );
    await sync.join(nutstore);
    await expectLater(
      sync.exchange(account: nutstore, base: base, local: local),
      throwsA(
        isA<DavException>().having(
          (e) => e.message,
          'message',
          contains('旧的云端版本'),
        ),
      ),
    );
    staleRead = false;
    expect(
      (await sync.exchange(
        account: nutstore,
        base: base,
        local: local,
      )).sameRevisions(local),
      isTrue,
    );
    expect(
      server.documentRequests.where((r) => r.method == 'PUT'),
      hasLength(1),
    );
  });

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
          version++;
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
    expect(reads, 3);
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
    var remote = const Snapshot();
    final client = MockClient((request) async {
      if (request.url == nutstore.document) {
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode(remote.toJson()),
            200,
            headers: {'etag': 'raw-v${20 + realWrites}'},
          );
        }
        expect(request.method, 'PUT');
        expect(request.headers['if-match'], 'raw-v20');
        realWrites++;
        remote = Snapshot.fromJson(jsonDecode(request.body) as Json);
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
      report.diagnostics.any(
        (line) => line.startsWith('PROPFIND DAV:getetag：坚果云无引号'),
      ),
      isTrue,
    );
    expect(
      report.diagnostics.any(
        (line) => line.contains('已过期的 If-Match）：HTTP 412'),
      ),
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

class _DavServer {
  _DavServer(
    this.account, {
    this.ignoreCreateCondition = false,
    this.ignoreMatchCondition = false,
  });

  final DavAccount account;
  final bool ignoreCreateCondition, ignoreMatchCondition;
  final requests = <http.Request>[];
  final _docs = <Uri, ({String body, int version})>{};
  var rejectedDocumentWrites = 0;

  List<http.Request> get documentRequests =>
      requests.where((request) => request.url == account.document).toList();

  Snapshot? get snapshot => switch (_docs[account.document]) {
    final doc? => Snapshot.fromJson(jsonDecode(doc.body) as Json),
    _ => null,
  };

  void seed(Snapshot value) {
    _docs[account.document] = (
      body: jsonEncode(value.toJson()),
      version: (_docs[account.document]?.version ?? 0) + 1,
    );
  }

  Future<http.Response> handle(http.Request request) async {
    requests.add(request);
    expect(request.headers['authorization'], startsWith('Basic '));
    final url = request.url;
    final previous = _docs[url];
    final version = previous?.version ?? 0;
    final tag = account.isNutstore ? 'v$version' : '"v$version"';
    switch (request.method) {
      case 'GET':
        expect(request.headers['cache-control'], 'no-cache');
        if (previous == null) return http.Response('', 404);
        return http.Response.bytes(
          utf8.encode(previous.body),
          200,
          headers: {'etag': tag},
        );
      case 'HEAD':
        expect(url, isNot(account.document));
        return http.Response('', previous == null ? 404 : 200);
      case 'PROPFIND':
        expect(url, isNot(account.document));
        expect(request.headers['depth'], '0');
        return http.Response('<d:multistatus xmlns:d="DAV:" />', 207);
      case 'PUT':
        final match = request.headers['if-match'];
        final create = request.headers['if-none-match'] == '*';
        expect(create != (match != null), isTrue);
        final refuses = create
            ? previous != null && !ignoreCreateCondition
            : (previous == null || match != tag) && !ignoreMatchCondition;
        if (refuses) {
          if (url == account.document) rejectedDocumentWrites++;
          return http.Response('', 412);
        }
        _docs[url] = (body: request.body, version: version + 1);
        return http.Response('', previous == null ? 201 : 204);
      case 'DELETE':
        expect(url, isNot(account.document));
        _docs.remove(url);
        return http.Response('', 204);
      default:
        fail('Unexpected method ${request.method}');
    }
  }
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
