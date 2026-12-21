import 'dart:convert';

import '../../data.dart';
import 'native/anthropic.dart';
import 'native/gemini.dart';

/// Estimate the definitions once, including schema keys, aliases, and any
/// protocol-specific hosted tools. AIMux still owns the actual wire request.
String toolBudgetPayload(Gateway g, List<Json> functions) {
  final body = <String, dynamic>{};
  final specs = [
    for (final fn in functions)
      {
        'name': fn['name'],
        'description': ?fn['description'],
        if (g.protocol == 'anthropic')
          'input_schema': fn['inputSchema']
        else
          'parameters': fn['inputSchema'],
      },
  ];
  switch (g.protocol) {
    case 'anthropic':
      body['tools'] = specs;
      applyAnthropicOptions(body, g, false);
    case 'gemini':
      if (specs.isNotEmpty) {
        body['tools'] = [
          {'functionDeclarations': specs},
        ];
      }
      applyGeminiOptions(body, g, false);
    default:
      if (specs.isNotEmpty) {
        body['tools'] = [
          for (final spec in specs)
            {
              'type': 'function',
              if (g.responses) ...spec else 'function': spec,
            },
        ];
      }
      g.applyOptions(body, test: false);
  }
  body.removeWhere(
    (key, _) => !const {
      'tools',
      'enable_search',
      'web_search_options',
      'toolConfig',
    }.contains(key),
  );
  return body.isEmpty ? '' : jsonEncode(body);
}
