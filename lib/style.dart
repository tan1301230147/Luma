import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';

const tones = [
  ('青绿', 0xff007769, 0xff69dfc3),
  ('海蓝', 0xff165ec7, 0xff91bcff),
  ('紫藤', 0xff7440bc, 0xffcca9ff),
  ('玫瑰', 0xffac305c, 0xffffa9c4),
  ('琥珀', 0xff924a00, 0xffffbd78),
  ('松绿', 0xff37692b, 0xffa5d990),
];
typedef Look = ({
  ThemeMode mode,
  int tone,
  bool black,
  bool floating,
  int zoom,
});
const Look initialLook = (
  mode: ThemeMode.system,
  tone: 0,
  black: false,
  floating: true,
  zoom: 100,
);

extension Palette on BuildContext {
  bool get dark => Theme.of(this).brightness == Brightness.dark;
  Color get chart => accent;
  Color get menuSurface => dark ? const Color(0xff323235) : Colors.white;
  Color get menuInk => dark ? const Color(0xfff5f6ff) : ink;
  Color get card => dark ? const Color(0xff242629) : Colors.white;
  Color get ink => Theme.of(this).colorScheme.onSurface;
  Color get secondary => Theme.of(this).colorScheme.onSurfaceVariant;
  Color get accent => Theme.of(this).colorScheme.primary;
  Color get mist => Theme.of(this).colorScheme.primaryContainer;
  Color get paper => Theme.of(this).scaffoldBackgroundColor;
  Color get line => Theme.of(this).dividerColor;
  TextStyle get small => TextStyle(fontSize: 13, color: secondary);
  TextStyle get strong => TextStyle(fontWeight: FontWeight.w600, color: ink);
}

class Appearance extends InheritedWidget {
  final Look look;
  ThemeMode get mode => look.mode;
  final Future<void> Function(Look) change;
  const Appearance({
    super.key,
    required this.look,
    required this.change,
    required super.child,
  });
  static Appearance of(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<Appearance>()!;
  @override
  bool updateShouldNotify(Appearance old) => look != old.look;
}

class ReaderScale extends TextScaler {
  final TextScaler system;
  final double factor;
  const ReaderScale(this.system, this.factor);
  @override
  double scale(double fontSize) => system.scale(fontSize) * factor;
  @override
  double get textScaleFactor => scale(16) / 16;
  @override
  bool operator ==(Object other) =>
      other is ReaderScale && other.factor == factor && other.system == system;
  @override
  int get hashCode => Object.hash(system, factor);
}

class Mark extends StatelessWidget {
  final double size;
  const Mark([this.size = 28, Key? key]) : super(key: key);
  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _Bloom());
}

class _Bloom extends CustomPainter {
  @override
  void paint(Canvas c, Size size) {
    c.translate(size.width / 2, size.height / 2);
    c.scale(size.width / 100);
    final leaf = Path()
      ..moveTo(0, -10)
      ..cubicTo(-15, -17, -14, -40, 0, -48)
      ..cubicTo(11, -40, 17, -24, 0, -10)
      ..close();
    const shades = [
      0xff18998c,
      0xff41bf9b,
      0xff84d99b,
      0xff4cc39b,
      0xff1ea98c,
      0xff00867b,
      0xff01685f,
      0xff087c77,
    ];
    for (final v in shades) {
      c.drawPath(leaf, Paint()..color = Color(v));
      c.rotate(math.pi / 4);
    }
  }

  @override
  bool shouldRepaint(CustomPainter oldDelegate) => false;
}

ThemeData design({bool dark = false, Look look = initialLook}) {
  final ink = Color(dark ? 0xfff2f4f7 : 0xff172d31),
      secondary = Color(dark ? 0xffb2bac5 : 0xff607277),
      accent = Color(dark ? tones[look.tone].$3 : tones[look.tone].$2),
      paper = Color(dark ? (look.black ? 0xff000000 : 0xff141518) : 0xfff6f9f8),
      line = Color(dark ? 0xff373b40 : 0xffe1e9e6);
  final t = ThemeData(
    useMaterial3: true,
    colorScheme:
        ColorScheme.fromSeed(
          seedColor: accent,
          brightness: dark ? Brightness.dark : Brightness.light,
        ).copyWith(
          primary: accent,
          primaryContainer: look.tone == 0
              ? Color(dark ? 0xff173d38 : 0xffe2f4ed)
              : Color.alphaBlend(
                  accent.withValues(alpha: dark ? 0.18 : 0.10),
                  paper,
                ),
          surface: paper,
          onSurface: ink,
          onSurfaceVariant: secondary,
          onPrimary: dark ? const Color(0xff111718) : Colors.white,
        ),
    scaffoldBackgroundColor: paper,
  );
  return t.copyWith(
    textTheme: t.textTheme.apply(bodyColor: ink, displayColor: ink),
    appBarTheme: AppBarTheme(
      backgroundColor: paper,
      surfaceTintColor: Colors.transparent,
      centerTitle: true,
      titleTextStyle: TextStyle(
        color: ink,
        fontSize: 18,
        fontWeight: FontWeight.w700,
      ),
    ),
    dividerColor: line,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xff242629) : Colors.white,
      hintStyle: TextStyle(color: secondary, fontSize: 15),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: line),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: ink,
    ),
  );
}

void toast(BuildContext context, String text) {
  final m = ScaffoldMessenger.of(context);
  m.clearSnackBars();
  m.showSnackBar(
    SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
  );
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String detail,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(detail),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

class Brand extends StatelessWidget {
  final String name;
  final double size;
  const Brand(this.name, {this.size = 24, super.key});
  @override
  Widget build(BuildContext context) {
    final asset = const {
      'OpenAI': 'openai',
      'DeepSeek': 'deepseek',
      'OpenRouter': 'openrouter',
      'Kimi': 'kimi',
      '通义千问': 'qwen',
      '硅基流动': 'siliconcloud',
    }[name];
    if (asset == null) {
      return Icon(Icons.hub_rounded, size: size, color: context.ink);
    }
    return Image.asset(
      'assets/brands/$asset-${context.dark ? 'dark' : 'light'}.png',
      width: size,
      height: size,
      excludeFromSemantics: true,
      fit: BoxFit.contain,
    );
  }
}

Future<T?> panel<T>(BuildContext context, Widget child) =>
    showModalBottomSheet<T>(
      context: context,
      backgroundColor: context.card,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 680),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * .78,
          ),
          child: child,
        ),
      ),
    );
Future<String?> pickOne(
  BuildContext context,
  String title,
  Iterable<String> options,
  String selected, {
  bool logos = false,
}) => panel<String>(
  context,
  Builder(
    builder: (ctx) => ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          child: Text(title, style: context.strong.copyWith(fontSize: 18)),
        ),
        for (final v in options)
          ListTile(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            selectedTileColor: context.mist,
            selected: v == selected,
            leading: logos ? Brand(v) : null,
            title: Text(v),
            trailing: v == selected ? const Icon(Icons.check_rounded) : null,
            onTap: () => Navigator.pop(ctx, v),
          ),
      ],
    ),
  ),
);

class ReadingPage extends StatelessWidget {
  final String title;
  final List<Widget> items;
  const ReadingPage(this.title, this.items, {super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: items,
          ),
        ),
      ),
    ),
  );
}

class Group extends StatelessWidget {
  final List<Widget> children;
  const Group(this.children, {super.key});
  @override
  Widget build(BuildContext context) => Material(
    color: context.card,
    borderRadius: BorderRadius.circular(22),
    clipBehavior: Clip.antiAlias,
    child: Column(children: children),
  );
}
