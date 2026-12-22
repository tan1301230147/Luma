import 'package:material_ui/material_ui.dart';

/// A 20-unit frame with a consistent 16-unit drawing area for compact actions.
enum ActionGlyph {
  menu,
  sidebar,
  compose,
  success,
  failure,
  stopped,
  interrupted,
  hash,
  reset,
  next,
  previous,
  down,
  done,
  copy,
  info,
  trash,
  more,
  filters,
  grid,
  layers,
  calendar,
  close,
}

class ActionIcon extends StatelessWidget {
  final ActionGlyph glyph;
  final double size;
  final Color? color;
  const ActionIcon(this.glyph, {this.size = 20, this.color, super.key});
  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _ActionPainter(
      glyph,
      color ??
          IconTheme.of(context).color ??
          Theme.of(context).colorScheme.onSurface,
    ),
  );
}

class _ActionPainter extends CustomPainter {
  final ActionGlyph glyph;
  final Color color;
  const _ActionPainter(this.glyph, this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide / 20;
    canvas.scale(s);
    final pen = Paint()
      ..color = color
      ..strokeWidth = 1.55
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    void path(Path p) => canvas.drawPath(p, pen);
    void line(double x, double y, double u, double v) =>
        canvas.drawLine(Offset(x, y), Offset(u, v), pen);
    void rect(double x, double y, double w, double h, double r) =>
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, w, h),
            Radius.circular(r),
          ),
          pen,
        );
    void dot(double x, double y, double r) =>
        canvas.drawCircle(Offset(x, y), r, Paint()..color = color);
    void ring() => canvas.drawCircle(const Offset(10, 10), 7.55, pen);
    switch (glyph) {
      case ActionGlyph.sidebar:
        rect(1.5, 2.75, 17, 14.5, 3);
        line(7, 3, 7, 17);
        line(4, 6, 4.5, 6);
        line(4, 9, 4.5, 9);
      case ActionGlyph.menu:
        line(2.5, 5, 17.5, 5);
        line(2.5, 10, 17.5, 10);
        line(2.5, 15, 13, 15);
      case ActionGlyph.compose:
        path(
          Path()
            ..moveTo(10, 3)
            ..lineTo(5, 3)
            ..quadraticBezierTo(2, 3, 2, 6)
            ..lineTo(2, 15)
            ..quadraticBezierTo(2, 18, 5, 18)
            ..lineTo(14, 18)
            ..quadraticBezierTo(17, 18, 17, 15)
            ..lineTo(17, 10)
            ..moveTo(7, 13)
            ..lineTo(7.8, 9.8)
            ..lineTo(15.1, 2.5)
            ..quadraticBezierTo(16.3, 1.3, 17.5, 2.5)
            ..quadraticBezierTo(18.7, 3.7, 17.5, 4.9)
            ..lineTo(10.2, 12.2)
            ..close(),
        );
      case ActionGlyph.success:
        ring();
        path(
          Path()
            ..moveTo(6.4, 10)
            ..lineTo(8.9, 12.5)
            ..lineTo(13.8, 7.5),
        );
      case ActionGlyph.failure:
        ring();
        line(7.5, 7.5, 12.5, 12.5);
        line(7.5, 12.5, 12.5, 7.5);
      case ActionGlyph.stopped:
        ring();
        rect(7.3, 7.3, 5.4, 5.4, 1);
      case ActionGlyph.interrupted:
        path(
          Path()
            ..moveTo(4.4, 4.3)
            ..cubicTo(-2, 11, 6.8, 22, 14.4, 16.2)
            ..moveTo(8, 2.7)
            ..cubicTo(14, .9, 19, 6, 17.1, 12.2),
        );
        line(2, 2, 18, 18);
      case ActionGlyph.hash:
        line(8, 2.8, 5.5, 17.2);
        line(14.5, 2.8, 12, 17.2);
        line(3, 7, 17.5, 7);
        line(2.5, 13, 17, 13);
      case ActionGlyph.reset:
        path(
          Path()
            ..moveTo(2.7, 3.5)
            ..lineTo(2.7, 8)
            ..lineTo(7, 8)
            ..moveTo(3.2, 7.6)
            ..cubicTo(5.7, .3, 17, 1.5, 17, 10)
            ..cubicTo(17, 18, 6, 19.5, 3.5, 13),
        );
      case ActionGlyph.next:
        path(
          Path()
            ..moveTo(8, 5)
            ..lineTo(13, 10)
            ..lineTo(8, 15),
        );
      case ActionGlyph.previous:
        path(
          Path()
            ..moveTo(12, 5)
            ..lineTo(7, 10)
            ..lineTo(12, 15),
        );
      case ActionGlyph.down:
        path(
          Path()
            ..moveTo(5, 8)
            ..lineTo(10, 13)
            ..lineTo(15, 8),
        );
      case ActionGlyph.done:
        path(
          Path()
            ..moveTo(3, 10)
            ..lineTo(8, 15)
            ..lineTo(17, 5),
        );
      case ActionGlyph.copy:
        rect(6.5, 5.5, 10.5, 12.4, 2);
        path(
          Path()
            ..moveTo(3.2, 14)
            ..lineTo(3.2, 4)
            ..quadraticBezierTo(3.2, 2.1, 5, 2.1)
            ..lineTo(13, 2.1),
        );
      case ActionGlyph.info:
        ring();
        line(10, 9.4, 10, 13.6);
        dot(10, 6.3, 1);
      case ActionGlyph.trash:
        line(2.3, 5, 17.7, 5);
        path(
          Path()
            ..moveTo(7, 5)
            ..lineTo(7.6, 2.5)
            ..lineTo(12.4, 2.5)
            ..lineTo(13, 5)
            ..moveTo(4.5, 5)
            ..lineTo(5.3, 15.7)
            ..quadraticBezierTo(5.4, 17.6, 7, 17.6)
            ..lineTo(13, 17.6)
            ..quadraticBezierTo(14.6, 17.6, 14.7, 15.7)
            ..lineTo(15.5, 5),
        );
        line(8.2, 8, 8.5, 14);
        line(11.8, 8, 11.5, 14);
      case ActionGlyph.more:
        for (final x in [3.6, 10.0, 16.4]) {
          dot(x, 10, 1.55);
        }
      case ActionGlyph.filters:
        for (final (y, x) in [(4.5, 12.5), (10.0, 7.0), (15.5, 12.5)]) {
          line(2.5, y, x - 2, y);
          line(x + 2, y, 17.5, y);
          canvas.drawCircle(Offset(x, y), 1.9, pen);
        }
      case ActionGlyph.grid:
        for (final x in [2.6, 11.6]) {
          for (final y in [2.6, 11.6]) {
            rect(x, y, 5.8, 5.8, 1.5);
          }
        }
      case ActionGlyph.layers:
        path(
          Path()
            ..moveTo(2, 7)
            ..lineTo(10, 2.5)
            ..lineTo(18, 7)
            ..lineTo(10, 11.5)
            ..close()
            ..moveTo(2, 10.3)
            ..lineTo(10, 14.7)
            ..lineTo(18, 10.3)
            ..moveTo(2, 13.5)
            ..lineTo(10, 17.9)
            ..lineTo(18, 13.5),
        );
      case ActionGlyph.calendar:
        rect(2.8, 4.1, 14.4, 13.4, 2.6);
        line(6.4, 2.2, 6.4, 6);
        line(13.6, 2.2, 13.6, 6);
        line(3, 8.5, 17, 8.5);
        for (final x in [6.5, 10.0, 13.5]) {
          dot(x, 12.5, 1);
        }
      case ActionGlyph.close:
        line(4, 4, 16, 16);
        line(4, 16, 16, 4);
    }
  }

  @override
  bool shouldRepaint(_ActionPainter old) =>
      old.glyph != glyph || old.color != color;
}
