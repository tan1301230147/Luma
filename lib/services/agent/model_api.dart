import '../../data.dart';
import '../../meter.dart';
import 'activity.dart';
import 'stream.dart';
import 'tool_executor.dart';

class ModelStep {
  final StreamState stream;
  final List<Json> functions;
  final void Function(String) _delta;
  final output = StringBuffer();
  final calls = <ToolCall>[];

  Meter get meter => stream.meter;

  ModelStep(
    Meter meter,
    ToolActivity activity,
    int index,
    this.functions,
    this._delta, {
    void Function(String requestId, String text)? onReasoningSummary,
  }) : stream = StreamState(
         meter,
         activity,
         index,
         onReasoningSummary: onReasoningSummary,
       );

  void delta(String text) {
    if (!stream.closed) _delta(text);
  }

  void emitFinalSuffix() {
    final text = stream.completedText;
    if (text.length > output.length && text.startsWith(output.toString())) {
      emit(text.substring(output.length));
    }
  }

  void emit(String? text) {
    if (stream.closed || text == null || text.isEmpty) return;
    _append(text);
  }

  // Only the owner sealing this stream can publish the image-only label,
  // and only after successful storage. Keep its count independent of callbacks.
  void Function()? seal() {
    if (stream.closed) return null;
    stream.close();
    final count = stream.images.length;
    if (count == 0 || output.isNotEmpty) return null;
    return () => _append('已生成 $count 张图片');
  }

  void _append(String text) {
    meter.first ??= meter.clock.elapsedMilliseconds;
    output.write(text);
    _delta(text);
  }
}

abstract class ModelApi {
  final Gateway gateway;
  final List<Json> input;
  final bool test;
  bool stopped = false;
  ModelApi(this.gateway, List<Json> history, this.test) : input = [...history];
  Iterable<Json> get extraPrompt => const [];

  Future<void> send(ModelStep step);
  void appendResults(
    ModelStep step,
    List<ToolCall> calls,
    List<String> results,
  );
  void stop();
  Future<void> close();
}
