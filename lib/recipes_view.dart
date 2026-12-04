import 'package:material_ui/material_ui.dart';

import 'cook_view.dart';
import 'domain.dart';
import 'editor_view.dart';
import 'recipe_import_view.dart';
import 'store.dart';
import 'ui.dart';

class RecipesView extends StatefulWidget {
  const RecipesView({super.key, required this.store});
  final RecipeStore store;

  @override
  State<RecipesView> createState() => _RecipesViewState();
}

enum _RecipeFilter {
  all('全部'),
  mine('我家的'),
  presets('预设菜谱'),
  favorites('收藏');

  const _RecipeFilter(this.label);
  final String label;
}

class _RecipesViewState extends State<RecipesView> {
  _RecipeFilter _filter = _RecipeFilter.all;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final favorites = store.favorites;
    final matches = store.recipes.where((recipe) {
      final allowed = switch (_filter) {
        _RecipeFilter.all => true,
        _RecipeFilter.mine => !recipe.preset,
        _RecipeFilter.presets => recipe.preset,
        _RecipeFilter.favorites => favorites.contains(recipe.id),
      };
      return allowed &&
          [
            recipe.name,
            ...recipe.ingredients,
            ...recipe.tags,
          ].join(' ').toLowerCase().contains(_query);
    }).toList();

    return PageWidth(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeading(
            '菜谱',
            trailing: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.auto_awesome_outlined),
                  label: const Text('AI 导入'),
                  onPressed: () async {
                    final imported = await showRecipeImport(context);
                    if (imported == null || !context.mounted) return;
                    final recipe = await openEditor(
                      context,
                      store,
                      imported.draft,
                      imported.warnings,
                    );
                    if (recipe != null && context.mounted) _saved(context);
                  },
                ),
                FilledButton.icon(
                  icon: const Icon(Icons.add),
                  label: const Text('新建菜谱'),
                  onPressed: () async {
                    final recipe = await openEditor(context, store);
                    if (recipe != null && context.mounted) _saved(context);
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: '搜索菜名、食材或口味',
            ),
            onChanged: (value) =>
                setState(() => _query = value.trim().toLowerCase()),
          ),
          const SizedBox(height: 13),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final filter in _RecipeFilter.values)
                ChoiceChip(
                  label: Text(filter.label),
                  selected: _filter == filter,
                  onSelected: (_) => setState(() => _filter = filter),
                ),
            ],
          ),
          const SizedBox(height: 16),
          if (matches.isEmpty) const Panel(child: Text('这里还没有符合条件的菜谱。')),
          for (final recipe in matches)
            _row(recipe, favorites.contains(recipe.id)),
        ],
      ),
    );
  }

  void _saved(BuildContext context) {
    setState(() => _filter = _RecipeFilter.all);
    notice(context, '菜谱已保存');
  }

  Widget _row(Recipe recipe, bool favorite) => Column(
    children: [
      ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
        leading: DishIcon(recipe.course),
        title: Text(recipe.name),
        subtitle: Text(recipe.summary),
        onTap: () => openCooking(context, recipe, store: widget.store),
        trailing: PopupMenuButton<String>(
          tooltip: '${recipe.name}的选项',
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 'favorite',
              child: Text(favorite ? '取消收藏' : '收藏'),
            ),
            PopupMenuItem(
              value: 'edit',
              child: Text(recipe.preset ? '复制成我家做法' : '编辑菜谱'),
            ),
            if (!recipe.preset)
              const PopupMenuItem(value: 'delete', child: Text('删除菜谱')),
          ],
          onSelected: (choice) async {
            if (choice == 'edit') {
              await openEditor(context, widget.store, recipe);
            } else if (choice == 'favorite') {
              try {
                await widget.store.toggleFavorite(recipe.id);
              } catch (_) {
                if (mounted) notice(context, '保存失败，请重试。');
              }
            } else if (await confirm(
                  context,
                  '删除这份菜谱？',
                  '已有菜单会标注这道菜已删除，以便重新选择。',
                  '删除',
                ) &&
                mounted) {
              try {
                await widget.store.deleteRecipe(recipe.id);
              } catch (_) {
                if (mounted) notice(context, '删除失败，请重试。');
              }
            }
          },
        ),
      ),
      const Divider(height: 1),
    ],
  );
}
