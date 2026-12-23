import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../style.dart';

/// Shared by the full chat application and individual page tests.
class LumaAppShell extends StatelessWidget {
  const LumaAppShell({
    super.key,
    required this.look,
    required this.change,
    required this.home,
  });

  final Look look;
  final Future<void> Function(Look) change;
  final Widget home;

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
        home: home,
      ),
    );
  }
}
