import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'data.dart';
import 'file_vault.dart';
import 'style.dart';

class ConfigPage extends StatelessWidget {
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
  Future<void> load(BuildContext context) async {
    try {
      final raw = useFilePicker
          ? await Vault.channel.invokeMethod<String>('importConfig')
          : await (vault as FileVault).file('gateway').readAsString();
      if (raw == null || !context.mounted) return;
      final book = parseConfig(jsonDecode(raw));
      if (!await confirm(
        context,
        '应用配置？',
        '将载入 ${book.items.length} 个供应商，当前供应商切换到 ${Uri.parse(book.active.url).authority}。请确认文件来源和所有供应商地址可信。',
        '应用',
      )) {
        return;
      }
      await commit(book);
      if (context.mounted && identical(book, read())) toast(context, '配置已载入');
    } catch (_) {
      if (context.mounted) toast(context, '无法读取配置，请检查 JSON 格式、模型与供应商地址');
    }
  }

  Future<void> export(BuildContext context) async {
    try {
      final ok = await Vault.channel.invokeMethod<bool>('exportConfig', {
        'json': const JsonEncoder.withIndent('  ').convert(read().toJson()),
      });
      if (ok == true && context.mounted) toast(context, '已导出配置');
    } catch (_) {
      if (context.mounted) toast(context, '导出失败');
    }
  }

  @override
  Widget build(BuildContext context) => ReadingPage('配置文件', [
    const SizedBox(height: 18),
    Text('config.json', style: context.strong.copyWith(fontSize: 20)),
    const SizedBox(height: 12),
    Text(
      useFilePicker
          ? '先导出配置，用文本编辑器修改后再导入。'
          : '用文本编辑器修改下方文件，保存后点「重新加载」或重启 Luma。',
      style: const TextStyle(height: 1.6),
    ),
    if (!useFilePicker && vault is FileVault) ...[
      const SizedBox(height: 12),
      SelectableText((vault as FileVault).file('gateway').path),
    ],
    const SizedBox(height: 16),
    const Text('文件包含明文 API Key，请勿分享或提交到 Git。', style: TextStyle(height: 1.6)),
    const SizedBox(height: 24),
    FilledButton.icon(
      onPressed: () => load(context),
      icon: Icon(
        useFilePicker ? Icons.file_upload_outlined : Icons.refresh_rounded,
      ),
      label: Text(useFilePicker ? '导入配置' : '重新加载'),
    ),
    if (useFilePicker) ...[
      const SizedBox(height: 12),
      OutlinedButton.icon(
        onPressed: () => export(context),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 52),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(17),
          ),
        ),
        icon: const Icon(Icons.file_download_outlined),
        label: const Text('导出配置'),
      ),
    ],
  ]);
}
