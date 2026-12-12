part of '../trends_screen.dart';

class _RangeSwitcher extends StatelessWidget {
  const _RangeSwitcher({
    required this.ranges,
    required this.selected,
    required this.onSelect,
  });

  final List<int> ranges;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      height: 40,
      padding: EdgeInsets.all(t.space.xxxs),
      decoration: BoxDecoration(
        color: t.cardMuted,
        borderRadius: BorderRadius.circular(t.radii.pill),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final range in ranges)
            Expanded(
              child: PressableScale(
                onTap: () => onSelect(range),
                scale: 0.96,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOut,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: range == selected ? t.card : Colors.transparent,
                    borderRadius: BorderRadius.circular(t.radii.pill),
                    boxShadow: range == selected ? t.shadows.soft : null,
                  ),
                  child: Text(
                    '$range 天',
                    style: t.text.captionStrong.copyWith(
                      color: range == selected
                          ? t.accentStrong
                          : t.textSecondary,
                      fontWeight: range == selected
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _StatDivider extends StatelessWidget {
  const _StatDivider({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(width: 1, height: 28, color: color);
  }
}

class _WeightDialog extends StatefulWidget {
  const _WeightDialog({required this.initial});

  final double initial;

  @override
  State<_WeightDialog> createState() => _WeightDialogState();
}

class _WeightDialogState extends State<_WeightDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial.toStringAsFixed(1),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('记录体重'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: const InputDecoration(labelText: '体重', suffixText: 'kg'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, double.tryParse(_controller.text.trim())),
          child: const Text('保存'),
        ),
      ],
    );
  }
}
