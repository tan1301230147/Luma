import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'data.dart';
import 'features/settings/config_document.dart';
import 'features/settings/config_editor.dart';
import 'file_vault.dart';
import 'style.dart';

class ConfigPage extends StatefulWidget {
  final Book Function() read;
  final Future<void> Function(Book) commit;
  final Vault vault;
  final bool useFilePicker;
  const ConfigPage(
    this.read,
    this.commit,
    this.vault, {
    required this.useFilePicker,
    super.key,
  });

  @override
  State<ConfigPage> createState() => _ConfigPageState();
}

class _ConfigPageState extends State<ConfigPage> {
  static const previous = 'config_previous';
  bool busy = false;

  Future<bool> apply(
    BuildContext page,
    Book book, {
    bool restore = false,
  }) async {
    final accepted = await confirm(
      page,
      restore ? '恢复上次配置？' : '应用配置？',
      '将载入 ${book.items.length} 个供应商，当前供应商切换到 ${Uri.parse(book.active.url).authority}。请确认所有供应商地址可信。仅保留一份旧配置，包含明文密钥。',
      restore ? '恢复' : '应用',
    );
    if (!accepted || !page.mounted) return false;
    book = book.withoutLegacyPrompts();
    final current = widget.read().toJson();
    parseConfig(current);
    Json? prior;
    try {
      final raw = await widget.vault.read(previous);
      if (raw != null) prior = parseConfig(raw).toJson();
    } on FormatException {
      // A damaged recovery file can be replaced by the valid current book.
      // I/O failures still abort before touching the active configuration.
      prior = null;
    }
    await widget.vault.save(previous, current);
    try {
      await widget.commit(book);
      // A commit can report an error to the host without rethrowing.
      if (!identical(widget.read(), book)) throw StateError('配置未应用');
    } catch (_) {
      if (prior != null) await widget.vault.save(previous, prior);
      rethrow;
    }
    if (page.mounted) toast(page, restore ? '已恢复上次配置' : '配置已载入');
    return true;
  }

  Future<void> load({bool restore = false}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final Book book;
      if (restore) {
        final raw = await widget.vault.read(previous);
        if (!mounted) return;
        if (raw == null) return toast(context, '暂无可恢复的配置');
        book = parseConfig(raw);
      } else {
        final raw = widget.useFilePicker
            ? await _pickConfig()
            : await (widget.vault as FileVault).file('gateway').readAsString();
        if (raw == null) return;
        book = checkConfigText(raw);
      }
      if (mounted) await apply(context, book, restore: restore);
    } on ConfigIssue catch (issue) {
      if (mounted) toast(context, issue.message);
    } catch (_) {
      if (mounted) toast(context, '无法读取或保存配置，当前设置未更改');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<String?> _pickConfig() async {
    if (!Platform.isIOS) {
      return Vault.channel.invokeMethod<String>('importConfig');
    }
    final file = await FilePicker.pickFile(dialogTitle: '导入配置');
    if (file == null) return null;
    return readConfigStream(file.readAsByteStream());
  }

  Future<void> export() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final json = configEncoder.convert(widget.read().toJson());
      final ok = Platform.isIOS
          ? await FilePicker.saveFile(
                  fileName: 'config.json',
                  mimeType: 'application/json',
                  bytes: utf8.encode(json),
                ) !=
                null
          : await Vault.channel.invokeMethod<bool>('exportConfig', {
              'json': json,
            });
      if (ok == true && mounted) toast(context, '已导出配置');
    } catch (_) {
      if (mounted) toast(context, '导出失败');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final picker = widget.useFilePicker;
    return PopScope(
      canPop: !busy,
      child: ReadingPage('配置文件', [
        Text('config.json', style: context.strong.copyWith(fontSize: 20)),
        const SizedBox(height: 12),
        Text('当前配置与上次配置均包含明文 API Key。请勿分享或提交到 Git。', style: context.small),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: busy
              ? null
              : () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ConfigEditor(widget.read(), apply),
                  ),
                ),
          icon: const Icon(Icons.edit_note_rounded),
          label: const Text('编辑 JSON'),
        ),
        const SizedBox(height: 16),
        Group([
          LumaRow(
            leading: Icon(
              picker ? Icons.file_upload_outlined : Icons.refresh_rounded,
              size: 20,
            ),
            title: Text(picker ? '导入配置' : '重新加载'),
            onTap: busy ? null : () => load(),
          ),
          if (picker) ...[
            const LumaRowDivider(leadingWidth: 20),
            LumaRow(
              leading: const Icon(Icons.file_download_outlined, size: 20),
              title: const Text('导出配置'),
              subtitle: Text('仅导出供应商与模型设置', style: context.small),
              onTap: busy ? null : export,
            ),
          ],
          const LumaRowDivider(leadingWidth: 20),
          LumaRow(
            leading: const Icon(Icons.restore_rounded, size: 20),
            title: const Text('恢复上次配置'),
            subtitle: Text('恢复编辑或载入前的设置，不影响对话', style: context.small),
            onTap: busy ? null : () => load(restore: true),
          ),
        ]),
        if (!picker && widget.vault is FileVault) ...[
          const SizedBox(height: 20),
          Text('用文本编辑器修改后，点「重新加载」。', style: context.small),
          const SizedBox(height: 8),
          SelectableText((widget.vault as FileVault).file('gateway').path),
        ],
      ]),
    );
  }
}
