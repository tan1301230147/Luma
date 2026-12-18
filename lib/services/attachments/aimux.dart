import 'package:aimux/aimux.dart' as sdk;
import '../../data.dart';
import 'store.dart';

/// Only convert user parts. Assistant/tool continuations already use AIMux's
/// representation and must keep their original call ids and provider options.
List<Json> aimuxMessages(List<Json> history) => [
  for (final message in history)
    if (message case {'role': 'user', 'content': final List parts})
      {
        ...message,
        'content': [for (final part in parts) _part(part)],
      }
    else
      message,
];

const _invalid = AttachmentException('附件格式无效，请重新添加');

Json _part(Object? part) => switch (part) {
  {'type': 'input_text' || 'text', 'text': final String text} =>
    sdk.UserContentPartText(text: text).toJson(),
  {'type': 'input_image', 'image_url': final String url} => _binary(url),
  {'type': 'image_url', 'image_url': {'url': final String url}} => _binary(url),
  {
    'type': 'input_file',
    'filename': final String name,
    'file_data': final String data,
  } =>
    _binary(data, name: name),
  {
    'type': 'file',
    'file': {'filename': final String name, 'file_data': final String data},
  } =>
    _binary(data, name: name),
  _ => throw _invalid,
};

final _prefix = RegExp(r'^data:([a-z0-9.+-]+/[a-z0-9.+-]+);base64,');
final _base64 = RegExp(r'^[a-zA-Z0-9+/]+={0,2}$');

Json _binary(String url, {String? name}) {
  final match = _prefix.firstMatch(url);
  if (match == null) throw _invalid;
  final mime = match[1]!;
  final data = url.substring(match.end);
  // A plain URL in an AIMux file part may trigger a remote download.
  if (data.length % 4 != 0 || !_base64.hasMatch(data)) throw _invalid;
  if (name == null) {
    if (!mime.startsWith('image/')) throw _invalid;
    return sdk.UserContentPartImage(image: data, mediaType: mime).toJson();
  }
  if (!mime.startsWith('application/')) throw _invalid;
  return sdk.UserContentPartFile(
    data: sdk.FilePartDataBranchText(data),
    filename: name,
    mediaType: mime,
  ).toJson();
}
