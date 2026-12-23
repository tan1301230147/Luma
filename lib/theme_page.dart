import 'package:material_ui/material_ui.dart';
import 'style.dart';

class ThemePage extends StatefulWidget {
  const ThemePage({super.key});
  @override
  State<ThemePage> createState() => _ThemeState();
}

class _ThemeState extends State<ThemePage> {
  int? zoom;
  @override
  Widget build(BuildContext context) {
    final theme = Appearance.of(context), l = theme.look;
    Future<void> update({
      ThemeMode? mode,
      bool? black,
      int? tone,
      bool? floating,
      int? scale,
      bool reset = false,
    }) async {
      try {
        await theme.change(
          reset
              ? initialLook
              : (
                  mode: mode ?? l.mode,
                  tone: tone ?? l.tone,
                  black: black ?? l.black,
                  floating: floating ?? l.floating,
                  zoom: scale ?? l.zoom,
                ),
        );
      } catch (_) {
        if (context.mounted) toast(context, '主题保存失败');
      }
    }

    Widget section(String name) => Padding(
      padding: const EdgeInsets.fromLTRB(6, 20, 0, 9),
      child: Text(name, style: context.strong.copyWith(color: context.accent)),
    );
    Widget preview(ThemeMode mode) {
      final dark = mode == ThemeMode.dark;
      Widget miniature(bool night) {
        final t = design(dark: night, look: l);
        return Container(
          color: t.scaffoldBackgroundColor,
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerRight,
                child: Container(
                  decoration: BoxDecoration(
                    color: t.colorScheme.primary,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  height: 10,
                  width: 34,
                ),
              ),
              const SizedBox(height: 8),
              for (final f in [.8, .55])
                Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: f,
                    child: Container(
                      height: 4,
                      color: t.colorScheme.onSurfaceVariant.withValues(
                        alpha: .62,
                      ),
                    ),
                  ),
                ),
              const Spacer(),
              Container(
                height: 10,
                decoration: BoxDecoration(
                  color: t.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(l.floating ? 6 : 0),
                ),
              ),
            ],
          ),
        );
      }

      return Expanded(
        child: Semantics(
          selected: l.mode == mode,
          button: true,
          child: InkWell(
            onTap: () => update(mode: mode),
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: Column(
                children: [
                  Container(
                    clipBehavior: Clip.antiAlias,
                    height: 86,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        width: 2,
                        color: l.mode == mode ? context.accent : context.line,
                      ),
                    ),
                    padding: const EdgeInsets.all(3),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(11),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          miniature(dark),
                          if (mode == ThemeMode.system)
                            ClipRect(
                              clipper: const _Half(),
                              child: miniature(true),
                            ),
                          if (mode == l.mode)
                            Align(
                              alignment: Alignment.bottomRight,
                              child: Icon(
                                Icons.check_circle_rounded,
                                color: context.accent,
                                size: 20,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    ['跟随系统', '浅色', '深色'][mode.index],
                    style: context.small.copyWith(
                      color: l.mode == mode ? context.accent : context.ink,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('主题外观'),
        actions: [
          IconButton(
            tooltip: '恢复默认外观',
            onPressed: () => update(reset: true),
            icon: const Icon(Icons.restart_alt_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                Group([
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Mark(24),
                            const SizedBox(width: 8),
                            Text('Luma', style: context.strong),
                            const Spacer(),
                            Text('实时预览', style: context.small),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          '清晨的光落在窗边，适合慢慢读完一段话。',
                          style: TextStyle(
                            fontSize: 16 * (zoom ?? l.zoom) / l.zoom,
                            height: 1.55,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Container(
                          decoration: BoxDecoration(
                            color: context.mist,
                            borderRadius: BorderRadius.circular(
                              l.floating ? 20 : 4,
                            ),
                          ),
                          padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '给 Luma 发消息…',
                                  style: context.small,
                                ),
                              ),
                              CircleAvatar(
                                radius: 15,
                                backgroundColor: context.accent,
                                child: Icon(
                                  Icons.arrow_upward_rounded,
                                  size: 20,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ]),
                section('颜色模式'),
                Group([
                  Padding(
                    padding: const EdgeInsets.all(10),
                    child: Row(
                      children: [
                        for (final mode in ThemeMode.values) preview(mode),
                      ],
                    ),
                  ),
                  LumaSwitchRow(
                    title: const Text('纯黑背景'),
                    subtitle: Text('在深色模式下生效', style: context.small),
                    value: l.black,
                    onChanged: (v) => update(black: v),
                  ),
                ]),
                section('主题色'),
                Group([
                  Padding(
                    padding: const EdgeInsets.all(10),
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      children: [
                        for (final (index, tone) in tones.indexed)
                          Semantics(
                            selected: index == l.tone,
                            child: IconButton(
                              tooltip: tone.$1,
                              onPressed: () => update(tone: index),
                              icon: CircleAvatar(
                                radius: 16,
                                backgroundColor: Color(
                                  context.dark ? tone.$3 : tone.$2,
                                ),
                                child: index == l.tone
                                    ? Icon(
                                        Icons.check_rounded,
                                        size: 20,
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onPrimary,
                                      )
                                    : null,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ]),
                section('阅读与布局'),
                Group([
                  LumaRow(
                    title: const Text('文字大小'),
                    trailing: Text('${zoom ?? l.zoom}%', style: context.strong),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: LumaSlider(
                      min: 90,
                      max: 130,
                      divisions: 8,
                      value: (zoom ?? l.zoom).toDouble(),
                      semanticFormatterCallback: (n) => '${n.round()}%',
                      onChanged: (v) => setState(() => zoom = v.round()),
                      onChangeEnd: (v) {
                        setState(() => zoom = null);
                        update(scale: v.round());
                      },
                    ),
                  ),
                  LumaSwitchRow(
                    title: const Text('浮动输入栏'),
                    subtitle: Text('关闭后输入栏贴合屏幕底部', style: context.small),
                    value: l.floating,
                    onChanged: (v) => update(floating: v),
                  ),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Half extends CustomClipper<Rect> {
  const _Half();
  @override
  Rect getClip(Size s) => Rect.fromLTWH(s.width / 2, 0, s.width / 2, s.height);
  @override
  bool shouldReclip(_Half oldClipper) => false;
}
