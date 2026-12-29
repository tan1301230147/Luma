import 'package:material_ui/material_ui.dart';
import 'luma_icons.dart';
import 'style.dart';

export 'features/chat/widgets/exchange.dart';

class Welcome extends StatelessWidget {
  final bool ready;
  final VoidCallback setup;
  const Welcome(this.ready, this.setup, {super.key});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, b) {
      final configure = FilledButton.icon(
        onPressed: setup,
        iconAlignment: IconAlignment.end,
        icon: const Icon(LumaIcons.forward, size: 18),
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
                          LumaIcons.assistant,
                          color: Color(0xff4cba97),
                          size: 18,
                        ),
                      ),
                      Positioned(
                        left: 26,
                        bottom: 27,
                        child: Icon(
                          LumaIcons.welcomeStar,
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
                if (!ready) ...[const SizedBox(height: 17), configure],
              ],
            ),
          ),
        ),
      );
    },
  );
}
