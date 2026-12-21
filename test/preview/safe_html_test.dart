import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/features/preview/safe_html.dart';
import 'package:luma_agent/style.dart';
import 'package:material_ui/material_ui.dart';

Widget _screen(String source, {bool dark = false, double scale = 1}) =>
    MaterialApp(
      theme: design(dark: dark),
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: SafeHtml(source: source),
        ),
      ),
    );

Finder _text(String text) => find.text(text, findRichText: true);

class _BlockedNetwork extends HttpOverrides {
  int attempts = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    attempts++;
    throw StateError('HTML preview attempted to create an HTTP client');
  }
}

void main() {
  testWidgets('static HTML keeps text but does not load even inline images', (
    w,
  ) async {
    const source = '''
      <h1>您好</h1>
      <img src="data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==">
    ''';
    await w.pumpWidget(_screen(source));
    expect(_text('您好'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('resources, forms, subpages and scripts do not render', (
    w,
  ) async {
    final previous = HttpOverrides.current;
    final network = _BlockedNetwork();
    HttpOverrides.global = network;
    addTearDown(() => HttpOverrides.global = previous);
    await w.pumpWidget(
      _screen('''
      <meta http-equiv="refresh" content="0; url=https://example.org">
      <link rel="stylesheet" href="file:///demo">
      <style>
        @import url(https://example.org/theme.css);
        @font-face { font-family: demo; src: url(file:///demo); }
        p { background-image: url(http://127.0.0.1/a); position: fixed; }
      </style>
      <body onload="blocked()">
        <p style="background:url(https://example.org/a)">正文</p>
        <p>&lt;img src=x&gt;</p>
        <img src="http://127.0.0.1/a"><img src="https://example.org/a">
        <img src="asset:asset.png"><img src="file:///demo">
        <svg><image href="file:///demo"/><text>blocked</text></svg>
        <video poster="https://example.org/a">blocked</video>
        <form action="https://example.org"><input><button>blocked</button></form>
        <iframe src="https://example.org">blocked</iframe>
        <object data="file:///demo">blocked</object><script>blocked()</script>
      </body>
    '''),
    );
    await w.pumpAndSettle();
    expect(network.attempts, 0);
    expect(_text('正文'), findsOneWidget);
    expect(_text('<img src=x>'), findsOneWidget);
    expect(find.textContaining('blocked', findRichText: true), findsNothing);
    expect(find.byType(EditableText), findsNothing);
    expect(find.byType(Image), findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox &&
            widget.decoration is BoxDecoration &&
            (widget.decoration as BoxDecoration).image != null,
      ),
      findsNothing,
    );
  });

  testWidgets('only validated HTTPS links prompt for confirmation', (w) async {
    await w.pumpWidget(
      _screen('''
      <base href="https://example.org">
      <p><a href="javascript:void(0)">脚本</a></p>
      <p><a href="file:///demo">文件</a></p>
      <p><a href="//example.org/a">相对地址</a></p>
      <p><a href="https://me@example.org">身份信息</a></p>
      <p><a download href="https://example.org/a">下载</a></p>
      <p><a href="https://example.org/a?x=1&amp;y=2">来源</a></p>
    '''),
    );
    Future<void> tapWord(String label) async {
      // A paragraph spans the panel width. Tap inside the first glyph.
      await w.tapAt(w.getTopLeft(_text(label)) + const Offset(8, 12));
      await w.pumpAndSettle();
    }

    for (final label in ['脚本', '文件', '相对地址', '身份信息', '下载']) {
      await tapWord(label);
      expect(find.byType(AlertDialog), findsNothing);
    }
    await tapWord('来源');
    expect(find.text('https://example.org/a?x=1&y=2'), findsOneWidget);
    await w.tap(find.text('取消'));
    await w.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await w.pumpWidget(
      _screen('<p><a href="https://example.org/b">来源</a></p>'),
    );
    await tapWord('来源');
    expect(find.text('https://example.org/b'), findsOneWidget);
    expect(find.text('https://example.org/a?x=1&y=2'), findsNothing);
    await w.tap(find.text('取消'));
    await w.pumpAndSettle();
  });

  testWidgets('simple CSS, selectable text and table cells survive filtering', (
    w,
  ) async {
    await w.pumpWidget(
      _screen('''
      <style>
        .lead { color: #123456; }
        #topic { color: #883366; }
        h1, p { color: red; }
      </style>
      <h1 id="topic" class="lead">标题</h1>
      <p class="lead" style="color:url(http://127.0.0.1/a);font-size:999px">摘要</p>
      <p class="lead" style="color:#008855;font-size:18px;font-weight:700">内容</p>
      <p>标签颜色</p>
      <table><tr><th>项目</th><td>数据</td></tr></table>
    '''),
    );
    await w.pumpAndSettle();
    TextStyle style(String word) => w.widget<RichText>(_text(word)).text.style!;
    expect(style('标题').color, const Color(0xff883366));
    expect(style('摘要').color, const Color(0xff123456));
    expect(style('摘要').fontSize, 16);
    expect(style('内容').color, const Color(0xff008855));
    expect(style('内容').fontSize, 18);
    expect(style('内容').fontWeight, FontWeight.w700);
    expect(style('标签颜色').color, const Color(0xffff0000));
    expect(_text('项目'), findsOneWidget);
    expect(_text('数据'), findsOneWidget);
    expect(w.widget<RichText>(_text('内容')).selectionRegistrar, isNotNull);
  });

  testWidgets('script-only, oversized or deeply nested pages point to source', (
    w,
  ) async {
    for (final source in [
      '<script>blocked()</script>',
      '<p>${'文' * 150000}</p>',
      '${'<div>' * 80}深层${'</div>' * 80}',
    ]) {
      await w.pumpWidget(_screen(source));
      expect(find.textContaining('源码'), findsOneWidget);
    }
  });

  for (final size in [const Size(320, 580), const Size(812, 375)]) {
    testWidgets('large text scrolls inside the preview at $size', (w) async {
      w.view.devicePixelRatio = 1;
      w.view.physicalSize = size;
      addTearDown(w.view.resetPhysicalSize);
      addTearDown(w.view.resetDevicePixelRatio);
      final source =
          '''
        <h1>标题</h1>
        <table><tr><th>长标题</th><td>${'中文' * 16}</td></tr></table>
        <pre>${'代码' * 40}</pre>
        ${'<p>可滚动的正文</p>' * 20}
        <p>末段</p>
      ''';
      await w.pumpWidget(_screen(source, dark: true, scale: 2));
      await w.pumpAndSettle();
      final top = w.getTopLeft(_text('标题')).dy;
      final end = w.getTopLeft(_text('末段')).dy;
      expect(end, greaterThan(size.height));
      await w.drag(find.byType(SafeHtml), const Offset(0, -180));
      await w.pumpAndSettle();
      final scrolled = w.getTopLeft(_text('末段')).dy;
      expect(scrolled, lessThan(end));
      await w.pumpWidget(_screen(source, dark: true, scale: 2));
      await w.pumpAndSettle();
      expect(w.getTopLeft(_text('末段')).dy, scrolled);
      await w.pumpWidget(_screen('<h1>更新</h1>$source', dark: true, scale: 2));
      await w.pumpAndSettle();
      expect(w.getTopLeft(_text('更新')).dy, top);
      expect(w.takeException(), isNull);
    });
  }
}
