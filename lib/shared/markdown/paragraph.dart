part of 'view.dart';

// Split only at the engine's soft wraps. The text, grapheme boundaries and
// selection remain continuous, without adding hard breaks for display.
class _LongParagraph extends StatefulWidget {
  const _LongParagraph(this.text, this.style);
  final String text;
  final TextStyle style;

  @override
  State<_LongParagraph> createState() => _LongParagraphState();
}

class _LongParagraphState extends State<_LongParagraph> {
  final _groups = <_WindowGroup>[];
  int _offset = 0;
  double? _width;

  void _reset() {
    _groups.clear();
    _offset = 0;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reset();
  }

  @override
  void didUpdateWidget(_LongParagraph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.style != widget.style ||
        !widget.text.startsWith(oldWidget.text)) {
      _reset();
    }
  }

  _WindowGroup _group(String text, double height) => _WindowGroup(
    estimate: height,
    builder: (_) => Text(text, style: widget.style),
  );

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.merge(widget.style);
    final scaler = MediaQuery.textScalerOf(context);
    final locale = Localizations.maybeLocaleOf(context);
    final direction = Directionality.of(context);
    final bold = MediaQuery.boldTextOf(context);
    return LayoutBuilder(
      builder: (_, constraints) {
        final width = constraints.maxWidth;
        if (!width.isFinite || width <= 0) {
          return Text(widget.text, style: widget.style);
        }
        if (_width != width) {
          _reset();
          _width = width;
        }
        // Measure only the unfinished lines on append. Keep a full last
        // group mutable so a word or emoji can still reflow onto a new line.
        final start = _offset;
        final painter = TextPainter(
          text: TextSpan(
            text: widget.text.substring(start),
            style: bold
                ? style.merge(const TextStyle(fontWeight: FontWeight.bold))
                : style,
          ),
          textDirection: direction,
          textScaler: scaler,
          locale: locale,
        );
        var height = 0.0;
        try {
          painter.layout(maxWidth: width);
          final lines = painter.computeLineMetrics();
          for (var i = 0; i < lines.length; i++) {
            final line = lines[i];
            height += line.height;
            if ((i + 1) % 24 != 0 || i + 1 == lines.length || line.hardBreak) {
              continue;
            }
            final position = painter.getPositionForOffset(
              Offset(line.left + line.width / 2, line.baseline),
            );
            final end = start + painter.getLineBoundary(position).end;
            if (end <= _offset || end >= widget.text.length) continue;
            _groups.add(_group(widget.text.substring(_offset, end), height));
            _offset = end;
            height = 0;
          }
        } finally {
          painter.dispose();
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ..._groups,
            _group(widget.text.substring(_offset), height),
          ],
        );
      },
    );
  }
}
