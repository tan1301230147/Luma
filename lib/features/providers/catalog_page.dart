import 'package:material_ui/material_ui.dart';
import '../../data.dart';
import '../../style.dart';

class CatalogPage extends StatefulWidget {
  final Map<String, ModelOptions> entries;
  final Set<String> existing;
  const CatalogPage(this.entries, this.existing, {super.key});
  @override
  State<CatalogPage> createState() => _CatalogPageState();
}

class _CatalogPageState extends State<CatalogPage> {
  final chosen = <String>{};
  String query = '';
  @override
  Widget build(BuildContext context) {
    final shown = widget.entries.keys
        .where((id) => id.toLowerCase().contains(query))
        .toList();
    final available = shown.where((id) => !widget.existing.contains(id));
    final all = available.every(chosen.contains);
    return Scaffold(
      appBar: AppBar(title: const Text('批量添加模型')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    decoration: const InputDecoration(
                      labelText: '搜索模型 ID',
                      prefixIcon: Icon(Icons.search_rounded),
                    ),
                    onChanged: (v) =>
                        setState(() => query = v.trim().toLowerCase()),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text('已添加的模型保留原设置', style: context.small),
                      ),
                      TextButton(
                        onPressed: available.isEmpty
                            ? null
                            : () => setState(() {
                                if (all) {
                                  chosen.removeAll(available);
                                } else {
                                  chosen.addAll(available);
                                }
                              }),
                        child: Text(
                          all && available.isNotEmpty ? '取消全选' : '全选结果',
                        ),
                      ),
                    ],
                  ),
                  Expanded(
                    child: shown.isEmpty
                        ? const Center(child: Text('未找到匹配的模型'))
                        : ListView.builder(
                            itemCount: shown.length,
                            itemBuilder: (context, i) {
                              final id = shown[i];
                              final added = widget.existing.contains(id);
                              final meta = widget.entries[id]!;
                              final info = [
                                if (added) '已添加',
                                if (meta.maxContext != null)
                                  '窗口 ${meta.maxContext}',
                                if (meta.supportsImages == true) '图片',
                                if (meta.supportsFiles == true) '文件',
                              ];
                              return CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                value: added || chosen.contains(id),
                                title: Text(id),
                                subtitle: info.isEmpty
                                    ? null
                                    : Text(
                                        info.join(' · '),
                                        style: context.small,
                                      ),
                                onChanged: added
                                    ? null
                                    : (v) => setState(() {
                                        if (v == true) {
                                          chosen.add(id);
                                        } else {
                                          chosen.remove(id);
                                        }
                                      }),
                              );
                            },
                          ),
                  ),
                  if (MediaQuery.viewInsetsOf(context).bottom == 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: FilledButton(
                        onPressed: chosen.isEmpty
                            ? null
                            : () =>
                                  Navigator.pop(context, <String, ModelOptions>{
                                    for (final id in chosen)
                                      id: widget.entries[id]!,
                                  }),
                        child: Text('添加所选模型（${chosen.length}）'),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
