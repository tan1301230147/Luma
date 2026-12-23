import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data.dart';
import '../features/chat/chat_controller.dart';
import '../features/chat/chat_page.dart';
import '../style.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

class Luma extends StatefulWidget {
  final Vault vault;
  const Luma(this.vault, {super.key});
  @override
  State<Luma> createState() => _LumaState();
}

class _LumaState extends State<Luma> {
  Look look = initialLook;
  @override
  void initState() {
    super.initState();
    restore();
  }

  Future<void> restore() async {
    try {
      final saved = await widget.vault.read("theme");
      if (saved != null && mounted) {
        final map = saved is String ? {'mode': saved} : saved as Map;
        final loaded = (
          mode: ThemeMode.values.byName(map['mode']),
          tone: ((map['tone'] ?? 0) as int).clamp(0, tones.length - 1),
          black: map['black'] == true,
          floating: map['floating'] != false,
          zoom: ((map['zoom'] ?? 100) as int).clamp(90, 130),
        );
        setState(() => look = loaded);
      }
    } catch (_) {}
  }

  Future<void> change(Look next) async {
    setState(() => look = next);
    await widget.vault.save("theme", {
      'mode': next.mode.name,
      'tone': next.tone,
      'black': next.black,
      'floating': next.floating,
      'zoom': next.zoom,
    });
  }

  @override
  Widget build(BuildContext context) {
    final light = design(look: look);
    final dark = design(dark: true, look: look);
    return Appearance(
      look: look,
      change: change,
      child: prism.PrismApp(
        title: 'Luma',
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: const [
          PrismChineseDelegate(),
          ...GlobalMaterialLocalizations.delegates,
        ],
        liquidGlass:
            MediaQuery.disableAnimationsOf(context) ||
                MediaQuery.highContrastOf(context) ||
                MediaQuery.accessibleNavigationOf(context)
            ? null
            : prism.LiquidGlassQuality.standard,
        debugShowCheckedModeBanner: false,
        theme: prismDesign(light),
        darkTheme: prismDesign(dark),
        themeMode: prism.ThemeMode.values.byName(look.mode.name),
        builder: (ctx, child) {
          final media = MediaQuery.of(ctx);
          return MediaQuery(
            data: media.copyWith(
              textScaler: ReaderScale(media.textScaler, look.zoom / 100),
            ),
            child: prism.ViewScope(
              size: media.size,
              isMobile: media.size.width < 600,
              child: Theme(
                data: prism.Theme.brightnessOf(ctx) == Brightness.dark
                    ? dark
                    : light,
                child: prism.ButtonTheme(
                  data: prism.ButtonThemeData(
                    filled: prism.ButtonStyle.from(
                      minimumSize: const Size(48, 50),
                    ),
                    outlined: prism.ButtonStyle.from(
                      minimumSize: const Size(48, 50),
                    ),
                    text: prism.ButtonStyle.from(
                      minimumSize: const Size(48, 48),
                    ),
                  ),
                  child: ScaffoldMessenger(child: child!),
                ),
              ),
            ),
          );
        },
        home: ProviderScope(
          overrides: [vaultProvider.overrideWithValue(widget.vault)],
          child: const ChatPage(),
        ),
      ),
    );
  }
}
