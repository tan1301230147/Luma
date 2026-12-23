import 'package:luma_agent/app/app_shell.dart';
import 'package:luma_agent/style.dart';
import 'package:material_ui/material_ui.dart';

/// Use Luma(vault) for tests that change or persist appearance.
class TestPage extends StatelessWidget {
  const TestPage({super.key, required this.home, this.dark = false});

  final Widget home;
  final bool dark;

  @override
  Widget build(BuildContext context) => LumaAppShell(
    look: (
      mode: dark ? ThemeMode.dark : ThemeMode.light,
      tone: initialLook.tone,
      black: initialLook.black,
      floating: initialLook.floating,
      zoom: initialLook.zoom,
    ),
    change: (_) =>
        throw UnsupportedError('Use Luma(vault) to test appearance changes'),
    home: home,
  );
}
