import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:luma_agent/chat.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/main.dart';
import 'package:luma_agent/style.dart';
import 'package:luma_agent/features/chat/chat_controller.dart';
import 'package:luma_agent/features/chat/chat_page.dart';
import 'package:luma_agent/features/settings/speech_page.dart';
import 'package:luma_agent/services/speech/controller.dart';
import 'package:luma_agent/services/speech/engine.dart';
import 'package:luma_agent/services/speech/models.dart';
import 'support/fixtures.dart';
import 'support/test_page.dart';
import 'support/viewports.dart';

class Recorder implements SpeechOutput {
  final volumes = <double>[];
  @override
  void setVolume(double volume) => volumes.add(volume);
  final text = StringBuffer();
  bool closed = false, ended = false;
  @override
  void add(String delta, {bool finished = false}) {
    text.write(delta);
    ended = finished;
  }

  @override
  void stop() {
    closed = true;
  }
}

void seed(Directory root, SpeechModel model) {
  final dir = model.folder(root)..createSync();
  for (final name in model.files) {
    File('${dir.path}/$name')
      ..createSync(recursive: true)
      ..writeAsStringSync('x');
  }
  File('${dir.path}/.ready').writeAsStringSync(
    [model.digest, ...model.files.map((_) => '1')].join('\n'),
  );
}

void main() {
  setUpMobileViewport();
  late Directory root;
  late Memory vault;
  late SpeechController speech;
  late List<Recorder> outputs;
  setUp(() {
    root = Directory.systemTemp.createTempSync('luma-speaker-');
    vault = Memory();
    outputs = [];
    speech = SpeechController(
      vault,
      directory: root,
      output: (job, onEnd) {
        final r = Recorder();
        outputs.add(r);
        return r;
      },
    );
  });
  tearDown(() {
    speech.dispose();
    root.deleteSync(recursive: true);
  });
  test('朗读分片只交付完整句，保留未结束部分，过滤代码和网址', () {
    const first = '第一句。';
    expect(speechSegments('$first第二句', false).$1, first.length);
    expect(
      speechSegments('```\n忽略。\n```\n[链接](https://example.org)', true).$2,
      [('链接', 0)],
    );
  });
  test('朗读区分长度切段、句号和段落，流式未完成正文不添加段落停顿', () {
    final hard = '长' * 140;
    final sentence = '${'句' * 28}。';
    final paragraph = '${'段' * 46}。';
    expect(speechSegments('$hard$sentence$paragraph\n\n继续', true).$2, [
      (hard, 0),
      (sentence, 150),
      (paragraph, 300),
      ('继续', 0),
    ]);
    expect(speechSegments('你好！未完', false).$2, [('你好！', 180)]);
  });
  test('损坏下载不安装，不启用朗读', () async {
    const model = SpeechModel.melo;
    await model.partial(root).writeAsString('incomplete');
    await expectLater(model.install(root), throwsFormatException);
    expect(model.installed(root), isFalse);
    expect(model.partial(root).existsSync(), isFalse);
  });

  test('旧版平衡设置不影响播放器音量，朗读音量对自动朗读和重读均生效', () async {
    seed(root, SpeechModel.melo);
    await vault.save('speech', {
      'model': SpeechModel.melo.id,
      'automatic': true,
      'speed': 1.25,
      'fixedVolume': false,
    });
    SpeechController create() => SpeechController(
      vault,
      directory: root,
      output: (job, _) {
        final recorder = Recorder();
        outputs.add(recorder);
        return recorder;
      },
    );
    final first = create();
    await first.load();
    first.read(1, '默认状态。');
    first.setVolume(.35);
    expect(outputs.single.volumes, [1.0, .35]);
    expect(first.playing, 1);
    first.dispose();
    final restored = create();
    addTearDown(restored.dispose);
    await restored.load();
    expect(restored.speed, 1.25);
    expect(restored.volume, .35);
    restored.begin(2);
    restored.append(2, '自动朗读。');
    restored.read(3, '手动朗读。');
    restored.read(4, '再听一次。');
    expect(outputs[1].volumes, [.35]);
    expect(outputs[2].volumes, [.35]);
    expect(outputs[3].volumes, [.35]);
  });
  test('自动只读当前回答，手动重读不改开关，停用后不再播放', () async {
    seed(root, SpeechModel.melo);
    await speech.load();
    expect(speech.configured, isFalse);
    speech.select(SpeechModel.melo);
    speech.toggle();
    final first = Object(), other = Object();
    speech.begin(first);
    speech.append(first, '首句。');
    speech.append(other, '忽略');
    speech.append(first, '末句');
    speech.finish(first, stopped: false);
    expect(outputs.single.text.toString(), '首句。末句');
    expect(outputs.single.ended, isTrue);
    speech.read(other, '历史');
    expect(outputs.first.closed, isTrue);
    expect(outputs.last.text.toString(), '历史');
    speech.read(other, '历史');
    expect(outputs.last.closed, isTrue);
    expect(speech.automatic, isTrue);
    speech.begin(first);
    speech.append(first, '发声');
    speech.stop();
    speech.append(first, '迟到');
    expect(outputs.last.text.toString(), '发声');
    final saved = SpeechController(vault, directory: root);
    await saved.load();
    expect(saved.automatic, isTrue);
    await saved.delete(SpeechModel.melo);
    expect(saved.configured, isFalse);
    expect(saved.automatic, isFalse);
    saved.dispose();
  });
  test('缺失文件时即使设置中已有模型也保持隐藏', () async {
    seed(root, SpeechModel.kokoro);
    await vault.save('speech', {
      'model': SpeechModel.kokoro.id,
      'automatic': true,
    });
    File('${SpeechModel.kokoro.folder(root).path}/voices.bin').deleteSync();
    await speech.load();
    expect(speech.configured, isFalse);
    expect(speech.automatic, isFalse);
  });

  test('长文重读一次提交全文，切换后旧任务的迟到回调不影响新回答', () async {
    seed(root, SpeechModel.melo);
    final callbacks = <void Function(bool)>[];
    final reader = SpeechController(
      vault,
      directory: root,
      output: (job, onEnd) {
        callbacks.add(onEnd);
        final output = Recorder();
        outputs.add(output);
        return output;
      },
    );
    addTearDown(reader.dispose);
    await reader.load();
    reader.select(SpeechModel.melo);
    final long = List.filled(1000, '一段正文。').join('\n');
    reader.read(1, long);
    expect(outputs.single.text.toString(), long);
    expect(outputs.single.ended, isTrue);
    reader.read(2, '接着阅读。');
    expect(outputs.first.closed, isTrue);
    callbacks.first(true);
    expect(reader.playing, 2);
    expect(reader.error, isNull);
    expect(outputs.last.closed, isFalse);
    callbacks.last(false);
    expect(reader.playing, isNull);
  });
  test('已启用的模型在后台被移除后，恢复时立即停用', () async {
    const model = SpeechModel.kokoro;
    seed(root, model);
    await speech.load();
    speech.select(model);
    speech.toggle();
    speech.begin(1);
    speech.append(1, '你好。');
    File('${model.folder(root).path}/model.onnx').deleteSync();
    speech.checkFiles();
    expect(outputs.single.closed, isTrue);
    expect(speech.configured, isFalse);
    expect(speech.automatic, isFalse);
    expect(speech.installed, isEmpty);
  });

  testWidgets('模型选用后可以切换音色、停用并重新选择', (w) async {
    seed(root, SpeechModel.kokoro);
    await speech.load();
    speech.select(SpeechModel.kokoro);
    await w.pumpWidget(TestPage(home: SpeechPage(speech)));
    await w.pumpAndSettle();
    await w.tap(find.text('音色'));
    await w.pumpAndSettle();
    expect(find.text('音色 2').hitTestable(), findsOneWidget);
    await w.tap(find.text('音色 2'));
    await w.pumpAndSettle();
    expect(speech.voice, 1);
    await w.tap(find.text('停用'));
    await w.pumpAndSettle();
    expect(find.text('试听'), findsNothing);
    await w.tap(find.text('使用此模型'));
    await w.pumpAndSettle();
    expect(speech.configured, isTrue);
    expect(speech.voice, 1);
  });

  for (final size in Viewports.all) {
    testWidgets('只显示朗读音量，滑块可直接调节和保存 $size', (w) async {
      w.useViewport(size);
      await vault.save('speech', {'speed': 1.25});
      await speech.load();
      await w.pumpWidget(TestPage(home: SpeechPage(speech)));
      await w.pumpAndSettle();
      expect(find.text('固定音量'), findsNothing);
      expect(find.text('朗读音量').hitTestable(), findsOneWidget);
      expect(find.text('100%').hitTestable(), findsOneWidget);
      expect(find.byType(LumaSlider).hitTestable(), findsOneWidget);
      await w.tapAt(w.getCenter(find.byType(LumaSlider)));
      await w.pumpAndSettle();
      expect(speech.volume, closeTo(.5, .03));
      expect((await vault.read('speech'))['volume'], speech.volume);
      expect((await vault.read('speech')).containsKey('fixedVolume'), isFalse);
      expect(w.takeException(), isNull);
    });

    testWidgets('只提供两个本机模型的下载入口 $size', (w) async {
      w.useViewport(size);
      await w.pumpWidget(TestPage(home: SpeechPage(speech)));
      await w.pumpAndSettle();
      for (final m in SpeechModel.values) {
        expect(find.text(m.title), findsOneWidget);
        expect(find.byTooltip('下载${m.title}').hitTestable(), findsOneWidget);
      }
      expect(find.text('试听'), findsNothing);
      expect(find.text('API Key'), findsNothing);
      expect(w.takeException(), isNull);
    });
    testWidgets('顶部与回复按钮随模型启用和停用同步变化 $size', (w) async {
      w.useViewport(size);
      await vault.save('gateway', Book([g]).toJson());
      await w.pumpWidget(Luma(vault));
      await w.pumpAndSettle();
      final c = ProviderScope.containerOf(
        w.element(find.byType(ChatPage)),
      ).read(chatProvider.notifier);
      final t = Thread(g.url);
      t.turns.add(
        Turn('提问', '模型')
          ..answer = '回答正文。'
          ..finish(),
      );
      c.open(t);
      await w.pumpAndSettle();
      expect(find.byTooltip('复制回复'), findsOneWidget);
      expect(find.byTooltip('开启自动朗读'), findsNothing);
      expect(find.byTooltip('朗读回复'), findsNothing);
      c.speech.installed.add(SpeechModel.melo);
      c.speech.select(SpeechModel.melo);
      await w.pumpAndSettle();
      expect(find.byTooltip('朗读回复').hitTestable(), findsOneWidget);
      await w.tap(find.byTooltip('开启自动朗读'));
      await w.pumpAndSettle();
      expect(find.byTooltip('关闭自动朗读'), findsOneWidget);
      c.speech.select(null);
      await w.pumpAndSettle();
      expect(find.byTooltip('朗读回复'), findsNothing);
      expect(find.byTooltip('开启自动朗读'), findsNothing);
      expect(w.takeException(), isNull);
    });
  }
  testWidgets('试听、重读与停止只控制当前语音', (w) async {
    seed(root, SpeechModel.kokoro);
    await speech.load();
    speech.select(SpeechModel.kokoro);
    await w.pumpWidget(TestPage(home: SpeechPage(speech)));
    await w.pumpAndSettle();
    await w.tap(find.text('试听'));
    await w.pumpAndSettle();
    expect(outputs.single.text.toString(), contains('你好'));
    await w.tap(find.text('停止'));
    await w.pumpAndSettle();
    expect(outputs.single.closed, isTrue);
    final turn = Turn('提问', '模型')
      ..answer = '第一段。'
      ..finish();
    await w.pumpWidget(
      TestPage(
        home: Scaffold(
          body: ListView(
            children: [Exchange(turn, false, null, speech: speech)],
          ),
        ),
      ),
    );
    await w.pumpAndSettle();
    await w.tap(find.byTooltip('朗读回复'));
    await w.pumpAndSettle();
    expect(outputs.last.text.toString(), turn.answer);
    await w.tap(find.byTooltip('停止朗读'));
    await w.pumpAndSettle();
    expect(outputs.last.closed, isTrue);
    expect(speech.automatic, isFalse);
  });
}
