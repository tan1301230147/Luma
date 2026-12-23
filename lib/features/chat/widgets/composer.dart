part of '../chat_page.dart';

extension _Composer on _ChatPageState {
  Future<void> showChatOptions() async {
    focus.unfocus();
    final view = _view;
    final defaults = chat.assistant.apply(book.active);
    final options = await panel<ChatOptions>(
      context,
      EffortPanel(defaults, selected: g.effort, search: g.uses('web_search')),
    );
    if (options != null && mounted && view == _view) {
      chat.applyChatOptions(options.effort, options.search);
    }
  }

  Widget composer({
    required int visibleLines,
    required bool compact,
    required bool floating,
    required bool active,
  }) {
    final view = _view;
    final files = chat.current?.draftAttachments ?? const <Json>[];
    final gateway = g;
    final effort = gateway.effort;
    final supportsSearch = book.active.uses('web_search');
    final oneLine = visibleLines == 1;
    final tight = compact || (oneLine && files.isNotEmpty);
    final padding = tight
        ? const EdgeInsets.all(6)
        : const EdgeInsets.fromLTRB(8, 16, 8, 16);
    BoxConstraints? fieldHeight;
    if (oneLine) {
      final style = Theme.of(context).textTheme.bodyLarge!;
      final font = MediaQuery.textScalerOf(context).scale(style.fontSize!);
      final height = font * (style.height ?? 1.5) + padding.vertical;
      fieldHeight = BoxConstraints(maxHeight: height < 48 ? 48 : height);
    }
    return Padding(
      padding: floating
          ? const EdgeInsets.fromLTRB(15, 8, 15, 10)
          : EdgeInsets.zero,
      child: LumaGlass(
        radius: floating ? 27 : 0,
        enabled: floating,
        child: Padding(
          padding: tight
              ? const EdgeInsets.symmetric(horizontal: 8)
              : const EdgeInsets.fromLTRB(12, 3, 10, 10),
          child: Column(
            children: [
              if (files.isNotEmpty && !compact)
                AttachmentStrip(
                  files,
                  onRemove: active
                      ? null
                      : (v) {
                          if (view == _view && !chat.busy) {
                            chat.updateAttachments([...files]..remove(v));
                          }
                        },
                ),
              TextField(
                controller: input,
                contextMenuBuilder: editingToolbar,
                onChanged: chat.updateDraft,
                focusNode: focus,
                minLines: 1,
                // maxLines: 1 filters every newline on the next IME update,
                // including line breaks already present in a quoted draft.
                maxLines: oneLine ? null : visibleLines,
                textInputAction: TextInputAction.newline,
                decoration: InputDecoration(
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  contentPadding: padding,
                  constraints: fieldHeight,
                  hintText: '给 Luma 发消息…',
                ),
              ),
              Row(
                children: [
                  prism.IconButton(
                    style: prism.ButtonStyle.from(
                      minimumSize: const Size.square(48),
                      padding: EdgeInsets.zero,
                    ),
                    tooltip: '切换模型 · ${gateway.provider} · ${gateway.model}',
                    onPressed: choose,
                    icon: Brand(gateway.provider, size: 25),
                  ),
                  if (effort.isEmpty && !supportsSearch)
                    const Spacer()
                  else
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: prism.Tooltip(
                          message: [
                            if (effort.isEmpty) '对话选项' else '推理强度',
                            if (supportsSearch)
                              gateway.uses('web_search')
                                  ? '联网搜索已开启'
                                  : '联网搜索已关闭',
                          ].join(' · '),
                          child: prism.TextButton(
                            style: prism.ButtonStyle.from(
                              minimumSize: const Size(48, 48),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                            ),
                            onPressed: showChatOptions,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (effort.isEmpty)
                                  const Icon(Icons.tune_rounded, size: 21)
                                else
                                  Flexible(
                                    child: Text(
                                      efforts[effort]!,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                const Icon(Icons.expand_more_rounded, size: 17),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  prism.IconButton(
                    tooltip: '添加附件',
                    onPressed: active ? null : attachments,
                    style: prism.ButtonStyle.from(
                      minimumSize: const Size.square(48),
                    ),
                    icon: const Icon(Icons.add_rounded),
                  ),
                  const SizedBox(width: 8),
                  prism.IconButton.filled(
                    tooltip: active ? '停止生成' : '发送',
                    style: prism.ButtonStyle.from(
                      minimumSize: Size(48, 48),
                      backgroundColor: context.accent,
                      foregroundColor: Theme.of(context).colorScheme.onPrimary,
                    ),
                    onPressed: () {
                      if (view != _view) return;
                      if (active) {
                        chat.stop();
                      } else {
                        send();
                      }
                    },
                    icon: Icon(
                      active ? Icons.stop_rounded : Icons.arrow_upward_rounded,
                      size: 25,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
