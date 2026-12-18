import '../../data.dart';
import '../../meter.dart';
import 'activity.dart';
import 'stream.dart';
import 'tool_executor.dart';

class ModelStep {
  final StreamState stream;
  final List<Json> functions;
  final void Function(String) delta;
  final output = StringBuffer();
  final calls = <ToolCall>[];

  Meter get meter => stream.meter;

  ModelStep(
    Meter meter,
    ToolActivity activity,
    int index,
    this.functions,
    this.delta,
  ) : stream = StreamState(meter, activity, index);

  void emit(String? text) {
    if (text == null || text.isEmpty) return;
    meter.first ??= meter.clock.elapsedMilliseconds;
    output.write(text);
    delta(text);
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
