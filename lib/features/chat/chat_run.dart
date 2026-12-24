part of 'chat_controller.dart';

typedef _ChatOptions = ({
  String provider,
  String model,
  String? effort,
  bool? search,
});

class _Approval {
  final Future<bool> Function() ask;
  final result = Completer<bool>();
  bool presented = false;

  _Approval(this.ask);

  void resolve(bool value) {
    if (!result.isCompleted) result.complete(value);
  }
}

/// Only a visible, selected conversation may present its own approval.
class _ChatRun {
  final Thread thread;
  final Agent agent;
  Timer? repaint, partial, hideConnection;
  final connection = ValueNotifier<String?>(null);
  _Approval? approval;
  UserPrompt? prompt;
  bool finished = false;

  _ChatRun(this.thread, this.agent);

  Future<void> present() async {
    final pending = approval;
    if (pending == null || pending.presented || pending.result.isCompleted) {
      return;
    }
    pending.presented = true;
    try {
      pending.resolve(await pending.ask());
    } catch (_) {
      pending.resolve(false);
    }
  }

  void stop() {
    agent.stop();
    finish();
  }

  void finish() {
    finished = true;
    hideConnection?.cancel();
    connection.value = null;
    repaint?.cancel();
    partial?.cancel();
    approval?.resolve(false);
    prompt?.finish(skip: true);
    prompt = null;
  }
}
