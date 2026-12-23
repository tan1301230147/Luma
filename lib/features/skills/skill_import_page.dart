part of 'skills_page.dart';

Future<void> _openImport(
  BuildContext context,
  SkillStore store, [
  LumaSkill? previous,
]) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (_) => _SkillImportPage(store: store, previous: previous),
  ),
);

class _SkillImportPage extends StatefulWidget {
  const _SkillImportPage({required this.store, this.previous});
  final SkillStore store;
  final LumaSkill? previous;
  @override
  State<_SkillImportPage> createState() => _SkillImportState();
}

class _SkillImportState extends State<_SkillImportPage> {
  late final old = widget.previous;
  late final remote = old?.source.startsWith('https://') == true;
  late final address = TextEditingController(text: remote ? old!.source : '');
  late final prefix = TextEditingController(text: old?.mirror);
  late final folder = TextEditingController(
    text: remote && old!.source.startsWith('https://github.com/')
        ? old!.folder
        : '',
  );
  final branch = TextEditingController();
  final form = GlobalKey<FormState>();
  bool busy = false;
  String? error;

  @override
  void dispose() {
    for (final c in [address, prefix, folder, branch]) {
      c.dispose();
    }
    super.dispose();
  }

  SkillSource _source() => SkillSource.parse(
    address.text,
    prefix: prefix.text,
    branch: branch.text,
    folder: folder.text,
  );

  Future<void> _preview(Future<List<LumaSkill>?> Function() get) async {
    if (busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await get();
      if (!mounted || result == null) return;
      final choices = result
          .where((s) => old == null || old!.name == s.name)
          .toList();
      if (choices.isEmpty) throw const FormatException('未找到同名技能，请检查更新来源');
      final skill = choices.length == 1
          ? choices.first
          : await panel<LumaSkill>(
              context,
              ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                itemCount: choices.length + 1,
                itemBuilder: (ctx, i) {
                  if (i == 0) {
                    return Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        '选择要预览的技能',
                        style: context.strong.copyWith(fontSize: 18),
                      ),
                    );
                  }
                  final s = choices[i - 1];
                  return LumaRow(
                    title: Text(s.name, style: context.strong),
                    subtitle: Text(
                      s.folder.isEmpty ? s.description : s.folder,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.pop(ctx, s),
                  );
                },
              ),
            );
      if (skill == null || !mounted) return;
      final accepted = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => _SkillDetailPage(
            store: widget.store,
            skill: skill,
            previous: old,
          ),
        ),
      );
      if (accepted == true && mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(
          () => error = switch (e) {
            FormatException() => e.message,
            TimeoutException() => '下载超时，请检查网络或改用本地导入',
            PlatformException() ||
            FileSystemException() => '目录或文件不可读取，请确认访问权限和文件大小',
            _ => '无法读取技能，请检查来源或稍后重试',
          },
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<List<LumaSkill>?> _directory() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      final files = await Vault.channel.invokeMapMethod<String, Uint8List>(
        'selectSkillFolder',
      );
      if (files == null) return null;
      if (files.length <= 4 && files.values.every((e) => e.length <= 8192)) {
        return SkillPackage('本机目录').fromFiles(files);
      }
      return Isolate.run(() => SkillPackage('本机目录').fromFiles(files));
    }
    final picked = await FilePicker.pickDirectory();
    if (picked == null) return null;
    final directory = Directory.fromUri(picked);
    return SkillPackage(
      '本机目录 · ${p.basename(directory.path)}',
    ).fromDirectory(directory);
  }

  Future<List<LumaSkill>?> _file() async {
    final selected = await FilePicker.pickFile(
      dialogTitle: '选择 SKILL.md 或 ZIP',
    );
    if (selected == null) return null;
    final name = selected.name;
    if (name != 'SKILL.md' && !name.toLowerCase().endsWith('.zip')) {
      throw const FormatException('请选择 SKILL.md 或 ZIP 文件');
    }
    final bytes = await readSkillBytes(
      selected.readAsByteStream(),
      maxSkillDownload,
    );
    return Isolate.run(() => SkillPackage('本机文件 · $name').fromBytes(bytes));
  }

  @override
  Widget build(BuildContext context) {
    Widget option(TextEditingController c, String label, String hint) =>
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: TextFormField(
            controller: c,
            enabled: !busy,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(labelText: label, hintText: hint),
          ),
        );
    return ReadingPage(old == null ? '导入技能' : '更新技能', [
      if (old != null)
        Text('选择同名技能更新 ${old!.name}。预览确认后才会替换原内容。', style: context.small),
      _heading(context, '从本机导入'),
      Group([
        LumaRow(
          leading: Icon(Icons.folder_open_rounded, color: context.accent),
          title: const Text('选择目录'),
          subtitle: const Text('包含 SKILL.md、参考资料和脚本'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: busy ? null : () => _preview(_directory),
        ),
        const Divider(height: 1, indent: 56),
        LumaRow(
          leading: Icon(Icons.upload_file_rounded, color: context.accent),
          title: const Text('选择文件'),
          subtitle: const Text('SKILL.md 或 ZIP 压缩包'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: busy ? null : () => _preview(_file),
        ),
      ]),
      _heading(context, '从网络导入'),
      Text(
        '支持 GitHub 仓库、子目录和加速地址，也可填写公开的 HTTPS 文件链接。目录地址以 / 结尾。',
        style: context.small.copyWith(height: 1.5),
      ),
      const SizedBox(height: 12),
      Form(
        key: form,
        child: TextFormField(
          controller: address,
          enabled: !busy,
          keyboardType: TextInputType.url,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            labelText: '技能地址',
            hintText: 'https://github.com/owner/repo',
            errorMaxLines: 3,
          ),
          validator: (_) {
            try {
              _source();
              return null;
            } on FormatException catch (e) {
              return e.message;
            }
          },
        ),
      ),
      ExpansionTile(
        title: const Text('GitHub 选项'),
        initiallyExpanded: prefix.text.isNotEmpty || folder.text.isNotEmpty,
        tilePadding: const EdgeInsets.symmetric(horizontal: 4),
        childrenPadding: const EdgeInsets.only(bottom: 16),
        shape: const Border(),
        collapsedShape: const Border(),
        children: [
          option(branch, '分支（可选）', '留空使用默认分支'),
          option(folder, '子目录（可选）', 'skills/summary'),
          option(prefix, '可信加速前缀（可选）', 'https://mirror.example/'),
          const SizedBox(height: 8),
          Text('加速服务可以看到仓库地址并修改返回内容。仅使用你信任的服务。', style: context.small),
        ],
      ),
      if (error != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Semantics(
            liveRegion: true,
            child: Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ),
      if (busy)
        const LinearProgressIndicator(semanticsLabel: '正在读取技能')
      else
        prism.FilledButton(
          onPressed: () {
            if (form.currentState?.validate() != false) {
              _preview(() => _source().preview());
            }
          },
          child: const Text('预览网络技能'),
        ),
      const SizedBox(height: 12),
      Text(
        '目录和 ZIP 可包含 scripts/ 下的 Python 源码。导入时不运行脚本。下载或压缩包上限 12 MB。',
        style: context.small,
      ),
    ]);
  }
}
