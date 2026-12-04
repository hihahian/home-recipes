import 'package:material_ui/material_ui.dart';

import 'domain.dart';
import 'nutrition.dart';
import 'ui.dart';

class NutritionPanel extends StatefulWidget {
  const NutritionPanel({
    super.key,
    required this.recipes,
    required this.servings,
    this.missingDishes = 0,
  });
  final List<Recipe> recipes;
  final int servings, missingDishes;

  @override
  State<NutritionPanel> createState() => _NutritionPanelState();
}

class _NutritionPanelState extends State<NutritionPanel> {
  bool _perPerson = true;

  @override
  Widget build(BuildContext context) {
    final estimate = estimateNutrition(widget.recipes);
    final servings = widget.servings;
    final missingDishes = widget.missingDishes;
    final theme = Theme.of(context);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('本餐营养估算', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          Text('按菜谱原用量制作，$servings 人均分。'),
          const SizedBox(height: 12),
          if (estimate.knownIngredients == 0)
            const Text('还没有可计算的食材。可以在菜谱里补上食材名称与克数。')
          else ...[
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('人均')),
                ButtonSegment(value: false, label: Text('整桌')),
              ],
              selected: {_perPerson},
              onSelectionChanged: (value) =>
                  setState(() => _perPerson = value.single),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final nutrient in Nutrient.values)
                  Chip(
                    label: Text(switch (_perPerson
                        ? estimate.perPerson(nutrient, servings)
                        : estimate.totals[nutrient]) {
                      final value? =>
                        '${nutrient.label} ${numberText(value)} ${nutrient.unit}${estimate.incompleteNutrients.contains(nutrient) ? '*' : ''}',
                      _ => '${nutrient.label} 暂缺',
                    }),
                  ),
              ],
            ),
          ],
          if (estimate.sodiumSources.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('已估算的钠主要来自 ${estimate.sodiumSources.join('、')}。'),
          ],
          if (estimate.incomplete.isNotEmpty || missingDishes > 0) ...[
            const SizedBox(height: 10),
            Text(
              '${estimate.incomplete.length} 项食材缺数据或用量${missingDishes > 0 ? '，另有 $missingDishes 道菜谱缺失' : ''}。以上仅为已估算部分。',
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ],
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 8),
            title: const Text('估算依据与缺项'),
            children: [
              const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '数据来自 USDA FoodData Central（SR Legacy）。烹调损耗、剩菜和不同品牌会改变实际摄入量。',
                ),
              ),
              if (estimate.incompleteNutrients.isNotEmpty)
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('* 该项有部分食材缺成分数据。'),
                ),
              for (final note in estimate.approximate)
                Align(alignment: Alignment.centerLeft, child: Text('• $note')),
              for (final ingredient in estimate.incomplete)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text('• $ingredient'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
