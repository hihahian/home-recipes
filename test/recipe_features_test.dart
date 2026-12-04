import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:home_recipes/deepseek.dart';
import 'package:home_recipes/domain.dart';
import 'package:home_recipes/editor_view.dart';
import 'package:home_recipes/ingredient_quantity.dart';
import 'package:home_recipes/nutrition.dart';
import 'package:home_recipes/nutrition_view.dart';
import 'package:home_recipes/portion_view.dart';
import 'package:home_recipes/presets.dart';
import 'package:home_recipes/store.dart';
import 'package:home_recipes/today_view.dart';
import 'package:home_recipes/ui.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('手机窄屏可从写一步选用称重，再插入按比例加水', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = RecipeStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: recipeTheme(),
        home: RecipeEditor(store: store),
      ),
    );

    Future<void> tap(String label) async {
      final control = find.text(label).last;
      await tester.ensureVisible(control);
      await tester.tap(control);
      await tester.pumpAndSettle();
    }

    await tap('写一步');
    expect(find.text('添加我的选项'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await tap('称净重');
    await tap('保存步骤');
    await tap('写一步');
    await tap('按比例加水');
    expect(find.text('使用哪一步的重量'), findsOneWidget);
    await tap('保存步骤');
    expect(find.text('按比例加水'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面分别显示本餐和当日已记录值', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1240, 850);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: recipeTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: Center(
              child: SizedBox(
                width: 400,
                child: NutritionPanel(
                  estimate: estimateNutrition(const [
                    Recipe(
                      id: 'test',
                      name: '鸡蛋',
                      course: Course.main,
                      servings: 2,
                      minutes: 10,
                      ingredients: ['鸡蛋 100 克'],
                      steps: [],
                    ),
                  ]),
                  servings: 2,
                  today: const {'energy': 400},
                  targets: dailyReferences,
                  dayLabel: '今日',
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('本餐 71.5 千卡 · 4%'), findsOneWidget);
    expect(find.text('今日已记 400 / 2000 千卡 · 20%'), findsOneWidget);
    final fills = tester
        .widgetList<FractionallySizedBox>(
          find.descendant(
            of: find.byType(NutritionPanel),
            matching: find.byType(FractionallySizedBox),
          ),
        )
        .take(2)
        .toList();
    expect(fills[0].widthFactor, closeTo(.23575, .00001));
    expect(fills[1].widthFactor, closeTo(.20, .00001));
    expect(tester.takeException(), isNull);
  });

  testWidgets('改一个食材的数值会换算全锅，并显示原量', (tester) async {
    const recipe = Recipe(
      id: 'r',
      name: '鸡蛋番茄',
      course: Course.main,
      servings: 2,
      minutes: 10,
      ingredients: ['鸡蛋 2 个', '番茄 100 克', '盐适量'],
      steps: [],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: recipeTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () =>
                  openPortions(context, recipe, const DishPortion()),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('鸡蛋 2 个'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '4');
    await tester.tap(find.text('换算'));
    await tester.pumpAndSettle();
    expect(find.text('鸡蛋 4 个'), findsOneWidget);
    expect(find.text('番茄 200 克'), findsOneWidget);
    expect(find.text('原用量 · 番茄 100 克'), findsOneWidget);
    expect(find.text('盐适量'), findsOneWidget);
  });

  test('整锅分两餐，仅各计自己的份量，旧菜单键保持可读', () {
    const recipe = Recipe(
      id: 'r',
      name: '鸡蛋',
      course: Course.main,
      servings: 2,
      minutes: 10,
      ingredients: ['鸡蛋 100 克'],
      steps: [],
    );
    const date = '2026-12-04';
    const dinner = Meal(date: date, anchor: '', sides: [], servings: 2);
    final lunch = Meal(
      date: date,
      slot: MealSlot.lunch,
      anchor: 'r',
      sides: const [],
      servings: 2,
      portions: {'r': DishPortion(scale: 2, leftoverMeal: dinner.key)},
    );
    Recipe? lookup(String id) => id == recipe.id ? recipe : null;
    final restored = Meal.fromJson(
      lunch.key,
      jsonDecode(jsonEncode(lunch.toJson())) as Json,
    );
    final first = mealDishes(restored, [restored, dinner], lookup).single;
    final second = mealDishes(dinner, [restored, dinner], lookup).single;
    expect(first.multiplier, 1);
    expect(second.multiplier, 1);
    expect(second.source?.key, lunch.key);
    final legacy = Meal.fromJson(date, {
      'anchor': 'r',
      'sides': [],
      'servings': 2,
    });
    expect(legacy.key, date);
    expect(legacy.slot, MealSlot.dinner);
    expect(legacy.loggedNutrition, isNull);
    expect(loggedNutritionForDay([lunch, dinner], date), isEmpty);
    expect(
      loggedNutritionForDay([
        lunch.copyWith(loggedNutrition: {'energy': 71.5}),
        dinner.copyWith(loggedNutrition: {'energy': 71.5}),
      ], date),
      {'energy': 143.0},
    );
    expect(IngredientQuantity.parse('生抽 ½ 小匙')?.display(2), '生抽 1 小匙');
    expect(IngredientQuantity.parse('盐 1–2 克'), isNull);
  });

  testWidgets('留餐可直接计入晚餐并在当天累计', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final date = dateKey(DateTime.now());
    final lunch = Meal(
      date: date,
      slot: MealSlot.lunch,
      anchor: 'r',
      sides: const [],
      servings: 2,
      portions: {'r': DishPortion(scale: 2, leftoverMeal: date)},
      loggedNutrition: const {'energy': 71.5},
    );
    final store = _MealTestStore({lunch.key: lunch});
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: recipeTheme(),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: store,
            builder: (_, _) => TodayView(store: store, browse: () {}),
          ),
        ),
      ),
    );
    expect(find.text('留给这餐'), findsOneWidget);
    expect(find.text('先选一道想吃的菜'), findsNothing);
    expect(find.text('本餐 71.5 千卡 · 4%'), findsOneWidget);
    final record = find.text('本餐已吃 · 计入');
    await tester.ensureVisible(record);
    await tester.tap(record);
    await tester.pumpAndSettle();
    expect(store.meal(date)?.loggedNutrition?['energy'], 71.5);
    expect(find.text('今日已记 143 / 2000 千卡 · 7%'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('只提示在家的成员，成员和步骤选项能随同步数据往返', () {
    const atHome = HouseholdMember(
      id: 'a',
      name: '爸爸',
      atHome: true,
      avoids: ['鸡蛋'],
    );
    const away = HouseholdMember(
      id: 'b',
      name: '姐姐',
      atHome: false,
      avoids: ['鸡蛋'],
    );
    final warnings = householdWarnings(recipesPreset.first, const Tastes(), [
      atHome,
      away,
    ]);
    expect(warnings, hasLength(1));
    expect(warnings.single, contains('爸爸'));
    final step = recipesPreset.first.steps[1].duplicate(detachWeight: true);
    final snapshot = const Snapshot()
        .set('member/a', atHome.toJson())
        .set('step-preset/${step.id}', step.toJson());
    final restored = Snapshot.fromJson(
      jsonDecode(jsonEncode(snapshot.toJson())) as Json,
    );
    final selected = RecipeStep.fromJson(
      restored.records['step-preset/${step.id}']!.data!,
    );
    expect(selected.weightStepId, isNull);
    expect(selected.waterTemperature, 40);
    expect(selected.ratio, 1.5);
    expect(restored.sameRevisions(snapshot), isTrue);
  });

  test('营养按原用量累加再均分，记录缺失用量和食物', () {
    const egg = Recipe(
      id: 'test',
      name: '试算蒸鸡蛋',
      course: Course.main,
      servings: 2,
      minutes: 10,
      ingredients: ['鸡蛋 2 个', '温水 150 克', '生抽 1~2 小匙', '盐适量', '未知调料 2 克'],
      steps: [],
    );
    final estimate = estimateNutrition([egg]);
    expect(estimate.knownIngredients, 1);
    expect(estimate.perPerson(Nutrient.energy, 2), 71.5);
    expect(estimate.perPerson(Nutrient.protein, 2), 6.3);
    expect(estimate.incomplete, hasLength(3));
    expect(estimate.sources, [171287]);
  });

  test('DeepSeek 发送原文与图片，产出可核对的步骤和用量', () async {
    final client = MockClient((request) async {
      expect(request.url, Uri.https('api.deepseek.com', '/chat/completions'));
      expect(request.headers['authorization'], 'Bearer fake-key');
      final body = jsonDecode(utf8.decode(request.bodyBytes)) as Json;
      expect(body['response_format'], {'type': 'json_object'});
      expect(body['model'], 'deepseek-flash');
      final user = (body['messages'] as List).last as Json;
      final content = user['content'] as List;
      expect(content.first['text'], contains('打两个鸡蛋'));
      expect(
        content.last['image_url']['url'],
        startsWith('data:image/jpeg;base64,'),
      );
      final response = {
        'name': '蒸蛋',
        'course': 'main',
        'ingredients': [
          {'name': '鸡蛋', 'amount': '2', 'unit': '个'},
          {'name': '生抽'},
        ],
        'steps': [
          {'title': '打蛋称重', 'action': 'weigh'},
          {
            'title': '加水',
            'action': 'water',
            'weight_step': 1,
            'ratio': 1.5,
            'temperature_c': 40,
          },
        ],
      };
      return http.Response(
        jsonEncode({
          'choices': [
            {
              'finish_reason': 'stop',
              'message': {'content': jsonEncode(response)},
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final imported = await DeepSeekRecipes(client).importRecipe(
      apiKey: 'fake-key',
      text: '打两个鸡蛋',
      createRecipe: false,
      image: Uint8List.fromList([255, 216, 255, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
    );
    expect(imported.draft.servings, 0);
    expect(imported.draft.minutes, 0);
    expect(imported.draft.ingredients, ['鸡蛋 2个', '生抽']);
    expect(
      imported.draft.steps.last.weightStepId,
      imported.draft.steps.first.id,
    );
    expect(imported.draft.steps.last.ratio, 1.5);
    expect(imported.warnings, contains('请核对生抽的用量。'));
  });
}

class _MealTestStore extends RecipeStore {
  _MealTestStore(this._items);
  final Map<String, Meal> _items;

  @override
  List<Recipe> get recipes => const [
    Recipe(
      id: 'r',
      name: '鸡蛋',
      course: Course.main,
      servings: 2,
      minutes: 10,
      ingredients: ['鸡蛋 100 克'],
      steps: [],
    ),
  ];

  @override
  Meal? meal(String key) => _items[key];

  @override
  Iterable<Meal> get meals => _items.values;

  @override
  Future<void> saveMeal(Meal meal) async {
    _items[meal.key] = meal;
    notifyListeners();
  }
}
