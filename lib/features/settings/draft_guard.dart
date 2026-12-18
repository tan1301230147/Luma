import 'package:material_ui/material_ui.dart';

import '../../style.dart';

class DraftGuard extends StatelessWidget {
  final bool changed, busy;
  final Widget child;
  const DraftGuard({
    super.key,
    required this.changed,
    required this.busy,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !changed && !busy,
    onPopInvokedWithResult: (didPop, _) async {
      if (didPop || busy || !changed) return;
      final discard = await confirm(context, '放弃修改？', '尚未保存的修改将丢失。', '放弃');
      if (discard && context.mounted) Navigator.pop(context);
    },
    child: child,
  );
}
