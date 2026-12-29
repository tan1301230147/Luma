import 'dart:io';
import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'data.dart';
import 'file_vault.dart';
import 'app/app.dart';
export 'app/app.dart' show Luma;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [
      'Lucide Icons',
    ], await rootBundle.loadString('notices/lucide.txt'));
    yield LicenseEntryWithLineBreaks(const [
      'ONNX Runtime',
      'flutter_soloud',
    ], await rootBundle.loadString('notices/speech.txt'));
    yield LicenseEntryWithLineBreaks(const [
      'prism_ui',
    ], await rootBundle.loadString('notices/prism_ui-NOTICE.txt'));
  });
  final dir = Platform.isAndroid
      ? Directory((await Vault.channel.invokeMethod<String>('directory'))!)
      : desktopDirectory();
  runApp(Luma(FileVault(Directory('${dir.path}/v2'))));
}
