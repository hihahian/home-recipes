import 'package:material_ui/material_ui.dart';

import 'cook_view.dart';
import 'domain.dart';
import 'nutrition_view.dart';
import 'store.dart';
import 'ui.dart';

class TodayView extends StatefulWidget {
  const TodayView({super.key, required this.store, required this.browse});
  final RecipeStore store;
  final VoidCallback browse;

  @override
  State<TodayView> createState() => _TodayViewState();
}

class _TodayViewState extends State<TodayView> {
  DateTime _day = DateUtils.dateOnly(DateTime.now());
  final _drafts = <String, Meal>{};
  final _headcounts = <String, int>{};
  bool _saving = false;

  RecipeStore get _store => widget.store;
  String get _date => dateKey(_day);
  Meal? get _meal => _drafts[_date] ?? _store.meal(_date);
  List<HouseholdMember> get _atHome =>
      _store.members.where((member) => member.atHome).toList();
  int get _servings =>
      _headcounts[_date] ??
      _meal?.servings ??
      (_atHome.isEmpty ? _store.tastes.servings : _atHome.length.clamp(1, 30));

  List<String> _warnings(Recipe recipe) =>
      householdWarnings(recipe, _store.tastes, _atHome);

  List<Recipe> _rank({
    Course? course,
    Set<String> exclude = const {},
    bool manual = false,
  }) {
    final tastes = _store.tastes;
    final available = rankRecipes(
      recipes: _store.recipes,
      tastes: Tastes(likes: tastes.likes),
      favorites: _store.favorites,
      servings: _servings,
      course: course,
      exclude: exclude,
    );
    final safe = <Recipe>[];
    final flagged = <Recipe>[];
    for (final recipe in available) {
      (_warnings(recipe).isEmpty ? safe : flagged).add(recipe);
    }
    return manual ? [...safe, ...flagged] : safe;
  }

  void _choose(Recipe recipe) {
    final suggestions = <String>[];
    final courses = [
      Course.vegetable,
      Course.staple,
      Course.main,
      Course.soup,
    ].where((course) => course != recipe.course);
    for (final course in courses) {
      final choices = _rank(
        course: course,
        exclude: {recipe.id, ...suggestions},
      );
      if (choices.isNotEmpty) suggestions.add(choices.first.id);
      if (suggestions.length == 2) break;
    }
    setState(
      () => _drafts[_date] = Meal(
        date: _date,
        anchor: recipe.id,
        sides: suggestions,
        servings: _servings,
      ),
    );
  }

  Future<void> _pickAnchor() async {
    final choice = await pickRecipe(
      context,
      '选今天想吃的菜',
      _rank(manual: true),
      warnings: _warnings,
    );
    if (choice != null && mounted) _choose(choice);
  }

  Future<void> _replace(Meal meal, int index) async {
    final current = _store.recipe(meal.sides[index]);
    final excluded = {meal.anchor, ...meal.sides};
    final sameCourse = current == null
        ? <Recipe>[]
        : _rank(course: current.course, exclude: excluded, manual: true);
    final others = _rank(
      exclude: {...excluded, ...sameCourse.map((recipe) => recipe.id)},
      manual: true,
    );
    final choice = await pickRecipe(context, '换一道搭配', [
      ...sameCourse,
      ...others,
    ], warnings: _warnings);
    if (choice != null && mounted) {
      setState(() => _drafts[meal.date] = meal.withSide(index, choice.id));
    }
  }

  Future<void> _add(Meal meal) async {
    final choice = await pickRecipe(
      context,
      '加一道搭配',
      _rank(exclude: {meal.anchor, ...meal.sides}, manual: true),
      warnings: _warnings,
    );
    if (choice != null && mounted) {
      setState(
        () => _drafts[meal.date] = Meal(
          date: meal.date,
          anchor: meal.anchor,
          sides: [...meal.sides, choice.id],
          servings: meal.servings,
        ),
      );
    }
  }

  void _changeServings(int count) {
    final meal = _meal;
    setState(() {
      _headcounts[_date] = count;
      if (meal != null) {
        _drafts[_date] = Meal(
          date: meal.date,
          anchor: meal.anchor,
          sides: meal.sides,
          servings: count,
        );
      }
    });
  }

  Future<void> _save(Meal meal) async {
    setState(() => _saving = true);
    try {
      await _store.saveMeal(meal);
      if (!mounted) return;
      if (identical(_drafts[meal.date], meal)) {
        setState(() => _drafts.remove(meal.date));
      }
      notice(context, '菜单已保存');
    } catch (_) {
      if (mounted) notice(context, '保存失败，请检查设备可用空间后重试。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final meal = _meal;
    final suggested = _rank(course: Course.main);
    final isNewList = _store.tastes.likes.isEmpty && _store.favorites.isEmpty;
    final featured = isNewList
        ? suggested.where((item) => item.id == 'preset/steamed-egg').firstOrNull
        : null;
    final first = featured ?? suggested.firstOrNull ?? _rank().firstOrNull;
    final strings = MaterialLocalizations.of(context);
    final today = DateUtils.isSameDay(_day, DateTime.now());
    return PageWidth(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PageHeading(
            today ? '今日菜单' : '每日菜单',
            caption: strings.formatFullDate(_day),
            trailing: _dateControls(),
          ),
          const SizedBox(height: 24),
          LayoutBuilder(
            builder: (context, limits) {
              final dishes = meal == null ? _startingPoint(first) : _menu(meal);
              final prefs = _mealSettings(meal);
              return limits.maxWidth >= 850
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 8, child: dishes),
                        const SizedBox(width: 22),
                        Expanded(flex: 4, child: prefs),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [dishes, const SizedBox(height: 20), prefs],
                    );
            },
          ),
        ],
      ),
    );
  }

  Widget _dateControls() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton.outlined(
        tooltip: '前一天',
        icon: const Icon(Icons.chevron_left),
        onPressed: () => setState(
          () => _day = DateTime(_day.year, _day.month, _day.day - 1),
        ),
      ),
      const SizedBox(width: 6),
      IconButton.outlined(
        tooltip: '选择日期',
        icon: const Icon(Icons.calendar_month_outlined),
        onPressed: () async {
          final date = await showDatePicker(
            context: context,
            initialDate: _day,
            firstDate: DateTime(2000),
            lastDate: DateTime(2100),
          );
          if (date != null && mounted) setState(() => _day = date);
        },
      ),
      const SizedBox(width: 6),
      IconButton.outlined(
        tooltip: '后一天',
        icon: const Icon(Icons.chevron_right),
        onPressed: () => setState(
          () => _day = DateTime(_day.year, _day.month, _day.day + 1),
        ),
      ),
    ],
  );

  Widget _startingPoint(Recipe? recipe) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          color: theme.colorScheme.primaryContainer,
          padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('先选一道想吃的菜', style: theme.textTheme.headlineMedium),
              const SizedBox(height: 9),
              const Text('按你家的口味搭配其余菜，配好后还能单独换。'),
              const SizedBox(height: 23),
              if (recipe != null) ...[
                Row(
                  children: [
                    DishIcon(recipe.course, size: 52),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(recipe.name, style: theme.textTheme.titleLarge),
                          Text(recipe.summary),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 17),
              ],
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  if (recipe != null)
                    FilledButton.icon(
                      onPressed: () => _choose(recipe),
                      icon: const Icon(Icons.add),
                      label: const Text('用这道菜搭配'),
                    ),
                  OutlinedButton(
                    onPressed: _pickAnchor,
                    child: Text(recipe == null ? '查看忌口提示' : '挑别的菜'),
                  ),
                  if (recipe == null)
                    FilledButton(
                      onPressed: widget.browse,
                      child: const Text('查看菜谱'),
                    ),
                ],
              ),
              if (recipe == null)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text('菜谱库里暂时没有符合忌口设置的菜。'),
                ),
            ],
          ),
        ),
        if (recipe != null) ...[
          const SizedBox(height: 24),
          Text('也可以从这些菜开始', style: theme.textTheme.titleLarge),
          const SizedBox(height: 10),
          for (final alternative in _rank(exclude: {recipe.id}).take(3))
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 2),
              leading: DishIcon(alternative.course),
              title: Text(alternative.name),
              subtitle: Text(alternative.summary),
              trailing: const Icon(Icons.add_circle_outline),
              onTap: () => _choose(alternative),
            ),
        ],
      ],
    );
  }

  Widget _menu(Meal meal) {
    final chosen = _store.recipe(meal.anchor);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          color: theme.colorScheme.primaryContainer,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                chosen?.name ?? '已删除的菜谱',
                style: theme.textTheme.headlineMedium,
              ),
              const SizedBox(height: 7),
              Text(chosen?.summary ?? '请重新选择这顿饭的第一道菜。'),
              if (chosen != null && _warnings(chosen).isNotEmpty)
                _WarningLabel(_warnings(chosen)),
              const SizedBox(height: 14),
              Wrap(
                runSpacing: 8,
                spacing: 8,
                children: [
                  if (chosen != null)
                    FilledButton.icon(
                      icon: const Icon(Icons.play_arrow_rounded),
                      onPressed: () =>
                          openCooking(context, chosen, store: _store),
                      label: const Text('打开做法'),
                    ),
                  OutlinedButton(
                    onPressed: _pickAnchor,
                    child: const Text('重选第一道'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(child: Text('搭配', style: theme.textTheme.titleLarge)),
            TextButton.icon(
              onPressed: () => _add(meal),
              icon: const Icon(Icons.add),
              label: const Text('加一道'),
            ),
          ],
        ),
        if (meal.sides.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('还没选搭配。'),
          ),
        for (var index = 0; index < meal.sides.length; index++)
          _side(meal, index),
      ],
    );
  }

  Widget _side(Meal meal, int index) {
    final side = _store.recipe(meal.sides[index]);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 2),
      leading: DishIcon(side?.course ?? Course.main),
      title: Text(side?.name ?? '已删除的菜谱'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(side?.summary ?? '可换成另一道菜'),
          if (side != null && _warnings(side).isNotEmpty)
            _WarningLabel(_warnings(side)),
        ],
      ),
      onTap: side == null
          ? null
          : () => openCooking(context, side, store: _store),
      trailing: PopupMenuButton<String>(
        tooltip: '搭配选项',
        onSelected: (action) {
          if (action == 'replace') {
            _replace(meal, index);
          } else {
            setState(
              () => _drafts[meal.date] = Meal(
                date: meal.date,
                anchor: meal.anchor,
                servings: meal.servings,
                sides: [...meal.sides]..removeAt(index),
              ),
            );
          }
        },
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'replace', child: Text('换一道')),
          PopupMenuItem(value: 'remove', child: Text('移除搭配')),
        ],
      ),
    );
  }

  Widget _mealSettings(Meal? meal) {
    final isDraft = _drafts.containsKey(_date);
    final ids = meal == null ? const <String>[] : [meal.anchor, ...meal.sides];
    final recipes = ids.map(_store.recipe).whereType<Recipe>().toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('这顿饭', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('用餐人数'),
                  IconButton.outlined(
                    tooltip: '减少人数',
                    icon: const Icon(Icons.remove),
                    onPressed: _servings > 1
                        ? () => _changeServings(_servings - 1)
                        : null,
                  ),
                  Text(
                    '$_servings 人',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  IconButton.outlined(
                    tooltip: '增加人数',
                    icon: const Icon(Icons.add),
                    onPressed: _servings < 30
                        ? () => _changeServings(_servings + 1)
                        : null,
                  ),
                ],
              ),
              if (_store.tastes.avoids.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text('避开 ${_store.tastes.avoids.join('、')}'),
              ],
              if (_store.members.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  _atHome.isEmpty
                      ? '当前没有标记在家用餐的成员'
                      : '在家用餐 ${_atHome.map((m) => m.name).join('、')}',
                ),
              ],
              if (meal != null) ...[
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: !isDraft || _saving ? null : () => _save(meal),
                  icon: Icon(
                    isDraft ? Icons.calendar_today_outlined : Icons.check,
                  ),
                  label: Text(
                    _saving
                        ? '正在保存'
                        : isDraft
                        ? '保存到当天'
                        : '已保存到当天',
                  ),
                ),
              ],
            ],
          ),
        ),
        if (meal != null) ...[
          const SizedBox(height: 16),
          NutritionPanel(
            recipes: recipes,
            servings: _servings,
            missingDishes: ids.length - recipes.length,
          ),
        ],
      ],
    );
  }
}

Future<Recipe?> pickRecipe(
  BuildContext context,
  String title,
  List<Recipe> recipes, {
  List<String> Function(Recipe)? warnings,
}) => showModalBottomSheet<Recipe>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  constraints: const BoxConstraints(maxWidth: 640),
  builder: (_) =>
      _RecipePicker(title: title, recipes: recipes, warnings: warnings),
);

class _RecipePicker extends StatefulWidget {
  const _RecipePicker({
    required this.title,
    required this.recipes,
    this.warnings,
  });
  final String title;
  final List<Recipe> recipes;
  final List<String> Function(Recipe)? warnings;

  @override
  State<_RecipePicker> createState() => _RecipePickerState();
}

class _RecipePickerState extends State<_RecipePicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final matches = widget.recipes
        .where(
          (item) => [
            item.name,
            ...item.ingredients,
            ...item.tags,
          ].join(' ').toLowerCase().contains(_query),
        )
        .toList();
    return FractionallySizedBox(
      heightFactor: .82,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.title,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 13),
            TextField(
              decoration: const InputDecoration(
                hintText: '搜索菜名或食材',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (value) =>
                  setState(() => _query = value.trim().toLowerCase()),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: matches.isEmpty
                  ? const Center(child: Text('没有找到符合条件的菜。'))
                  : ListView.builder(
                      itemCount: matches.length,
                      itemBuilder: (context, index) {
                        final item = matches[index];
                        final warnings =
                            widget.warnings?.call(item) ?? const [];
                        return ListTile(
                          leading: DishIcon(item.course),
                          title: Text(item.name),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(item.summary),
                              if (warnings.isNotEmpty) _WarningLabel(warnings),
                            ],
                          ),
                          onTap: () async {
                            if (warnings.isNotEmpty &&
                                !await confirm(
                                  context,
                                  '这道菜有忌口提醒',
                                  warnings.join('\n'),
                                  '仍选择',
                                )) {
                              return;
                            }
                            if (context.mounted) Navigator.pop(context, item);
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WarningLabel extends StatelessWidget {
  const _WarningLabel(this.warnings);
  final List<String> warnings;

  @override
  Widget build(BuildContext context) => Text(
    warnings.join('；'),
    style: TextStyle(color: Theme.of(context).colorScheme.error),
  );
}
