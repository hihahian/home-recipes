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
