import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';

import '../../data.dart';
import '../../native_core.dart';
import '../../services/agent/problem.dart';

final _resolve = openCore()
    .lookupFunction<
      Pointer<Utf8> Function(Pointer<Uint8>, UintPtr, Pointer<Uint8>, UintPtr),
      Pointer<Utf8> Function(Pointer<Uint8>, int, Pointer<Uint8>, int)
    >('luma_api_route_v1');
final _free = openCore()
    .lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>(
      'luma_free',
    );

/// A binding contains only public route metadata. Credentials stay with Dart.
class ApiRoute {
  final String package, method, path, localPath, header, _prefix;
  final String? modelId;

  ApiRoute._(Json data)
    : package = data['package'],
      method = data['method'],
      path = data['path'],
      localPath = data['localPath'],
      header = data['header'],
      _prefix = data['prefix'],
      modelId = data['modelId'];

  // Fixed paths are reusable for all models. Model-specific paths follow the
  // immutable configuration without keeping it alive or evicting other runs.
  static final _fixed = <String, ApiRoute>{};
  static final _byModel = Expando<ApiRoute>();

  factory ApiRoute(Gateway gateway) {
    final protocol = gateway.protocol;
    final cached = _fixed[protocol] ?? _byModel[gateway];
    if (cached != null) return cached;
    final data = _load(protocol, gateway.model);
    if (data['error'] == 'model') {
      throw const Problem('请检查 Gemini 模型 ID', code: 'model');
    }
    if (data['error'] != null) {
      throw const Problem('不支持当前协议', code: 'protocol');
    }
    final route = ApiRoute._(data);
    if (route.modelId == null) {
      _fixed[protocol] = route;
    } else {
      _byModel[gateway] = route;
    }
    return route;
  }

  String credential(String key) => '$_prefix$key';
}

Json _load(String protocol, String model) {
  // Let Rust reject oversize fields only when needed. Pass byte counts rather
  // than C string lengths so an embedded NUL cannot hide a suffix.
  final name = utf8.encode(protocol.length <= 32 ? protocol : '');
  final id = utf8.encode(model.length <= 65536 ? model : '');
  final input = malloc<Uint8>(name.length + id.length + 1);
  try {
    final bytes = input.asTypedList(name.length + id.length);
    bytes.setAll(0, name);
    bytes.setAll(name.length, id);
    final output = _resolve(input, name.length, input + name.length, id.length);
    if (output == nullptr) throw const Problem('供应商路由不可用', code: 'protocol');
    try {
      return jsonDecode(output.toDartString()) as Json;
    } finally {
      _free(output);
    }
  } finally {
    malloc.free(input);
  }
}
