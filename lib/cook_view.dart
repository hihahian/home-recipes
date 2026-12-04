import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'domain.dart';
import 'editor_view.dart';
import 'ingredient_quantity.dart';
import 'portion_view.dart';
import 'store.dart';
import 'ui.dart';

Future<void> openCooking(
  BuildContext context,
  Recipe recipe, {
  required RecipeStore store,
  double? menuScale,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) =>
        _RecipeDetail(recipe: recipe, store: store, menuScale: menuScale),
  ),
);

class _RecipeDetail extends StatefulWidget {
  const _RecipeDetail({
    required this.recipe,
    required this.store,
    this.menuScale,
  });
  final Recipe recipe;
  final RecipeStore store;
  final double? menuScale;

  @override
  State<_RecipeDetail> createState() => _RecipeDetailState();
}

class _RecipeDetailState extends State<_RecipeDetail> {
  late var _recipe = widget.recipe;
  late double _scale = widget.menuScale ?? 1;

  Future<void> _adjust() async {
    final portion = await openPortions(
      context,
      _recipe,
      DishPortion(scale: _scale),
    );
    if (portion != null && mounted) setState(() => _scale = portion.scale);
  }

  Future<void> _edit() async {
    final after = await openEditor(context, widget.store, _recipe);
    if (after != null && mounted) {
      setState(() => _recipe = after);
      notice(context, '菜谱已保存');
    }
  }

  void _follow(int index) {
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            _CookSession(recipe: _recipe, initial: index, scale: _scale),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final favorite = widget.store.favorites.contains(_recipe.id);
      return Scaffold(
        appBar: AppBar(
          title: const Text('菜谱做法'),
          actions: [
            IconButton(
              tooltip: favorite ? '取消收藏' : '收藏',
              icon: Icon(favorite ? Icons.favorite : Icons.favorite_border),
              onPressed: () async {
                try {
                  await widget.store.toggleFavorite(_recipe.id);
                } catch (_) {
                  if (context.mounted) notice(context, '保存收藏失败，请重试。');
                }
              },
            ),
            const SizedBox(width: 6),
          ],
        ),
        body: PageWidth(
          max: 1000,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PageHeading(
                _recipe.name,
                caption: _scale == 1
                    ? _recipe.summary
                    : '整锅 ${quantityText(_recipe.servings * _scale)} 份 · 原菜谱 ${_recipe.servings} 份',
                trailing: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _edit,
                      icon: Icon(
                        _recipe.preset
                            ? Icons.copy_outlined
                            : Icons.edit_outlined,
                      ),
                      label: Text(_recipe.preset ? '复制成我家做法' : '编辑菜谱'),
                    ),
                    if (widget.menuScale == null)
                      OutlinedButton.icon(
                        onPressed: _adjust,
                        icon: const Icon(Icons.scale_outlined),
                        label: const Text('调整用量'),
                      ),
                    FilledButton.icon(
                      onPressed: _recipe.steps.isEmpty
                          ? null
                          : () => _follow(0),
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('开始跟做'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 27),
              LayoutBuilder(
                builder: (context, limits) => limits.maxWidth >= 760
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 4, child: _ingredients()),
                          const SizedBox(width: 26),
                          Expanded(flex: 7, child: _steps()),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _ingredients(),
                          const SizedBox(height: 24),
                          _steps(),
                        ],
                      ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _ingredients() => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('食材及用量', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 10),
        if (_recipe.ingredients.isEmpty) const Text('这份菜谱还没写食材。'),
        for (final item in _recipe.ingredients)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: _IngredientAmount(line: item, scale: _scale),
          ),
      ],
    ),
  );

  Widget _steps() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('做法步骤', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      for (final (index, step) in _recipe.steps.indexed)
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 2,
            vertical: 5,
          ),
          leading: CircleAvatar(
            backgroundColor: Theme.of(context).colorScheme.primaryContainer,
            child: Text('${index + 1}'),
          ),
          title: Text(step.title),
          subtitle: step.instruction.isEmpty ? null : Text(step.instruction),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _follow(index),
        ),
    ],
  );
}

class _IngredientAmount extends StatelessWidget {
  const _IngredientAmount({required this.line, required this.scale});
  final String line;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final amount = IngredientQuantity.parse(line);
    if (amount == null || scale == 1) return Text(line);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(amount.display(scale)),
        Text('原用量 · $line', style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

class _CookSession extends StatefulWidget {
  const _CookSession({
    required this.recipe,
    required this.initial,
    required this.scale,
  });
  final Recipe recipe;
  final int initial;
  final double scale;

  @override
  State<_CookSession> createState() => _CookSessionState();
}

class _CookSessionState extends State<_CookSession> {
  late int _index = widget.initial;
  final _weights = <String, double>{};
  final _deadlines = <String, DateTime>{};
  Timer? _clock;
  bool _finished = false;

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  void _startTimer(RecipeStep step) {
    setState(
      () => _deadlines[step.id] = DateTime.now().add(
        Duration(minutes: step.minutes!),
      ),
    );
    _clock ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (_deadlines.values.every(
        (deadline) => !deadline.isAfter(DateTime.now()),
      )) {
        _clock?.cancel();
        _clock = null;
      }
      setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final recipe = widget.recipe;
    final step = recipe.steps[_index];
    final color = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(recipe.name)),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 660),
              child: Row(
                children: [
                  if (!_finished) ...[
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _index == 0
                            ? null
                            : () => setState(() => _index--),
                        child: const Text('上一步'),
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: FilledButton(
                      onPressed: () {
                        if (_finished) {
                          Navigator.pop(context);
                        } else if (_index == recipe.steps.length - 1) {
                          setState(() => _finished = true);
                        } else {
                          setState(() => _index++);
                        }
                      },
                      child: Text(
                        _finished
                            ? '返回菜谱'
                            : _index == recipe.steps.length - 1
                            ? '做完了'
                            : '下一步',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      body: PageWidth(
        max: 660,
        child: _finished
            ? Panel(
                color: color.primaryContainer,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.check_circle_outline, size: 38),
                    const SizedBox(height: 15),
                    Text(
                      '可以上桌了',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(recipe.name),
                  ],
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '第 ${_index + 1} 步，共 ${recipe.steps.length} 步',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: (_index + 1) / recipe.steps.length,
                    semanticsLabel: '跟做进度',
                  ),
                  const SizedBox(height: 24),
                  if (widget.scale != 1)
                    ExpansionTile(
                      title: Text('调整后食材 · ${quantityText(widget.scale)} 倍'),
                      tilePadding: EdgeInsets.zero,
                      expandedCrossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('步骤里的原始分量请对照下方用量。'),
                        for (final line in recipe.ingredients)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: _IngredientAmount(
                              line: line,
                              scale: widget.scale,
                            ),
                          ),
                      ],
                    ),
                  Panel(
                    color: color.primaryContainer,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          step.title,
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        if (step.instruction.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(
                            step.instruction,
                            style: Theme.of(context).textTheme.bodyLarge,
                          ),
                        ],
                        if (step.details.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Text(
                            step.details.join(' · '),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (step.action == StepAction.weigh) ...[
                    const SizedBox(height: 16),
                    _WeightInput(
                      key: ValueKey(step.id),
                      initial: _weights[step.id],
                      onChanged: (value) {
                        if (value == null) {
                          _weights.remove(step.id);
                        } else {
                          _weights[step.id] = value;
                        }
                      },
                    ),
                  ],
                  if (step.action == StepAction.water) ...[
                    const SizedBox(height: 16),
                    _water(step),
                  ],
                  if (step.minutes != null) ...[
                    const SizedBox(height: 16),
                    _timer(step),
                  ],
                  if (step.readyWhen.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '怎么判断做好了',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 5),
                          Text(step.readyWhen),
                        ],
                      ),
                    ),
                  ],
                  for (final other in recipe.steps.where(
                    (other) =>
                        other.id != step.id && _deadlines.containsKey(other.id),
                  ))
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: _timer(other, compact: true),
                    ),
                ],
              ),
      ),
    );
  }

  Widget _water(RecipeStep step) {
    final amount = _weights[step.weightStepId];
    final ratio = step.ratio;
    if (amount == null || ratio == null) {
      final index = widget.recipe.steps.indexWhere(
        (item) => item.id == step.weightStepId,
      );
      return Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('填写实称重量后，这里会算出加水量。'),
            if (index >= 0)
              TextButton(
                onPressed: () => setState(() => _index = index),
                child: const Text('回到称重步骤'),
              ),
          ],
        ),
      );
    }
    return Panel(
      child: Text(
        '加 ${numberText(amount * ratio)} 克水${step.waterTemperature == null ? '' : '，约 ${step.waterTemperature} °C'}',
        style: Theme.of(context).textTheme.titleLarge,
      ),
    );
  }

  Widget _timer(RecipeStep step, {bool compact = false}) {
    final deadline = _deadlines[step.id];
    final now = DateTime.now();
    final seconds = deadline == null
        ? null
        : (deadline.difference(now).inMilliseconds / 1000).ceil().clamp(
            0,
            86400,
          );
    final display = seconds == null
        ? '${step.minutes} 分钟'
        : seconds == 0
        ? '时间到了'
        : '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
    return Panel(
      child: Wrap(
        spacing: 13,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Icon(Icons.timer_outlined),
          Text(
            compact ? '${step.title} · $display' : display,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (!compact && (seconds == null || seconds == 0))
            FilledButton.tonal(
              onPressed: () => _startTimer(step),
              child: Text(seconds == null ? '开始计时' : '重新计时'),
            ),
          if (seconds != null)
            TextButton(
              onPressed: () => setState(() => _deadlines.remove(step.id)),
              child: Text(seconds == 0 ? '关闭计时' : '取消计时'),
            ),
        ],
      ),
    );
  }
}

class _WeightInput extends StatefulWidget {
  const _WeightInput({
    super.key,
    required this.initial,
    required this.onChanged,
  });
  final double? initial;
  final ValueChanged<double?> onChanged;

  @override
  State<_WeightInput> createState() => _WeightInputState();
}

class _WeightInputState extends State<_WeightInput> {
  late final _weight = TextEditingController(
    text: widget.initial == null ? '' : numberText(widget.initial!),
  );
  String? _error;

  @override
  void dispose() {
    _weight.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _weight,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: InputDecoration(
      labelText: '实称重量（克）',
      errorText: _error,
      prefixIcon: const Icon(Icons.scale_outlined),
    ),
    onChanged: (text) {
      final value = double.tryParse(text.trim().replaceAll(',', '.'));
      final valid =
          value != null && value.isFinite && value > 0 && value < 1000000;
      widget.onChanged(valid ? value : null);
      setState(
        () => _error = valid || text.trim().isEmpty ? null : '请输入有效的重量。',
      );
    },
  );
}
