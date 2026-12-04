import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'domain.dart';
import 'household_view.dart';
import 'recipe_import_view.dart';
import 'store.dart';
import 'sync.dart';
import 'ui.dart';
import 'updates.dart';

class SettingsView extends StatelessWidget {
  const SettingsView({super.key, required this.store, required this.updates});
  final RecipeStore store;
  final AppUpdates updates;

  @override
  Widget build(BuildContext context) => PageWidth(
    max: 840,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PageHeading('设置'),
        const SizedBox(height: 22),
        _preferences(context),
        const SizedBox(height: 16),
        HouseholdSettings(store: store),
        const SizedBox(height: 16),
        Panel(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('DeepSeek 菜谱导入'),
            subtitle: const Text('为这台设备设置 API 密钥。'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showDeepSeekSettings(context),
          ),
        ),
        const SizedBox(height: 16),
        _sync(context),
        if (store.conflicts.isNotEmpty) ...[
          const SizedBox(height: 16),
          _conflicts(context),
        ],
        const SizedBox(height: 16),
        _versions(context),
      ],
    ),
  );

  Widget _preferences(BuildContext context) {
    final tastes = store.tastes;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('家里的口味', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text('默认 ${tastes.servings} 人用餐'),
          if (tastes.likes.isNotEmpty) Text('喜欢 ${tastes.likes.join('、')}'),
          if (tastes.avoids.isNotEmpty) Text('避开 ${tastes.avoids.join('、')}'),
          const SizedBox(height: 10),
          OutlinedButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => _TasteDialog(store: store),
            ),
            child: const Text('编辑口味'),
          ),
        ],
      ),
    );
  }

  Widget _sync(BuildContext context) {
    final account = store.account;
    final last = store.lastSync;
    final locale = MaterialLocalizations.of(context);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('WebDAV 同步', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            account == null
                ? '菜谱和菜单保存在这台设备。连接后可在两端同步。'
                : account.directory.toString(),
          ),
          if (account != null && last != null)
            Text(
              '上次同步 ${locale.formatCompactDate(last)} ${locale.formatTimeOfDay(TimeOfDay.fromDateTime(last))}',
            ),
          if (account != null && store.hasPending) const Text('有改动待同步'),
          if (account != null && !store.davConditionalCreate)
            const Text('此服务器不防止重复创建。初始化时请只操作一台设备。'),
          if (store.syncError != null) ...[
            const SizedBox(height: 8),
            Text(
              store.syncError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          if (store.davDiagnostics.isNotEmpty)
            TextButton(
              onPressed: () =>
                  _showDavDiagnostics(context, store.davDiagnostics),
              child: const Text('查看连接诊断'),
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (account != null)
                FilledButton.tonalIcon(
                  onPressed: store.syncing ? null : store.sync,
                  icon: const Icon(Icons.sync),
                  label: Text(store.syncing ? '正在同步' : '立即同步'),
                ),
              OutlinedButton(
                onPressed: store.syncing
                    ? null
                    : () => showDialog<void>(
                        context: context,
                        builder: (_) => _DavDialog(store: store),
                      ),
                child: Text(account == null ? '连接 WebDAV' : '更改连接'),
              ),
              if (account != null)
                TextButton(
                  onPressed: store.syncing
                      ? null
                      : () async {
                          if (!await confirm(
                            context,
                            '断开 WebDAV？',
                            '本机的菜谱和菜单仍可使用。',
                            '断开',
                          )) {
                            return;
                          }
                          try {
                            await store.disconnect();
                          } catch (_) {
                            if (context.mounted) {
                              notice(context, '无法移除登录信息，请重试。');
                            }
                          }
                        },
                  child: const Text('断开'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _conflicts(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('同步冲突', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 7),
        const Text('两个设备改了同一项。应用保留了另一份版本，可以查看后选择。'),
        const SizedBox(height: 9),
        for (final entry in store.conflicts.entries)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(_conflictName(entry.value)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _resolve(context, entry.key, entry.value),
          ),
      ],
    ),
  );

  String _conflictName(Record record) {
    final id = record.conflictOf!;
    final name = record.data?['name'];
    if (name is String) return name;
    if (id.startsWith('step-preset/')) {
      return record.data?['title'] as String? ?? '我的步骤选项';
    }
    if (id.startsWith('meal/')) {
      final key = id.substring(5).split('/');
      final slot = key.length > 1
          ? MealSlot.values.byName(key.last)
          : MealSlot.dinner;
      return '${key.first} ${slot.label}';
    }
    if (id == 'nutrition-targets') return '每日营养参考值';
    if (id.startsWith('member/')) return '家庭成员';
    if (id.startsWith('favorite/')) return '收藏状态';
    if (id.startsWith('recipe/')) {
      return store.recipe(id.substring(7))?.name ?? '已删除的菜谱';
    }
    return '家里的口味';
  }

  String _conflictDetails(Record record) {
    final id = record.conflictOf!;
    final data = record.data;
    if (data == null) return '另一设备删除了这一项。';
    if (id.startsWith('recipe/')) {
      final recipe = Recipe.fromJson(id.substring(7), data);
      return [
        recipe.summary,
        recipe.ingredients.join('、'),
        ...recipe.steps.indexed.map(
          (item) => '${item.$1 + 1}. ${item.$2.title}\n${item.$2.instruction}',
        ),
      ].where((line) => line.isNotEmpty).join('\n\n');
    }
    if (id.startsWith('meal/')) {
      final meal = Meal.fromJson(id.substring(5), data);
      return [
        ...meal.dishes.map((id) => store.recipe(id)?.name ?? '已删除的菜谱'),
        if (meal.loggedNutrition != null) '含本餐已吃记录',
      ].join('、');
    }
    if (id == 'tastes') {
      final tastes = Tastes.fromJson(data);
      return '${tastes.servings} 人\n喜欢 ${tastes.likes.join('、')}\n避开 ${tastes.avoids.join('、')}';
    }
    if (id.startsWith('member/')) {
      final member = HouseholdMember.fromJson(id.substring(7), data);
      return '${member.name} · ${member.atHome ? '在家' : '不在家'}\n忌口 ${member.avoids.join('、')}';
    }
    if (id.startsWith('step-preset/')) {
      final step = RecipeStep.fromJson(data);
      return [
        step.instruction,
        ...step.details,
        step.readyWhen,
      ].where((value) => value.isNotEmpty).join('\n');
    }
    return data['value'] == true ? '收藏' : '取消收藏';
  }

  Future<void> _resolve(BuildContext context, String id, Record record) async {
    final selected = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(_conflictName(record)),
        scrollable: true,
        content: Text(_conflictDetails(record)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('稍后处理'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('保留当前版本'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('使用这份版本'),
          ),
        ],
      ),
    );
    if (selected == null) return;
    try {
      await store.resolveConflict(id, useCopy: selected);
    } catch (_) {
      if (context.mounted) notice(context, '保存失败，请重试。');
    }
  }

  Widget _versions(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('应用版本', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text('当前版本 ${AppUpdates.version}'),
        TextButton(
          onPressed: () => showLicensePage(
            context: context,
            applicationName: '我家的菜谱',
            applicationVersion: AppUpdates.version,
          ),
          child: const Text('开源许可'),
        ),
        if (!updates.configured) const Text('这个安装包尚未接入 GitHub 发布源。'),
        if (updates.available)
          Text(
            kIsWeb
                ? '新版本 ${updates.nextVersion} 已发布，保存当前内容后刷新网页即可。'
                : '新版本 ${updates.nextVersion} 已发布。系统会在下载后打开安装确认。',
          ),
        if (updates.checked && !updates.available) const Text('已经是最新版本。'),
        if (updates.error != null)
          Text(
            updates.error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (updates.configured) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: updates.checking || updates.installing
                    ? null
                    : () => updates.check(),
                child: Text(updates.checking ? '正在检查' : '检查更新'),
              ),
              if (updates.available && !kIsWeb)
                FilledButton(
                  onPressed: updates.installing ? null : updates.install,
                  child: Text(updates.installing ? '正在下载' : '下载并安装'),
                ),
            ],
          ),
        ],
      ],
    ),
  );
}

class _TasteDialog extends StatefulWidget {
  const _TasteDialog({required this.store});
  final RecipeStore store;

  @override
  State<_TasteDialog> createState() => _TasteDialogState();
}

class _TasteDialogState extends State<_TasteDialog> {
  final _form = GlobalKey<FormState>();
  late final _people = TextEditingController(
    text: '${widget.store.tastes.servings}',
  );
  late final _likes = TextEditingController(
    text: widget.store.tastes.likes.join('、'),
  );
  late final _avoids = TextEditingController(
    text: widget.store.tastes.avoids.join('、'),
  );
  bool _saving = false;

  @override
  void dispose() {
    _people.dispose();
    _likes.dispose();
    _avoids.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await widget.store.saveTastes(
        Tastes(
          servings: int.parse(_people.text.trim()),
          likes: termsOf(_likes.text),
          avoids: termsOf(_avoids.text),
        ),
      );
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      notice(context, '保存失败，请重试。');
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('家里的口味'),
    scrollable: true,
    content: SizedBox(
      width: 420,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _people,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '默认用餐人数'),
              validator: (value) => integerInRange(value, 1, 30),
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _likes,
              decoration: const InputDecoration(
                labelText: '喜欢的口味或食材',
                hintText: '例如 清淡、豆腐',
              ),
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _avoids,
              decoration: const InputDecoration(
                labelText: '忌口',
                hintText: '例如 香菜、花生',
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _saving ? null : _save, child: const Text('保存')),
    ],
  );
}

class _DavDialog extends StatefulWidget {
  const _DavDialog({required this.store});
  final RecipeStore store;

  @override
  State<_DavDialog> createState() => _DavDialogState();
}

class _DavDialogState extends State<_DavDialog> {
  late final _directory = TextEditingController(
    text: widget.store.account?.directory.toString(),
  );
  late final _user = TextEditingController(text: widget.store.account?.user);
  final _password = TextEditingController();
  bool _remember = !kIsWeb;
  bool _connecting = false;
  String? _error;
  List<String> _diagnostics = const [];

  @override
  void dispose() {
    _directory.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _connect({bool initialize = false}) async {
    setState(() {
      _connecting = true;
      _error = null;
      _diagnostics = const [];
    });
    try {
      final account = DavAccount(
        directory: _directory.text,
        user: _user.text.trim(),
        password: _password.text,
      );
      if (initialize) {
        final accepted = await confirm(
          context,
          '设为首台设备？',
          account.isNutstore
              ? '请只在这台设备上初始化，其他设备选择「加入已有数据」。坚果云可能忽略防重复创建。如果两台设备同时检查到文件不存在并写入，后写入的内容可能覆盖先写入的内容。'
              : '仅在云端没有同步文件时，用这台设备的数据创建。其他设备请选择「加入已有数据」。',
          '确认初始化',
        );
        if (!accepted || !mounted) return;
      }
      await widget.store.connect(
        account,
        remember: _remember,
        initialize: initialize,
      );
      if (mounted) Navigator.pop(context);
    } on DavException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          _diagnostics = error.diagnostics;
        });
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '无法保存连接，请检查浏览器或设备的存储权限。');
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_connecting,
    child: AlertDialog(
      title: const Text('连接 WebDAV'),
      scrollable: true,
      content: SizedBox(
        width: 430,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('两端使用同一文件夹和账号。首次设置只在一台设备上初始化。'),
            const SizedBox(height: 12),
            TextField(
              controller: _directory,
              enabled: !_connecting,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'HTTPS 文件夹地址',
                hintText: 'https://example.com/dav/recipes/',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _user,
              enabled: !_connecting,
              decoration: const InputDecoration(labelText: '用户名'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _password,
              enabled: !_connecting,
              obscureText: true,
              decoration: const InputDecoration(labelText: '密码或应用密码'),
            ),
            const SizedBox(height: 7),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _remember,
              title: const Text('记住这台设备的登录'),
              onChanged: _connecting
                  ? null
                  : (value) => setState(() => _remember = value ?? false),
              controlAffinity: ListTileControlAffinity.leading,
            ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (_diagnostics.isNotEmpty)
              TextButton(
                onPressed: () => _showDavDiagnostics(context, _diagnostics),
                child: const Text('查看连接诊断'),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _connecting ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: _connecting ? null : () => _connect(initialize: true),
          child: const Text('首台设备初始化'),
        ),
        FilledButton(
          onPressed: _connecting ? null : _connect,
          child: Text(_connecting ? '正在连接' : '加入已有数据'),
        ),
      ],
    ),
  );
}

Future<void> _showDavDiagnostics(BuildContext context, List<String> lines) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('WebDAV 连接诊断'),
        scrollable: true,
        content: SelectionArea(
          child: Text([kIsWeb ? '网页请求' : '原生 HTTP 请求', ...lines].join('\n')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
