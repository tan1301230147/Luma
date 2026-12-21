import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'package:ffi/ffi.dart';
import '../../data.dart';
import '../../native_core.dart';
import '../agent/problem.dart';
import 'skill_store.dart';

typedef ScriptConsent = Future<bool> Function(String title, String body);
const _invalid = Problem('技能脚本或参数不可用', code: 'skill_python');

class SkillPython {
  final List<LumaSkill> selected;
  final SkillStore store;
  final ScriptConsent consent;
  final String host;
  final bool Function() stopped;
  SkillPython(this.store, this.selected, this.consent, this.host, this.stopped);

  late final entries = {
    for (final skill in selected)
      for (final path in skill.scripts.keys)
        '${skill.name}/$path': (skill: skill, path: path),
  };

  Json get definition => {
    'type': 'function',
    'name': 'skill_python',
    'description':
        'Run a listed Python skill script offline in isolated CPython. Pass individual CLI arguments and stdin. Only bundled scripts and reference files are readable. No network, pip, or writes.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'entry': {'type': 'string', 'enum': entries.keys.toList()},
        'args': {
          'type': 'array',
          'items': {'type': 'string'},
        },
        'stdin': {'type': 'string'},
      },
      'required': ['entry', 'args', 'stdin'],
      'additionalProperties': false,
    },
  };
  void validate(Json input) {
    final args = input['args'];
    final stdin = input['stdin'];
    final item = entries[input['entry']];
    if (stopped() ||
        item == null ||
        !item.skill.enabled ||
        !store.items.contains(item.skill) ||
        input.length != 3 ||
        args is! List ||
        args.length > 64 ||
        args.any(
          (a) =>
              a is! String ||
              a.contains('\u0000') ||
              utf8.encode(a).length > 4096,
        ) ||
        stdin is! String ||
        utf8.encode(jsonEncode(input)).length > 16384) {
      throw _invalid;
    }
  }

  Future<String> call(Json input) async {
    validate(input);
    final item = entries[input['entry']]!;
    final approved = await consent(
      '运行本地 Python 脚本？',
      '${input['entry']}\n参数 ${jsonEncode(input['args'])}\n标准输入 ${jsonEncode(input['stdin'])}\n\n脚本可读取本技能的脚本和参考资料，不能访问网络或手机文件。标准输出会发给 $host。',
    );
    if (!approved) throw const Problem('已拒绝本地 Python 调用', code: 'skill_python');
    validate(input);
    final result = await runSkillScript(
      item.skill,
      item.path,
      List<String>.from(input['args']),
      input['stdin'],
    );
    validate(input);
    return result;
  }
}

Future<String> runSkillScript(
  LumaSkill skill,
  String path,
  List<String> args,
  String stdin,
) {
  if (!skill.scripts.containsKey(path) ||
      args.length > 64 ||
      utf8.encode(jsonEncode([args, stdin])).length > 16384) {
    throw _invalid;
  }
  return _isolated(
    jsonEncode({
      'entry': path,
      'args': args,
      'stdin': stdin,
      'files': {...skill.scripts, ...skill.references},
    }),
  );
}

Future<String> _isolated(String payload) => Isolate.run(() => _run(payload));

String _run(String payload) {
  final core = openCore();
  final invoke = core
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf8>, UintPtr),
        Pointer<Utf8> Function(Pointer<Utf8>, int)
      >('luma_skill_python');
  final free = core
      .lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)
      >('luma_free');
  final bytes = payload.toNativeUtf8();
  try {
    final output = invoke(bytes, bytes.length);
    if (output == nullptr) throw _invalid;
    try {
      final data = jsonDecode(output.toDartString()) as Json;
      if (data['stdout'] is String) return data['stdout'];
      throw Problem(switch (data['error']) {
        'busy' => '另一个本地脚本正在运行，请稍后再试',
        'output' => 'Python 输出超过 32 KB，请减少输出',
        'limit' => 'Python 运行超时或超出计算限制',
        _ => 'Python 脚本未完成，请检查参数和依赖。本地沙箱只支持随附标准库与只读技能文件。',
      }, code: 'skill_python');
    } finally {
      free(output);
    }
  } finally {
    malloc.free(bytes);
  }
}
