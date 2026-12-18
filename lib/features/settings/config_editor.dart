import 'package:material_ui/material_ui.dart';

import '../../data.dart';
import '../../style.dart';
import 'config_document.dart';
import 'draft_guard.dart';

class ConfigEditor extends StatefulWidget {
  final Book initial;
  final Future<bool> Function(BuildContext, Book) apply;
  const ConfigEditor(this.initial, this.apply, {super.key});
  @override
  State<ConfigEditor> createState() => _ConfigEditorState();
}

class _ConfigEditorState extends State<ConfigEditor>
    with WidgetsBindingObserver {
  late final original = configEncoder.convert(widget.initial.toJson());
  late final controller = TextEditingController(text: original);
  late String preview = maskedConfig(widget.initial);
  final focus = FocusNode();
  bool visible = false, busy = false;
  String? error, info;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (visible && state != AppLifecycleState.resumed) toggle();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    controller.dispose();
    focus.dispose();
    super.dispose();
  }

  void toggle() {
    focus.unfocus();
    if (visible) {
      try {
        preview = maskedConfig(checkConfigText(controller.text));
      } catch (_) {
        // With an invalid draft no field can be assumed safe to display.
        preview = '草稿已隐藏。请继续编辑并校验后再预览。';
      }
    }
    setState(() {
      visible = !visible;
      error = info = null;
    });
  }

  void report(ConfigIssue issue) {
    setState(() {
      error = issue.message;
      info = null;
    });
    final offset = issue.offset;
    if (offset != null) {
      controller.selection = TextSelection.collapsed(offset: offset);
      focus.requestFocus();
    }
  }

  void format() {
    try {
      final next = configEncoder.convert(decodeConfigText(controller.text));
      setState(() {
        controller.text = next;
        info = '已格式化，尚未保存';
        error = null;
      });
    } on ConfigIssue catch (issue) {
      report(issue);
    } catch (_) {
      report(const ConfigIssue('无法格式化，请检查数字和 JSON 结构'));
    }
  }

  Book? validate() {
    try {
      final next = checkConfigText(controller.text);
      setState(() {
        info = '校验通过 · ${next.items.length} 个供应商';
        error = null;
      });
      return next;
    } on ConfigIssue catch (issue) {
      report(issue);
    } catch (_) {
      report(const ConfigIssue('请检查配置内容'));
    }
    return null;
  }

  Future<void> save() async {
    if (busy) return;
    final next = validate();
    if (next == null) return;
    focus.unfocus();
    setState(() => busy = true);
    try {
      final applied = await widget.apply(context, next);
      if (mounted && applied) Navigator.pop(context);
    } catch (_) {
      if (mounted) report(const ConfigIssue('保存失败，草稿已保留，请重试'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget get tools => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        if (visible) ...[
          TextButton(onPressed: busy ? null : format, child: const Text('格式化')),
          TextButton(
            onPressed: busy ? null : validate,
            child: const Text('校验'),
          ),
        ],
        TextButton.icon(
          onPressed: busy ? null : toggle,
          icon: Icon(
            visible ? Icons.visibility_off_outlined : Icons.visibility_outlined,
          ),
          label: Text(visible ? '隐藏密钥' : '显示密钥并编辑'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final compact =
        MediaQuery.sizeOf(context).height -
            MediaQuery.viewInsetsOf(context).bottom <
        300;
    return DraftGuard(
      changed: controller.text != original,
      busy: busy,
      child: Scaffold(
        appBar: AppBar(
          title: compact ? tools : const Text('config.json'),
          actions: [
            if (visible)
              TextButton(
                onPressed: busy ? null : save,
                child: Text(busy ? '保存中' : '保存'),
              ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 840),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!compact) tools,
                    if (error != null || info != null)
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: compact ? 36 : 108,
                        ),
                        child: SingleChildScrollView(
                          padding: EdgeInsets.only(bottom: compact ? 0 : 8),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              error ?? info!,
                              style: context.small.copyWith(
                                color: error == null
                                    ? context.accent
                                    : Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ),
                        ),
                      ),
                    Expanded(
                      child: visible
                          ? TextField(
                              controller: controller,
                              focusNode: focus,
                              expands: true,
                              minLines: null,
                              maxLines: null,
                              keyboardType: TextInputType.multiline,
                              autocorrect: false,
                              enableSuggestions: false,
                              enableIMEPersonalizedLearning: false,
                              smartDashesType: SmartDashesType.disabled,
                              smartQuotesType: SmartQuotesType.disabled,
                              readOnly: busy,
                              style: _text,
                              textAlignVertical: TextAlignVertical.top,
                              decoration: InputDecoration(
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: compact ? 4 : 14,
                                ),
                              ),
                              onChanged: (_) =>
                                  setState(() => error = info = null),
                            )
                          : Material(
                              color: context.card,
                              borderRadius: BorderRadius.circular(16),
                              clipBehavior: Clip.antiAlias,
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.all(14),
                                child: Text(preview, style: _text),
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static const _text = TextStyle(
    fontFamily: 'monospace',
    fontSize: 14,
    height: 1.5,
  );
}
