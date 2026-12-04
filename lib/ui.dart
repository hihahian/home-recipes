import 'package:material_ui/material_ui.dart';

import 'domain.dart';

const seedColor = Color(0xFF426C45);
const inkColor = Color(0xFF1B291E);
const paperColor = Color(0xFFF8FAF4);

ThemeData recipeTheme() {
  final colors = ColorScheme.fromSeed(seedColor: seedColor).copyWith(
    primary: const Color(0xFF305F39),
    primaryContainer: const Color(0xFFD9EBC9),
    onPrimaryContainer: inkColor,
    surface: paperColor,
    surfaceContainerLow: const Color(0xFFF0F4E9),
    surfaceContainerHighest: const Color(0xFFE8EDDF),
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: colors,
    scaffoldBackgroundColor: paperColor,
    fontFamily: 'Recipe Sans',
    fontFamilyFallback: const [
      'Noto Sans CJK SC',
      'Microsoft YaHei UI',
      'sans-serif',
    ],
  );
  return base.copyWith(
    textTheme: base.textTheme
        .copyWith(
          displaySmall: base.textTheme.displaySmall?.copyWith(
            fontWeight: FontWeight.w800,
            height: 1.18,
          ),
          headlineMedium: base.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w800,
            height: 1.2,
          ),
          titleLarge: base.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
          titleMedium: base.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
          bodyLarge: base.textTheme.bodyLarge?.copyWith(height: 1.55),
          bodyMedium: base.textTheme.bodyMedium?.copyWith(height: 1.5),
        )
        .apply(bodyColor: inkColor, displayColor: inkColor),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: Color(0xFFF0F4E9),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(12)),
        borderSide: BorderSide.none,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.surface,
      indicatorColor: colors.primaryContainer,
      height: 70,
    ),
  );
}

IconData courseIcon(Course course) => switch (course) {
  Course.main => Icons.restaurant_rounded,
  Course.vegetable => Icons.eco_outlined,
  Course.staple => Icons.rice_bowl_outlined,
  Course.soup => Icons.soup_kitchen_outlined,
};

class PageWidth extends StatelessWidget {
  const PageWidth({
    super.key,
    required this.child,
    this.max = 1140,
    this.controller,
  });
  final Widget child;
  final double max;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final side = constraints.maxWidth < 600 ? 20.0 : 36.0;
      return SingleChildScrollView(
        controller: controller,
        padding: EdgeInsets.fromLTRB(
          side,
          constraints.maxWidth < 600 ? 20 : 36,
          side,
          44,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: max),
            child: SizedBox(width: double.infinity, child: child),
          ),
        ),
      );
    },
  );
}

class PageHeading extends StatelessWidget {
  const PageHeading(this.title, {super.key, this.caption, this.trailing});
  final String title;
  final String? caption;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Wrap(
      spacing: 20,
      runSpacing: 12,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: text.displaySmall),
            if (caption != null) ...[
              const SizedBox(height: 7),
              Text(caption!, style: text.bodyLarge),
            ],
          ],
        ),
        ?trailing,
      ],
    );
  }
}

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(22),
    this.color,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color ?? Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Padding(padding: padding, child: child),
  );
}

class DishIcon extends StatelessWidget {
  const DishIcon(this.course, {super.key, this.size = 44});
  final Course course;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: course == Course.main
            ? const Color(0xFFF6E6BE)
            : color.primaryContainer,
        borderRadius: BorderRadius.circular(size * .27),
      ),
      child: Icon(courseIcon(course), size: size * .5, color: inkColor),
    );
  }
}

void notice(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
    );
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String message,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

List<String> linesOf(String text) => text
    .split(RegExp(r'\r?\n'))
    .map((line) => line.trim())
    .where((line) => line.isNotEmpty)
    .toList();

List<String> termsOf(String text) => text
    .split(RegExp(r'[,，、\r\n]+'))
    .map((term) => term.trim())
    .where((term) => term.isNotEmpty)
    .toSet()
    .toList();

String? requiredText(String? input) =>
    input == null || input.trim().isEmpty ? '请填写' : null;

String? integerInRange(
  String? input,
  int min,
  int max, {
  bool optional = false,
}) {
  if (optional && (input == null || input.trim().isEmpty)) return null;
  final value = int.tryParse(input?.trim() ?? '');
  return value == null || value < min || value > max
      ? '请输入 $min 至 $max 之间的整数'
      : null;
}
