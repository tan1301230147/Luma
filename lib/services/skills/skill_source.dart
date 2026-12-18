import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'skill_package.dart';
import 'skill_store.dart';

const _invalid = FormatException('请使用不含账号、查询参数或片段的公网 HTTPS 地址');

Uri _https(String value) {
  final url = Uri.tryParse(value);
  if (url == null ||
      url.scheme != 'https' ||
      url.host.isEmpty ||
      url.userInfo.isNotEmpty ||
      url.hasQuery ||
      url.hasFragment ||
      !RegExp(
        r'^[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z][a-z0-9-]*$',
      ).hasMatch(url.host) ||
      url.host.endsWith('.local') ||
      url.host.endsWith('.localhost') ||
      value.contains(RegExp(r'[\x00-\x20\\]')) ||
      value.contains(
        RegExp(r'/(?:\.|%2e){1,2}(?:/|$)', caseSensitive: false),
      ) ||
      value.length > 2048 ||
      url.port < 1 ||
      url.port > 65535) {
    throw _invalid;
  }
  return url;
}

/// The request URL is separate from the original source shown for review.
class SkillSource {
  const SkillSource._(
    this.source,
    this.url,
    this.mirror,
    this.folder,
    this.github,
  );

  final String source, mirror, folder;
  final Uri url;
  final bool github;

  factory SkillSource.parse(
    String input, {
    String prefix = '',
    String branch = '',
    String folder = '',
  }) {
    var source = input.trim();
    if (source.isEmpty) throw _invalid;
    final embedded = source.indexOf('https://github.com/', 1);
    if (embedded > 0) {
      if (prefix.trim().isNotEmpty || source[embedded - 1] != '/') {
        throw const FormatException('加速地址已包含前缀，请勿重复填写');
      }
      prefix = source.substring(0, embedded);
      source = source.substring(embedded);
    }
    final uri = _https(source);
    prefix = prefix.trim();
    branch = branch.trim();
    folder = folder.trim();
    if (uri.host != 'github.com' || uri.port != 443) {
      if (prefix.isNotEmpty || branch.isNotEmpty || folder.isNotEmpty) {
        throw const FormatException('仅 GitHub 仓库支持分支、子目录与加速前缀');
      }
      final address = source.endsWith('/') ? '${source}SKILL.md' : source;
      return SkillSource._(source, _https(address), '', '', false);
    }
    final parts = uri.pathSegments.toList();
    if (parts.isNotEmpty && parts.last.isEmpty) parts.removeLast();
    if (parts.length < 2 ||
        !parts.take(2).every((s) => RegExp(r'^[a-zA-Z0-9_.-]+$').hasMatch(s))) {
      throw const FormatException('请填写完整的 GitHub 仓库地址');
    }
    final repo = parts[1].replaceFirst(RegExp(r'\.git$'), '');
    if (repo.isEmpty) throw _invalid;
    final base = 'https://github.com/${parts[0]}/$repo';
    final mirror = prefix.isEmpty
        ? ''
        : '${_https(prefix).toString().replaceFirst(RegExp(r'/+$'), '')}/';
    if (parts.length > 2 && ['tree', 'blob'].contains(parts[2])) {
      if (parts.length < 4) throw const FormatException('GitHub 地址缺少分支名称');
      if (branch.isEmpty) branch = parts[3];
      final path = parts.skip(4).toList();
      if (parts[2] == 'blob' && path.isNotEmpty && path.last == 'SKILL.md') {
        path.removeLast();
      }
      if (folder.isEmpty) folder = path.join('/');
    } else if (parts.length != 2) {
      if (parts[2] == 'archive' && uri.path.endsWith('.zip')) {
        if (branch.isNotEmpty) throw const FormatException('仓库压缩包地址已包含分支');
        if (folder.isNotEmpty) checkedSkillPath(folder);
        return SkillSource._(
          source,
          _https('$mirror$source'),
          mirror,
          folder,
          true,
        );
      }
      throw const FormatException('请使用 GitHub 仓库、子目录或 SKILL.md 地址');
    }
    if (folder.isNotEmpty) checkedSkillPath(folder);
    if (branch.isNotEmpty) checkedSkillPath(branch);
    final ref = branch.isEmpty
        ? 'HEAD'
        : 'refs/heads/${branch.split('/').map(Uri.encodeComponent).join('/')}';
    final original = branch.isEmpty
        ? base
        : '$base/tree/${Uri.encodeComponent(branch)}';
    return SkillSource._(
      original,
      _https('$mirror$base/archive/$ref.zip'),
      mirror,
      folder,
      true,
    );
  }

  Future<List<LumaSkill>> preview() async {
    final bytes = await _download(url);
    return Isolate.run(
      () => SkillPackage(
        source,
        mirror: mirror,
        subdirectory: folder,
      ).fromBytes(bytes, github: github),
    );
  }
}

bool isPublicSkillAddress(InternetAddress ip) {
  final b = ip.rawAddress;
  if (ip.isLoopback || ip.isLinkLocal || ip.isMulticast) return false;
  if (b.length == 16) {
    return (b[0] & 0xe0) == 0x20 &&
        !(b[0] == 0x20 &&
            (b[1] == 0x02 ||
                b[1] == 1 && (b[2] == 0 || b[2] == 0x0d && b[3] == 0xb8)));
  }
  return b[0] != 0 &&
      b[0] != 10 &&
      b[0] < 224 &&
      !(b[0] == 100 && b[1] >= 64 && b[1] <= 127) &&
      !(b[0] == 172 && b[1] >= 16 && b[1] <= 31) &&
      !(b[0] == 192 &&
          (b[1] == 168 || b[1] == 0 || b[1] == 88 && b[2] == 99)) &&
      !(b[0] == 198 &&
          (b[1] == 18 || b[1] == 19 || b[1] == 51 && b[2] == 100)) &&
      !(b[0] == 203 && b[1] == 0 && b[2] == 113);
}

Uri skillRedirect(Uri current, String location) {
  final next = _https(current.resolve(location).toString());
  if (next.origin == current.origin ||
      current.origin == 'https://github.com' &&
          next.origin == 'https://codeload.github.com') {
    return next;
  }
  throw const FormatException('下载地址跳转到其他站点，请核对并直接填写最终地址');
}

Future<Uint8List> _download(Uri url) async {
  final client = HttpClient()
    ..findProxy = ((_) => 'DIRECT')
    ..connectionTimeout = const Duration(seconds: 8)
    ..connectionFactory = (uri, _, _) async {
      // Pin the socket to the validated DNS result. The certificate is checked
      // against the original hostname even when connecting by IP address.
      final ips = await InternetAddress.lookup(
        uri.host,
      ).timeout(const Duration(seconds: 6));
      if (ips.isEmpty || !ips.every(isPublicSkillAddress)) throw _invalid;
      final address = ips.firstWhere(
        (ip) => ip.type == InternetAddressType.IPv4,
        orElse: () => ips.first,
      );
      final task = await Socket.startConnect(address, uri.port);
      return ConnectionTask.fromSocket(
        task.socket.then(
          (socket) => SecureSocket.secure(socket, host: uri.host),
        ),
        task.cancel,
      );
    };
  Future<Uint8List> fetch() async {
    for (var i = 0; i <= 3; i++) {
      final request = await client.getUrl(url);
      request.followRedirects = false;
      final response = await request.close();
      if (response.isRedirect) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (location == null) throw _invalid;
        url = skillRedirect(url, location);
        await response.listen((_) {}).cancel();
        continue;
      }
      if (response.statusCode != 200) {
        throw const FormatException('无法获取技能，请核对地址、分支与公开访问权限');
      }
      if (response.contentLength > maxSkillDownload) {
        throw const FormatException('下载内容超过 12 MB，请改用本地目录');
      }
      return readSkillBytes(response, maxSkillDownload);
    }
    throw const FormatException('下载地址重定向过多，请使用最终地址');
  }

  try {
    return await fetch().timeout(const Duration(seconds: 30));
  } finally {
    client.close(force: true);
  }
}
