import 'dart:io';
import 'package:aimux/aimux.dart' show Aimux;

/// Native libraries are shipped per ABI. All clients use the same SDK.
Future<Aimux> openAimux() {
  if (Platform.isIOS) {
    final frameworks =
        '${File(Platform.resolvedExecutable).parent.path}/Frameworks';
    return Aimux.open(
      libraryPath: '$frameworks/aimux_ffi.framework/aimux_ffi',
      bridgePath: '$frameworks/aimux_dart.framework/aimux_dart',
    );
  }
  if (Platform.isAndroid) return Aimux.open();
  final exe = File(Platform.resolvedExecutable).parent;
  final directory = Platform.environment.containsKey('FLUTTER_TEST')
      ? Directory(
          Platform.isWindows ? '.lab/aimux-host' : 'core/target/debug',
        ).absolute
      : Platform.isMacOS
      ? Directory('${exe.parent.path}/Frameworks')
      : Platform.isWindows
      ? exe
      : Directory('${exe.path}/lib');
  String file(String name) =>
      '${directory.path}/${Platform.isWindows ? '$name.dll' : 'lib$name.${Platform.isMacOS ? 'dylib' : 'so'}'}';
  return Aimux.open(
    libraryPath: file('aimux_ffi'),
    bridgePath: file('aimux_dart'),
  );
}
