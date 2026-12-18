import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/services/mcp/mcp_server.dart';

void main() {
  test('MCP forbids overriding destination, transport and credentials', () {
    for (final headers in [
      {'hOST': 'other.test'},
      {'Authorization': 'alternate'},
      {'X-Custom': 'value\r\nInvalid: extra'},
      {'X-Tenant': 'a', 'x-tenant': 'b'},
      {'Mcp-Session-Id': 'other'},
      {'Content-Type': 'text/plain'},
    ]) {
      final server = McpServer(
        name: '日历',
        url: 'https://example.invalid/mcp',
        token: 'sample-token',
        headers: headers,
      );
      expect(
        server.validate,
        throwsFormatException,
        reason: headers.keys.first,
      );
    }
  });

  test('MCP rejects insecure or credential-bearing URLs', () {
    for (final url in [
      'http://service.example/mcp',
      'https://user@service.example/mcp',
      'https://service.example/mcp?key=sample',
      'https://service.example/mcp#key',
    ]) {
      expect(McpServer(name: '日历', url: url).validate, throwsFormatException);
    }
  });
}
