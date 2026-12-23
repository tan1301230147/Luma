import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/services/agent/activity.dart';
import 'package:luma_agent/services/agent/problem.dart';
import 'package:luma_agent/services/agent/tool_executor.dart';

const _mcp = <Json>[
  {'name': 'mcp_read', 'inputSchema': <String, dynamic>{}},
  {'name': 'mcp_write', 'inputSchema': <String, dynamic>{}},
];
const _kimi = Gateway(provider: 'Kimi', responses: false);
const _local = Gateway();

ToolExecutor _executor({
  Gateway gateway = _local,
  bool testOnly = false,
  bool probe = false,
  List<Json> mcp = const [],
  McpCaller? approve,
  Future<void> Function()? budget,
  SearchProvider? search,
  bool Function()? stopped,
}) => ToolExecutor(
  gateway,
  ToolActivity((_) {}),
  stopped ?? () => false,
  budget ?? () async {},
  test: testOnly,
  probe: probe,
  mcpTools: mcp,
  callMcp: approve,
  search: search,
);

Matcher _problem(String code, [String? message]) {
  final withCode = isA<Problem>().having((e) => e.code, 'code', code);
  return throwsA(
    message == null
        ? withCode
        : withCode.having((e) => e.message, 'message', message),
  );
}

void main() {
  test(
    'Normal chat has no calculator and returns a dated clock with weekday and offset',
    () async {
      final executor = _executor();
      expect(executor.definitions.map((t) => t['name']), [
        'local_time',
        'show_result',
      ]);
      final calls = executor.validate(0, [ToolCall('clock', 'local_time', {})]);
      final time = (await executor.execute(calls)).single;
      expect(
        time,
        matches(
          RegExp(
            r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} 星期[一二三四五六日] UTC[+-]\d{2}:\d{2}$',
          ),
        ),
      );
      expect(
        () => executor.validate(0, [
          ToolCall('bad', 'calculate', {'expression': '2'}),
        ]),
        _problem('tool'),
      );
    },
  );

  test(
    'Dispatch uses the validated snapshot even when nested arguments change',
    () async {
      final args = ['ok'];
      final executor = _executor(
        mcp: _mcp,
        approve: (name, data) async => data['args'][0],
      );
      final batch = executor.validate(0, [
        ToolCall('a', 'mcp_read', {'args': args}),
      ]);
      args[0] = 'changed';
      expect(
        () => batch.single.input['args'][0] = 'changed',
        throwsUnsupportedError,
      );
      expect(() => batch.single.input['args'] = [], throwsUnsupportedError);
      expect(await executor.execute(batch), ['ok']);
    },
  );

  test('test and probe never expose unselected client functions', () {
    for (final (gateway, normal, probe) in [
      (_local, ['local_time', 'show_result'], ['calculate']),
      (
        _local.withTools(['function', 'tool_search']),
        <String>[],
        ['calculate'],
      ),
      (_local.withTools(['tool_search', 'local_time']), <String>[], <String>[]),
      (_kimi, ['local_time', 'show_result', 'kimi_search'], ['kimi_search']),
      (
        const Gateway(
          provider: 'DeepSeek',
          model: 'deepseek-flash',
          responses: false,
        ),
        <String>[],
        <String>[],
      ),
    ]) {
      for (final testOnly in [true, false]) {
        for (final probing in [true, false]) {
          final executor = _executor(
            gateway: gateway,
            testOnly: testOnly,
            probe: probing,
            mcp: _mcp,
            approve: (_, _) async => 'ok',
          );
          final names = testOnly
              ? <String>[]
              : probing
              ? probe
              : [
                  ...normal,
                  if (gateway.uses('function')) ...['mcp_read', 'mcp_write'],
                ];
          for (var step = 0; step <= 4; step++) {
            expect(
              executor.available(step).map((t) => t['name']),
              step == 4 ? isEmpty : names,
            );
          }
          expect(
            () => executor.validate(4, [
              ToolCall('a', 'calculate', {'expression': '2'}),
            ]),
            _problem('tool_limit'),
          );
          expect(executor.validate(4, []), isEmpty);
        }
      }
    }
  });

  test(
    'MCP must have an approval callback, schema and unique valid aliases',
    () {
      expect(() => _executor(mcp: _mcp), _problem('mcp'));
      expect(_executor(testOnly: true, mcp: _mcp).definitions, isEmpty);
      for (final tools in <List<Json>>[
        [..._mcp, _mcp.first],
        [
          {'name': 'mcp_read'},
        ],
        for (final bad in [
          null,
          'mcp_',
          'clock',
          'mcp_名',
          'mcp_a.b',
          'mcp_${'a' * 61}',
          'mcp_a${'x' * 65536}',
        ])
          [
            {'name': bad, 'inputSchema': {}},
          ],
      ]) {
        expect(
          () => _executor(mcp: tools, approve: (_, _) async => 'ok'),
          _problem('mcp'),
        );
      }
    },
  );

  test(
    'MCP declarations capture the original alias without the argument body',
    () {
      final alias = 'mcp_${'a' * 60}';
      final definition = <String, dynamic>{'name': alias, 'inputSchema': {}};
      final executor = _executor(
        mcp: [definition],
        approve: (_, _) async => 'ok',
      );
      definition['name'] = 'mcp_other';
      expect(executor.available(0).last['name'], alias);
      expect(
        () => executor.validate(0, [ToolCall('a', 'mcp_other', {})]),
        _problem('tool', '模型请求了不可用的工具'),
      );
      final call = ToolCall('a', alias, {'large': 'x' * 600000});
      expect(executor.validate(0, [call]), [call]);
    },
  );

  test(
    'failed batch consumes no IDs, identical repeats keep original order, IDs are per run',
    () {
      final first = ToolCall('同一 ID', 'local_time', '{}');
      final second = ToolCall('b', 'local_time', {});
      final executor = _executor(mcp: _mcp, approve: (_, _) async => 'ok');
      for (final conflict in [
        ToolCall(first.id, 'mcp_write', {}),
        ToolCall(first.id, first.name, '{ }'),
      ]) {
        expect(
          () => executor.validate(0, [first, second, conflict]),
          _problem('tool', '模型重复使用了工具调用 ID，已停止执行'),
        );
      }
      expect(
        () => executor.validate(0, [first, ToolCall('z', 'mcp_missing', {})]),
        _problem('tool', '模型请求了不可用的工具'),
      );
      final last = ToolCall(first.id, first.name, first.arguments);
      expect(executor.validate(0, [first, second, last]), [last, second]);
      expect(
        () => executor.validate(1, [first]),
        _problem('tool', '模型重复使用了工具调用 ID，已停止执行'),
      );
      expect(_executor().validate(0, [first]), [first]);
    },
  );

  test(
    'eight distinct calls plus repeated events pass, nine fail atomically',
    () {
      final batch = [
        for (var i = 0; i < 9; i++) ToolCall('id$i', 'local_time', {}),
      ];
      final executor = _executor();
      expect(() => executor.validate(3, batch), _problem('tool_limit'));
      final eight = batch.take(8);
      expect(executor.validate(3, [...eight, ...eight]), eight);
    },
  );

  test('invalid input stops before execution and preserves the error', () {
    expect(
      () => _executor(probe: true).validate(0, [
        ToolCall('bad', 'calculate', {'expression': 2}),
      ]),
      _problem('tool', '计算表达式无效'),
    );
    final executor = _executor(gateway: _kimi);
    for (final (name, args, error) in [
      ('kimi_search', {'query': ' \t '}, '搜索词无效'),
      ('kimi_search', {'query': 42}, '搜索词无效'),
    ]) {
      expect(
        () => executor.validate(0, [ToolCall('x', name, args)]),
        _problem('tool', error),
      );
    }
  });

  test(
    'execution follows first ID order, checks each external budget, and honors stop',
    () async {
      for (final stop in [false, true]) {
        final effects = <String>[];
        var stopped = false;
        final executor = _executor(
          gateway: _kimi,
          mcp: _mcp,
          approve: (name, _) async {
            effects.add(name);
            return 'ok';
          },
          budget: () async {
            effects.add('budget');
            stopped = stop;
          },
          search: (query) async {
            effects.add(query);
            return [];
          },
          stopped: () => stopped,
        );
        final read = ToolCall('b', 'mcp_read', {});
        final calls = executor.validate(0, [
          ToolCall('a', 'local_time', {}),
          read,
          ToolCall('c', 'kimi_search', {'query': 'query'}),
          read,
        ]);
        expect(
          await executor.execute(calls),
          stop ? [contains('UTC')] : [contains('UTC'), 'ok', '[]'],
        );
        expect(
          effects,
          stop ? ['budget'] : ['budget', 'mcp_read', 'budget', 'query'],
        );
      }
    },
  );

  test('dispatch accepts only the validated batch of this run once', () async {
    final effects = <String>[];
    ToolExecutor start() => _executor(
      mcp: _mcp,
      approve: (name, _) async {
        effects.add(name);
        return 'ok';
      },
    );
    final executor = start();
    final batch = executor.validate(0, [ToolCall('a', 'mcp_read', {})]);
    await expectLater(start().execute(batch), _problem('tool'));
    await expectLater(
      executor.execute([ToolCall('a', 'mcp_unlisted', {})]),
      _problem('tool'),
    );
    expect(effects, isEmpty);
    expect(await executor.execute(batch), ['ok']);
    await expectLater(executor.execute(batch), _problem('tool'));
    expect(effects, ['mcp_read']);
  });

  if (const bool.fromEnvironment('TOOL_BENCH')) {
    test('synthetic tool benchmark', () {
      final local = [ToolCall('a', 'local_time', {})];
      final read = [ToolCall('a', 'mcp_read', {})];
      final none = <ToolCall>[];
      final clock = Stopwatch()..start();
      _executor().available(0);
      stdout.writeln('tool selection ${clock.elapsedMicroseconds}us');
      for (final calls in [none, local, read]) {
        final samples = <int>[];
        for (var run = -8; run < 30; run++) {
          clock.reset();
          for (var i = 0; i < 1000; i++) {
            final executor = identical(calls, read)
                ? _executor(mcp: _mcp, approve: (_, _) async => 'ok')
                : _executor(approve: (_, _) async => 'ok');
            executor.available(0);
            executor.validate(0, calls);
          }
          if (run >= 0) samples.add(clock.elapsedMicroseconds);
        }
        samples.sort();
        stdout.writeln(
          '1000 ${calls.firstOrNull?.name ?? "empty"} median=${samples[15]}us p95=${samples[28]}us',
        );
      }
    });
  }
}
