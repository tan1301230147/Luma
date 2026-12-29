import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../luma_icons.dart';
import '../../meter.dart';
import '../../style.dart';

import 'cost_formula.dart' show tokenCount, paymentFormula;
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
    final speed = r.speed;
    final rate = r.rates;
    final window = r.window;
    final used = r.total;
    final fraction = window != null && window > 0 && used != null
        ? used / window
        : null;
    Widget section(String title, Map<String, String> items) {
      items.removeWhere((_, v) => v == '—' || v.isEmpty);
      if (items.isEmpty) return const SizedBox.shrink();
      return Padding(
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
                          ? prism.Tooltip(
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
                              icon: const CopyIcon(),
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
    }

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('请求详情'),
        actions: [
          IconButton(
            tooltip: '关闭请求详情',
            onPressed: () => Navigator.pop(context),
            icon: const Icon(LumaIcons.close, size: 20),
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
              '推理强度': d['effort'] ?? '未指定',
              '请求 ID': d['requestId'] ?? '—',
            }),
            section('Tokens 用量', {
              '输入': tokenCount(r.input),
              if (r.toolInput != null) '其中工具定义': tokenCount(r.toolInput),
              '新增输入': tokenCount(r.measuredFresh),
              if (r.freshParts case final parts?) ...{
                '供应商指令新增': tokenCount(parts.instructions),
                '工具定义新增': tokenCount(parts.tools),
                '其他新增': tokenCount(parts.other),
              },
              '缓存命中': tokenCount(r.cache),
              '缓存写入': tokenCount(d['write']),
              '命中率': Totals([r]).ratio,
              '输出': tokenCount(r.output),
              if (r.reasoningTokens != null)
                '其中推理': tokenCount(r.reasoningTokens),
              '总计': tokenCount(used),
              '上下文窗口': tokenCount(window),
              '上下文占用': fraction == null
                  ? '—'
                  : fraction > 0 && fraction < .001
                  ? '<0.1%'
                  : '${(fraction * 100).toStringAsFixed(1)}%',
            }),
            if (r.cost != null ||
                r.breakdown.input != null ||
                r.breakdown.output != null ||
                r.breakdown.cache != null) ...[
              Text(
                r.cnyPerUsd == null ? '费用明细 · USD' : '费用明细 · CNY',
                style: context.strong,
              ),
              const SizedBox(height: 9),
              Group([
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: r.cnyPerUsd == null
                      ? CostLines(r.breakdown, request: r)
                      : _RequestPayment(r),
                ),
              ]),
              const SizedBox(height: 8),
              Text("单价来源 · ${r.rateSource}", style: context.small),
              if (r.costNote.isNotEmpty) Text(r.costNote, style: context.small),
              const SizedBox(height: 20),
            ],
            section('性能', {
              '生成速度': speed == null
                  ? '—'
                  : '≈ ${speed.toStringAsFixed(1)} Tokens/s',
              '首字耗时': d['first'] == null ? '—' : '${d['first']} ms',
              '总耗时': r.duration == null ? '—' : '${r.duration} ms',
            }),
            section('请求与计价', {
              '状态': r.state,
              '状态码': d['status']?.toString() ?? '—',
              '供应商名称': r.name,
              '地址': d['host'] ?? '—',
              '接口': d['protocol'] ?? '—',
              '类型': r.isTitle
                  ? '标题生成'
                  : d['test'] == true
                  ? '连接测试'
                  : '对话',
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

class _RequestPayment extends StatefulWidget {
  final RecordRow row;
  const _RequestPayment(this.row);
  @override
  State<_RequestPayment> createState() => _RequestPaymentState();
}

class _RequestPaymentState extends State<_RequestPayment> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PaymentLines(Totals([row])),
        Semantics(
          expanded: expanded,
          child: LumaRow(
            contentPadding: EdgeInsets.zero,
            title: Text(expanded ? '收起原始计价' : '展开原始计价'),
            trailing: Icon(expanded ? LumaIcons.up : LumaIcons.down),
            onTap: () => setState(() => expanded = !expanded),
          ),
        ),
        if (expanded) ...[
          if (row.cnyExchangeRate != null)
            Text('按当前汇率和折扣倍率计算', style: context.small),
          if (row.cost != null) Text(paymentFormula(row), style: context.small),
          CostLines(row.breakdown, request: row),
        ],
      ],
    );
  }
}
