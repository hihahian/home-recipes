import 'package:material_ui/material_ui.dart';

import 'domain.dart';
import 'store.dart';
import 'ui.dart';

class HouseholdSettings extends StatelessWidget {
  const HouseholdSettings({super.key, required this.store});
  final RecipeStore store;

  Future<void> _edit(BuildContext context, [HouseholdMember? member]) =>
      showDialog<void>(
        context: context,
        builder: (_) => _MemberDialog(store: store, member: member),
      );

  @override
  Widget build(BuildContext context) {
    final members = store.members;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('家庭成员', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          const Text('在家的成员会计入用餐人数和选菜时的忌口提示。'),
          const SizedBox(height: 8),
          for (final member in members)
            Row(
              children: [
                Expanded(
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(member.name),
                    subtitle: Text(
                      [
                        member.atHome ? '在家' : '不在家',
                        if (member.avoids.isNotEmpty)
                          '忌口 ${member.avoids.join('、')}',
                      ].join(' · '),
                    ),
                    value: member.atHome,
                    onChanged: (value) async {
                      try {
                        await store.setMemberPresence(member.id, value);
                      } catch (_) {
                        if (context.mounted) notice(context, '保存成员状态失败，请重试。');
                      }
                    },
                  ),
                ),
                IconButton(
                  tooltip: '编辑${member.name}',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _edit(context, member),
                ),
              ],
            ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => _edit(context),
            icon: const Icon(Icons.person_add_alt),
            label: const Text('添加成员'),
          ),
        ],
      ),
    );
  }
}

class _MemberDialog extends StatefulWidget {
  const _MemberDialog({required this.store, required this.member});
  final RecipeStore store;
  final HouseholdMember? member;

  @override
  State<_MemberDialog> createState() => _MemberDialogState();
}

class _MemberDialogState extends State<_MemberDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.member?.name);
  late final _avoids = TextEditingController(
    text: widget.member?.avoids.join('、'),
  );
  late bool _atHome = widget.member?.atHome ?? true;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _avoids.dispose();
    super.dispose();
  }

  Future<void> _save({bool remove = false}) async {
    if (_saving) return;
    if (remove) {
      if (!await confirm(context, '移除家庭成员？', '此成员将从用餐推荐和忌口提示中移除。', '移除') ||
          !mounted) {
        return;
      }
    } else if (!_form.currentState!.validate()) {
      return;
    }
    setState(() => _saving = true);
    try {
      if (remove) {
        await widget.store.removeMember(widget.member!.id);
      } else {
        await widget.store.saveMember(
          HouseholdMember(
            id: widget.member?.id ?? newId(),
            name: _name.text.trim(),
            atHome: _atHome,
            avoids: termsOf(_avoids.text),
          ),
        );
      }
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      notice(context, '保存成员失败，请重试。');
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.member == null ? '添加家庭成员' : '编辑家庭成员'),
    scrollable: true,
    content: SizedBox(
      width: 410,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _name,
              autofocus: widget.member == null,
              validator: requiredText,
              enabled: !_saving,
              decoration: const InputDecoration(labelText: '称呼'),
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _avoids,
              enabled: !_saving,
              decoration: const InputDecoration(
                labelText: '这位成员的忌口',
                hintText: '例如 花生、香菜',
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('在家用餐'),
              value: _atHome,
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _atHome = value),
            ),
          ],
        ),
      ),
    ),
    actions: [
      if (widget.member != null)
        TextButton(
          onPressed: _saving ? null : () => _save(remove: true),
          child: const Text('移除'),
        ),
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: _saving ? null : () => _save(),
        child: const Text('保存'),
      ),
    ],
  );
}
