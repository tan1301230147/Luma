import 'package:material_ui/material_ui.dart';
import 'style.dart';

export 'features/chat/widgets/exchange.dart';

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
      final configure = FilledButton.icon(
        onPressed: setup,
        iconAlignment: IconAlignment.end,
        icon: const Icon(Icons.arrow_forward_rounded, size: 18),
        label: const Text('配置供应商，开启对话', textAlign: TextAlign.center),
      );
      if (ready && b.maxHeight < 280) return Center(child: Mark(54));
      if (!ready && b.maxHeight < MediaQuery.textScalerOf(context).scale(280)) {
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: configure,
          ),
        );
      }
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
                else ...[
                  const SizedBox(height: 8),
                  configure,
                ],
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
