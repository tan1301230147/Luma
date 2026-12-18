import '../../action_glyph.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../meter.dart';
import '../../style.dart';

import 'cost_lines.dart';
export 'cost_lines.dart' show usd;

Future<void> requestDetails(BuildContext context, RecordRow r) async {
  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭请求详情',
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220),
    transitionBuilder: (_, a, _, child) => SlideTransition(
      position: Tween(
        begin: const Offset(1, 0),
        end: Offset.zero,
      ).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
      child: child,
    ),
    pageBuilder: (ctx, _, _) => Align(
      alignment: Alignment.centerRight,
      child: SizedBox(
        width: (MediaQuery.sizeOf(ctx).width * .94).clamp(0, 510),
        child: RequestPage(r),
      ),
    ),
  );
}

class RequestPage extends StatelessWidget {
  final RecordRow r;
  const RequestPage(this.r, {super.key});
  @override
  Widget build(BuildContext context) {
    final d = r.data;
    final speed = d['speed'] as num?;
    final rate = d['rates'] as List?;
    Widget section(String title, Map<String, String> items) => Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 9, left: 4),
            child: Text(title, style: context.strong.copyWith(fontSize: 15)),
          ),
          Group([
            for (final e in items.entries)
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: e.key.endsWith('ID') && e.value != '—' ? 0 : 9,
                ),
                child: LayoutBuilder(
                  builder: (ctx, c) {
                    final id = e.key.endsWith('ID') || e.key == '本机流水号';
                    final label = Text(e.key, style: context.small);
                    final value = id && e.value.length > 14
                        ? Tooltip(
                            message: e.value,
                            child: Text(
                              '${e.value.substring(0, 7)}…${e.value.substring(e.value.length - 5)}',
                              textAlign: TextAlign.right,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontFamily: 'monospace',
                              ),
                            ),
                          )
                        : SelectableText(
                            e.value,
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          );
                    final content = Row(
                      children: [
                        Expanded(child: value),
                        if (id && e.value != '—')
                          IconButton(
                            tooltip: '复制${e.key}',
                            icon: const ActionIcon(ActionGlyph.copy, size: 18),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: e.value));
                              toast(context, '已复制${e.key}');
                            },
                          ),
                      ],
                    );
                    if (c.maxWidth < 260 ||
                        MediaQuery.textScalerOf(context).scale(14) > 19) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [label, content],
                      );
                    }
                    return Row(
                      children: [
                        Flexible(
                          flex: 2,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: label,
                          ),
                        ),
                        Expanded(flex: 4, child: content),
                      ],
                    );
                  },
                ),
              ),
          ]),
        ],
      ),
    );
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('请求详情'),
        actions: [
          IconButton(
            tooltip: '关闭请求详情',
            onPressed: () => Navigator.pop(context),
            icon: const ActionIcon(ActionGlyph.close),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
          children: [
            section('基本信息', {
              '时间': r.time.toString(),
              '应用': d['app'] ?? 'Luma',
              '供应商': r.provider,
              '模型': r.model,
              '请求 ID': d['requestId'] ?? '—',
            }),
            section('Tokens 用量', {
              '新增输入': '${digits(d['fresh'])}（原始 ${digits(r.input)}）',
              '输出': digits(r.output),
              '缓存命中': digits(r.cache),
              '缓存写入': digits(d['write']),
              '命中率': Totals([r]).ratio,
              '总计': digits(r.total),
              if (r.window != null) '上下文窗口': digits(r.window),
            }),
            Text('费用明细 · USD', style: context.strong),
            const SizedBox(height: 9),
            Group([
              Padding(
                padding: const EdgeInsets.all(16),
                child: CostLines(r.breakdown),
              ),
            ]),
            const SizedBox(height: 8),
            Text(
              "单价来源 · ${d['rateSource'] ?? (rate == null ? '未匹配' : '原单价')}",
              style: context.small,
            ),
            if (r.costNote.isNotEmpty) Text(r.costNote, style: context.small),
            const SizedBox(height: 20),
            section('性能', {
              '生成速度': speed == null
                  ? '—'
                  : '≈ ${speed.toStringAsFixed(1)} tok/s',
              '首字耗时': d['first'] == null ? '—' : '${d['first']} ms',
              '总耗时': r.duration == null ? '—' : '${r.duration} ms',
            }),
            section('请求与计价', {
              '状态': r.state,
              '状态码': d['status']?.toString() ?? '—',
              '供应商名称': r.name,
              '地址': d['host'] ?? '—',
              '接口': d['protocol'] ?? '—',
              '推理强度': d['effort'] ?? '未指定',
              '类型': d['test'] == true ? '连接测试' : '对话',
              '返回模型': d['returned'] ?? '—',
              '单价 · 输入/输出/读/写': rate?.join(' / ') ?? '—',
              '响应 ID': d['responseId'] ?? '—',
              if (r.sessionId != null) '会话 ID': r.sessionId!,
              if (r.turnId != null) '轮次 ID': r.turnId!,
              if (r.attemptId != null) '回答版本 ID': r.attemptId!,
              '本机流水号': d['id'] ?? '—',
            }),
          ],
        ),
      ),
    );
  }
}
