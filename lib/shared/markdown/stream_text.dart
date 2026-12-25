import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Keeps prior glyphs opaque while successive deltas overlap in time.
/// Only the paragraph receiving text needs to tick.
class StreamText extends StatefulWidget {
  final TextSpan span;
  final TextStyle style;
  final Duration? addedAt;
  const StreamText(this.span, {required this.style, this.addedAt, super.key});

  @override
  State<StreamText> createState() => _StreamTextState();
}

class _StreamTextState extends State<StreamText>
    with SingleTickerProviderStateMixin {
  static const duration = Duration(milliseconds: 260);
  late final animation = AnimationController(vsync: this, duration: duration);
  final batches = <({int start, int end, Duration time})>[];
  String previous = '';
  Duration get now => SchedulerBinding.instance.currentFrameTimeStamp;

  @override
  void initState() {
    super.initState();
    if (widget.addedAt == now) {
      update();
    } else {
      // A new element may just replace a paragraph with a heading or a
      // table. Its first layout includes text that has already been read.
      previous = widget.span.toPlainText(includeSemanticsLabels: false);
    }
  }

  @override
  void didUpdateWidget(StreamText old) {
    super.didUpdateWidget(old);
    update();
  }

  void update() {
    final next = widget.span.toPlainText(includeSemanticsLabels: false);
    if (previous == next) return;
    // Closing a Markdown delimiter can restyle existing text. Do not replay it.
    final start = previous.length;
    final append = next.startsWith(previous);
    previous = next;
    if (!append) {
      batches.clear();
      animation.stop();
      return;
    }
    batches.removeWhere((b) => now - b.time >= duration);
    batches.add((start: start, end: next.length, time: now));
    animation.forward(from: 0);
  }

  @override
  void dispose() {
    animation.dispose();
    super.dispose();
  }

  TextSpan reveal(Color base) {
    int offset = 0;
    InlineSpan visit(InlineSpan span, Color inherited) {
      if (span is! TextSpan) {
        offset++;
        return span;
      }
      final color = span.style?.color ?? inherited;
      final text = span.text ?? '';
      final start = offset;
      offset += text.length;
      if (offset <= batches.first.start && span.children == null) return span;
      final parts = <InlineSpan>[];
      int cursor = 0;
      for (final batch in batches) {
        if (batch.start >= offset) break;
        if (batch.end <= start) continue;
        final from = (batch.start - start).clamp(cursor, text.length);
        final end = (batch.end - start).clamp(from, text.length);
        if (end == from) continue;
        if (cursor < from) {
          parts.add(
            TextSpan(
              text: text.substring(cursor, from),
              recognizer: span.recognizer,
            ),
          );
        }
        final elapsed =
            (now - batch.time).inMicroseconds / duration.inMicroseconds;
        // Keep emoji, combining marks and CJK clusters intact.
        final tail = text.substring(from, end).characters;
        final size = (tail.length / 12).ceil().clamp(1, text.length);
        int pos = start + from;
        for (final group in tail.splitGroups(size)) {
          final delay = .42 * (pos - batch.start) / (batch.end - batch.start);
          final alpha = Curves.easeOut.transform(
            ((elapsed - delay) / .58).clamp(0.0, 1.0),
          );
          parts.add(
            TextSpan(
              text: group,
              recognizer: span.recognizer,
              style: TextStyle(color: color.withValues(alpha: color.a * alpha)),
            ),
          );
          pos += group.length;
        }
        cursor = end;
      }
      if (cursor < text.length) {
        parts.add(
          TextSpan(text: text.substring(cursor), recognizer: span.recognizer),
        );
      }
      for (final child in span.children ?? const <InlineSpan>[]) {
        parts.add(visit(child, color));
      }
      return TextSpan(style: span.style, children: parts);
    }

    return visit(widget.span, base) as TextSpan;
  }

  @override
  Widget build(BuildContext context) {
    final color =
        widget.style.color ??
        DefaultTextStyle.of(context).style.color ??
        Theme.of(context).colorScheme.onSurface;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, _) => Text.rich(
          animation.isAnimating && batches.isNotEmpty
              ? reveal(color)
              : widget.span,
          style: widget.style,
        ),
      ),
    );
  }
}

extension on Characters {
  Iterable<String> splitGroups(int size) sync* {
    final range = iterator;
    while (range.moveNext()) {
      if (size > 1) range.expandNext(size - 1);
      yield range.current;
    }
  }
}
