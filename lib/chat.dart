import 'action_glyph.dart';
import 'reply.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'style.dart';
import 'data.dart';

class Welcome extends StatelessWidget {
  final ValueChanged<String> fill;
  final bool ready;
  final VoidCallback setup;
  const Welcome(this.fill, this.ready, this.setup, {super.key});
  static final examples = [
    (
      Icons.edit_note_rounded,
      '帮我润色一段文字',
      '请帮我润色下面的文字，让表达清晰、自然：\n',
      Color(0xff007769),
      Color(0xffddf5eb),
    ),
    (
      Icons.code_rounded,
      '解释代码并找出问题',
      '请逐步解释这段代码，并指出可能的问题：\n',
      Color(0xff6a5db1),
      Color(0xffeeeafd),
    ),
    (
      Icons.lightbulb_outline_rounded,
      '一起构思新点子',
      '请围绕下面的主题，给我三个新颖且可执行的点子：\n',
      Color(0xffab6817),
      Color(0xffffefd7),
    ),
  ];
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, b) {
      if (b.maxHeight < 280) return Center(child: Mark(54));
      return SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: b.maxHeight),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 18),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(height: 12),
                SizedBox(
                  width: 180,
                  height: 118,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            colors: [Color(0x8044d5ae), Color(0x005be7b2)],
                            radius: .55,
                          ),
                        ),
                      ),
                      Mark(84),
                      Positioned(
                        top: 16,
                        right: 26,
                        child: Icon(
                          Icons.auto_awesome,
                          color: Color(0xff4cba97),
                          size: 18,
                        ),
                      ),
                      Positioned(
                        left: 26,
                        bottom: 27,
                        child: Icon(
                          Icons.star_rounded,
                          color: Color(0xff9dddc1),
                          size: 14,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: 8),
                Text(
                  '今天想聊点什么？',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 27,
                    letterSpacing: .3,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: 9),
                if (ready)
                  Text(
                    '从一个问题开始，或试试下面的灵感',
                    style: TextStyle(fontSize: 14, color: context.secondary),
                  )
                else
                  TextButton.icon(
                    onPressed: setup,
                    iconAlignment: IconAlignment.end,
                    icon: Icon(Icons.arrow_forward_rounded, size: 17),
                    label: Text('配置供应商，开启对话'),
                  ),
                SizedBox(height: b.maxHeight > 510 ? 32 : 14),
                for (final e in examples)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Material(
                      color: context.card.withValues(alpha: .92),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                        side: BorderSide(color: context.line),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => fill(e.$3),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(13, 12, 16, 12),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: context.dark
                                      ? e.$4.withValues(alpha: .23)
                                      : e.$5,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(
                                  e.$1,
                                  size: 21,
                                  color: context.dark ? e.$5 : e.$4,
                                ),
                              ),
                              SizedBox(width: 14),
                              Expanded(
                                child: Text(
                                  e.$2,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.north_west_rounded,
                                size: 18,
                                color: context.secondary,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class Exchange extends StatelessWidget {
  final Turn t;
  final bool waiting;
  final VoidCallback? retry;
  const Exchange(this.t, this.waiting, this.retry, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(19, 10, 19, 2),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: Container(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * .82,
            ),
            decoration: BoxDecoration(
              color: context.mist,
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(21),
                topRight: Radius.circular(21),
                bottomLeft: Radius.circular(21),
                bottomRight: Radius.circular(6),
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 12),
            child: SelectableText(
              t.question,
              style: TextStyle(fontSize: 16, height: 1.55),
            ),
          ),
        ),
        SizedBox(height: 18),
        Row(
          children: [
            Mark(25),
            SizedBox(width: 8),
            Text('Luma', style: context.strong),
            SizedBox(width: 9),
            Expanded(
              child: Text(
                t.model,
                style: context.small,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        if (t.note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              t.note,
              style: context.small.copyWith(color: context.accent),
            ),
          ),
        if (t.answer.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Reply(t.answer, streaming: waiting),
          ),
        if (waiting)
          Padding(
            padding: EdgeInsets.only(top: 13),
            child: SizedBox(
              width: 48,
              child: LinearProgressIndicator(minHeight: 3),
            ),
          ),
        if (t.error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              t.error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (!waiting)
          Row(
            children: [
              if (t.answer.isNotEmpty)
                IconButton(
                  tooltip: '复制回复',
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: t.answer));
                    toast(context, '已复制回复');
                  },
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(48),
                  ),
                  icon: ActionIcon(
                    ActionGlyph.copy,
                    size: 21,
                    color: context.secondary,
                  ),
                ),
              if (retry != null)
                IconButton(
                  tooltip: t.error.isEmpty ? '重新生成' : '重试',
                  onPressed: retry,
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(48),
                  ),
                  icon: ActionIcon(
                    ActionGlyph.reset,
                    size: 21,
                    color: context.secondary,
                  ),
                ),
            ],
          ),
      ],
    ),
  );
}
