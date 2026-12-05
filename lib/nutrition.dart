import 'domain.dart';
import 'ingredient_quantity.dart';

part 'nutrition_catalog.dart';

enum Nutrient {
  energy('热量', '千卡'),
  protein('蛋白质', '克'),
  carbs('碳水化合物', '克'),
  fat('脂肪', '克'),
  fiber('膳食纤维', '克'),
  sodium('钠', '毫克'),
  potassium('钾', '毫克'),
  calcium('钙', '毫克'),
  iron('铁', '毫克');

  const Nutrient(this.label, this.unit);
  final String label, unit;
}

const dailyReferences = <String, double>{
  'energy': 2000,
  'protein': 50,
  'carbs': 275,
  'fat': 78,
  'fiber': 28,
  'sodium': 2300,
  'potassium': 4700,
  'calcium': 1300,
  'iron': 18,
};

class _Food {
  const _Food(
    this.id,
    this.names,
    this.values, {
    this.gramsPerUnit = const {},
    this.approximatedAs = '',
  });
  final int id;
  final List<String> names;
  final List<double?> values;
  final Map<String, double> gramsPerUnit;
  final String approximatedAs;
}

final _water = RegExp(r'^(?:蒸锅用水|温水|清水|冷水|热水|凉水|水)(?:$|[\s，、:]|\d)');
final _foodsByAlias = [
  for (final food in _nutritionCatalog)
    for (final alias in food.names) (alias, food),
]..sort((a, b) => b.$1.length.compareTo(a.$1.length));

class MealNutrition {
  MealNutrition({
    required this.totals,
    required this.knownIngredients,
    required this.incomplete,
    required this.approximate,
    required this.sources,
    required this.sodiumSources,
    required this.incompleteNutrients,
  });

  final Map<Nutrient, double> totals;
  final int knownIngredients;
  final List<String> incomplete, approximate, sodiumSources;
  final List<int> sources;
  final Set<Nutrient> incompleteNutrients;

  double? perPerson(Nutrient nutrient, int servings) {
    final value = totals[nutrient];
    return value == null || servings < 1 ? null : value / servings;
  }
}

bool _startsWithFood(String text, String alias) {
  if (!text.startsWith(alias)) return false;
  if (alias.length > 1 || text.length == 1) return true;
  return RegExp(r'^[\s\d（(，、:]').hasMatch(text.substring(1));
}

typedef NutritionDish = ({Recipe recipe, double multiplier});
typedef MealDish = ({
  String id,
  Recipe? recipe,
  double multiplier,
  Meal? source,
});

Iterable<MealDish> mealDishes(
  Meal meal,
  Iterable<Meal> saved,
  Recipe? Function(String) lookup,
) sync* {
  for (final id in meal.dishes) {
    final recipe = lookup(id);
    final portion = meal.portion(id);
    yield (
      id: id,
      recipe: recipe,
      source: null,
      multiplier: recipe == null
          ? 0.0
          : portion.scale * portion.servedFraction(meal.servings, recipe),
    );
  }
  for (final source in saved) {
    final isEarlier =
        source.date.compareTo(meal.date) < 0 ||
        (source.date == meal.date && source.slot.index < meal.slot.index);
    if (!isEarlier) continue;
    for (final id in source.dishes) {
      final portion = source.portion(id);
      if (portion.leftoverMeal != meal.key) continue;
      final recipe = lookup(id);
      final remaining = recipe == null
          ? 0.0
          : portion.scale *
                (1 - portion.servedFraction(source.servings, recipe));
      if (recipe == null || remaining > 0) {
        yield (id: id, recipe: recipe, source: source, multiplier: remaining);
      }
    }
  }
}

Map<String, double> loggedNutritionForDay(Iterable<Meal> meals, String date) {
  final total = <String, double>{};
  for (final meal in meals.where((meal) => meal.date == date)) {
    for (final entry
        in (meal.loggedNutrition ?? const <String, double>{}).entries) {
      total.update(
        entry.key,
        (sum) => sum + entry.value,
        ifAbsent: () => entry.value,
      );
    }
  }
  return total;
}

MealNutrition estimateNutrition(Iterable<Recipe> recipes) => estimatePortions(
  recipes.map((recipe) => (recipe: recipe, multiplier: 1.0)),
);

MealNutrition estimatePortions(Iterable<NutritionDish> dishes) {
  final totals = <Nutrient, double>{};
  final incomplete = <String>[];
  final approximate = <String>{};
  final sources = <int>{};
  final sodium = <String, double>{};
  final incompleteNutrients = <Nutrient>{};
  var known = 0;

  for (final (:recipe, :multiplier) in dishes) {
    if (multiplier <= 0) continue;
    if (recipe.ingredients.isEmpty) incomplete.add('${recipe.name} · 没有填写食材');
    for (final raw in recipe.ingredients) {
      final line = raw.trim().toLowerCase();
      if (_water.hasMatch(line)) continue;
      final quantity = IngredientQuantity.parse(line);
      final value = quantity?.value;
      final after = quantity?.after ?? '';
      final match = _foodsByAlias
          .where(
            (entry) =>
                _startsWithFood(line, entry.$1) ||
                _startsWithFood(after, entry.$1),
          )
          .firstOrNull;
      final unit = quantity?.unit.toLowerCase();
      final weightUnit = switch (unit) {
        '克' || 'g' => 1.0,
        '千克' || '公斤' || 'kg' => 1000.0,
        '斤' || '市斤' => 500.0,
        '两' || '市两' => 50.0,
        '毫克' || 'mg' => .001,
        _ => null,
      };
      final factor =
          weightUnit ??
          switch (unit) {
            '汤匙' || '汤勺' || '大勺' || 'tbsp' => match?.$2.gramsPerUnit['大匙'],
            '茶匙' || '茶勺' || '小勺' || 'tsp' => match?.$2.gramsPerUnit['小匙'],
            'ml' => match?.$2.gramsPerUnit['毫升'],
            '升' || 'l' => (match?.$2.gramsPerUnit['毫升'] ?? 0) * 1000,
            _ => match?.$2.gramsPerUnit[unit],
          };
      if (match == null || value == null || factor == null || factor == 0) {
        incomplete.add('${recipe.name} · $raw');
        continue;
      }
      final (alias, food) = match;
      final grams = value * factor * multiplier;
      if (!grams.isFinite || grams > 100000) {
        incomplete.add('${recipe.name} · $raw');
        continue;
      }
      known++;
      sources.add(food.id);
      if (food.approximatedAs.isNotEmpty) approximate.add(food.approximatedAs);
      if (weightUnit == null) {
        approximate.add('按个、根、匙等常用份量估算重量');
      }
      for (final nutrient in Nutrient.values) {
        final amount = food.values[nutrient.index];
        if (amount == null) {
          incompleteNutrients.add(nutrient);
          continue;
        }
        final contribution = amount * grams / 100;
        totals.update(
          nutrient,
          (sum) => sum + contribution,
          ifAbsent: () => contribution,
        );
        if (nutrient == Nutrient.sodium && contribution > 0) {
          sodium.update(
            alias,
            (sum) => sum + contribution,
            ifAbsent: () => contribution,
          );
        }
      }
    }
  }
  final bySodium = sodium.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return MealNutrition(
    totals: totals,
    knownIngredients: known,
    incomplete: incomplete,
    approximate: approximate.toList(),
    sources: sources.toList(),
    sodiumSources: bySodium.take(2).map((entry) => entry.key).toList(),
    incompleteNutrients: incompleteNutrients,
  );
}
