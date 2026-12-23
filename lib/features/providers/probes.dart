import 'package:prism_ui/prism_ui.dart' as prism;
import 'dart:convert';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../agent.dart';
import '../../data.dart';
import '../../meter.dart';
import '../../services/attachments/attachments.dart' show attachmentPart;
import '../../style.dart';

/// Three solid stripes (green, red, blue), 144 × 96. No metadata.
const _image =
    'iVBORw0KGgoAAAANSUhEUgAAAJAAAABgCAIAAAB9tmz2AAAAzklEQVR42u3RQQkAQBDEsPo3fedimUegAgqp11RjOzV3BAwYMGDAgAEDBgwYMGDAgAEDBgyYgAEDBkzAgAEDJmDAgAFDAgwYMGDAgAEDBgwYMGDAgAEDBgwYMGDAgAEDBgwYMGDAgAETMGDAgAkYMGDABAwYMGBUgAEDBgwYMGDAgAEDBgwYMGDAgAEDBgwYMGDAgAEDBgwYMGACBgwYMAEDBgyYgAEDBkzAgAEDBgwYMGDAgAEDBgwYMGDAgAEDBgwYMGDAgAEDBgwYsOM+cmDNHIxaY6IAAAAASUVORK5CYII=';

List<int> _sampleDocument(String value) {
  final page = 'BT /F1 24 Tf 36 110 Td ($value) Tj ET';
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Count 1 /Kids [3 0 R] >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    '<< /Length ${page.length} >>\nstream\n$page\nendstream',
  ];
  final doc = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (final (i, object) in objects.indexed) {
    offsets.add(doc.length);
    doc.write('${i + 1} 0 obj\n$object\nendobj\n');
  }
  final start = doc.length;
  doc.write('xref\n0 6\n0000000000 65535 f \n');
  for (final offset in offsets) {
    doc.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  doc.write('trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n$start\n%%EOF\n');
  return ascii.encode(doc.toString());
}

class CapabilityProbe {
  final Gateway gateway;
  final Agent agent;
  CapabilityProbe(this.gateway, this.agent);

  Future<String> run(String type) async {
    final combined = type == 'search_and_calculate';
    final lookup = combined || type == 'tool_search';
    final calculate = lookup || type == 'function';
    final web = combined || type == 'web_search';
    final declared = [
      if (web) 'web_search',
      if (lookup) 'tool_search',
      if (calculate || web && gateway.provider == 'Kimi') 'function',
    ];
    if (!const {
          'connection',
          'image',
          'file',
          'web_search',
          'tool_search',
          'function',
          'search_and_calculate',
        }.contains(type) ||
        !declared.every(gateway.availableTools.contains)) {
      return '当前模型或协议不支持该测试';
    }
    final code = '${100000 + Random().nextInt(900000)}';
    final image = type == 'image';
    final file = type == 'file';
    final prompt = switch (type) {
      'search_and_calculate' =>
        'Use web search once to find the IANA homepage. Then use tool_search to discover calculate, call it for 137 * 29, and reply with the URL and result.',
      'tool_search' =>
        'Use tool_search to discover calculate, call it for 137 * 29, and reply only with the result.',
      'web_search' =>
        'Use web search to find the official IANA homepage. Reply with only the URL.',
      'function' =>
        'Call calculate for 137 * 29. Reply with only the result returned by the function.',
      'image' =>
        'List the colors of the three vertical stripes in order from left to right. Use three English color names only.',
      'file' =>
        'Read the attached PDF and reply only with the six digits shown.',
      _ => 'Reply with OK.',
    };
    final responses = gateway.protocol != 'chat';
    final message = <String, dynamic>{
      'role': 'user',
      'content': image || file
          ? [
              {'type': responses ? 'input_text' : 'text', 'text': prompt},
              attachmentPart(
                name: image ? 'sample.png' : 'sample.pdf',
                mimeType: image ? 'image/png' : 'application/pdf',
                bytes: image ? base64Decode(_image) : _sampleDocument(code),
                responses: responses,
              ),
            ]
          : prompt,
    };
    final base = Gateway.from({
      ...gateway.toJson(),
      'prompt': 'Follow the test instruction. Be concise.',
      if (gateway.persistent) ...{
        'levels': {},
        'reasoning': {gateway.model: 'low'},
      },
    });
    final g = base.withOptions(
      base.options.edit({
        'enabledTools': declared,
        'outputBudget': min(base.outputBudget, 1024),
      }),
      probe: true,
    );
    final output = StringBuffer();
    final completed = <String>{};
    await agent.run(
      g,
      [message],
      output.write,
      (_) {},
      // These isolated requests already have an explicit tool allowlist.
      // Keep normal protocol options so SDK defaults cannot raise the cap.
      probe: true,
      onActivity: (event) {
        if (event['status'] == 'completed') completed.add(event['type']);
      },
    );
    if (agent.stopped) return '测试已停止';
    final missing = [
      for (final name in declared)
        if (name != 'function' && !completed.contains(name)) toolLabels[name]!,
      if (calculate && !completed.contains('calculate')) '函数调用',
    ];
    if (missing.isNotEmpty) return '未收到${missing.join('、')}完成事件，无法确认支持';
    final text = output.toString().toLowerCase().trim();
    if (type == 'image' && !RegExp(r'green\W+red\W+blue').hasMatch(text) ||
        file && text != code ||
        calculate && !RegExp(r'\b3,?973\b').hasMatch(text)) {
      return '结果与测试样本不符，无法确认支持';
    }
    return type == 'connection' ? '已收到模型回复' : '测试通过';
  }
}

class ProbePanel extends StatefulWidget {
  final Gateway gateway;
  final Ledger ledger;
  const ProbePanel(this.gateway, this.ledger, {super.key});
  @override
  State<ProbePanel> createState() => _ProbeState();
}

class _ProbeState extends State<ProbePanel> {
  late Gateway g = widget.gateway;
  Agent? running;
  String? active;
  final results = <String, String>{};

  @override
  void dispose() {
    running?.stop();
    super.dispose();
  }

  Future<void> test(String type, String name) async {
    final detail = switch (type) {
      'image' => '一张合成的三色图片',
      'file' => '一份只含随机数字的 PDF',
      'function' => '一条调用测试函数的乘法指令，计算结果会回传给模型',
      'tool_search' => '一条搜索并调用测试函数的乘法指令，计算结果会回传给模型',
      'search_and_calculate' => '一条联网查询 IANA 官网、搜索并调用测试函数的指令，计算结果会回传给模型',
      'web_search' => '一条查找 IANA 官网的搜索指令',
      _ => '一条简短的连接测试消息',
    };
    if (!await confirm(
          context,
          switch (type) {
            'connection' => '测试连接？',
            'search_and_calculate' => '开始组合测试？',
            _ => '测试$name？',
          },
          '将向 ${Uri.parse(g.url).host} 的 ${g.model} 发送$detail。可能产生 API 和工具费用，不会发送对话或个人附件。',
          '开始测试',
        ) ||
        !mounted) {
      return;
    }
    final agent = Agent(widget.ledger);
    setState(() {
      results.remove(type);
      running = agent;
      active = type;
    });
    try {
      results[type] = await CapabilityProbe(g, agent)
          .run(type)
          .timeout(
            const Duration(seconds: 60),
            onTimeout: () {
              agent.stop();
              return '等待超时，测试已停止';
            },
          );
    } catch (e) {
      results[type] = agent.stopped ? '测试已停止' : describe(e);
    } finally {
      if (mounted) {
        setState(() {
          running = null;
          active = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final probes = {
      'connection': '测试连接',
      if (g.active.availableTools.contains('tool_search'))
        'search_and_calculate': '组合测试 · 联网、工具搜索与计算',
      for (final type in ['web_search', 'tool_search', 'function'])
        if (g.availableTools.contains(type)) type: toolLabels[type]!,
      'image': '图片输入',
      'file': '文件输入',
    };
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      children: [
        LumaRow(
          contentPadding: EdgeInsets.zero,
          title: Text(g.model, style: context.strong.copyWith(fontSize: 18)),
          trailing: g.ids.length <= 1
              ? null
              : const Icon(Icons.expand_more_rounded),
          onTap: running != null || g.ids.length <= 1
              ? null
              : () async {
                  final next = await pickOne(context, '测试模型', g.ids, g.model);
                  if (next == null || next == g.model || !mounted) return;
                  setState(() {
                    g = g.choose(next);
                    results.clear();
                  });
                },
        ),
        Text('点选一项，确认后单独测试。切换测试模型和测试结果都不会修改设置。', style: context.small),
        const SizedBox(height: 8),
        for (final e in probes.entries)
          LumaRow(
            contentPadding: EdgeInsets.zero,
            title: Text(e.value),
            subtitle: results.containsKey(e.key)
                ? Semantics(
                    liveRegion: true,
                    child: Text(results[e.key]!, style: context.small),
                  )
                : null,
            trailing: active == e.key
                ? IconButton(
                    tooltip: '停止测试',
                    onPressed: running?.stop,
                    icon: const Icon(Icons.stop_circle_outlined),
                  )
                : const Icon(Icons.play_arrow_rounded),
            leading: active == e.key
                ? const SizedBox.square(
                    dimension: 20,
                    child: prism.ActivityIndicator(size: 18),
                  )
                : null,
            onTap: running == null ? () => test(e.key, e.value) : null,
          ),
      ],
    );
  }
}
