import 'package:material_ui/material_ui.dart';

import 'domain.dart';
import 'ingredient_quantity.dart';
import 'ui.dart';

Future<DishPortion?> openPortions(
  BuildContext context,
  Recipe recipe,
  DishPortion initial, {
  int? diners,
  Map<String, String> destinations = const {},
}) => Navigator.of(context).push<DishPortion>(
  MaterialPageRoute(
    builder: (_) => _PortionPage(
      recipe: recipe,
      initial: initial,
      diners: diners,
      destinations: destinations,
    ),
  ),
);

class _PortionPage extends StatefulWidget {
  const _PortionPage({
    required this.recipe,
    required this.initial,
    this.diners,
    required this.destinations,
  });
  final Recipe recipe;
  final DishPortion initial;
  final int? diners;
  final Map<String, String> destinations;

  @override
  State<_PortionPage> createState() => _PortionPageState();
}

class _PortionPageState extends State<_PortionPage> {
  late double _scale = widget.initial.scale;
  late double? _fraction = widget.initial.fraction;
  late String? _leftover = widget.initial.leftoverMeal;

  double get _served =>
      _fraction ??
      DishPortion(
        scale: _scale,
      ).servedFraction(widget.diners ?? widget.recipe.servings, widget.recipe);

  Future<void> _change(IngredientQuantity ingredient) async {
    final value = await showDialog<double>(
      context: context,
      builder: (_) => _AmountDialog(
        original: ingredient.value,
        originalText: ingredient.original,
        current: ingredient.value * _scale,
        unit: ingredient.unit,
      ),
    );
    if (value != null && mounted) {
      setState(() => _scale = value / ingredient.value);
    }
  }

  void _save() => Navigator.pop(
    context,
    DishPortion(
      scale: _scale,
      fraction: _fraction,
      leftoverMeal: _served < 1 ? _leftover : null,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final recipe = widget.recipe;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.diners == null ? '调整用量' : '用量与留餐'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: FilledButton(onPressed: _save, child: const Text('应用')),
          ),
        ],
      ),
      body: PageWidth(
        max: 720,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(recipe.name, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text(
              '整锅 ${quantityText(recipe.servings * _scale)} 份 · 原菜谱 ${recipe.servings} 份',
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final factor in [.5, 1.0, 1.5, 2.0])
                  ChoiceChip(
                    label: Text('${quantityText(factor)} 倍'),
                    selected: (_scale - factor).abs() < .000001,
                    onSelected: (_) => setState(() => _scale = factor),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            Text('食材及用量', style: Theme.of(context).textTheme.titleLarge),
            const Text('点任一有明确用量的食材，其他明确用量一起按比例换算。'),
            for (final line in recipe.ingredients)
              if (IngredientQuantity.parse(line) case final amount?)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(_scale == 1 ? line : amount.display(_scale)),
                  subtitle: Text('原用量 · $line'),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: () => _change(amount),
                )
              else
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(line),
                  subtitle: const Text('请在菜谱里核对用量'),
                ),
            if (widget.diners case final diners?) ...[
              const SizedBox(height: 24),
              Text('本餐分配', style: Theme.of(context).textTheme.titleLarge),
              Text(
                '$diners 人用餐 · 吃整锅的 ${(_served * 100).round()}% · 余 ${quantityText(recipe.servings * _scale * (1 - _served))} 份',
              ),
              Slider(
                value: _served,
                onChanged: (value) => setState(() => _fraction = value),
                divisions: 20,
                label: '${(_served * 100).round()}%',
                semanticFormatterCallback: (value) =>
                    '本餐食用 ${(value * 100).round()}%',
              ),
              if (_fraction != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => setState(() => _fraction = null),
                    child: const Text('按用餐人数估算'),
                  ),
                ),
              if (_served < 1 && widget.destinations.isNotEmpty)
                DropdownButtonFormField<String>(
                  key: ValueKey(_leftover),
                  initialValue: widget.destinations.containsKey(_leftover)
                      ? _leftover
                      : '',
                  decoration: const InputDecoration(labelText: '剩余留给'),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('暂不安排')),
                    for (final entry in widget.destinations.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Text(entry.value),
                      ),
                  ],
                  onChanged: (day) =>
                      setState(() => _leftover = day == '' ? null : day),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AmountDialog extends StatefulWidget {
  const _AmountDialog({
    required this.original,
    required this.originalText,
    required this.current,
    required this.unit,
  });
  final double original, current;
  final String unit, originalText;

  @override
  State<_AmountDialog> createState() => _AmountDialogState();
}

class _AmountDialogState extends State<_AmountDialog> {
  final _form = GlobalKey<FormState>();
  late final _amount = TextEditingController(
    text: quantityText(widget.current),
  );

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _save() {
    if (_form.currentState!.validate()) {
      Navigator.pop(context, readIngredientAmount(_amount.text)!);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('原用量 ${widget.originalText}'),
    content: Form(
      key: _form,
      child: TextFormField(
        controller: _amount,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: '新用量', suffixText: widget.unit),
        validator: (text) {
          final value = readIngredientAmount(text ?? '');
          final scale = (value ?? 0) / widget.original;
          return scale.isFinite && scale >= .05 && scale <= 20
              ? null
              : '请输入原用量的 0.05 到 20 倍';
        },
        onFieldSubmitted: (_) => _save(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _save, child: const Text('换算')),
    ],
  );
}
