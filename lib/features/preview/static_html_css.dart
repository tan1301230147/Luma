part of 'safe_html.dart';

// Match tag, class and id rules in order of increasing specificity. More
// complex selectors and all directives (imports, fonts, media, etc.) are inert.
class _StaticStyles {
  final _tags = <String, Map<String, String>>{};
  final _classes = <(String, Map<String, String>)>[];
  final _ids = <String, Map<String, String>>{};

  void addSheet(String text) {
    for (final rule in css.parse(text).topLevels.whereType<ast.RuleSet>()) {
      final declarations = _declarations(rule);
      if (declarations.isEmpty) continue;
      for (final selector
          in rule.selectorGroup?.selectors ?? const <ast.Selector>[]) {
        if (selector.length != 1) continue;
        final target = selector.simpleSelectorSequences.single.simpleSelector;
        switch (target) {
          case ast.ElementSelector() when !target.isWildcard && !target.isThis:
            (_tags[target.name.toLowerCase()] ??= {}).addAll(declarations);
          case ast.ClassSelector():
            if (_classes.length >= 256) throw const FormatException();
            _classes.add((target.name, declarations));
          case ast.IdSelector():
            (_ids[target.name] ??= {}).addAll(declarations);
        }
      }
    }
  }

  String forElement(dom.Element element) {
    final style = <String, String>{...?_tags[element.localName]};
    if (_classes.isNotEmpty && element.className.isNotEmpty) {
      final names = element.classes.toSet();
      for (final (name, declarations) in _classes) {
        if (names.contains(name)) style.addAll(declarations);
      }
    }
    if (_ids[element.id] case final rule?) style.addAll(rule);
    final inline = element.attributes['style'];
    if (inline != null && inline.isNotEmpty) {
      final nodes = css.parse('p{$inline}').topLevels;
      if (nodes case [ast.RuleSet rule]) style.addAll(_declarations(rule));
    }
    return style.entries.map((e) => '${e.key}:${e.value}').join(';');
  }
}

Map<String, String> _declarations(ast.RuleSet rule) {
  final out = <String, String>{};
  for (final declaration
      in rule.declarationGroup.declarations.whereType<ast.Declaration>()) {
    if (declaration.expression case ast.Expressions(
      expressions: [ast.LiteralTerm term],
    )) {
      final name = declaration.property.toLowerCase();
      final value = _value(name, term);
      if (value != null) {
        out[name == 'background' ? 'background-color' : name] = value;
      }
    }
  }
  return out;
}

final _hex = RegExp(r'^(?:[0-9a-f]{3}|[0-9a-f]{6})$');

// Emit a single checked literal per declaration. No URL, function, custom
// property, relative size multiplier or positioning can reach the layout.
String? _value(String name, ast.LiteralTerm term) {
  if (term.value is! ast.Identifier &&
      term is! ast.HexColorTerm &&
      term is! ast.NumberTerm &&
      term is! ast.LengthTerm) {
    return null;
  }
  final text = term.text.toLowerCase();
  switch (name) {
    case 'color' || 'background' || 'background-color':
      if (term is ast.HexColorTerm && _hex.hasMatch(text)) return '#$text';
    case 'font-size':
      if (term case ast.LengthTerm(
        value: num n,
      ) when term.unitToString() == 'px' && n >= 12 && n <= 36) {
        return '${n}px';
      }
    case 'font-weight':
      if (term case ast.NumberTerm(
        value: int n,
      ) when n >= 100 && n <= 900 && n % 100 == 0) {
        return n.toString();
      }
      if (text == 'bold' || text == 'normal') return text;
    case 'font-style':
      if (text == 'italic' || text == 'normal') return text;
    case 'text-align':
      if (const {
        'left',
        'center',
        'right',
        'justify',
        'start',
        'end',
      }.contains(text)) {
        return text;
      }
    case 'text-decoration':
      if (text == 'underline' || text == 'line-through') return text;
  }
  return null;
}
