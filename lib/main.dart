import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'recipes_view.dart';
import 'settings_view.dart';
import 'store.dart';
import 'today_view.dart';
import 'ui.dart';
import 'updates.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    final license = await rootBundle.loadString('assets/fonts/OFL.txt');
    yield LicenseEntryWithLineBreaks(['Noto Sans SC'], license);
  });
  runApp(const HomeRecipes());
}

class HomeRecipes extends StatelessWidget {
  const HomeRecipes({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '我家的菜谱',
    debugShowCheckedModeBanner: false,
    theme: recipeTheme(),
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: const _Workspace(),
  );
}

class _Workspace extends StatefulWidget {
  const _Workspace();

  @override
  State<_Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<_Workspace> with WidgetsBindingObserver {
  final _store = RecipeStore();
  final _updates = AppUpdates();
  late Future<void> _loaded;
  int _tab = 0;

  static const _tabs = [
    (Icons.calendar_today_outlined, Icons.calendar_today_rounded, '今日'),
    (Icons.menu_book_outlined, Icons.menu_book_rounded, '菜谱'),
    (Icons.settings_outlined, Icons.settings_rounded, '设置'),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loaded = _store.load();
    unawaited(_updates.check(automatic: true));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_store.sync());
      unawaited(_updates.check(automatic: true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _store.dispose();
    _updates.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: _loaded,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Scaffold(
          body: Center(
            child: CircularProgressIndicator(semanticsLabel: '正在打开菜谱'),
          ),
        );
      }
      if (snapshot.hasError) {
        return Scaffold(
          body: Center(
            child: Panel(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('本地菜谱暂时无法读取。'),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () => setState(() => _loaded = _store.load()),
                    child: const Text('重试'),
                  ),
                ],
              ),
            ),
          ),
        );
      }
      return LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 780;
          final extended = constraints.maxWidth >= 1180;
          return AnimatedBuilder(
            animation: Listenable.merge([_store, _updates]),
            builder: (context, _) {
              final content = IndexedStack(
                index: _tab,
                children: [
                  TodayView(
                    store: _store,
                    browse: () => setState(() => _tab = 1),
                  ),
                  RecipesView(store: _store),
                  SettingsView(store: _store, updates: _updates),
                ],
              );
              return Scaffold(
                appBar: wide
                    ? null
                    : AppBar(
                        title: const Text(
                          '我家的菜谱',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                        actions: [_syncButton(), const SizedBox(width: 8)],
                      ),
                bottomNavigationBar: wide
                    ? null
                    : NavigationBar(
                        selectedIndex: _tab,
                        onDestinationSelected: (value) =>
                            setState(() => _tab = value),
                        destinations: [
                          for (final tab in _tabs)
                            NavigationDestination(
                              icon: Icon(tab.$1),
                              selectedIcon: Icon(tab.$2),
                              label: tab.$3,
                            ),
                        ],
                      ),
                body: SafeArea(
                  bottom: wide,
                  child: wide
                      ? Row(
                          children: [
                            NavigationRail(
                              backgroundColor: const Color(0xFFEDF2E5),
                              leading: _RailBrand(extended: extended),
                              selectedIndex: _tab,
                              minExtendedWidth: 188,
                              extended: extended,
                              labelType: extended
                                  ? NavigationRailLabelType.none
                                  : NavigationRailLabelType.all,
                              onDestinationSelected: (value) =>
                                  setState(() => _tab = value),
                              destinations: [
                                for (final tab in _tabs)
                                  NavigationRailDestination(
                                    icon: Icon(tab.$1),
                                    selectedIcon: Icon(tab.$2),
                                    label: Text(tab.$3),
                                  ),
                              ],
                            ),
                            Expanded(
                              child: Column(
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      24,
                                      12,
                                      26,
                                      0,
                                    ),
                                    child: Align(
                                      alignment: Alignment.centerRight,
                                      child: _syncButton(),
                                    ),
                                  ),
                                  Expanded(child: content),
                                ],
                              ),
                            ),
                          ],
                        )
                      : content,
                ),
              );
            },
          );
        },
      );
    },
  );

  Widget _syncButton() {
    final status = switch ((
      _store.account != null,
      _store.syncing,
      _store.syncError,
      _store.hasPending,
    )) {
      (false, _, _, _) => '仅本机',
      (_, true, _, _) => '同步中',
      (_, _, String(), _) => '同步异常',
      (_, _, _, true) => '待同步',
      _ => '已连接',
    };
    return TextButton.icon(
      onPressed: () => setState(() => _tab = 2),
      icon: Icon(
        _updates.available ? Icons.system_update_alt : Icons.cloud_outlined,
        size: 19,
      ),
      label: Text(_updates.available ? '有更新' : status),
    );
  }
}

class _RailBrand extends StatelessWidget {
  const _RailBrand({required this.extended});
  final bool extended;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 18, 12, 18),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary,
            borderRadius: BorderRadius.circular(13),
          ),
          child: Icon(
            Icons.rice_bowl_outlined,
            color: Theme.of(context).colorScheme.onPrimary,
          ),
        ),
        if (extended) ...[
          const SizedBox(width: 10),
          Text('我家的菜谱', style: Theme.of(context).textTheme.titleMedium),
        ],
      ],
    ),
  );
}
