import 'package:material_ui/material_ui.dart';

import 'domain.dart';
import 'nutrition.dart';
import 'ui.dart';

class NutritionPanel extends StatelessWidget {
  const NutritionPanel({
    super.key,
    required this.estimate,
    required this.servings,
    required this.today,
    required this.targets,
    required this.dayLabel,
    this.logged,
    this.onRecord,
    this.onClear,
    this.onTargets,
    this.missingDishes = 0,
  });
  final MealNutrition estimate;
  final int servings, missingDishes;
  final Map<String, double> today, targets;
  final Map<String, double>? logged;
  final String dayLabel;
  final VoidCallback? onRecord, onClear, onTargets;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    final incomplete = estimate.incomplete.isNotEmpty || missingDishes > 0;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('营养进度', style: Theme.of(context).textTheme.titleLarge),
              if (onTargets != null)
                TextButton(onPressed: onTargets, child: const Text('每日参考值')),
            ],
          ),
          const Text('按每餐人均累计。横条深色部分表示本餐，浅色部分是其他已记录餐次。'),
          const SizedBox(height: 14),
          for (final nutrient in [
            Nutrient.energy,
            Nutrient.protein,
            Nutrient.carbs,
            Nutrient.fat,
            Nutrient.fiber,
            Nutrient.sodium,
          ])
            _row(context, nutrient),
          ExpansionTile(
            title: const Text('更多营养与估算依据'),
            tilePadding: EdgeInsets.zero,
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final nutrient in [
                Nutrient.potassium,
                Nutrient.calcium,
                Nutrient.iron,
              ])
                _row(context, nutrient),
              const Text('食材成分来自 USDA FoodData Central。不同品牌、烹调损耗和实际分量会影响结果。'),
              if (estimate.sodiumSources.isNotEmpty)
                Text('本餐已估算的钠主要来自 ${estimate.sodiumSources.join('、')}。'),
              for (final note in {
                ...estimate.approximate,
                ...estimate.incomplete,
              })
                Text('• $note'),
            ],
          ),
          if (incomplete)
            Text(
              '本餐有未纳入估算的食材或菜谱，用量明细可在上方展开查看。',
              style: TextStyle(color: color.error),
            ),
          if (estimate.knownIngredients == 0)
            const Text('本餐暂无可估算数据，填写食材及用量后即可记录。'),
          if (onRecord != null || onClear != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (onRecord != null)
                    FilledButton.tonalIcon(
                      onPressed: onRecord,
                      icon: const Icon(Icons.check),
                      label: Text(logged == null ? '本餐已吃 · 计入' : '更新本餐记录'),
                    ),
                  if (onClear != null)
                    TextButton(onPressed: onClear, child: const Text('取消计入')),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, Nutrient nutrient) {
    final color = Theme.of(context).colorScheme;
    final target = targets[nutrient.name] ?? dailyReferences[nutrient.name]!;
    final current = estimate.perPerson(nutrient, servings);
    final recorded = today[nutrient.name] ?? 0;
    final loggedHere = logged?[nutrient.name] ?? 0;
    final before = (recorded - loggedHere).clamp(0.0, double.infinity);
    final included = logged == null ? (current ?? 0) : loggedHere;
    final combined = before + included;
    final mealText = current == null
        ? '本餐暂缺'
        : '本餐 ${numberText(current)} ${nutrient.unit} · ${(current / target * 100).round()}%';
    final dayText =
        '$dayLabel已记 ${numberText(recorded)} / ${numberText(target)} ${nutrient.unit} · ${(recorded / target * 100).round()}%';
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Semantics(
        container: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(nutrient.label, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(mealText),
            Text(dayText, style: Theme.of(context).textTheme.bodySmall),
            if (logged == null && current != null && combined > target)
              Text(
                '含本餐预计 ${(combined / target * 100).round()}%',
                style: TextStyle(color: color.error),
              ),
            const SizedBox(height: 7),
            ExcludeSemantics(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  height: 8,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: color.surfaceContainerHighest),
                      FractionallySizedBox(
                        alignment: AlignmentDirectional.centerStart,
                        widthFactor: (combined / target).clamp(0.0, 1.0),
                        child: ColoredBox(color: color.primary),
                      ),
                      FractionallySizedBox(
                        alignment: AlignmentDirectional.centerStart,
                        widthFactor: (before / target).clamp(0.0, 1.0),
                        child: ColoredBox(
                          color: color.secondary.withValues(alpha: .55),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<Map<String, double>?> editNutritionTargets(
  BuildContext context,
  Map<String, double> targets,
) => showDialog<Map<String, double>>(
  context: context,
  builder: (_) => _TargetsDialog(targets: targets),
);

class _TargetsDialog extends StatefulWidget {
  const _TargetsDialog({required this.targets});
  final Map<String, double> targets;

  @override
  State<_TargetsDialog> createState() => _TargetsDialogState();
}

class _TargetsDialogState extends State<_TargetsDialog> {
  final _form = GlobalKey<FormState>();
  late final _values = {
    for (final item in Nutrient.values)
      item: TextEditingController(
        text: numberText(
          widget.targets[item.name] ?? dailyReferences[item.name]!,
        ),
      ),
  };

  @override
  void dispose() {
    for (final controller in _values.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('每日参考值'),
    scrollable: true,
    content: SizedBox(
      width: 400,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('默认采用食品标签通用参考值。可按自己的目标修改。'),
            for (final entry in _values.entries)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: TextFormField(
                  controller: entry.value,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: entry.key.label,
                    suffixText: entry.key.unit,
                  ),
                  validator: (text) {
                    final value = double.tryParse(text?.trim() ?? '');
                    return value != null &&
                            value.isFinite &&
                            value >= .001 &&
                            value <= 1000000
                        ? null
                        : '请输入 0.001 到 1,000,000 之间的数值';
                  },
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, dailyReferences),
        child: const Text('恢复默认'),
      ),
      FilledButton(
        onPressed: () {
          if (_form.currentState!.validate()) {
            Navigator.pop(context, {
              for (final entry in _values.entries)
                entry.key.name: double.parse(entry.value.text.trim()),
            });
          }
        },
        child: const Text('保存'),
      ),
    ],
  );
}
