import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../luma_icons.dart';
import '../../data.dart';
import '../../meter.dart';
import '../../services/agent/ask.dart';
import '../../services/agent/document_title.dart';
import '../../style.dart';

String documentName(String value) {
  var name = value
      .replaceAll(
        RegExp(r'[\x00-\x1f<>:"/\\|?*\u202a-\u202e\u2066-\u2069]'),
        ' ',
      )
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceFirst(RegExp(r'[. ]+$'), '')
      .replaceFirst(RegExp(r'(?:\.md)+$', caseSensitive: false), '')
      .replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  final buffer = StringBuffer();
  var bytes = 0;
  for (final char in name.characters.take(40)) {
    bytes += utf8.encode(char).length;
    if (bytes > 180) break;
    buffer.write(char);
  }
  name = buffer
      .toString()
      .replaceFirst(RegExp(r'[. ]+$'), '')
      .replaceFirst(RegExp(r'(?:\.md)+$', caseSensitive: false), '')
      .replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  if (RegExp(
    r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
    caseSensitive: false,
  ).hasMatch(name)) {
    name = '_$name';
  }
  return name;
}

typedef DocumentSender = Future<bool> Function(String name, Uint8List bytes);

Future<bool> _send(String name, Uint8List bytes) async {
  if (Platform.isAndroid || Platform.isIOS) {
    return await Vault.channel.invokeMethod<bool>('shareMarkdown', {
          'name': name,
          'bytes': bytes,
        }) ??
        false;
  }
  return await FilePicker.saveFile(
        dialogTitle: '保存 Markdown 文档',
        fileName: name,
        windowsOptions: const WindowsOptions(saveExtensions: ['md']),
        darwinOptions: const DarwinOptions(saveExtensions: ['md']),
        linuxOptions: const LinuxOptions(saveExtensions: ['md']),
        mimeType: 'text/markdown',
        bytes: bytes,
      ) !=
      null;
}

Future<void> showDocumentShare(
  BuildContext context,
  Thread thread,
  Turn turn,
  Book book,
  Ledger ledger, {
  DocumentSender send = _send,
  Ask Function()? createAsk,
}) async {
  final answer = turn.current.answer;
  final target = thread.temporary ? null : book.titleGateway;
  Ask? active;
  void cancel() {
    active?.stop();
    active = null;
  }

  Future<String> generate() async {
    final request = active = createAsk?.call() ?? Ask(ledger);
    try {
      return documentName(
        await generateDocumentTitle(
          request,
          target!,
          answer,
          thread: thread,
          turnId: turn.id,
        ).timeout(
          const Duration(seconds: 20),
          onTimeout: () {
            request.stop(timeout: true);
            return '';
          },
        ),
      );
    } finally {
      if (identical(active, request)) active = null;
    }
  }

  try {
    await panel<void>(
      context,
      _ShareSheet(
        generate: target?.ready == true ? generate : null,
        cancel: cancel,
        submit: (name) => send('$name.md', utf8.encode(answer)),
      ),
      fitContent: true,
      maxHeightFactor: .9,
    );
  } finally {
    cancel();
  }
}

class _ShareSheet extends StatefulWidget {
  const _ShareSheet({
    required this.generate,
    required this.cancel,
    required this.submit,
  });
  final Future<String> Function()? generate;
  final VoidCallback cancel;
  final Future<bool> Function(String) submit;
  @override
  State<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<_ShareSheet> {
  final controller = TextEditingController();
  final focus = FocusNode();
  bool saving = false;
  Object? generation;
  String? error;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        focus.requestFocus();
      }
    });
  }

  Future<void> _generate() async {
    final generate = widget.generate;
    if (generate == null || saving || generation != null) return;
    final token = Object();
    setState(() {
      generation = token;
      error = null;
    });
    var name = '';
    try {
      name = await generate();
    } catch (_) {
      // Errors from the supplier must not replace the user's text.
    }
    if (!mounted ||
        generation != token ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    setState(() {
      generation = null;
      if (name.isEmpty) {
        error = '未能生成标题，请重试或手动填写';
      } else {
        controller.value = TextEditingValue(
          text: name,
          selection: TextSelection.collapsed(offset: name.length),
        );
      }
    });
    focus.requestFocus();
  }

  @override
  void dispose() {
    widget.cancel();
    focus.dispose();
    controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = documentName(controller.text);
    if (name.isEmpty || saving) return;
    widget.cancel();
    setState(() {
      saving = true;
      generation = null;
      error = null;
      focus.unfocus();
    });
    try {
      final done = await widget.submit(name);
      if (done && mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      }
    } catch (_) {
      error = '无法分享文档，请重试';
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget _filename(BuildContext context) => Row(
    children: [
      const SizedBox(width: 16),
      ListenableBuilder(
        listenable: focus,
        builder: (context, _) => Icon(
          LumaIcons.file,
          size: 21,
          color: focus.hasFocus ? context.accent : context.secondary,
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: TextField(
          controller: controller,
          focusNode: focus,
          enabled: !saving,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          contextMenuBuilder: editingToolbar,
          textInputAction: TextInputAction.done,
          cursorColor: context.accent,
          style: TextStyle(fontSize: 17, color: context.ink),
          decoration: InputDecoration(
            hintText: '文件名',
            hintStyle: TextStyle(color: context.secondary, fontSize: 17),
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            disabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(vertical: 16),
          ),
          onChanged: (_) {
            widget.cancel();
            setState(() {
              generation = null;
              error = null;
            });
          },
        ),
      ),
      const SizedBox(width: 10),
      Text(
        '.md',
        style: context.small.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w500,
        ),
      ),
      const SizedBox(width: 16),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final name = documentName(controller.text);
    final generating = generation != null;
    final canSubmit = name.isNotEmpty && !saving;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 5,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(4),
                        color: context.secondary.withValues(alpha: .35),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Semantics(
                    header: true,
                    child: Text(
                      '分享文档',
                      textAlign: TextAlign.center,
                      style: context.strong.copyWith(fontSize: 17),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Material(
                      color: context.paper,
                      borderRadius: BorderRadius.circular(16),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _filename(context),
                          if (widget.generate != null) ...[
                            Divider(
                              indent: 49,
                              height: 1,
                              thickness: .5,
                              color: context.line,
                            ),
                            TextButton(
                              key: ValueKey(('generate', generating || saving)),
                              onPressed: generating || saving
                                  ? null
                                  : _generate,
                              style: TextButton.styleFrom(
                                minimumSize: const Size(48, 52),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 10,
                                ),
                                foregroundColor: context.accent,
                                disabledForegroundColor: context.secondary,
                                shape: const RoundedRectangleBorder(),
                              ),
                              child: Row(
                                children: [
                                  const Icon(LumaIcons.assistant, size: 21),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      generating ? '正在生成标题…' : '使用模型生成标题',
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (error != null ||
                      controller.text.isNotEmpty && name != controller.text)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          error ?? (name.isEmpty ? '请输入有效文件名' : '$name.md'),
                          maxLines: error == null ? 1 : null,
                          overflow: error == null
                              ? TextOverflow.ellipsis
                              : null,
                          style: context.small.copyWith(
                            color: error != null || name.isEmpty
                                ? Theme.of(context).colorScheme.error
                                : context.secondary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
            child: prism.FilledButton(
              // Recreate Prism's hover state when the picker disables this button.
              key: ValueKey(canSubmit),
              onPressed: canSubmit ? _submit : null,
              child: Text(Platform.isAndroid || Platform.isIOS ? '分享' : '保存文档'),
            ),
          ),
        ],
      ),
    );
  }
}
