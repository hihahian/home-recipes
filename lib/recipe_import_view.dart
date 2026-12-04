import 'package:file_selector/file_selector.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'deepseek.dart';

Future<ImportedRecipe?> showRecipeImport(BuildContext context) =>
    showDialog<ImportedRecipe>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _ImportDialog(),
    );

Future<void> showDeepSeekSettings(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _KeyDialog());

class _ImportDialog extends StatefulWidget {
  const _ImportDialog();

  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  final _text = TextEditingController();
  final _client = http.Client();
  XFile? _image;
  bool _generate = false;
  bool _running = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    _client.close();
    super.dispose();
  }

  Future<void> _pickImage() async {
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: '菜谱图片',
            extensions: ['jpg', 'jpeg', 'png', 'gif', 'webp'],
            mimeTypes: ['image/jpeg', 'image/png', 'image/gif', 'image/webp'],
          ),
        ],
      );
      if (file != null && mounted) {
        setState(() {
          _image = file;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = '无法打开图片，请重试。');
    }
  }

  Future<void> _import() async {
    if (_running) return;
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      final key = await const DeepSeekConfig().read();
      if (key == null || key.isEmpty) {
        throw const DeepSeekException('请先设置这台设备的 DeepSeek API 密钥。');
      }
      final file = _image;
      if (file != null && await file.length() > DeepSeekRecipes.maxImageBytes) {
        throw const DeepSeekException('图片太大，请选择 30 MB 以下的图片。');
      }
      final result = await DeepSeekRecipes(_client).importRecipe(
        apiKey: key,
        text: _text.text,
        createRecipe: _generate,
        image: file == null ? null : await file.readAsBytes(),
      );
      if (mounted) Navigator.pop(context, result);
    } on DeepSeekException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '无法读取图片或本机密钥，请检查设置。');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_running,
    child: AlertDialog(
      title: const Text('用 DeepSeek 导入菜谱'),
      scrollable: true,
      content: SizedBox(
        width: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  label: const Text('整理现有做法'),
                  selected: !_generate,
                  onSelected: _running
                      ? null
                      : (_) => setState(() => _generate = false),
                ),
                ChoiceChip(
                  label: const Text('由想法起草'),
                  selected: _generate,
                  onSelected: _running
                      ? null
                      : (_) => setState(() => _generate = true),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _text,
              enabled: !_running,
              minLines: 4,
              maxLines: 9,
              decoration: InputDecoration(
                labelText: _generate ? '想做什么菜' : '粘贴或描述做法',
                hintText: _generate
                    ? '例如 想做一份 2 人吃的家常豆腐'
                    : '例如 2 个鸡蛋打散称重，按 1.5 倍加温水',
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: _running ? null : _pickImage,
                  icon: const Icon(Icons.photo_library_outlined),
                  label: Text(_image == null ? '选择菜谱图片' : '更换图片'),
                ),
                if (_image case final image?)
                  InputChip(
                    label: Text(image.name),
                    onDeleted: _running
                        ? null
                        : () => setState(() => _image = null),
                  ),
              ],
            ),
            const SizedBox(height: 7),
            const Text('点生成后，仅本次选择的文字和图片会发送给 DeepSeek。保存前可核对每一步。'),
            TextButton(
              onPressed: _running ? null : () => showDeepSeekSettings(context),
              child: const Text('设置 API 密钥'),
            ),
            if (_error case final error?)
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (_running)
              const LinearProgressIndicator(semanticsLabel: '正在整理菜谱'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _running ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _running ? null : _import,
          child: Text(_running ? '正在生成' : '生成菜谱草稿'),
        ),
      ],
    ),
  );
}

class _KeyDialog extends StatefulWidget {
  const _KeyDialog();

  @override
  State<_KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<_KeyDialog> {
  final _key = TextEditingController();
  bool _waiting = false;
  bool _configured = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    try {
      final key = await const DeepSeekConfig().read();
      if (mounted) setState(() => _configured = key?.isNotEmpty ?? false);
    } catch (_) {
      if (mounted) setState(() => _error = '设备当前无法读取本机密钥。');
    }
  }

  Future<void> _save(String value) async {
    setState(() {
      _waiting = true;
      _error = null;
    });
    try {
      await const DeepSeekConfig().save(value);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _waiting = false;
        _error = '无法在本机保存密钥，请检查设备或网页权限。';
      });
    }
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('DeepSeek API 密钥'),
    scrollable: true,
    content: SizedBox(
      width: 430,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _configured ? '这台设备已经设置密钥。填入新密钥可替换。' : '密钥只保存在这台设备，用于调用 DeepSeek。',
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _key,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            enabled: !_waiting,
            decoration: const InputDecoration(labelText: 'API 密钥'),
            onChanged: (_) => setState(() {}),
          ),
          if (_error case final error?)
            Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      if (_configured)
        TextButton(
          onPressed: _waiting ? null : () => _save(''),
          child: const Text('清除本机密钥'),
        ),
      TextButton(
        onPressed: _waiting ? null : () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: _waiting || _key.text.trim().isEmpty
            ? null
            : () => _save(_key.text),
        child: const Text('保存'),
      ),
    ],
  );
}
