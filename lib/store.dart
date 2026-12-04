import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'domain.dart';
import 'presets.dart';
import 'sync.dart';

class RecipeStore extends ChangeNotifier {
  static const _localKey = 'home-recipes.workspace.v1';
  static const _connectionKey = 'home-recipes.webdav.v1';
  late final _storage = SharedPreferencesAsync();
  final _secure = const FlutterSecureStorage();
  final _client = http.Client();
  late final _dav = DavSync(_client);
  var _snapshot = const Snapshot();
  var _base = const Snapshot();
  String? _identity;
  Future<void> _queue = Future.value();
  Timer? _retry;
  Timer? _poll;
  DavAccount? account;
  DateTime? lastSync;
  String? syncError;
  List<String> davDiagnostics = const [];
  bool davConditionalCreate = true;
  bool syncing = false;
  bool _disposed = false;

  Tastes get tastes {
    final data = _snapshot.records['tastes']?.data;
    return data == null ? const Tastes() : Tastes.fromJson(data);
  }

  List<HouseholdMember> get members => _snapshot.records.entries
      .where(
        (entry) => entry.key.startsWith('member/') && entry.value.data != null,
      )
      .map(
        (entry) =>
            HouseholdMember.fromJson(entry.key.substring(7), entry.value.data!),
      )
      .toList();

  List<RecipeStep> get stepPresets => _snapshot.records.entries
      .where(
        (entry) =>
            entry.key.startsWith('step-preset/') && entry.value.data != null,
      )
      .map((entry) => RecipeStep.fromJson(entry.value.data!))
      .toList();

  List<Recipe> get recipes => [
    ..._snapshot.records.entries
        .where(
          (entry) =>
              entry.key.startsWith('recipe/') && entry.value.data != null,
        )
        .map(
          (entry) => Recipe.fromJson(entry.key.substring(7), entry.value.data!),
        ),
    ...recipesPreset,
  ];

  bool get hasPending => !_snapshot.sameRevisions(_base);
  Set<String> get favorites => _snapshot.records.entries
      .where(
        (entry) =>
            entry.key.startsWith('favorite/') &&
            entry.value.data?['value'] == true,
      )
      .map((entry) => entry.key.substring(9))
      .toSet();

  Map<String, Record> get conflicts => Map.fromEntries(
    _snapshot.records.entries.where((entry) => entry.value.conflictOf != null),
  );

  Recipe? recipe(String id) {
    for (final item in recipes) {
      if (item.id == id) return item;
    }
    return null;
  }

  Meal? meal(String date) {
    final data = _snapshot.records['meal/$date']?.data;
    return data == null ? null : Meal.fromJson(date, data);
  }

  Iterable<Meal> get meals => _snapshot.records.entries
      .where(
        (entry) => entry.key.startsWith('meal/') && entry.value.data != null,
      )
      .map((entry) => Meal.fromJson(entry.key.substring(5), entry.value.data!));

  Map<String, double>? get nutritionTargets {
    final data = _snapshot.records['nutrition-targets']?.data;
    return data == null ? null : readNutritionValues(data, targets: true);
  }

  Future<void> load() async {
    final raw = await _storage.getString(_localKey);
    if (raw != null) {
      final data = jsonDecode(raw) as Json;
      _snapshot = Snapshot.fromJson(data['local'] as Json);
      _base = Snapshot.fromJson(data['base'] as Json);
      _identity = data['identity'] as String?;
      lastSync = DateTime.tryParse(data['lastSync'] as String? ?? '')
          ?.toLocal();
    }
    try {
      final config = await _secure.read(key: _connectionKey);
      if (config != null) {
        account = DavAccount.fromJson(jsonDecode(config) as Json);
      }
    } catch (_) {
      syncError = '无法读取已保存的登录信息，请重新连接 WebDAV。';
    }
    _schedule();
  }

  Future<T> _serial<T>(Future<T> Function() operation) {
    final result = _queue.then((_) => operation());
    _queue = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> _persist(
    Snapshot snapshot,
    Snapshot base,
    String? identity,
    DateTime? syncedAt,
  ) async {
    await _storage.setString(
      _localKey,
      jsonEncode({
        'local': snapshot.toJson(),
        'base': base.toJson(),
        'identity': identity,
        'lastSync': syncedAt?.toUtc().toIso8601String(),
      }),
    );
    _snapshot = snapshot;
    _base = base;
    _identity = identity;
    lastSync = syncedAt;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _schedule() {
    if (account == null || _disposed) return;
    _poll ??= Timer.periodic(
      const Duration(seconds: 45),
      (_) => unawaited(sync()),
    );
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 2), () => unawaited(sync()));
  }

  Future<void> _mutate(Snapshot Function(Snapshot) update) => _serial(() async {
    await _persist(update(_snapshot), _base, _identity, lastSync);
    _schedule();
  });

  Future<void> saveRecipe(Recipe recipe) => _mutate(
    (snapshot) => snapshot.set('recipe/${recipe.id}', recipe.toJson()),
  );
  Future<void> deleteRecipe(String id) =>
      _mutate((snapshot) => snapshot.set('recipe/$id', null));
  Future<void> saveMeal(Meal meal) =>
      _mutate((snapshot) => snapshot.set('meal/${meal.key}', meal.toJson()));
  Future<void> saveNutritionTargets(Map<String, double> targets) =>
      _mutate((snapshot) => snapshot.set('nutrition-targets', targets));
  Future<void> saveTastes(Tastes tastes) =>
      _mutate((snapshot) => snapshot.set('tastes', tastes.toJson()));
  Future<void> saveMember(HouseholdMember member) => _mutate(
    (snapshot) => snapshot.set('member/${member.id}', member.toJson()),
  );
  Future<void> removeMember(String id) =>
      _mutate((snapshot) => snapshot.set('member/$id', null));
  Future<void> saveStepPreset(RecipeStep step) {
    final preset = step.duplicate(detachWeight: true);
    return _mutate(
      (snapshot) => snapshot.set('step-preset/${preset.id}', preset.toJson()),
    );
  }

  Future<void> removeStepPreset(String id) =>
      _mutate((snapshot) => snapshot.set('step-preset/$id', null));
  Future<void> setMemberPresence(String id, bool atHome) => _mutate((snapshot) {
    final key = 'member/$id';
    final member = snapshot.records[key]?.data;
    if (member == null) return snapshot;
    return snapshot.set(
      key,
      HouseholdMember.fromJson(id, member).withPresence(atHome).toJson(),
    );
  });
  Future<void> toggleFavorite(String id) => _mutate(
    (snapshot) =>
        snapshot.set('favorite/$id', {'value': !favorites.contains(id)}),
  );

  Future<void> resolveConflict(String id, {required bool useCopy}) =>
      _mutate((snapshot) {
        final copy = snapshot.records[id];
        final original = copy?.conflictOf;
        if (copy == null || original == null) return snapshot;
        final selected = useCopy ? snapshot.set(original, copy.data) : snapshot;
        return selected.set(id, null);
      });

  Future<void> connect(
    DavAccount config, {
    required bool remember,
    bool initialize = false,
  }) => _serial(() async {
    late final DavCapabilities capabilities;
    try {
      capabilities = initialize
          ? await _dav.initialize(config, _snapshot)
          : await _dav.join(config);
    } on DavException catch (error) {
      davDiagnostics = error.diagnostics;
      rethrow;
    }
    if (initialize) {
      await _persist(_snapshot, _snapshot, config.identity, DateTime.now());
    }
    if (remember) {
      await _secure.write(
        key: _connectionKey,
        value: jsonEncode(config.toJson()),
      );
    } else {
      await _secure.delete(key: _connectionKey);
    }
    account = config;
    davDiagnostics = capabilities.diagnostics;
    davConditionalCreate = capabilities.conditionalCreate;
    syncError = null;
    _notify();
    _schedule();
  });

  Future<void> disconnect() => _serial(() async {
    await _secure.delete(key: _connectionKey);
    _retry?.cancel();
    _poll?.cancel();
    _poll = null;
    account = null;
    syncError = null;
    davDiagnostics = const [];
    davConditionalCreate = true;
    _notify();
  });

  Future<void> sync() async {
    if (account == null || syncing || _disposed) return;
    _retry?.cancel();
    syncing = true;
    syncError = null;
    _notify();
    try {
      final batch = await _serial(
        () async => (
          account: account,
          local: _snapshot,
          base: account?.identity == _identity ? _base : const Snapshot(),
        ),
      );
      final config = batch.account;
      if (config == null || _disposed) return;
      final remote = await _dav.exchange(
        account: config,
        base: batch.base,
        local: batch.local,
      );
      await _serial(() async {
        if (!identical(account, config) || _disposed) return;
        final current = mergeSnapshots(
          base: batch.local,
          local: _snapshot,
          remote: remote,
        );
        await _persist(current, remote, config.identity, DateTime.now());
        if (hasPending) _schedule();
      });
    } catch (error) {
      if (error is DavException && error.diagnostics.isNotEmpty) {
        davDiagnostics = error.diagnostics;
      }
      syncError = error is DavException
          ? error.message
          : '本地暂时无法保存同步结果，请检查可用空间后重试。';
    } finally {
      syncing = false;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _retry?.cancel();
    _poll?.cancel();
    _client.close();
    super.dispose();
  }
}
