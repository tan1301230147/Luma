import 'dart:async';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'luma_icons.dart';

part 'prism_controls.dart';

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
  bool get compactDesktopControls =>
      !MediaQuery.accessibleNavigationOf(this) &&
      switch (Theme.of(this).platform) {
        TargetPlatform.windows ||
        TargetPlatform.macOS ||
        TargetPlatform.linux => true,
        _ => false,
      };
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
  TextStyle get timestampStyle => TextStyle(
    color: secondary,
    fontSize: 12,
    height: 1.3,
    fontFeatures: const [FontFeature.tabularFigures()],
  );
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

// Stable builders keep identical themes equal during streamed Markdown updates.
final _actionIcons = ActionIconThemeData(
  backButtonIconBuilder: (_) => const Icon(LumaIcons.back, size: 22),
  closeButtonIconBuilder: (_) => const Icon(LumaIcons.close, size: 22),
  drawerButtonIconBuilder: (_) => const Icon(LumaIcons.menu, size: 22),
  endDrawerButtonIconBuilder: (_) => const Icon(LumaIcons.menu, size: 22),
);

ThemeData design({bool dark = false, Look look = initialLook}) {
  final ink = Color(dark ? 0xfff2f4f7 : 0xff172d31),
      secondary = Color(dark ? 0xffb2bac5 : 0xff607277),
      accent = Color(dark ? tones[look.tone].$3 : tones[look.tone].$2),
      paper = Color(dark ? (look.black ? 0xff000000 : 0xff141518) : 0xfff6f9f8),
      line = Color(dark ? 0xff373b40 : 0xffe1e9e6);
  final t = ThemeData(
    useMaterial3: true,
    actionIconTheme: _actionIcons,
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
  );
}

// Android PROCESS_TEXT actions come from other apps in the device locale.
ContextMenuButtonItem localizedTextAction(ContextMenuButtonItem item) {
  final label = switch (item.label?.trim().toLowerCase()) {
    'read aloud' => '朗读',
    'translate' => '翻译',
    'web search' => '网页搜索',
    'select all' => '全选',
    'paste as plain text' => '粘贴为纯文本',
    _ => null,
  };
  return label == null ? item : item.copyWith(label: label);
}

Widget editingToolbar(BuildContext context, EditableTextState state) =>
    AdaptiveTextSelectionToolbar.buttonItems(
      anchors: state.contextMenuAnchors,
      buttonItems: state.contextMenuButtonItems
          .map(localizedTextAction)
          .toList(),
    );

final _notices = Expando<OverlayEntry>();

void toast(
  BuildContext context,
  String text, {
  String? action,
  VoidCallback? onAction,
}) {
  showNotice(
    Overlay.of(context, rootOverlay: true),
    text,
    action: action,
    onAction: onAction,
  );
}

void showNotice(
  OverlayState overlay,
  String text, {
  String? action,
  VoidCallback? onAction,
}) {
  final previous = _notices[overlay];
  previous?.remove();
  previous?.dispose();
  late final OverlayEntry entry;
  void dismiss() {
    if (_notices[overlay] != entry) return;
    _notices[overlay] = null;
    entry.remove();
    entry.dispose();
  }

  entry = OverlayEntry(
    builder: (c) => _Notice(text, dismiss, action, onAction),
  );
  _notices[overlay] = entry;
  overlay.insert(entry);
}

class _Notice extends StatefulWidget {
  final String text;
  final VoidCallback dismiss;
  final String? action;
  final VoidCallback? onAction;
  const _Notice(this.text, this.dismiss, this.action, this.onAction);
  @override
  State<_Notice> createState() => _NoticeState();
}

class _NoticeState extends State<_Notice> with SingleTickerProviderStateMixin {
  late final animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );
  Timer? timer;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final reduce = MediaQuery.disableAnimationsOf(context);
      if (reduce) {
        animation.value = 1;
      } else {
        animation.forward();
      }
      final seconds =
          widget.action != null || MediaQuery.accessibleNavigationOf(context)
          ? 6
          : widget.text.length > 24
          ? 4
          : 2;
      timer = Timer(Duration(seconds: seconds), () async {
        if (!reduce) await animation.reverse();
        if (mounted) widget.dismiss();
      });
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fade = animation.drive(CurveTween(curve: Curves.easeOutCubic));
    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: IgnorePointer(
            ignoring: widget.action == null,
            child: FadeTransition(
              opacity: fade,
              child: SlideTransition(
                position: Tween(
                  begin: const Offset(0, -.14),
                  end: Offset.zero,
                ).animate(fade),
                child: Semantics(
                  liveRegion: true,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: Material(
                      color: context.menuSurface,
                      elevation: 6,
                      shadowColor: Colors.black26,
                      shape: RoundedSuperellipseBorder(
                        borderRadius: BorderRadius.circular(20),
                        side: BorderSide(color: context.line),
                      ),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          0,
                          widget.action == null ? 16 : 4,
                          0,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              LumaIcons.info,
                              size: 20,
                              color: context.accent,
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 13,
                                ),
                                child: Text(
                                  widget.text,
                                  style: TextStyle(
                                    fontSize: 14,
                                    height: 1.45,
                                    color: context.menuInk,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ),
                            if (widget.action != null)
                              TextButton(
                                onPressed: () {
                                  widget.dismiss();
                                  widget.onAction?.call();
                                },
                                child: Text(widget.action!),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String detail,
  String action,
) async {
  Widget dialog(BuildContext ctx) => prism.AlertDialog(
    title: title,
    destructive: action.contains('删除') || action.contains('清空'),
    actions: [
      prism.TextButton(
        onPressed: () => Navigator.pop(ctx),
        child: const Text('取消'),
      ),
      prism.TextButton(
        onPressed: () => Navigator.pop(ctx, true),
        child: Text(action),
      ),
    ],
    child: Text(detail),
  );
  final localized =
      Localizations.of<prism.UiLocalizations>(context, prism.UiLocalizations) !=
      null;
  return await (localized
          ? prism.showFloatingDialog<bool>(
              context: context,
              child: Builder(builder: dialog),
            )
          : showDialog<bool>(context: context, builder: dialog)) ??
      false;
}

class Brand extends StatelessWidget {
  final String name;
  final double size;
  const Brand(this.name, {this.size = 24, super.key});
  @override
  Widget build(BuildContext context) {
    final tone = context.dark ? 'dark' : 'light';
    final asset = switch (name) {
      'OpenAI' => 'openai-$tone',
      'Anthropic' || 'Claude' => 'claude-color',
      'Gemini' => 'gemini-color',
      'DeepSeek' => 'deepseek-$tone',
      'OpenRouter' => 'openrouter-$tone',
      'Kimi' => 'kimi-$tone',
      '通义千问' => 'qwen-$tone',
      '硅基流动' => 'siliconcloud-$tone',
      _ => null,
    };
    if (asset == null) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: context.accent,
          borderRadius: BorderRadius.circular(size * .3),
        ),
        child: Icon(
          LumaIcons.filter,
          size: size * .8,
          color: Theme.of(context).colorScheme.onPrimary,
        ),
      );
    }
    return Image.asset(
      'assets/brands/$asset.png',
      width: size,
      height: size,
      excludeFromSemantics: true,
      fit: BoxFit.contain,
    );
  }
}

Future<T?> panel<T>(
  BuildContext context,
  Widget child, {
  double maxHeightFactor = .78,
  bool fitContent = false,
}) {
  // On mobile Prism also uses the first detent as a minimum height.
  final scope = context.getInheritedWidgetOfExactType<prism.ViewScope>();
  if (!fitContent && scope != null && !scope.isMobile) {
    return prism.showFormSheet<T>(
      context: context,
      props: prism.SheetProps(backgroundColor: context.card),
      builder: (ctx) => Material(
        type: MaterialType.transparency,
        child: SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * maxHeightFactor,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: context.card,
    showDragHandle: !fitContent,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 680),
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * maxHeightFactor,
        ),
        child: child,
      ),
    ),
  );
}

Future<T?> snapPanel<T>(
  BuildContext context,
  Widget Function(ScrollController?) builder,
) {
  final scope = context.getInheritedWidgetOfExactType<prism.ViewScope>();
  if (scope == null) {
    return panel<T>(context, builder(null));
  }
  if (scope.isMobile) {
    // Keep the drag stops as height limits. Only paint the shrink-wrapped
    // list, leaving the space above a short list tappable like the scrim.
    const initial = 9 / 16;
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      elevation: 0,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: MediaQuery.removeViewInsets(
          context: ctx,
          removeBottom: true,
          child: DraggableScrollableSheet(
            expand: false,
            minChildSize: 0,
            initialChildSize: initial,
            maxChildSize: .9,
            snap: true,
            snapSizes: const [initial],
            builder: (ctx, controller) => Stack(
              alignment: Alignment.bottomCenter,
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTap: () => Navigator.pop(ctx),
                  ),
                ),
                Material(
                  color: ctx.card,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(30),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: builder(controller),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
  return prism.showSnapSheet<T>(
    context,
    builder: (ctx, controller) =>
        Material(type: MaterialType.transparency, child: builder(controller)),
  );
}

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
      key: const ValueKey('luma.singleChoice'),
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          child: Text(title, style: context.strong.copyWith(fontSize: 18)),
        ),
        for (final v in options)
          LumaRow(
            selected: v == selected,
            leading: logos ? Brand(v) : null,
            title: Text(v),
            trailing: v == selected ? const Icon(LumaIcons.done) : null,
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
  Widget build(BuildContext context) {
    final content = SafeArea(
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
    );
    if (context.getInheritedWidgetOfExactType<prism.ViewScope>() == null) {
      return Scaffold(
        appBar: AppBar(title: Text(title)),
        body: content,
      );
    }
    return Material(
      color: context.paper,
      child: prism.PrismScaffold(
        backgroundColor: context.paper,
        bar: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: prism.AppBar(
            toolbarHeight: 56,
            title: Text(title),
            centerTitle: true,
            leading: Navigator.canPop(context)
                ? IconButton(
                    tooltip: '返回',
                    onPressed: () => Navigator.maybePop(context),
                    icon: const Icon(LumaIcons.previous),
                  )
                : null,
          ),
        ),
        body: content,
      ),
    );
  }
}

class Group extends StatelessWidget {
  final List<Widget> children;
  const Group(this.children, {super.key});
  @override
  Widget build(BuildContext context) => prism.Surface(
    color: context.card,
    shape: const RoundedSuperellipseBorder(
      borderRadius: BorderRadius.all(Radius.circular(22)),
    ),
    clipBehavior: Clip.antiAlias,
    child: Material(
      type: MaterialType.transparency,
      child: Column(children: children),
    ),
  );
}
