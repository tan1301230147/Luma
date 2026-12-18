import 'dart:convert';
import 'package:aimux/aimux.dart' show ModelMessage;
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/services/attachments/attachments.dart';
import 'package:luma_agent/services/attachments/aimux.dart';

void main() {
  test(
    'AIMux user message DTOs accept mixed Chat and Responses attachments',
    () {
      for (final responses in [true, false]) {
        final history = <Json>[
          {'role': 'user', 'content': '问题'},
          {'role': 'assistant', 'content': '回复'},
          {
            'role': 'user',
            'content': [
              {'type': responses ? 'input_text' : 'text', 'text': '请看'},
              attachmentPart(
                name: '图.jpeg',
                mimeType: 'image/jpeg',
                bytes: [1, 2, 3],
                responses: responses,
              ),
              attachmentPart(
                name: '页.pdf',
                mimeType: 'application/pdf',
                bytes: [4, 5],
                responses: responses,
              ),
            ],
          },
        ];
        final before = jsonEncode(history);
        final converted = aimuxMessages(history);
        final prompt = converted
            .map((message) => ModelMessage.fromJson(message).toJson())
            .toList();
        expect(prompt.take(2), history.take(2));
        expect(prompt.last['content'], [
          {'type': 'text', 'text': '请看'},
          {'type': 'image', 'mediaType': 'image/jpeg', 'image': 'AQID'},
          {
            'type': 'file',
            'mediaType': 'application/pdf',
            'filename': '页.pdf',
            'data': 'BAU=',
          },
        ]);
        expect(jsonEncode(history), before);
      }
    },
  );
  test('AIMux never receives remote image URLs or unknown content', () {
    for (final part in [
      {'type': 'input_image', 'image_url': 'https://example.test/demo.png'},
      {
        'type': 'input_image',
        'image_url': 'data:image/png;base64,https://example.test',
      },
      {'type': 'audio'},
    ]) {
      expect(
        () => aimuxMessages([
          {
            'role': 'user',
            'content': [part],
          },
        ]),
        throwsA(isA<AttachmentException>()),
      );
    }
  });
}
