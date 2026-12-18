import 'dart:convert';
import 'dart:isolate';
import '../../data.dart';
import 'store.dart';

export 'store.dart';

String? attachmentProblem(List<Json> attachments, Gateway gateway) {
  try {
    validateAttachments(attachments);
    for (final item in attachments) {
      if (item['kind'] == 'image' && !gateway.supportsImages) {
        return '当前模型未启用图片输入，请切换模型或移除图片';
      }
      if (item['kind'] == 'document' && !gateway.supportsFiles) {
        return '当前模型未启用文件输入，请切换模型或移除文档';
      }
      if (item['kind'] == 'document' &&
          item['mimeType'] != 'application/pdf' &&
          gateway.protocol != 'responses') {
        return '当前协议仅接受 PDF 文档，请转换为 PDF 或使用支持文件的 Responses 模型';
      }
    }
  } on AttachmentException catch (e) {
    return e.message;
  }
  return null;
}

Json _text(String text, bool responses) => {
  'type': responses ? 'input_text' : 'text',
  'text': text,
};

/// Shared by capability probes and actual requests. Do not persist these parts.
Json attachmentPart({
  required String name,
  required String mimeType,
  required List<int> bytes,
  required bool responses,
}) {
  if (mimeType.startsWith('text/')) {
    return _text('附件「$name」\n${utf8.decode(bytes)}', responses);
  }
  final data = 'data:$mimeType;base64,${base64Encode(bytes)}';
  if (mimeType.startsWith('image/')) {
    return responses
        ? {'type': 'input_image', 'image_url': data}
        : {
            'type': 'image_url',
            'image_url': {'url': data},
          };
  }
  final file = {'filename': name, 'file_data': data};
  return responses
      ? {'type': 'input_file', ...file}
      : {'type': 'file', 'file': file};
}

Future<Json> _encode(Json item, List<int> bytes, bool responses) async {
  Json encode() => attachmentPart(
    name: item['name'],
    mimeType: item['mimeType'],
    bytes: bytes,
    responses: responses,
  );
  return bytes.length > 256 * 1024 ? Isolate.run(encode) : encode();
}

Future<List<Json>> hydrateAttachments(
  String text,
  List<Json> attachments, {
  required Gateway gateway,
  AttachmentStore? store,
  bool Function()? cancelled,
}) async {
  final problem = attachmentProblem(attachments, gateway);
  if (problem != null) throw AttachmentException(problem);
  // Claude and Gemini adapters accept Responses parts as intermediate input.
  final responses = gateway.protocol != 'chat';
  final parts = [if (text.isNotEmpty) _text(text, responses)];
  for (final item in attachments) {
    checkAttachmentCancellation(cancelled);
    store ??= await AttachmentStore.open();
    final bytes = await store.read(item);
    checkAttachmentCancellation(cancelled);
    parts.add(await _encode(item, bytes, responses));
    checkAttachmentCancellation(cancelled);
  }
  return parts;
}

/// Hydrate only the history selected for this request, never the saved turns.
Future<List<Json>> hydrateAttachmentMessages(
  List<Json> messages, {
  required Gateway gateway,
  AttachmentStore? store,
  bool Function()? cancelled,
}) async {
  final prepared = <(Json, List<Json>)>[];
  var size = 0;
  for (final message in messages) {
    checkAttachmentCancellation(cancelled);
    final copy = {...message};
    final raw = copy.remove('attachments');
    if (raw == null) {
      prepared.add((copy, const []));
      continue;
    }
    if (raw is! List ||
        raw.any((item) => item is! Json) ||
        copy['role'] != 'user' ||
        copy['content'] is! String) {
      throw const AttachmentException('消息附件信息有误，请重新选择');
    }
    final attachments = List<Json>.from(raw);
    final problem = attachmentProblem(attachments, gateway);
    if (problem != null) throw AttachmentException(problem);
    for (final item in attachments) {
      size += item['size'] as int;
      if (size > 32 * 1024 * 1024) {
        throw const AttachmentException('本次请求含历史附件超过 32 MiB，请新建对话或缩短上下文');
      }
    }
    prepared.add((copy, attachments));
  }
  for (final (message, attachments) in prepared) {
    if (attachments.isEmpty) continue;
    store ??= await AttachmentStore.open();
    message['content'] = await hydrateAttachments(
      message['content'],
      attachments,
      gateway: gateway,
      store: store,
      cancelled: cancelled,
    );
  }
  return [for (final (message, _) in prepared) message];
}
