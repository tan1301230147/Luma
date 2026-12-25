import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mermaid_core/mermaid_core.dart' as core;
import 'package:mermaid_flutter/mermaid_flutter.dart';

import '../../luma_icons.dart';
import '../../style.dart';

// The renderer is synchronous. Limit both the input and fan-out before it
// measures any text. Configuration, links and callbacks stay in source only.
final _directives = RegExp(
  r'%%\s*\{|^\s*---\s*$|(?:^|;)\s*(?:click|href|links?)\s|@\{[^}]*\bimg\s*:'
  r'|\bstroke-dasharray\s*:',
  caseSensitive: false,
  multiLine: true,
);
final _connections = RegExp(r'--|==|-\.-|~~|&|;');
final _explicitSizes = RegExp(
  r'^\s*(?:packet|block)(?:-beta)?\b',
  multiLine: true,
);
final _largeDimension = RegExp(r'\d{4,}');

String? _issue(String source) {
  if (source.length > 8192 ||
      '\n'.allMatches(source).length > 120 ||
      source.split('\n').any((line) => line.length > 512) ||
      _connections.allMatches(source).length > 120 ||
      '&'.allMatches(source).length > 12 ||
      (_explicitSizes.hasMatch(source) && _largeDimension.hasMatch(source))) {
    return '图表过大';
  }
  if (_directives.hasMatch(source)) return '不支持图表指令';
  return null;
}

/// Keep only the measured height when scrolled out of the chat or reader.
/// MermaidDiagram owns the scene cache for as long as it is visible.
class InlineDiagram extends StatefulWidget {
  final String source;
  final ValueChanged<String> onError;
  const InlineDiagram({super.key, required this.source, required this.onError});

  @override
  State<InlineDiagram> createState() => _InlineDiagramState();
}

class _InlineDiagramState extends State<InlineDiagram> {
  bool _visible = false;
  double _height = 152;

  void _visibility(bool visible, double height) {
    if (!mounted || visible == _visible) return;
    setState(() {
      _visible = visible;
      if (!visible) _height = height;
    });
  }

  @override
  Widget build(BuildContext context) => _WatchViewport(
    onChange: _visibility,
    child: _visible
        ? DiagramView(
            source: widget.source,
            expanded: false,
            onError: widget.onError,
          )
        : SizedBox(height: _height),
  );
}

class _WatchViewport extends SingleChildRenderObjectWidget {
  final void Function(bool, double) onChange;
  const _WatchViewport({required this.onChange, required super.child});

  @override
  _DiagramBox createRenderObject(BuildContext context) => _DiagramBox(onChange);

  @override
  void updateRenderObject(BuildContext context, _DiagramBox renderObject) {
    renderObject.onChange = onChange;
  }
}

class _DiagramBox extends RenderProxyBox {
  _DiagramBox(this.onChange);
  void Function(bool, double) onChange;
  VoidCallback? _cancel;
  bool _visible = false;

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    _cancel?.call();
    // A retained layer can move during scrolling without another paint.
    _cancel = context.addCompositionCallback((layer) {
      if (!attached || !layer.attached) return;
      final viewport = RenderAbstractViewport.maybeOf(this);
      final visible =
          viewport == null ||
          MatrixUtils.transformRect(
            getTransformTo(viewport),
            paintBounds,
          ).overlaps(viewport.paintBounds);
      if (_visible == visible) return;
      _visible = visible;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (attached) onChange(_visible, size.height);
      });
    });
  }

  @override
  void detach() {
    _cancel?.call();
    _cancel = null;
    super.detach();
  }
}

class DiagramView extends StatefulWidget {
  final String source;
  final bool expanded;
  final ValueChanged<String>? onError;
  const DiagramView({
    super.key,
    required this.source,
    required this.expanded,
    this.onError,
  });

  @override
  State<DiagramView> createState() => _DiagramViewState();
}

class _DiagramViewState extends State<DiagramView> {
  final _transform = TransformationController();
  late String? _error = _issue(widget.source);
  static const _maxScale = 16.0;

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(DiagramView old) {
    super.didUpdateWidget(old);
    if (old.source != widget.source) {
      _transform.value = Matrix4.identity();
      _error = _issue(widget.source);
    }
  }

  Widget _failure(String issue) {
    final source = widget.source;
    if (widget.onError != null || _error == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || source != widget.source) return;
        if (widget.onError case final callback?) {
          callback(issue);
        } else {
          setState(() => _error = issue);
        }
      });
      return const SizedBox.shrink();
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$issue，已显示源码', style: context.small),
          const SizedBox(height: 8),
          SelectableText(
            source,
            style: const TextStyle(fontFamily: 'monospace'),
          ),
        ],
      ),
    );
  }

  void _zoom(Size size, double factor) {
    final center = size.center(Offset.zero);
    final point = _transform.toScene(center);
    final scale = (_transform.value.getMaxScaleOnAxis() * factor).clamp(
      1.0,
      _maxScale,
    );
    final offset = center - point * scale;
    _transform.value = Matrix4.identity()
      ..translateByDouble(
        offset.dx.clamp(size.width * (1 - scale), 0.0),
        offset.dy.clamp(size.height * (1 - scale), 0.0),
        0,
        1,
      )
      ..scaleByDouble(scale, scale, scale, 1);
  }

  @override
  Widget build(BuildContext context) {
    if (_error case final issue?) return _failure(issue);
    final theme = context.dark
        ? MermaidTheme.darkTheme
        : MermaidTheme.defaultTheme;
    final node = core.Color(context.mist.toARGB32());
    final accent = core.Color(context.accent.toARGB32());
    final text = core.Color(context.ink.toARGB32());
    final surface = core.Color(context.card.toARGB32());
    final diagram = FittedBox(
      fit: widget.expanded ? BoxFit.contain : BoxFit.scaleDown,
      child: MermaidDiagram(
        source: widget.source,
        theme: theme.copyWith(
          primaryColor: node,
          mainBkg: node,
          primaryBorderColor: accent,
          nodeBorder: accent,
          background: surface,
          edgeLabelBackground: surface,
          textColor: text,
          primaryTextColor: text,
          fontSize: MediaQuery.textScalerOf(context).scale(16),
        ),
        semanticNodes: true,
        keepLastGoodSceneOnError: false,
        errorBuilder: (_, _) => _failure('无法绘制此图表'),
      ),
    );
    if (!widget.expanded) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 520),
          child: diagram,
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        fit: StackFit.expand,
        children: [
          InteractiveViewer(
            transformationController: _transform,
            minScale: 1,
            maxScale: _maxScale,
            child: Padding(padding: const EdgeInsets.all(16), child: diagram),
          ),
          Positioned(
            bottom: 8,
            right: 8,
            child: Material(
              color: context.card,
              elevation: 2,
              borderRadius: BorderRadius.circular(24),
              child: Row(
                children: [
                  IconButton(
                    tooltip: '缩小图表',
                    onPressed: () => _zoom(constraints.biggest, 1 / 1.5),
                    icon: const Icon(LumaIcons.remove),
                  ),
                  IconButton(
                    tooltip: '复位图表',
                    onPressed: () => _transform.value = Matrix4.identity(),
                    icon: const Icon(LumaIcons.fit),
                  ),
                  IconButton(
                    tooltip: '放大图表',
                    onPressed: () => _zoom(constraints.biggest, 1.5),
                    icon: const Icon(LumaIcons.add),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
