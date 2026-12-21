part of '../../agent.dart';

// Wire order and flags match core/src/schedule.rs. Only effect completions
// cross the boundary, never individual deltas, tool arguments or images.
enum _Action {
  budget,
  reserve,
  send,
  seal,
  images,
  validate,
  save,
  execute,
  append,
  done,
  discard,
  stopped,
  incomplete,
  failed,
  invalid,
}

final class _Decision extends Struct {
  @Int64()
  external int step;
  @Uint8()
  external int action;
  @Uint8()
  external int suffix;
}

final _transition = openCore()
    .lookupFunction<
      _Decision Function(Uint8, Int64, Uint16),
      _Decision Function(int, int, int)
    >('luma_agent_schedule_v2', isLeaf: true);

class _Schedule {
  int step = 0;
  _Action action = _Action.budget;

  void advance(
    bool stopped, {
    ModelStep? request,
    List<ToolCall> calls = const [],
    bool threw = false,
  }) {
    var flags = (stopped ? 1 : 0) | (threw ? 2 : 0);
    if (action == _Action.send && request != null) {
      final state = request.stream;
      if (state.ended) flags |= 4;
      if (request.output.isNotEmpty) flags |= 8;
      if (request.calls.isNotEmpty) flags |= 16;
      if (state.failure != null) flags |= 64;
      if (state.failure?.code == 'length') flags |= 128;
    } else {
      if (request?.output.isNotEmpty == true) flags |= 8;
      if (calls.isNotEmpty) flags |= 16;
      if (request?.stream.images.isNotEmpty == true) flags |= 32;
    }
    final result = _transition(action.index, step, flags);
    action = _Action.values[result.action];
    step = result.step;
    if (result.suffix != 0) request!.emitFinalSuffix();
  }
}
