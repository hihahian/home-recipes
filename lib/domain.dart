import 'dart:convert';
import 'dart:math';

typedef Json = Map<String, dynamic>;

final _random = Random.secure();

String newId() => List.generate(
  18,
  (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

String numberText(num value) =>
    value == value.round() ? '${value.round()}' : value.toStringAsFixed(1);

enum Course {
  main('主菜'),
  vegetable('蔬菜'),
  staple('主食'),
  soup('汤');

  const Course(this.label);
  final String label;
}

enum StepAction {
  text('普通步骤'),
  weigh('称重'),
  water('按比例加水'),
  steam('蒸制');

  const StepAction(this.label);
  final String label;
}

class RecipeStep {
  const RecipeStep({
    required this.id,
    required this.title,
    this.instruction = '',
    this.action = StepAction.text,
    this.equipment = '',
    this.heat = '',
    this.readyWhen = '',
    this.minutes,
    this.waterTemperature,
    this.ratio,
    this.weightStepId,
  });

  final String id, title, instruction, equipment, heat, readyWhen;
  final StepAction action;
  final int? minutes, waterTemperature;
  final double? ratio;
  final String? weightStepId;

  factory RecipeStep.fromJson(Json value) => RecipeStep(
    id: value['id'] as String,
    title: value['title'] as String,
    instruction: value['instruction'] as String? ?? '',
    action: StepAction.values.byName(value['action'] as String? ?? 'text'),
    equipment: value['equipment'] as String? ?? '',
    heat: value['heat'] as String? ?? '',
    readyWhen: value['readyWhen'] as String? ?? '',
    minutes: value['minutes'] as int?,
    waterTemperature: value['waterTemperature'] as int?,
    ratio: (value['ratio'] as num?)?.toDouble(),
    weightStepId: value['weightStepId'] as String?,
  );

  Json toJson() => {
    'id': id,
    'title': title,
    if (instruction.isNotEmpty) 'instruction': instruction,
    if (action != StepAction.text) 'action': action.name,
    if (equipment.isNotEmpty) 'equipment': equipment,
    if (heat.isNotEmpty) 'heat': heat,
    if (readyWhen.isNotEmpty) 'readyWhen': readyWhen,
    if (minutes != null) 'minutes': minutes,
    if (waterTemperature != null) 'waterTemperature': waterTemperature,
    if (ratio != null) 'ratio': ratio,
    if (weightStepId != null) 'weightStepId': weightStepId,
  };

  RecipeStep duplicate({bool detachWeight = false}) => RecipeStep.fromJson({
    ...toJson(),
    'id': newId(),
    if (detachWeight) 'weightStepId': null,
  });

  Iterable<String> get details sync* {
    if (equipment.isNotEmpty) yield equipment;
    if (heat.isNotEmpty) yield heat;
    if (minutes != null) yield '$minutes 分钟';
    if (waterTemperature != null) yield '$waterTemperature °C';
    if (ratio != null) yield '称得重量 × ${numberText(ratio!)}';
  }
}

class Recipe {
  const Recipe({
    required this.id,
    required this.name,
    required this.course,
    required this.servings,
    required this.minutes,
    required this.ingredients,
    required this.steps,
    this.tags = const [],
    this.preset = false,
  });

  final String id, name;
  final Course course;
  final int servings, minutes;
  final List<String> ingredients, tags;
  final List<RecipeStep> steps;
  final bool preset;

  factory Recipe.fromJson(String id, Json data) => Recipe(
    id: id,
    name: data['name'] as String,
    course: Course.values.byName(data['course'] as String),
    servings: data['servings'] as int,
    minutes: data['minutes'] as int,
    ingredients: List<String>.from(data['ingredients'] as List),
    steps: (data['steps'] as List)
        .map((step) => RecipeStep.fromJson(step as Json))
        .toList(),
    tags: List<String>.from(data['tags'] as List? ?? []),
  );

  Json toJson() => {
    'name': name,
    'course': course.name,
    'servings': servings,
    'minutes': minutes,
    'ingredients': ingredients,
    'steps': steps.map((step) => step.toJson()).toList(),
    'tags': tags,
  };

  String get summary => '${course.label} · $minutes 分钟 · $servings 人份';
}

enum MealSlot {
  breakfast('早餐'),
  lunch('午餐'),
  dinner('晚餐');

  const MealSlot(this.label);
  final String label;

  String key(String date) => this == dinner ? date : '$date/$name';
}

class DishPortion {
  const DishPortion({this.scale = 1, this.fraction, this.leftoverMeal});
  final double scale;
  final double? fraction;
  final String? leftoverMeal;

  double servedFraction(int diners, Recipe recipe) =>
      fraction ?? (diners / (recipe.servings * scale)).clamp(0.0, 1.0);

  factory DishPortion.fromJson(Json json) {
    final scale = (json['scale'] as num?)?.toDouble() ?? 1;
    final fraction = (json['fraction'] as num?)?.toDouble();
    if (!scale.isFinite ||
        scale < .05 ||
        scale > 20 ||
        (fraction != null &&
            (!fraction.isFinite || fraction < 0 || fraction > 1))) {
      throw const FormatException('菜品用量无效');
    }
    return DishPortion(
      scale: scale,
      fraction: fraction,
      leftoverMeal: json['leftoverMeal'] as String?,
    );
  }

  Json toJson() => {
    'scale': scale,
    if (fraction != null) 'fraction': fraction,
    if (leftoverMeal != null) 'leftoverMeal': leftoverMeal,
  };
}

Map<String, double> readNutritionValues(Json data, {bool targets = false}) =>
    data.map((key, raw) {
      final value = (raw as num).toDouble();
      if (!value.isFinite || value < (targets ? .001 : 0) || value > 1000000) {
        throw const FormatException('营养数值无效');
      }
      return MapEntry(key, value);
    });

class Meal {
  const Meal({
    required this.date,
    required this.anchor,
    required this.sides,
    required this.servings,
    this.slot = MealSlot.dinner,
    this.portions = const {},
    this.loggedNutrition,
  });
  final String date, anchor;
  final List<String> sides;
  final int servings;
  final MealSlot slot;
  final Map<String, DishPortion> portions;
  final Map<String, double>? loggedNutrition;

  String get key => slot.key(date);
  Iterable<String> get dishes => [if (anchor.isNotEmpty) anchor, ...sides];
  DishPortion portion(String id) => portions[id] ?? const DishPortion();

  factory Meal.fromJson(String key, Json value) => Meal(
    date: key.split('/').first,
    slot: key.contains('/')
        ? MealSlot.values.byName(key.split('/').last)
        : MealSlot.dinner,
    anchor: value['anchor'] as String,
    sides: List<String>.from(value['sides'] as List),
    servings: value['servings'] as int,
    portions: (value['portions'] as Json? ?? {}).map(
      (id, data) => MapEntry(id, DishPortion.fromJson(data as Json)),
    ),
    loggedNutrition: switch (value['loggedNutrition'] as Json?) {
      final data? => readNutritionValues(data),
      _ => null,
    },
  );

  Json toJson() => {
    'anchor': anchor,
    'sides': sides,
    'servings': servings,
    if (portions.isNotEmpty)
      'portions': portions.map((id, value) => MapEntry(id, value.toJson())),
    if (loggedNutrition != null) 'loggedNutrition': loggedNutrition,
  };

  Meal copyWith({
    String? anchor,
    List<String>? sides,
    int? servings,
    Map<String, DishPortion>? portions,
    Map<String, double>? loggedNutrition,
    bool clearLog = false,
  }) => Meal(
    date: date,
    slot: slot,
    anchor: anchor ?? this.anchor,
    servings: servings ?? this.servings,
    sides: sides ?? this.sides,
    portions: portions ?? this.portions,
    loggedNutrition: clearLog ? null : loggedNutrition ?? this.loggedNutrition,
  );

  Meal withSide(int index, String id) => copyWith(
    sides: [...sides]..[index] = id,
    portions: {...portions}..remove(sides[index]),
  );
}

class Tastes {
  const Tastes({
    this.servings = 2,
    this.likes = const [],
    this.avoids = const [],
  });
  final int servings;
  final List<String> likes, avoids;

  factory Tastes.fromJson(Json data) => Tastes(
    servings: data['servings'] as int,
    likes: List<String>.from(data['likes'] as List),
    avoids: List<String>.from(data['avoids'] as List),
  );

  Json toJson() => {'servings': servings, 'likes': likes, 'avoids': avoids};

  bool accepts(Recipe recipe) => matchingAvoidances(recipe, avoids).isEmpty;
}

class HouseholdMember {
  const HouseholdMember({
    required this.id,
    required this.name,
    this.atHome = true,
    this.avoids = const [],
  });

  final String id, name;
  final bool atHome;
  final List<String> avoids;

  factory HouseholdMember.fromJson(String id, Json data) => HouseholdMember(
    id: id,
    name: data['name'] as String,
    atHome: data['atHome'] as bool? ?? true,
    avoids: List<String>.from(data['avoids'] as List? ?? []),
  );

  Json toJson() => {'name': name, 'atHome': atHome, 'avoids': avoids};

  HouseholdMember withPresence(bool value) =>
      HouseholdMember(id: id, name: name, avoids: avoids, atHome: value);
}

List<String> matchingAvoidances(Recipe recipe, Iterable<String> avoid) {
  final content = [
    recipe.name,
    ...recipe.ingredients,
    ...recipe.tags,
    ...recipe.steps.map((step) => step.instruction),
  ].join(' ').toLowerCase();
  return avoid
      .where((word) {
        final normalized = word.trim().toLowerCase();
        return normalized.isNotEmpty && content.contains(normalized);
      })
      .toSet()
      .toList();
}

List<String> householdWarnings(
  Recipe recipe,
  Tastes tastes,
  Iterable<HouseholdMember> members,
) {
  final house = matchingAvoidances(recipe, tastes.avoids);
  return [
    if (house.isNotEmpty) '全家忌口 ${house.join('、')}',
    for (final member in members.where((member) => member.atHome))
      if (matchingAvoidances(recipe, member.avoids) case final items
          when items.isNotEmpty)
        '${member.name} 忌口 ${items.join('、')}',
  ];
}

String dateKey(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

List<Recipe> rankRecipes({
  required Iterable<Recipe> recipes,
  required Tastes tastes,
  required Set<String> favorites,
  required int servings,
  Set<String> exclude = const {},
  Course? course,
}) {
  int score(Recipe recipe) {
    final text = [
      recipe.name,
      ...recipe.ingredients,
      ...recipe.tags,
    ].join(' ').toLowerCase();
    final matches = tastes.likes
        .where((word) => text.contains(word.toLowerCase()))
        .length;
    return (favorites.contains(recipe.id) ? 12 : 0) +
        matches * 7 -
        (recipe.servings - servings).abs();
  }

  return recipes
      .where(
        (recipe) =>
            !exclude.contains(recipe.id) &&
            (course == null || recipe.course == course) &&
            tastes.accepts(recipe),
      )
      .toList()
    ..sort(
      (a, b) => score(b).compareTo(score(a)) == 0
          ? a.minutes.compareTo(b.minutes)
          : score(b).compareTo(score(a)),
    );
}

const schemaVersion = 1;

class Record {
  const Record({required this.rev, this.data, this.conflictOf});
  final String rev;
  final Json? data;
  final String? conflictOf;

  factory Record.fromJson(Json value) => Record(
    rev: value['rev'] as String,
    data: value['data'] as Json?,
    conflictOf: value['conflictOf'] as String?,
  );

  Json toJson() => {
    'rev': rev,
    'data': data,
    if (conflictOf != null) 'conflictOf': conflictOf,
  };
}

class Snapshot {
  const Snapshot([this.records = const {}]);
  final Map<String, Record> records;

  factory Snapshot.fromJson(Json value) {
    if (value['schema'] != schemaVersion || value['records'] is! Json) {
      throw const FormatException('菜谱数据版本不兼容');
    }
    return Snapshot(
      (value['records'] as Json).map((key, value) {
        final record = Record.fromJson(value as Json);
        final data = record.data;
        if (data != null) {
          final original = record.conflictOf ?? key;
          if (original.startsWith('recipe/')) {
            Recipe.fromJson(original.substring(7), data);
          }
          if (original.startsWith('meal/')) {
            Meal.fromJson(original.substring(5), data);
          }
          if (original == 'tastes') Tastes.fromJson(data);
          if (original.startsWith('member/')) {
            HouseholdMember.fromJson(original.substring(7), data);
          }
          if (original.startsWith('step-preset/')) RecipeStep.fromJson(data);
          if (original == 'nutrition-targets') {
            readNutritionValues(data, targets: true);
          }
          if (original.startsWith('favorite/') && data['value'] is! bool) {
            throw const FormatException('收藏数据无效');
          }
        }
        return MapEntry(key, record);
      }),
    );
  }

  Json toJson() => {
    'schema': schemaVersion,
    'records': records.map((key, value) => MapEntry(key, value.toJson())),
  };

  Snapshot set(String id, Json? data) =>
      Snapshot({...records, id: Record(rev: newId(), data: data)});

  bool sameRevisions(Snapshot other) =>
      records.length == other.records.length &&
      records.entries.every(
        (entry) => other.records[entry.key]?.rev == entry.value.rev,
      );
}

Snapshot mergeSnapshots({
  required Snapshot base,
  required Snapshot local,
  required Snapshot remote,
}) {
  final merged = <String, Record>{};
  final conflicts = <String, Record>{};
  for (final id in {
    ...base.records.keys,
    ...local.records.keys,
    ...remote.records.keys,
  }) {
    final before = base.records[id];
    final here = local.records[id];
    final there = remote.records[id];
    if (here == null) {
      if (there != null) merged[id] = there;
    } else if (there == null) {
      merged[id] = here;
    } else if (here.rev == there.rev || there.rev == before?.rev) {
      merged[id] = here;
    } else if (here.rev == before?.rev ||
        jsonEncode(here.data) == jsonEncode(there.data)) {
      merged[id] = there;
    } else {
      merged[id] = there;
      final conflictId = 'conflict/$id/${here.rev}';
      if (here.conflictOf == null &&
          !remote.records.containsKey(conflictId) &&
          !local.records.containsKey(conflictId)) {
        conflicts[conflictId] = Record(
          rev: here.rev,
          data: here.data,
          conflictOf: id,
        );
      }
    }
  }
  return Snapshot({...merged, ...conflicts});
}
