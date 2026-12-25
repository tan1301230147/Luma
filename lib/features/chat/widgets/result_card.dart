import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../luma_icons.dart';
import '../../../services/agent/interactive_tools.dart';
import '../../../style.dart';

/// The model supplies text and bounded rows only. All actions are local.
class ResultCard extends StatefulWidget {
  final ResultData data;
  final Set<int> checked;
  final ValueChanged<List<int>>? onChecked;
  const ResultCard(
    this.data, {
    this.checked = const {},
    this.onChecked,
    super.key,
  });
  @override
  State<ResultCard> createState() => _ResultCardState();
}

class _ResultCardState extends State<ResultCard> {
  ResultData get data => widget.data;
  int? column;
  bool ascending = true;
  final scroll = ScrollController();
  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  Widget _table(BuildContext context) {
    final rows = [...data.rows];
    final sort = column;
    if (sort != null) {
      final numeric = rows.every(
        (row) => double.tryParse(row[sort])?.isFinite == true,
      );
      rows.sort((a, b) {
        final order = numeric
            ? double.parse(a[sort]).compareTo(double.parse(b[sort]))
            : a[sort].compareTo(b[sort]);
        return ascending ? order : -order;
      });
    }
    return LayoutBuilder(
      builder: (context, space) {
        final width = math.max(144.0, space.maxWidth / data.columns.length);
        return Scrollbar(
          controller: scroll,
          thumbVisibility: true,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            controller: scroll,
            padding: const EdgeInsets.only(bottom: 10),
            child: Table(
              defaultColumnWidth: FixedColumnWidth(width),
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              border: TableBorder(
                horizontalInside: BorderSide(color: context.line),
              ),
              children: [
                TableRow(
                  decoration: BoxDecoration(
                    color: context.accent.withValues(alpha: .08),
                  ),
                  children: [
                    for (final (i, label) in data.columns.indexed)
                      InkWell(
                        onTap: () => setState(() {
                          ascending = column != i || !ascending;
                          column = i;
                        }),
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 48),
                          padding: const EdgeInsets.all(10),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(label, style: context.strong),
                              ),
                              Icon(
                                column != i
                                    ? LumaIcons.choose
                                    : ascending
                                    ? LumaIcons.arrowUp
                                    : LumaIcons.arrowDown,
                                size: 16,
                                color: context.accent,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
                for (final row in rows)
                  TableRow(
                    children: [
                      for (final cell in row)
                        Padding(
                          padding: const EdgeInsets.all(10),
                          child: Text(cell),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _body(BuildContext context) {
    final rows = data.rows;
    if (data.kind == 'table') return _table(context);
    if (data.kind == 'checklist') {
      return Column(
        children: [
          for (final (i, row) in rows.indexed)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: widget.checked.contains(i),
              title: Text(
                row.first,
                style: widget.checked.contains(i)
                    ? TextStyle(
                        color: context.secondary,
                        decoration: TextDecoration.lineThrough,
                      )
                    : null,
              ),
              onChanged: widget.onChecked == null
                  ? null
                  : (value) {
                      final next = {...widget.checked};
                      if (value == true) {
                        next.add(i);
                      } else {
                        next.remove(i);
                      }
                      widget.onChecked!(next.toList()..sort());
                    },
            ),
        ],
      );
    }
    if (data.kind == 'timeline') {
      return Column(
        children: [
          for (final (i, row) in rows.indexed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    radius: 14,
                    backgroundColor: context.accent.withValues(alpha: .1),
                    child: Text(
                      '${i + 1}',
                      style: context.small.copyWith(color: context.accent),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(row.first, style: context.strong),
                        const SizedBox(height: 3),
                        Text(row.last),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    }
    final max = rows.map((row) => double.parse(row.last)).reduce(math.max);
    return Column(
      children: [
        for (final row in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 12,
                  children: [
                    Text(row.first),
                    Text(row.last, style: context.strong),
                  ],
                ),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: max == 0 ? 0 : double.parse(row.last) / max,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(6),
                  backgroundColor: context.accent.withValues(alpha: .1),
                  color: context.chart,
                ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final caption = switch (data.kind) {
      'table' => '对比表 · 点击列名排序',
      'chart' => '条形图',
      'timeline' => '时间线',
      _ => '清单 · 已完成 ${widget.checked.length}/${data.rows.length}',
    };
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: context.line),
        ),
        color: context.card,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      caption,
                      style: context.small.copyWith(color: context.accent),
                    ),
                  ),
                  IconButton(
                    tooltip: '复制卡片',
                    icon: const CopyIcon(),
                    onPressed: () async {
                      final lines = [
                        data.title,
                        if (data.columns.isNotEmpty) data.columns.join('\t'),
                        for (final (i, row) in data.rows.indexed)
                          data.kind == 'checklist'
                              ? '${widget.checked.contains(i) ? "☑" : "☐"} ${row.first}'
                              : row.join('\t'),
                      ];
                      await Clipboard.setData(
                        ClipboardData(text: lines.join('\n')),
                      );
                      if (context.mounted) toast(context, '已复制卡片');
                    },
                  ),
                ],
              ),
              Text(data.title, style: context.strong.copyWith(fontSize: 17)),
              const SizedBox(height: 10),
              _body(context),
            ],
          ),
        ),
      ),
    );
  }
}
