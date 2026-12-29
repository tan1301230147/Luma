part of 'style.dart';

/// Keep the symbol compact without shrinking its enclosing button.
class CopyIcon extends Icon {
  const CopyIcon({super.key, super.color}) : super(LumaIcons.copy, size: 18);
}

class PrismChineseDelegate
    extends LocalizationsDelegate<prism.UiLocalizations> {
  const PrismChineseDelegate();
  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<prism.UiLocalizations> load(Locale locale) =>
      SynchronousFuture(_Chinese());
  @override
  bool shouldReload(PrismChineseDelegate old) => false;
}

class _Chinese implements prism.UiLocalizations {
  @override
  String get back => '返回';
  @override
  String get cancel => '取消';
  @override
  String get clearSearch => '清空搜索';
  @override
  String get close => '关闭';
  @override
  String get copy => '复制';
  @override
  String get cut => '剪切';
  @override
  String get dialog => '对话框';
  @override
  String get hidePassword => '隐藏密码';
  @override
  String get more => '更多';
  @override
  String get noSearchResults => '无搜索结果';
  @override
  String get paste => '粘贴';
  @override
  String get reset => '重置';
  @override
  String get select => '选择';
  @override
  String get search => '搜索';
  @override
  String get selectAll => '全选';
  @override
  String get showLess => '收起';
  @override
  String get showMore => '展开';
  @override
  String get showPassword => '显示密码';
  @override
  String get sort => '排序';
  @override
  String get submit => '提交';
}

prism.ThemeData prismDesign(ThemeData theme) {
  final c = theme.colorScheme;
  return prism.ThemeData(
    colorScheme:
        prism.ColorScheme.fromSeed(
          seedColor: c.primary,
          brightness: c.brightness,
        ).copyWith(
          primary: c.primary,
          onPrimary: c.onPrimary,
          primaryContainer: c.primaryContainer,
          surface: c.surface,
          onSurface: c.onSurface,
          onSurfaceVariant: c.onSurfaceVariant,
        ),
    scaffoldBackgroundColor: theme.scaffoldBackgroundColor,
  );
}

class LumaRow extends StatelessWidget {
  const LumaRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.selected = false,
    this.contentPadding,
  });
  final Widget title;
  final Widget? subtitle, leading, trailing;
  final VoidCallback? onTap;
  final bool selected;
  final EdgeInsetsGeometry? contentPadding;
  @override
  Widget build(BuildContext context) {
    final row = prism.ListRow(
      minHeight: 52,
      minVerticalPadding: 9,
      horizontalTitleGap: 12,
      padding: contentPadding ?? const EdgeInsets.symmetric(horizontal: 16),
      leading: leading,
      title: title,
      subtitle: subtitle,
      trailing: trailing,
    );
    if (onTap == null) return row;
    return prism.PressSurface(
      fill: selected ? context.mist : Colors.transparent,
      shape: const RoundedSuperellipseBorder(
        borderRadius: BorderRadius.all(Radius.circular(14)),
      ),
      onPressed: onTap,
      selected: selected,
      child: row,
    );
  }
}

/// Starts at the next LumaRow's title, including Prism's leading gap.
class LumaRowDivider extends StatelessWidget {
  const LumaRowDivider({super.key, this.leadingWidth = 0});

  final double leadingWidth;

  @override
  Widget build(BuildContext context) => Divider(
    height: 1,
    thickness: 0,
    indent:
        16 + (leadingWidth == 0 ? 0 : leadingWidth + prism.listLeadingTitleGap),
    endIndent: 16,
    color: context.line,
  );
}

class LumaSwitch extends StatelessWidget {
  const LumaSwitch({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;
  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
    child: prism.Switch(value: value, onChanged: onChanged),
  );
}

class LumaSwitchRow extends StatelessWidget {
  const LumaSwitchRow({
    super.key,
    required this.value,
    required this.onChanged,
    required this.title,
    this.secondary,
    this.subtitle,
    this.contentPadding,
  });
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget title;
  final Widget? secondary, subtitle;
  final EdgeInsetsGeometry? contentPadding;
  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: LumaRow(
      title: title,
      subtitle: subtitle,
      leading: secondary,
      contentPadding: contentPadding,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      trailing: LumaSwitch(value: value, onChanged: onChanged),
    ),
  );
}

/// 仅遮挡显示。Android 会把 obscureText 和关闭输入建议都映射为密码键盘。
class MaskedTextController extends TextEditingController {
  MaskedTextController({super.text});

  bool _hidden = true;
  bool get hidden => _hidden;
  set hidden(bool value) {
    if (_hidden == value) return;
    _hidden = value;
    notifyListeners();
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    // 与 Flutter 选区保持相同的 UTF-16 偏移，原文和组字范围留在控制器中。
    if (hidden) return TextSpan(style: style, text: '•' * text.length);
    return super.buildTextSpan(
      context: context,
      style: style,
      withComposing: withComposing,
    );
  }
}

class LumaField extends StatelessWidget {
  const LumaField({
    super.key,
    required this.controller,
    required this.decoration,
    this.focusNode,
    this.onChanged,
    this.enabled = true,
    this.readOnly = false,
    this.autocorrect = true,
    this.keyboardType,
    this.validator,
    this.autovalidateMode,
    this.textInputAction,
    this.minLines,
    this.maxLines = 1,
  });
  final TextEditingController controller;
  final InputDecoration decoration;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final bool enabled, readOnly, autocorrect;
  final TextInputType? keyboardType;
  final FormFieldValidator<String>? validator;
  final AutovalidateMode? autovalidateMode;
  final TextInputAction? textInputAction;
  final int? minLines, maxLines;
  @override
  Widget build(BuildContext context) {
    final label = decoration.labelText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (label != null)
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 6),
            child: Text(label, style: context.small),
          ),
        Semantics(
          label: label,
          child: prism.TextFormField(
            controller: controller,
            focusNode: focusNode,
            enabled: enabled,
            readOnly: readOnly,
            autocorrect: autocorrect,
            enableIMEPersonalizedLearning: controller is! MaskedTextController,
            keyboardType: keyboardType,
            textInputAction: textInputAction,
            validator: validator,
            autovalidateMode: autovalidateMode,
            minLines: minLines,
            maxLines: maxLines,
            onChanged: onChanged,
            contextMenuBuilder: editingToolbar,
            decoration: prism.InputDecoration(
              filled: true,
              fillColor: context.card,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 14,
              ),
              hintText: decoration.hintText,
              errorMaxLines: decoration.errorMaxLines,
              suffixText: decoration.suffixText,
              suffixIcon: decoration.suffixIcon,
            ),
          ),
        ),
      ],
    );
  }
}

class LumaSlider extends StatelessWidget {
  const LumaSlider({
    super.key,
    this.shape,
    required this.min,
    required this.max,
    required this.divisions,
    required this.value,
    required this.onChanged,
    this.onChangeEnd,
    required this.semanticFormatterCallback,
  });
  final prism.SliderShape? shape;
  final double min, max, value;
  final int divisions;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;
  final String Function(double) semanticFormatterCallback;
  @override
  Widget build(BuildContext context) => Semantics(
    value: semanticFormatterCallback(value),
    child: SizedBox(
      height: 48,
      child: prism.Slider(
        shape: shape,
        min: min,
        max: max,
        value: value,
        divisions: divisions,
        onChanged: onChanged,
        onChangeEnd: onChangeEnd,
      ),
    ),
  );
}

/// Confine backdrop sampling to the floating controls, away from long replies.
class LumaGlass extends StatelessWidget {
  const LumaGlass({
    super.key,
    required this.child,
    required this.radius,
    this.enabled = true,
  });
  final Widget child;
  final double radius;
  final bool enabled;
  @override
  Widget build(BuildContext context) {
    final corners = BorderRadius.circular(radius);
    final appearance = context.dependOnInheritedWidgetOfExactType<Appearance>();
    final glass =
        enabled &&
        prism.LiquidGlassScope.of(context) &&
        !MediaQuery.disableAnimationsOf(context) &&
        !MediaQuery.highContrastOf(context) &&
        !MediaQuery.accessibleNavigationOf(context) &&
        !(context.dark && (appearance?.look.black ?? false));
    final content = Material(type: MaterialType.transparency, child: child);
    if (!glass) {
      return Material(
        color: context.card,
        shape: RoundedSuperellipseBorder(
          borderRadius: corners,
          side: BorderSide(color: context.line),
        ),
        child: content,
      );
    }
    return prism.LiquidGlass(
      borderRadius: corners,
      style: prism.LiquidGlassStyle(
        tint: context.card.withValues(alpha: context.dark ? .88 : .78),
        blur: 5,
        refraction: 8,
        bevel: radius * .38,
        saturation: 1.05,
        rim: .35,
        hairline: 1,
      ),
      shadows: const [
        BoxShadow(
          color: Color(0x14134035),
          blurRadius: 16,
          offset: Offset(0, 4),
        ),
      ],
      child: content,
    );
  }
}

/// Single and multi-select pills share the same rendering and touch area.
class LumaChoice extends StatelessWidget {
  const LumaChoice({
    super.key,
    required this.label,
    required this.selected,
    this.onSelected,
  });
  final String label;
  final bool selected;
  final ValueChanged<bool>? onSelected;
  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    enabled: onSelected != null,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      child: prism.Chip(
        label: label,
        selected: selected,
        onPressed: onSelected == null ? null : () => onSelected!(!selected),
      ),
    ),
  );
}

class LumaFilter extends LumaChoice {
  const LumaFilter({
    super.key,
    required super.label,
    required super.selected,
    super.onSelected,
  });
}
