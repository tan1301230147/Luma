import 'dart:ffi';
import 'dart:io';

final _core = _loadCore();

DynamicLibrary openCore() => _core;

DynamicLibrary _loadCore() {
  if (Platform.isIOS) {
    final app = File(Platform.resolvedExecutable).parent;
    return DynamicLibrary.open(
      '${app.path}/Frameworks/luma_core.framework/luma_core',
    );
  }
  if (Platform.isAndroid) return DynamicLibrary.open('libluma_core.so');
  final root = File(Platform.resolvedExecutable).parent;
  final file = Platform.isWindows
      ? 'luma_core.dll'
      : Platform.isMacOS
      ? 'libluma_core.dylib'
      : 'libluma_core.so';
  final dir = Platform.isWindows
      ? root.path
      : Platform.isMacOS
      ? '${root.parent.path}/Frameworks'
      : '${root.path}/lib';
  final path = File('$dir/$file');
  if (path.existsSync()) return DynamicLibrary.open(path.absolute.path);
  if (Platform.environment.containsKey('FLUTTER_TEST')) {
    return DynamicLibrary.open(File('core/target/debug/$file').absolute.path);
  }
  throw StateError('未找到 Luma 原生库');
}
