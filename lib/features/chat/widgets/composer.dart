part of '../chat_page.dart';

extension _Composer on _ChatPageState {
  Widget composer({
    required double room,
    required bool compact,
    required bool floating,
    required bool active,
  }) {
    final files = chat.current?.draftAttachments ?? const <Json>[];
    return Container(
      margin: floating
          ? const EdgeInsets.fromLTRB(15, 8, 15, 10)
          : EdgeInsets.zero,
      padding: compact
          ? const EdgeInsets.symmetric(horizontal: 8)
          : const EdgeInsets.fromLTRB(12, 3, 10, 10),
      decoration: BoxDecoration(
        color: context.card,
        borderRadius: BorderRadius.circular(floating ? 27 : 0),
        border: floating
            ? Border.all(color: context.line)
            : Border(top: BorderSide(color: context.line)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0f134035),
            blurRadius: 24,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        children: [
          if (files.isNotEmpty && !compact)
            AttachmentStrip(
              files,
              onRemove: active
                  ? null
                  : (v) => chat.updateAttachments([...files]..remove(v)),
            ),
          TextField(
            controller: input,
            onChanged: chat.updateDraft,
            focusNode: focus,

            minLines: 1,
            maxLines: room < 340
                ? 1
                : room < 480
                ? 2
                : 4,
            textInputAction: TextInputAction.newline,
            decoration: InputDecoration(
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              filled: false,
              contentPadding: compact
                  ? const EdgeInsets.all(6)
                  : const EdgeInsets.fromLTRB(8, 16, 8, 16),
              hintText: '给 Luma 发消息…',
            ),
          ),
          Row(
            children: [
              IconButton(
                tooltip: '切换模型 · ${g.provider} · ${g.model}',
                onPressed: active ? null : choose,
                icon: Brand(g.provider, size: 25),
              ),
              IconButton(
                tooltip: '添加附件',
                onPressed: active ? null : attachments,
                icon: const Icon(Icons.add_rounded),
              ),
              if (g.availableTools.contains('web_search'))
                IconButton(
                  tooltip: g.uses('web_search') ? '联网搜索已开启，点击关闭' : '开启联网搜索',
                  onPressed: active ? null : chat.toggleSearch,
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(48),
                  ),
                  icon: Icon(
                    Icons.language_rounded,
                    size: 22,
                    color: g.uses('web_search')
                        ? context.accent
                        : context.secondary,
                  ),
                  isSelected: g.uses('web_search'),
                  selectedIcon: Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: context.mist,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.language_rounded,
                      size: 22,
                      color: context.accent,
                    ),
                  ),
                ),
              if (g.effort.isEmpty)
                const Spacer()
              else
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: active
                          ? null
                          : () async {
                              focus.unfocus();
                              final level = await panel<String>(
                                context,
                                EffortPanel(book.active, selected: g.effort),
                              );
                              if (level != null && mounted) {
                                chat.setEffort(level);
                              }
                            },
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              MediaQuery.sizeOf(context).width < 360 ||
                                      MediaQuery.textScalerOf(
                                            context,
                                          ).scale(14) >
                                          18
                                  ? efforts[g.effort]!
                                  : '推理 · ${efforts[g.effort]}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const Icon(Icons.expand_more_rounded, size: 17),
                        ],
                      ),
                    ),
                  ),
                ),
              IconButton.filled(
                tooltip: active ? '停止生成' : '发送',
                style: IconButton.styleFrom(
                  minimumSize: Size(48, 48),
                  backgroundColor: context.accent,
                  foregroundColor: Theme.of(context).colorScheme.onPrimary,
                ),
                onPressed: active ? chat.stop : send,
                icon: Icon(
                  active ? Icons.stop_rounded : Icons.arrow_upward_rounded,
                  size: 25,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
