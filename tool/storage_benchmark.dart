// Windows: flutter test --no-pub tool/storage_benchmark.dart -r expanded
// Repeat in fresh processes. First calls share a process and the OS file
// cache. Only the first config write can include loading the storage library.
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/infrastructure/storage/conversation_store.dart';

const _warmups = 8;
const _samples = 30;
const _gateway = Gateway(url: 'https://example.invalid/v1', prompt: '请用中文回答。');

// Windows reports process-wide user and kernel CPU time in 100 ns units.
typedef _Time = Pointer<Uint64>;
final _kernel = DynamicLibrary.open('kernel32.dll');
final _process = _kernel.lookupFunction<IntPtr Function(), int Function()>(
  'GetCurrentProcess',
)();
final _processTimes = _kernel
    .lookupFunction<
      Int32 Function(IntPtr, _Time, _Time, _Time, _Time),
      int Function(int, _Time, _Time, _Time, _Time)
    >('GetProcessTimes');

int _cpuMicros() {
  final times = calloc<Uint64>(4);
  try {
    if (_processTimes(_process, times, times + 1, times + 2, times + 3) == 0) {
      throw StateError('GetProcessTimes failed');
    }
    return (times[2] + times[3]) ~/ 10;
  } finally {
    calloc.free(times);
  }
}

Future<T> _measure<T>(String name, Future<T> Function() action) async {
  final timer = Stopwatch()..start();
  var result = await action();
  timer.stop();
  final first = timer.elapsedMicroseconds;
  for (var i = 0; i < _warmups; i++) {
    await action();
  }
  final elapsed = <int>[];
  final before = ProcessInfo.currentRss;
  final cpu = _cpuMicros();
  for (var i = 0; i < _samples; i++) {
    timer
      ..reset()
      ..start();
    result = await action();
    timer.stop();
    elapsed.add(timer.elapsedMicroseconds);
  }
  final cpuTime = _cpuMicros() - cpu;
  final rss = ProcessInfo.currentRss;
  elapsed.sort();
  final median = (elapsed[(_samples - 1) ~/ 2] + elapsed[_samples ~/ 2]) / 2;
  debugPrintSynchronously(
    '$name firstUs=$first samples=$_samples medianUs=$median '
    'p95Us=${elapsed[(_samples * .95).ceil() - 1]} cpuTotalUs=$cpuTime '
    'rssBytes=$rss rssChangeBytes=${rss - before} peakBytes=${ProcessInfo.maxRss}',
  );
  return result;
}

String _id(int n) => n.toRadixString(16).padLeft(32, '0');

Thread _thread(int id, int turns, {int repeats = 1}) {
  final thread = Thread(_gateway.url, id: _id(id))
    ..time = DateTime.utc(2026, 1, 1, 0, id)
    ..title = '对话 $id';
  final body = '请核对出行安排和预算。🚄\n' * repeats;
  for (var i = 0; i < turns; i++) {
    // Normalize generated IDs and timestamps so each run writes identical data.
    final turn = Turn('第 $i 轮', _gateway.model)..answer = '答 $i $body';
    final json = turn.toJson()..['id'] = _id(id * 1000 + i);
    json['versions'].single
      ..['id'] = _id(id * 1000 + i + 100000)
      ..['time'] = thread.time.toIso8601String();
    thread.turns.add(Turn.from(json));
  }
  return thread;
}

Future<void> _history(FileVault disk, String name, List<Thread> threads) async {
  final writer = ConversationStore(disk);
  final changed = threads.length == 1 ? threads.single : null;
  await _measure('$name.write', () => writer.save(threads, changed: changed));

  Future<void> load(String label, List<Thread> expected, bool recovered) async {
    late ConversationStore reader;
    final actual = await _measure(label, () async {
      if (recovered) {
        await File('${disk.root.path}/session_index.jsonl').writeAsString('{');
      }
      reader = ConversationStore(FileVault(disk.root));
      return reader.load();
    });
    expect(reader.damagedCount, 0);
    expect(reader.indexRecovered, recovered);
    expect(actual.map((t) => t.metadata()), expected.map((t) => t.metadata()));
    expect(
      actual.map((t) => t.turns.map((v) => v.toJson())),
      expected.map((t) => t.turns.map((v) => v.toJson())),
    );
  }

  await load('$name.read', threads, false);
  if (threads.length > 1) {
    final newestFirst = threads.toList()
      ..sort((a, b) => b.time.compareTo(a.time));
    await load('$name.recover', newestFirst, true);
  }
}

void main() {
  test(
    'synthetic file storage benchmark',
    () async {
      final root = await Directory.systemTemp.createTemp('luma-storage-');
      addTearDown(() => root.delete(recursive: true));
      FileVault vault(String name) =>
          FileVault(Directory('${root.path}/$name'));
      debugPrintSynchronously('startRssBytes=${ProcessInfo.currentRss}');
      final config = Book([_gateway]).toJson();
      final disk = vault('config');
      await _measure('config.write', () => disk.save('gateway', config));
      final loaded = await _measure('config.read', () => disk.read('gateway'));
      expect(loaded, parseConfig(config).toJson());

      await _history(vault('short'), 'short4', [_thread(1, 4)]);
      await _history(vault('long'), 'long32', [_thread(1, 32, repeats: 512)]);
      await _history(vault('history'), 'history32', [
        for (var i = 0; i < 32; i++) _thread((i * 7) % 32, 4),
      ]);

      final ledger = vault('ledger');
      final rows = <Json>[
        for (var i = 0; i < 48; i++)
          {
            'id': '${1700000000000000 + i}',
            'time': 1700000000000 + i,
            'sessionId': _id(i),
            'provider': _gateway.provider,
            'model': _gateway.model,
            'state': '成功',
            'in': i,
            'out': 12,
            'total': i + 12,
            'cost': (i + 24) / 1000000,
          },
      ];
      await _measure('rows48.write', () async {
        for (final row in rows) {
          await ledger.putRow(row);
        }
      });
      final entries = await _measure('rows48.read', ledger.loadRows);
      expect(ledger.damagedRowCount, 0);
      expect(entries, rows.reversed);
      debugPrintSynchronously(
        'endRssBytes=${ProcessInfo.currentRss} peakBytes=${ProcessInfo.maxRss}',
      );
    },
    skip: !Platform.isWindows,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
