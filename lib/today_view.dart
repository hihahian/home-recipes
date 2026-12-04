import 'package:material_ui/material_ui.dart';

import 'cook_view.dart';
import 'domain.dart';
import 'ingredient_quantity.dart';
import 'nutrition.dart';
import 'nutrition_view.dart';
import 'portion_view.dart';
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
  MealSlot _slot = MealSlot.dinner;
  final _drafts = <String, Meal>{};
  final _headcounts = <String, int>{};
  bool _saving = false;

  RecipeStore get _store => widget.store;
  String get _date => dateKey(_day);
  String get _key => _slot.key(_date);
  Meal? get _meal => _drafts[_key] ?? _store.meal(_key);
  Meal get _mealOrEmpty =>
      _meal ??
      Meal(
        date: _date,
        slot: _slot,
        anchor: '',
        sides: const [],
        servings: _servings,
      );
  List<HouseholdMember> get _atHome =>
      _store.members.where((member) => member.atHome).toList();
  int get _servings =>
      _meal?.servings ??
      _headcounts[_key] ??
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
    final previous = _mealOrEmpty;
    setState(
      () => _drafts[_key] = previous.copyWith(
        anchor: recipe.id,
        sides: suggestions,
        portions: {
          for (final id in [recipe.id, ...suggestions])
            id: ?previous.portions[id],
        },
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
      setState(() => _drafts[meal.key] = meal.withSide(index, choice.id));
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
        () => _drafts[meal.key] = meal.copyWith(
          sides: [...meal.sides, choice.id],
        ),
      );
    }
  }

  void _changeServings(int count) {
    final meal = _meal;
    setState(() {
      _headcounts[_key] = count;
      if (meal != null) {
        _drafts[_key] = meal.copyWith(servings: count);
      }
    });
  }

  Future<void> _save(Meal meal, {String message = '菜单已保存'}) async {
    final previousDraft = _drafts[meal.key];
    setState(() => _saving = true);
    try {
      await _store.saveMeal(meal);
      if (!mounted) return;
      if (identical(_drafts[meal.key], previousDraft)) {
        setState(() => _drafts.remove(meal.key));
      }
      notice(context, message);
    } catch (_) {
      if (mounted) notice(context, '保存失败，请检查设备可用空间后重试。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Map<String, String> get _destinations {
    final tomorrow = dateKey(DateTime(_day.year, _day.month, _day.day + 1));
    return {
      for (final slot in MealSlot.values.skip(_slot.index + 1))
        slot.key(_date): '当天${slot.label}',
      for (final slot in MealSlot.values) slot.key(tomorrow): '次日${slot.label}',
    };
  }

  Future<void> _editPortion(Meal meal, Recipe recipe) async {
    final result = await openPortions(
      context,
      recipe,
      meal.portion(recipe.id),
      diners: meal.servings,
      destinations: _destinations,
    );
    if (result != null && mounted) {
      setState(
        () => _drafts[meal.key] = meal.copyWith(
          portions: {...meal.portions, recipe.id: result},
        ),
      );
    }
  }

  String _portionText(Meal meal, Recipe recipe) {
    final portion = meal.portion(recipe.id);
    final batch = recipe.servings * portion.scale;
    final used = batch * portion.servedFraction(meal.servings, recipe);
    final unserved = batch - used;
    final destination = _destinations[portion.leftoverMeal];
    return [
      '本餐 ${quantityText(used)} / ${quantityText(batch)} 份',
      if (unserved > 0)
        '余 ${quantityText(unserved)} 份${destination == null ? '' : '留给$destination'}',
    ].join(' · ');
  }

  void _record(Meal meal, MealNutrition estimate, {bool remove = false}) {
    final updated = meal.copyWith(
      loggedNutrition: {
        for (final nutrient in Nutrient.values)
          nutrient.name: ?estimate.perPerson(nutrient, meal.servings),
      },
      clearLog: remove,
    );
    _save(updated, message: remove ? '已取消计入这餐' : '本餐已计入当天饮食');
  }

  Future<void> _targets() async {
    final result = await editNutritionTargets(
      context,
      _store.nutritionTargets ?? dailyReferences,
    );
    if (result == null || !mounted) return;
    try {
      await _store.saveNutritionTargets(result);
    } catch (_) {
      if (mounted) notice(context, '保存每日参考值失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    final meal = _meal;
    final current = _mealOrEmpty;
    final saved = _store.meals.toList();
    final planned = mealDishes(current, saved, _store.recipe).toList();
    final leftovers = planned.where((entry) => entry.source != null).toList();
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
          const SizedBox(height: 16),
          SegmentedButton<MealSlot>(
            segments: [
              for (final slot in MealSlot.values)
                ButtonSegment(value: slot, label: Text(slot.label)),
            ],
            selected: {_slot},
            onSelectionChanged: (value) => setState(() => _slot = value.single),
          ),
          const SizedBox(height: 20),
          LayoutBuilder(
            builder: (context, limits) {
              final hasMenu = meal != null && meal.anchor.isNotEmpty;
              final dishes = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (leftovers.isNotEmpty)
                    _leftovers(leftovers, canAdd: !hasMenu),
                  if (hasMenu) ...[
                    if (leftovers.isNotEmpty) const SizedBox(height: 16),
                    _menu(meal),
                  ] else if (leftovers.isEmpty)
                    _startingPoint(first),
                ],
              );
              final prefs = _mealSettings(meal, current, saved, planned);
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

  Widget _leftovers(List<MealDish> dishes, {required bool canAdd}) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('留给这餐', style: Theme.of(context).textTheme.titleLarge),
        for (final dish in dishes)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.inventory_2_outlined),
            title: Text(dish.recipe?.name ?? '已删除的菜谱'),
            subtitle: Text(
              '${dish.source!.date == _date ? '当天' : dish.source!.date}${dish.source!.slot.label}留餐'
              ' · ${quantityText((dish.recipe?.servings ?? 0) * dish.multiplier)} 份',
            ),
          ),
        if (canAdd)
          OutlinedButton.icon(
            onPressed: _pickAnchor,
            icon: const Icon(Icons.add),
            label: const Text('再加做一道'),
          ),
      ],
    ),
  );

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
              if (chosen != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(_portionText(meal, chosen)),
                ),
              const SizedBox(height: 14),
              Wrap(
                runSpacing: 8,
                spacing: 8,
                children: [
                  if (chosen != null)
                    FilledButton.icon(
                      icon: const Icon(Icons.play_arrow_rounded),
                      onPressed: () => openCooking(
                        context,
                        chosen,
                        store: _store,
                        menuScale: meal.portion(chosen.id).scale,
                      ),
                      label: const Text('打开做法'),
                    ),
                  OutlinedButton(
                    onPressed: _pickAnchor,
                    child: const Text('重选第一道'),
                  ),
                  if (chosen != null)
                    OutlinedButton(
                      onPressed: () => _editPortion(meal, chosen),
                      child: const Text('用量与留餐'),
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
          if (side != null) Text(_portionText(meal, side)),
          if (side != null && _warnings(side).isNotEmpty)
            _WarningLabel(_warnings(side)),
        ],
      ),
      onTap: side == null
          ? null
          : () => openCooking(
              context,
              side,
              store: _store,
              menuScale: meal.portion(side.id).scale,
            ),
      trailing: PopupMenuButton<String>(
        tooltip: '搭配选项',
        onSelected: (action) {
          if (action == 'replace') {
            _replace(meal, index);
          } else if (action == 'portions' && side != null) {
            _editPortion(meal, side);
          } else {
            setState(
              () => _drafts[meal.key] = meal.copyWith(
                sides: [...meal.sides]..removeAt(index),
                portions: {...meal.portions}..remove(meal.sides[index]),
              ),
            );
          }
        },
        itemBuilder: (_) => [
          if (side != null)
            const PopupMenuItem(value: 'portions', child: Text('用量与留餐')),
          const PopupMenuItem(value: 'replace', child: Text('换一道')),
          const PopupMenuItem(value: 'remove', child: Text('移除搭配')),
        ],
      ),
    );
  }

  Widget _mealSettings(
    Meal? meal,
    Meal current,
    List<Meal> saved,
    List<MealDish> dishes,
  ) {
    final isDraft = _drafts.containsKey(_key);
    final estimate = estimatePortions([
      for (final dish in dishes)
        if (dish.recipe case final recipe?)
          (recipe: recipe, multiplier: dish.multiplier),
    ]);
    final today = loggedNutritionForDay(saved, _date);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_slot.label, style: Theme.of(context).textTheme.titleLarge),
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
        if (meal != null || dishes.isNotEmpty || today.isNotEmpty) ...[
          const SizedBox(height: 16),
          NutritionPanel(
            estimate: estimate,
            servings: current.servings,
            today: today,
            logged: current.loggedNutrition,
            targets: _store.nutritionTargets ?? dailyReferences,
            dayLabel: DateUtils.isSameDay(_day, DateTime.now()) ? '今日' : '当天',
            onTargets: _targets,
            onRecord: _saving || estimate.knownIngredients == 0
                ? null
                : () => _record(current, estimate),
            onClear: _saving || current.loggedNutrition == null
                ? null
                : () => _record(current, estimate, remove: true),
            missingDishes: dishes.where((dish) => dish.recipe == null).length,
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
