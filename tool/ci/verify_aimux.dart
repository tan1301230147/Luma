import 'dart:io';

import 'package:aimux/aimux.dart';
import 'package:path/path.dart' as p;

/// Load the exact files placed in the bundle. Aimux.open checks the ABI,
/// manifest, required operations and exported bridge functions without network.
Future<void> main(List<String> args) async {
  final directory = Directory(args.single).absolute;
  final extension = Platform.isWindows
      ? 'dll'
      : Platform.isMacOS
      ? 'dylib'
      : 'so';
  String library(String name) => p.join(
    directory.path,
    '${Platform.isWindows ? '' : 'lib'}aimux_$name.$extension',
  );
  final sdk = await Aimux.open(
    libraryPath: library('ffi'),
    bridgePath: library('dart'),
    requiredOps: const [
      'provider.create',
      'provider.model',
      'abort.create',
      'text.stream',
    ],
  );
  stdout.writeln('AIMux ABI ${sdk.manifest['abiVersion']} verified');
}
