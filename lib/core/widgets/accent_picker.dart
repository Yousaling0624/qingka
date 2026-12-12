import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';
import '../theme/accent_palette.dart';
import '../theme/app_tokens.dart';
import 'common.dart';
import 'app_card.dart';

/// Six preset accent dots plus a custom picker. Only the seed is stored; the
/// theme derives accessible variants from it.
class AccentPicker extends ConsumerWidget {
  const AccentPicker({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final prefs = ref.watch(uiPreferencesProvider);
    return Wrap(
      spacing: t.space.xs,
      runSpacing: t.space.xs,
      children: [
        for (final preset in AccentPreset.values)
          _Swatch(
            seed: preset.seed,
            label: preset.label,
            selected: !prefs.isCustomAccent && prefs.accentId == preset.id,
            onTap: () => ref
                .read(uiPreferencesProvider.notifier)
                .setAccent(id: preset.id, seed: preset.seed),
          ),
        _CustomSwatch(
          seed: prefs.accentSeed,
          selected: prefs.isCustomAccent,
          onTap: () => _pickCustom(context, ref, prefs.accentSeed),
        ),
      ],
    );
  }

  Future<void> _pickCustom(
    BuildContext context,
    WidgetRef ref,
    Color initial,
  ) async {
    final color = await showGlassSheet<Color>(
      context,
      CustomAccentSheet(initial: initial),
    );
    if (color == null) return;
    await ref
        .read(uiPreferencesProvider.notifier)
        .setAccent(id: 'custom', seed: color);
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.seed,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Color seed;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final palette = AccentPalette.fromSeed(
      seed,
      surface: t.card,
      brightness: t.brightness,
    );
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        selected: selected,
        label: '强调色 $label',
        child: PressableScale(
          onTap: onTap,
          scale: 0.92,
          child: Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? t.accentStrong : Colors.transparent,
                width: 2,
              ),
            ),
            child: Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: seed, shape: BoxShape.circle),
              child: selected
                  ? Icon(Icons.check_rounded, size: 17, color: palette.onAccent)
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _CustomSwatch extends StatelessWidget {
  const _CustomSwatch({
    required this.seed,
    required this.selected,
    required this.onTap,
  });

  final Color seed;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final palette = AccentPalette.fromSeed(
      seed,
      surface: t.card,
      brightness: t.brightness,
    );
    return Tooltip(
      message: '自定义',
      child: Semantics(
        button: true,
        selected: selected,
        label: '自定义强调色',
        child: PressableScale(
          onTap: onTap,
          scale: 0.92,
          child: Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? t.accentStrong : t.divider,
                width: selected ? 2 : 1,
              ),
            ),
            child: Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected ? seed : t.cardMuted,
                shape: BoxShape.circle,
              ),
              child: Icon(
                selected ? Icons.check_rounded : Icons.colorize_rounded,
                size: 16,
                color: selected ? palette.onAccent : t.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Hue / saturation / brightness picker. Kept dependency-free and uses the
/// same accessible accent derivation as presets.
class CustomAccentSheet extends StatefulWidget {
  const CustomAccentSheet({super.key, required this.initial});

  final Color initial;

  @override
  State<CustomAccentSheet> createState() => _CustomAccentSheetState();
}

class _CustomAccentSheetState extends State<CustomAccentSheet> {
  late HSVColor _hsv = HSVColor.fromColor(widget.initial.withValues(alpha: 1));

  Color get _color => _hsv.toColor();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final palette = AccentPalette.fromSeed(
      _color,
      surface: t.card,
      brightness: t.brightness,
    );
    final ratio = AccentPalette.contrastRatio(palette.accentStrong, t.card);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('自定义强调色', style: t.text.section),
        SizedBox(height: t.space.xxs),
        Text('会自动生成一个在白底上清晰可读的深色版本。', style: t.text.caption),
        SizedBox(height: t.space.lg),
        Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(color: _color, shape: BoxShape.circle),
            ),
            SizedBox(width: t.space.md),
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: t.space.md,
                vertical: t.space.xs,
              ),
              decoration: BoxDecoration(
                color: palette.accentSoft,
                borderRadius: BorderRadius.circular(t.radii.pill),
              ),
              child: Text(
                '文字对比度 ${ratio.toStringAsFixed(1)}:1',
                style: t.text.captionStrong.copyWith(
                  color: palette.accentStrong,
                ),
              ),
            ),
            const Spacer(),
            Text('预览', style: t.text.caption),
          ],
        ),
        SizedBox(height: t.space.lg),
        _SliderRow(
          label: '色相',
          value: _hsv.hue,
          max: 360,
          display: '${_hsv.hue.round()}°',
          color: _color,
          onChanged: (value) => setState(() => _hsv = _hsv.withHue(value)),
        ),
        _SliderRow(
          label: '饱和度',
          value: _hsv.saturation,
          max: 1,
          display: '${(_hsv.saturation * 100).round()}%',
          color: _color,
          onChanged: (value) =>
              setState(() => _hsv = _hsv.withSaturation(value)),
        ),
        _SliderRow(
          label: '明度',
          value: _hsv.value,
          max: 1,
          display: '${(_hsv.value * 100).round()}%',
          color: _color,
          onChanged: (value) => setState(() => _hsv = _hsv.withValue(value)),
        ),
        SizedBox(height: t.space.md),
        Row(
          children: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            const Spacer(),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(_color),
              child: const Text('使用这个颜色'),
            ),
          ],
        ),
      ],
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.value,
    required this.max,
    required this.display,
    required this.color,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double max;
  final String display;
  final Color color;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      children: [
        SizedBox(width: 48, child: Text(label, style: t.text.caption)),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: color,
              thumbColor: color,
              inactiveTrackColor: t.switchOff,
              trackHeight: 6,
              overlayColor: color.withValues(alpha: 0.12),
            ),
            child: Slider(
              value: value.clamp(0, max),
              max: max,
              onChanged: onChanged,
            ),
          ),
        ),
        SizedBox(
          width: 44,
          child: Text(
            display,
            textAlign: TextAlign.right,
            style: t.text.captionStrong.copyWith(color: t.textSecondary),
          ),
        ),
      ],
    );
  }
}
