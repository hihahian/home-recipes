import 'package:material_ui/material_ui.dart';

import 'domain.dart';
import 'presets.dart';
import 'store.dart';
import 'ui.dart';

Future<Recipe?> openEditor(
  BuildContext context,
  RecipeStore store, [
  Recipe? initial,
  List<String>? importWarnings,
]) => Navigator.of(context).push<Recipe>(
  MaterialPageRoute(
    builder: (_) => RecipeEditor(
      store: store,
      initial: initial,
      importWarnings: importWarnings,
    ),
  ),
);

class RecipeEditor extends StatefulWidget {
  const RecipeEditor({
    super.key,
    required this.store,
    this.initial,
    this.importWarnings,
  });
  final RecipeStore store;
  final Recipe? initial;
  final List<String>? importWarnings;

  @override
  State<RecipeEditor> createState() => _RecipeEditorState();
}

class _RecipeEditorState extends State<RecipeEditor> {
  final _form = GlobalKey<FormState>();
  final _formScroll = ScrollController();
  late final _name = TextEditingController(text: widget.initial?.name ?? '');
  late final _servings = TextEditingController(
    text: widget.initial?.servings == 0
        ? ''
        : '${widget.initial?.servings ?? widget.store.tastes.servings}',
  );
  late final _minutes = TextEditingController(
    text: widget.initial?.minutes == 0
        ? ''
        : '${widget.initial?.minutes ?? 15}',
  );
  late final _ingredients = TextEditingController(
    text: widget.initial?.ingredients.join('\n') ?? '',
  );
  late final _tags = TextEditingController(
    text: widget.initial?.tags.join('、') ?? '',
  );
  late Course _course = widget.initial?.course ?? Course.main;
  late final _steps = [...?widget.initial?.steps];
  late final _id = widget.initial == null || widget.initial!.preset
      ? newId()
      : widget.initial!.id;
  bool _saving = false;

  @override
  void dispose() {
    for (final controller in [
      _name,
      _servings,
      _minutes,
      _ingredients,
      _tags,
    ]) {
      controller.dispose();
    }
    _formScroll.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    if (_steps.isEmpty) {
      notice(context, '请先添加至少一步做法。');
      return;
    }
    final weights = <String>{};
    for (final step in _steps) {
      if (step.action == StepAction.weigh) weights.add(step.id);
      if (step.action == StepAction.water &&
          !weights.contains(step.weightStepId)) {
        notice(context, '「${step.title}」需要选择排在它前面的称重步骤。');
        return;
      }
    }
    final recipe = Recipe(
      id: _id,
      name: _name.text.trim(),
      course: _course,
      servings: int.parse(_servings.text.trim()),
      minutes: int.parse(_minutes.text.trim()),
      ingredients: linesOf(_ingredients.text),
      tags: termsOf(_tags.text),
      steps: List.of(_steps),
    );
    setState(() => _saving = true);
    try {
      await widget.store.saveRecipe(recipe);
      if (mounted) Navigator.pop(context, recipe);
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        notice(context, '保存失败，请检查设备可用空间后重试。');
      }
    }
  }

  List<RecipeStep> _weightsBefore(int index) => _steps
      .take(index)
      .where((step) => step.action == StepAction.weigh)
      .toList();

  Future<void> _editStep(int index) async {
    final step = await Navigator.of(context).push<RecipeStep>(
      MaterialPageRoute(
        builder: (_) => _StepPage(
          initial: _steps[index],
          saveAsPreset: false,
          ingredients: linesOf(_ingredients.text),
          weights: _weightsBefore(index),
        ),
      ),
    );
    if (step != null && mounted) {
      setState(() => _steps[index] = step);
    }
  }

  Future<bool> _savePreset(RecipeStep step) async {
    try {
      await widget.store.saveStepPreset(step);
      if (mounted) notice(context, '已保存到「我的选项」。');
      return true;
    } catch (_) {
      if (mounted) notice(context, '步骤选项保存失败，请重试。');
      return false;
    }
  }

  Future<void> _insertStep(int index) async {
    final choice = await Navigator.of(context)
        .push<({RecipeStep step, bool saveAsPreset})>(
          MaterialPageRoute(
            builder: (_) => _StepPicker(
              store: widget.store,
              weights: _weightsBefore(index),
              ingredients: linesOf(_ingredients.text),
            ),
          ),
        );
    if (choice == null || !mounted) return;
    if (choice.saveAsPreset && !await _savePreset(choice.step)) return;
    if (mounted) setState(() => _steps.insert(index, choice.step));
  }

  Future<void> _bulk() async {
    final lines = await showDialog<List<String>>(
      context: context,
      builder: (_) => const _BulkDialog(),
    );
    if (lines == null || !mounted) return;
    setState(
      () => _steps.addAll(
        lines.map((line) => RecipeStep(id: newId(), title: line)),
      ),
    );
  }

  void _move(int index, int offset) => setState(() {
    final item = _steps.removeAt(index);
    _steps.insert(index + offset, item);
  });

  @override
  Widget build(BuildContext context) {
    final heading = widget.importWarnings != null
        ? '核对菜谱草稿'
        : widget.initial == null
        ? '新建菜谱'
        : widget.initial!.preset
        ? '复制成我家做法'
        : '编辑菜谱';
    return Scaffold(
      appBar: AppBar(
        title: Text(heading),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: const Icon(Icons.check),
              label: Text(_saving ? '保存中' : '保存菜谱'),
            ),
          ),
        ],
      ),
      body: Form(
        key: _form,
        child: PageWidth(
          controller: _formScroll,
          child: LayoutBuilder(
            builder: (context, limits) {
              if (limits.maxWidth >= 760) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 4, child: _basics()),
                    const SizedBox(width: 26),
                    Expanded(flex: 6, child: _stepList()),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [_basics(), const SizedBox(height: 26), _stepList()],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _basics() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (widget.importWarnings case final warnings?
          when warnings.isNotEmpty) ...[
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('需要核对', style: Theme.of(context).textTheme.titleMedium),
              for (final warning in warnings) Text(warning),
            ],
          ),
        ),
        const SizedBox(height: 14),
      ],
      Text('菜谱信息', style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 15),
      TextFormField(
        controller: _name,
        validator: requiredText,
        decoration: const InputDecoration(labelText: '菜名'),
      ),
      const SizedBox(height: 12),
      DropdownButtonFormField<Course>(
        initialValue: _course,
        decoration: const InputDecoration(labelText: '菜品类别'),
        items: [
          for (final course in Course.values)
            DropdownMenuItem(value: course, child: Text(course.label)),
        ],
        onChanged: (course) => setState(() => _course = course ?? _course),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: TextFormField(
              controller: _servings,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '份量（人）'),
              validator: (value) => integerInRange(value, 1, 30),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextFormField(
              controller: _minutes,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '总耗时（分钟）'),
              validator: (value) => integerInRange(value, 1, 1440),
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      TextFormField(
        controller: _ingredients,
        minLines: 4,
        maxLines: 8,
        decoration: const InputDecoration(
          labelText: '食材及用量',
          hintText: '每行一种食材，例如 鸡蛋 2 个',
          helperText: '每行一种，例如 牛排骨 2斤、老抽 半匙。',
        ),
      ),
      const SizedBox(height: 12),
      TextFormField(
        controller: _tags,
        decoration: const InputDecoration(
          labelText: '口味标签',
          hintText: '例如 清淡、蒜香',
        ),
      ),
    ],
  );

  Widget _stepList() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('做法步骤', style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton.tonalIcon(
            onPressed: () => _insertStep(_steps.length),
            icon: const Icon(Icons.add),
            label: const Text('写一步'),
          ),
          OutlinedButton(onPressed: _bulk, child: const Text('粘贴多步')),
        ],
      ),
      const SizedBox(height: 14),
      if (_steps.isEmpty) const Panel(child: Text('从第一步开始，例如「打 2 个鸡蛋并称重」。')),
      for (var index = 0; index < _steps.length; index++) _stepRow(index),
    ],
  );

  Widget _stepRow(int index) {
    final step = _steps[index];
    return Column(
      children: [
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 3,
            vertical: 4,
          ),
          leading: CircleAvatar(
            backgroundColor: Theme.of(context).colorScheme.primaryContainer,
            child: Text('${index + 1}'),
          ),
          title: Text(step.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: step.instruction.isEmpty
              ? (step.details.isEmpty ? null : Text(step.details.join(' · ')))
              : Text(
                  step.instruction,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
          onTap: () => _editStep(index),
          trailing: PopupMenuButton<String>(
            tooltip: '第 ${index + 1} 步的选项',
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'insert', child: Text('在此步后插入')),
              const PopupMenuItem(value: 'copy', child: Text('复制一步')),
              const PopupMenuItem(value: 'preset', child: Text('存为我的选项')),
              PopupMenuItem(
                value: 'up',
                enabled: index > 0,
                child: const Text('上移'),
              ),
              PopupMenuItem(
                value: 'down',
                enabled: index < _steps.length - 1,
                child: const Text('下移'),
              ),
              const PopupMenuItem(value: 'remove', child: Text('删除')),
            ],
            onSelected: (action) {
              switch (action) {
                case 'insert':
                  _insertStep(index + 1);
                case 'copy':
                  setState(() => _steps.insert(index + 1, step.duplicate()));
                case 'preset':
                  _savePreset(step);
                case 'up':
                  _move(index, -1);
                case 'down':
                  _move(index, 1);
                case 'remove':
                  setState(() => _steps.removeAt(index));
              }
            },
          ),
        ),
        const Divider(height: 1),
      ],
    );
  }
}

class _StepPicker extends StatefulWidget {
  const _StepPicker({
    required this.store,
    required this.weights,
    required this.ingredients,
  });
  final RecipeStore store;
  final List<RecipeStep> weights;
  final List<String> ingredients;
  bool get hasWeight => weights.isNotEmpty;

  @override
  State<_StepPicker> createState() => _StepPickerState();
}

class _StepPickerState extends State<_StepPicker> {
  static const _own = '我的选项';
  var _category = stepPresets.keys.first;

  Future<void> _select({RecipeStep? step, bool saveAsPreset = false}) async {
    final result = await Navigator.of(context).push<RecipeStep>(
      MaterialPageRoute(
        builder: (_) => _StepPage(
          initial: step?.duplicate(detachWeight: true),
          weights: widget.weights,
          ingredients: widget.ingredients,
          saveAsPreset: saveAsPreset,
        ),
      ),
    );
    if (result != null && mounted) {
      Navigator.pop(context, (step: result, saveAsPreset: saveAsPreset));
    }
  }

  Future<void> _remove(RecipeStep step) async {
    try {
      await widget.store.removeStepPreset(step.id);
    } catch (_) {
      if (mounted) notice(context, '步骤选项删除失败，请重试。');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('写一步')),
    body: PageWidth(
      max: 680,
      child: ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) {
          final steps = stepPresets[_category] ?? widget.store.stepPresets;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: () => _select(),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('手动写'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _select(saveAsPreset: true),
                    icon: const Icon(Icons.add),
                    label: const Text('添加我的选项'),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text('步骤预设', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final category in [...stepPresets.keys, _own])
                    ChoiceChip(
                      label: Text(category),
                      selected: _category == category,
                      onSelected: (_) => setState(() => _category = category),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              if (steps.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('可以新建选项，也可以从已有步骤存入。'),
                ),
              for (final step in steps)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(step.title),
                  subtitle: step.action == StepAction.water && !widget.hasWeight
                      ? const Text('先添加称重步骤')
                      : step.instruction.isEmpty
                      ? null
                      : Text(step.instruction),
                  enabled: step.action != StepAction.water || widget.hasWeight,
                  onTap: () => _select(step: step),
                  trailing: _category == _own
                      ? IconButton(
                          tooltip: '删除选项 ${step.title}',
                          onPressed: () => _remove(step),
                          icon: const Icon(Icons.delete_outline),
                        )
                      : null,
                ),
            ],
          );
        },
      ),
    ),
  );
}

class _StepPage extends StatefulWidget {
  const _StepPage({
    required this.initial,
    required this.weights,
    required this.saveAsPreset,
    required this.ingredients,
  });
  final RecipeStep? initial;
  final List<RecipeStep> weights;
  final bool saveAsPreset;
  final List<String> ingredients;

  @override
  State<_StepPage> createState() => _StepPageState();
}

class _StepPageState extends State<_StepPage> {
  final _form = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.initial?.title);
  late final _instruction = TextEditingController(
    text: widget.initial?.instruction,
  );
  late final _equipment = TextEditingController(
    text: widget.initial?.equipment,
  );
  late final _heat = TextEditingController(text: widget.initial?.heat);
  late final _ready = TextEditingController(text: widget.initial?.readyWhen);
  late final _minutes = TextEditingController(
    text: widget.initial?.minutes?.toString(),
  );
  late final _temperature = TextEditingController(
    text: widget.initial?.waterTemperature?.toString(),
  );
  late final _ratio = TextEditingController(
    text: widget.initial?.ratio?.toString() ?? '1.5',
  );
  late StepAction _action = widget.initial?.action ?? StepAction.text;
  late String? _weight =
      widget.weights.any((step) => step.id == widget.initial?.weightStepId)
      ? widget.initial?.weightStepId
      : widget.weights.lastOrNull?.id;
  late bool _details =
      _action != StepAction.text ||
      (widget.initial?.details.isNotEmpty ?? false) ||
      (widget.initial?.readyWhen.isNotEmpty ?? false);

  @override
  void dispose() {
    for (final controller in [
      _title,
      _instruction,
      _equipment,
      _heat,
      _ready,
      _minutes,
      _temperature,
      _ratio,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _save() {
    if (!_details && _action == StepAction.water) {
      setState(() => _details = true);
      return;
    }
    if (!_form.currentState!.validate()) return;
    Navigator.pop(
      context,
      RecipeStep(
        id: widget.initial?.id ?? newId(),
        title: _title.text.trim(),
        instruction: _instruction.text.trim(),
        action: _action,
        equipment: _equipment.text.trim(),
        heat: _heat.text.trim(),
        readyWhen: _ready.text.trim(),
        minutes: int.tryParse(_minutes.text.trim()),
        waterTemperature: _action == StepAction.water
            ? int.tryParse(_temperature.text.trim())
            : null,
        ratio: _action == StepAction.water
            ? double.parse(_ratio.text.trim())
            : null,
        weightStepId: _action == StepAction.water ? _weight : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.saveAsPreset
            ? '新增我的选项'
            : widget.initial == null
            ? '手动写一步'
            : '编辑步骤',
      ),
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 16),
          child: FilledButton(onPressed: _save, child: const Text('保存步骤')),
        ),
      ],
    ),
    body: PageWidth(
      max: 640,
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _title,
              autofocus: widget.initial == null,
              decoration: const InputDecoration(labelText: '这一步做什么'),
              validator: requiredText,
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) {
                if (!_details) _save();
              },
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _instruction,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(labelText: '做法细节，可选'),
            ),
            if (widget.ingredients.isNotEmpty)
              MenuAnchor(
                builder: (context, controller, _) => Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => controller.isOpen
                        ? controller.close()
                        : controller.open(),
                    icon: const Icon(Icons.add),
                    label: const Text('把食材插入做法'),
                  ),
                ),
                menuChildren: [
                  for (final ingredient in widget.ingredients)
                    MenuItemButton(
                      onPressed: () {
                        final previous = _instruction.text.trimRight();
                        _instruction.text = previous.isEmpty
                            ? ingredient
                            : '$previous $ingredient';
                      },
                      child: Text(ingredient),
                    ),
                ],
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() => _details = !_details),
                icon: Icon(_details ? Icons.expand_less : Icons.tune),
                label: Text(_details ? '收起设置' : '加计时、锅具或称重'),
              ),
            ),
            if (_details) ...[
              DropdownButtonFormField<StepAction>(
                initialValue: _action,
                decoration: const InputDecoration(labelText: '动作'),
                items: [
                  for (final action in StepAction.values)
                    DropdownMenuItem(value: action, child: Text(action.label)),
                ],
                onChanged: (value) =>
                    setState(() => _action = value ?? _action),
              ),
              const SizedBox(height: 10),
              _field(_equipment, '工具或锅具'),
              _field(_heat, '火力或模式'),
              _field(
                _minutes,
                '计时（分钟）',
                number: true,
                validate: (value) =>
                    integerInRange(value, 1, 1440, optional: true),
              ),
              _field(_ready, '完成条件'),
              if (_action == StepAction.water) ...[
                DropdownButtonFormField<String>(
                  initialValue: _weight,
                  decoration: const InputDecoration(labelText: '使用哪一步的重量'),
                  items: [
                    for (final step in widget.weights)
                      DropdownMenuItem(value: step.id, child: Text(step.title)),
                  ],
                  onChanged: (value) => setState(() => _weight = value),
                  validator: (_) => _weight == null ? '请先在前面添加称重步骤' : null,
                ),
                const SizedBox(height: 10),
                _field(
                  _ratio,
                  '加水倍数',
                  number: true,
                  validate: (text) {
                    final value = double.tryParse(text?.trim() ?? '');
                    return value == null ||
                            !value.isFinite ||
                            value <= 0 ||
                            value > 100
                        ? '请输入大于 0、至多 100 的比例'
                        : null;
                  },
                ),
                _field(
                  _temperature,
                  '水温（°C）',
                  number: true,
                  validate: (value) =>
                      integerInRange(value, 0, 100, optional: true),
                ),
              ],
            ],
          ],
        ),
      ),
    ),
  );

  Widget _field(
    TextEditingController controller,
    String label, {
    bool number = false,
    String? Function(String?)? validate,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextFormField(
      controller: controller,
      validator: validate,
      keyboardType: number
          ? const TextInputType.numberWithOptions(decimal: true)
          : null,
      decoration: InputDecoration(labelText: label),
    ),
  );
}

class _BulkDialog extends StatefulWidget {
  const _BulkDialog();

  @override
  State<_BulkDialog> createState() => _BulkDialogState();
}

class _BulkDialogState extends State<_BulkDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('粘贴多步'),
    scrollable: true,
    content: SizedBox(
      width: 450,
      child: TextField(
        autofocus: true,
        controller: _text,
        minLines: 5,
        maxLines: 10,
        decoration: const InputDecoration(hintText: '每行一步，可粘贴带序号的步骤'),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(
          context,
          linesOf(_text.text)
              .map(
                (line) =>
                    line.replaceFirst(RegExp(r'^\s*(?:\d+[.、)）]|[-•])\s*'), ''),
              )
              .where((line) => line.trim().isNotEmpty)
              .toList(),
        ),
        child: const Text('添加步骤'),
      ),
    ],
  );
}
