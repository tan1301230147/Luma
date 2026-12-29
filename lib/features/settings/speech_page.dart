import 'package:material_ui/material_ui.dart';

import '../../luma_icons.dart';
import '../../services/speech/controller.dart';
import '../../services/speech/models.dart';
import '../../style.dart';

class SpeechPage extends StatefulWidget {
  const SpeechPage(this.speech, {super.key});
  final SpeechController speech;
  @override
  State<SpeechPage> createState() => _SpeechPageState();
}

class _SpeechPageState extends State<SpeechPage> {
  SpeechController get speech => widget.speech;
  final preview = Object();
  double? speed;
  @override
  void dispose() {
    if (speech.playing == preview) speech.stop();
    super.dispose();
  }

  String rate(double value) =>
      '${value.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '')}×';

  String percent(double value) => '${(value * 100).round()}%';

  Future<void> chooseVoice() async {
    final choice = await panel<int>(
      context,
      Builder(
        builder: (ctx) => SizedBox(
          height: MediaQuery.sizeOf(ctx).height * .55,
          child: ListView.builder(
            itemCount: SpeechModel.kokoro.speakers,
            itemBuilder: (_, index) => LumaRow(
              title: Text('音色 ${index + 1}'),
              selected: speech.voice == index,
              trailing: index == speech.voice
                  ? Icon(LumaIcons.done, color: context.accent)
                  : null,
              onTap: () => Navigator.pop(ctx, index),
            ),
          ),
        ),
      ),
    );
    if (choice != null && mounted) speech.setVoice(choice);
  }

  Widget model(SpeechModel m) {
    final ready = speech.installed.contains(m), current = speech.selected == m;
    final active = speech.downloading == m;
    final bytes = speech.partial[m] ?? 0;
    final fraction = (bytes / m.bytes).clamp(0.0, 1.0);
    final size = (m.bytes / 1048576).toStringAsFixed(1);
    final paused = !ready && !active && bytes > 0;
    final progress = active || paused;
    final detail = active && speech.installing
        ? '正在校验并安装…'
        : progress
        ? '${paused ? '已暂停 · ' : ''}${(fraction * 100).floor()}% · ${(bytes / 1048576).round()} / $size MiB'
        : ready
        ? (current ? '使用中' : '已下载')
        : '$size MiB';
    return Group([
      LumaRow(
        title: Text(m.title),
        subtitle: Text('${m.label}  ·  $detail', style: context.small),
        trailing: ready
            ? Icon(
                current ? LumaIcons.done : LumaIcons.next,
                color: current ? context.accent : context.secondary,
                size: 20,
              )
            : active
            ? null
            : IconButton(
                tooltip: paused ? '继续下载' : '下载${m.title}',
                onPressed: speech.busy ? null : () => speech.download(m),
                icon: Icon(
                  paused ? LumaIcons.play : LumaIcons.download,
                  size: 20,
                ),
              ),
        onTap: ready && !current ? () => speech.select(m) : null,
      ),
      if (progress)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: LinearProgressIndicator(
            value: active && speech.installing ? null : fraction,
            minHeight: 3,
          ),
        ),
      if (ready || paused || active && !speech.installing)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Wrap(
            alignment: WrapAlignment.end,
            children: [
              if (active) ...[
                TextButton(
                  onPressed: () => speech.pause(),
                  child: const Text('暂停下载'),
                ),
                TextButton(
                  onPressed: () => speech.pause(discard: true),
                  child: const Text('取消下载'),
                ),
              ] else ...[
                if (ready)
                  TextButton(
                    onPressed: () => speech.select(current ? null : m),
                    child: Text(current ? '停用' : '使用此模型'),
                  ),
                TextButton(
                  onPressed: speech.busy
                      ? null
                      : () async {
                          if (await confirm(
                                context,
                                paused ? '删除下载进度？' : '删除语音模型？',
                                '${m.title} 将从本机移除，可随时重新下载。',
                                '删除',
                              ) &&
                              mounted) {
                            await speech.delete(m);
                          }
                        },
                  child: Text(paused ? '删除下载进度' : '删除模型'),
                ),
              ],
            ],
          ),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: speech,
    builder: (_, child) {
      final playing = speech.playing == preview;
      final value = speed ?? speech.speed;
      return ReadingPage('语音朗读', [
        Group([
          if (speech.configured) ...[
            LumaRow(
              title: const Text('当前模型'),
              subtitle: Text(speech.selected!.title, style: context.small),
              trailing: TextButton.icon(
                onPressed: () =>
                    speech.read(preview, '你好，欢迎使用本机语音朗读。今天我们一起，了解人工智能。'),
                icon: Icon(playing ? LumaIcons.stop : LumaIcons.play, size: 16),
                label: Text(playing ? '停止' : '试听'),
              ),
            ),
            if (speech.selected == SpeechModel.kokoro) ...[
              const LumaRowDivider(),
              LumaRow(
                title: const Text('音色'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('音色 ${speech.voice + 1}'),
                    const SizedBox(width: 6),
                    const Icon(LumaIcons.next, size: 18),
                  ],
                ),
                onTap: chooseVoice,
              ),
            ],
            const LumaRowDivider(),
            LumaRow(title: const Text('朗读语速'), trailing: Text(rate(value))),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: LumaSlider(
                min: .75,
                max: 1.5,
                divisions: 15,
                value: value,
                semanticFormatterCallback: rate,
                onChanged: (v) => setState(() => speed = v),
                onChangeEnd: (v) {
                  speed = null;
                  speech.setSpeed(v);
                },
              ),
            ),
            const LumaRowDivider(),
          ],
          LumaRow(
            title: const Text('朗读音量'),
            trailing: Text(percent(speech.volume)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Semantics(
              label: '朗读音量',
              child: LumaSlider(
                min: 0,
                max: 1,
                divisions: 100,
                value: speech.volume,
                semanticFormatterCallback: percent,
                onChanged: (v) => speech.setVolume(v, save: false),
                onChangeEnd: (v) => speech.setVolume(v),
              ),
            ),
          ),
        ]),
        const SizedBox(height: 20),
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 10),
          child: Text('本机语音模型', style: context.strong),
        ),
        for (final m in SpeechModel.values) ...[
          model(m),
          const SizedBox(height: 12),
        ],
        if (speech.error case final message?)
          Text(
            message,
            style: context.small.copyWith(
              color: Theme.of(context).colorScheme.error,
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(6),
          child: Text(
            '首次下载后自动选用。安装时需要额外解压空间。启用后，可在聊天顶部打开自动朗读，或在回答下方单独播放。语音在本机生成，朗读无需联网。',
            style: context.small,
          ),
        ),
      ]);
    },
  );
}
