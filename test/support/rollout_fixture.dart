import 'dart:convert';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/infrastructure/storage/rollout.dart';

String encodeSession(Thread t) {
  final snapshot =
      jsonDecode(jsonEncode({...t.metadata(), 'turns': t.turns})) as Json;
  return [
    event(
      'session_meta',
      {'id': rolloutId(t.id)},
      t.time.toIso8601String(),
      {'sessionId': t.id},
    ),
    ...HistoryReplay().changes(snapshot),
  ].map(jsonEncode).join('\n');
}

Thread replaySession(String data) {
  final replay = HistoryReplay();
  for (final line in const LineSplitter().convert(data)) {
    replay.accept(jsonDecode(line));
  }
  return replay.resume()!;
}

Thread restartSession(Thread t) => replaySession(encodeSession(t));
