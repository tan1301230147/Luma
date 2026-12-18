import 'action_glyph.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'meter.dart';
import 'style.dart';

String usd(double? v) => v == null
    ? '—'
    : '\$${v.toStringAsFixed(v > 0 && v < .0001
          ? 8
          : v > 0 && v < .01
          ? 6
          : 4)}';
Map<String, double?> parts(RecordRow r) {
  final rate = r.data['rates'] as List?;
  final fresh = r.data['fresh'] as int?, written = r.data['write'] as int?;
  double? price(int? count, int i) => count == null || rate == null
      ? null
      : count * (rate[i < rate.length ? i : 0] as num) / 1000000;
  return {
    '新增输入': price(fresh, 0),
    '输出': price(r.output, 1),
    '缓存命中': price(r.cache ?? r.data['inferredHit'], 2),
    '缓存写入': price(written, 3),
  };
}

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
                              fontWeight: e.key == '合计'
                                  ? FontWeight.bold
                                  : FontWeight.w500,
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
            }),
            section('成本明细 · USD', {
              '计价来源': d['billed'] == true
                  ? '供应商实报，分项为估算'
                  : d['rateSource'] ?? (rate == null ? '未匹配' : '手动'),
              if (r.costNote.isNotEmpty) '说明': r.costNote,
              for (final e in parts(r).entries) e.key: usd(e.value),
              '合计': usd(r.cost),
            }),
            section('性能', {
              '生成速度': speed == null
                  ? '—'
                  : '≈ ${speed.toStringAsFixed(1)} tok/s',
              '首字耗时': d['first'] == null ? '—' : '${d['first']} ms',
              '总耗时': '${d['ms']} ms',
            }),
            section('请求与计价', {
              '状态': r.state,
              '状态码': d['status']?.toString() ?? '—',
              '供应商名称': r.name,
              '地址': d['host'] ?? '—',
              '接口': d['protocol'] ?? '—',
              '推理强度': d['effort'] ?? '未指定',
              '类型': d['test'] ? '连接测试' : '对话',
              '返回模型': d['returned'] ?? '—',
              '单价 · 输入/输出/读/写': rate?.join(' / ') ?? '—',
              '响应 ID': d['responseId'] ?? '—',
              '本机流水号': d['id'] ?? '—',
            }),
          ],
        ),
      ),
    );
  }
}
