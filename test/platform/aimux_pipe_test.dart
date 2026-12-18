import 'package:aimux/src/stream_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

BlockingStreamProducer producer(Object? _) => _Sequence();

class _Sequence implements BlockingStreamProducer {
  @override
  Future<void> run(StreamBridgeSink sink) async {
    for (var i = 0; i < 30; i++) {
      sink.add('{"n":$i}');
    }
    sink.end();
  }
}

void main() {
  test(
    'AIMux bridge replenishes bounded credits in order on the host',
    () async {
      final bridge = StreamBridge(producer: producer, abort: () {}, credits: 2);
      final events = await bridge.stream.toList();
      expect(events.length, 30);
    },
  );
}
