part of 'skills_page.dart';

class _ScriptTrial extends StatefulWidget {
  final LumaSkill skill;
  final String path;
  const _ScriptTrial(this.skill, this.path);
  @override
  State<_ScriptTrial> createState() => _TrialState();
}

class _TrialState extends State<_ScriptTrial> {
  final args = TextEditingController(), stdin = TextEditingController();
  bool running = false;
  String? result;
  @override
  void dispose() {
    args.dispose();
    stdin.dispose();
    super.dispose();
  }

  Future<void> run() async {
    FocusScope.of(context).unfocus();
    setState(() {
      running = true;
      result = null;
    });
    try {
      final values = args.text.isEmpty ? <String>[] : args.text.split('\n');
      final output = await runSkillScript(
        widget.skill,
        widget.path,
        values,
        stdin.text,
      );
      result = output.isEmpty ? '脚本已结束，没有标准输出' : output;
    } on Problem catch (e) {
      result = e.message;
    } catch (_) {
      result = '无法打开本地 Python，请检查安装包';
    } finally {
      if (mounted) setState(() => running = false);
    }
  }

  @override
  Widget build(BuildContext context) => ReadingPage('Python 脚本', [
    SelectableText(widget.path, style: context.strong),
    const SizedBox(height: 12),
    Text('在本机隔离运行，只读本技能和内置标准库。不会联网或发送结果。', style: context.small),
    const SizedBox(height: 16),
    TextField(
      controller: args,
      enabled: !running,
      minLines: 1,
      maxLines: 4,
      decoration: const InputDecoration(labelText: '参数（可选，每行一个）'),
    ),
    const SizedBox(height: 12),
    TextField(
      controller: stdin,
      enabled: !running,
      minLines: 1,
      maxLines: 5,
      decoration: const InputDecoration(labelText: '标准输入（可选）'),
    ),
    const SizedBox(height: 12),
    prism.FilledButton.icon(
      onPressed: running ? null : run,
      icon: const Icon(Icons.play_arrow_rounded),
      label: Text(running ? '运行中…' : '本地试运行'),
    ),
    if (result != null) ...[
      const SizedBox(height: 16),
      Semantics(liveRegion: true, child: SelectableText(result!)),
    ],
    const SizedBox(height: 20),
    Text('源码', style: context.strong),
    const SizedBox(height: 8),
    SelectableText(
      widget.skill.scripts[widget.path]!,
      style: const TextStyle(fontFamily: 'monospace', height: 1.5),
    ),
  ]);
}
