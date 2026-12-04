import 'domain.dart';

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

const _fractions = {
  '½': ' 1/2',
  '¼': ' 1/4',
  '¾': ' 3/4',
  '⅓': ' 1/3',
  '⅔': ' 2/3',
  '⅛': ' 1/8',
};
final _quantity = RegExp(
  r'(?<![\d.])(\d+\s+\d+/\d+|\d+/\d+|\d+(?:\.\d+)?)\s*(千克|公斤|kg|毫升|ml|量杯|大匙|小匙|汤匙|茶匙|克|g|个|根|瓣|杯)(?![a-z])',
  caseSensitive: false,
);
final _range = RegExp(r'\d\s*(?:[-–—~～至到])\s*\d');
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

double? _amount(String input) {
  var total = 0.0;
  for (final part in input.trim().split(RegExp(r'\s+'))) {
    final fraction = part.split('/');
    final numerator = double.tryParse(fraction.first);
    final denominator = fraction.length == 2
        ? double.tryParse(fraction.last)
        : 1.0;
    if (numerator == null || denominator == null || denominator == 0) {
      return null;
    }
    total += numerator / denominator;
  }
  return total.isFinite && total > 0 ? total : null;
}

bool _startsWithFood(String text, String alias) {
  if (!text.startsWith(alias)) return false;
  if (alias.length > 1 || text.length == 1) return true;
  return RegExp(r'^[\s\d（(，、:]').hasMatch(text.substring(1));
}

MealNutrition estimateNutrition(Iterable<Recipe> recipes) {
  final totals = <Nutrient, double>{};
  final incomplete = <String>[];
  final approximate = <String>{};
  final sources = <int>{};
  final sodium = <String, double>{};
  final incompleteNutrients = <Nutrient>{};
  var known = 0;

  for (final recipe in recipes) {
    if (recipe.ingredients.isEmpty) incomplete.add('${recipe.name} · 没有填写食材');
    for (final raw in recipe.ingredients) {
      var line = raw.trim().toLowerCase();
      if (_water.hasMatch(line)) continue;
      for (final fraction in _fractions.entries) {
        line = line.replaceAll(fraction.key, fraction.value);
      }
      final quantity = _quantity.firstMatch(line);
      final value = quantity == null || _range.hasMatch(line)
          ? null
          : _amount(quantity[1]!);
      final after = quantity == null
          ? ''
          : line.substring(quantity.end).trimLeft();
      final match = _foodsByAlias
          .where(
            (entry) =>
                _startsWithFood(line, entry.$1) ||
                _startsWithFood(after, entry.$1),
          )
          .firstOrNull;
      final unit = quantity?[2]?.toLowerCase();
      final factor = switch (unit) {
        '克' || 'g' => 1.0,
        '千克' || '公斤' || 'kg' => 1000.0,
        '汤匙' => match?.$2.gramsPerUnit['大匙'],
        '茶匙' => match?.$2.gramsPerUnit['小匙'],
        'ml' => match?.$2.gramsPerUnit['毫升'],
        _ => match?.$2.gramsPerUnit[unit],
      };
      if (match == null || value == null || factor == null) {
        incomplete.add('${recipe.name} · $raw');
        continue;
      }
      final (alias, food) = match;
      final grams = value * factor;
      if (!grams.isFinite || grams > 100000) {
        incomplete.add('${recipe.name} · $raw');
        continue;
      }
      known++;
      sources.add(food.id);
      if (food.approximatedAs.isNotEmpty) approximate.add(food.approximatedAs);
      if (!{'克', 'g', 'kg', '公斤', '千克'}.contains(unit)) {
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
