import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/glass.dart';
import '../../core/widgets/app_detail_scaffold.dart';
import '../../core/widgets/bento.dart';
import '../../core/widgets/common.dart';

class FastingSettingsScreen extends ConsumerStatefulWidget {
  const FastingSettingsScreen({super.key});

  @override
  ConsumerState<FastingSettingsScreen> createState() =>
      _FastingSettingsScreenState();
}

class _FastingSettingsScreenState extends ConsumerState<FastingSettingsScreen> {
  late bool _enabled;
  late int _start;
  late int _end;
  late String _protocol;

  late final bool _initialEnabled;
  late final int _initialStart;
  late final int _initialEnd;
  late final String _initialProtocol;

  bool _saving = false;
  bool _tipExpanded = false;

  @override
  void initState() {
    super.initState();
    final plan = ref.read(fastingPlanProvider);
    _enabled = plan.enabled;
    _start = plan.startHour;
    _end = plan.endHour;
    _protocol = plan.protocol;
    _initialEnabled = _enabled;
    _initialStart = _start;
    _initialEnd = _end;
    _initialProtocol = _protocol;
  }

  bool get _dirty =>
      _enabled != _initialEnabled ||
      _start != _initialStart ||
      _end != _initialEnd ||
      _protocol != _initialProtocol;

  void _applyPreset(String protocol) {
    final window = switch (protocol) {
      '18:6' => (12, 18),
      '14:10' => (9, 19),
      '20:4' => (14, 18),
      _ => (12, 20),
    };
    setState(() {
      _protocol = protocol;
      _start = window.$1;
      _end = window.$2;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_end <= _start) {
      showAppSnack(context, '进食结束时间要晚于开始时间', error: true);
      return;
    }
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final db = ref.read(databaseProvider);
      await db.setSetting(SettingsKeys.fastingEnabled, _enabled.toString());
      await db.setSetting(SettingsKeys.fastingStartHour, _start.toString());
      await db.setSetting(SettingsKeys.fastingEndHour, _end.toString());
      await db.setSetting(SettingsKeys.fastingProtocol, _protocol);
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(const SnackBar(content: Text('轻断食设置已保存')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, '保存失败：$e', error: true);
    }
  }

  Future<void> _pickHour({required bool start}) async {
    var draft = start ? _start : _end;
    final picked = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      builder: (sheetContext) => AppSheet(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text(
                  start ? '开始时间' : '结束时间',
                  style: context.tokens.text.section,
                ),
                const Spacer(),
                TextButton(
                  onPressed: () => Navigator.of(sheetContext).pop(),
                  child: const Text('取消'),
                ),
                SizedBox(width: context.tokens.space.xs),
                FilledButton(
                  onPressed: () => Navigator.of(sheetContext).pop(draft),
                  child: const Text('完成'),
                ),
              ],
            ),
            SizedBox(
              height: 216,
              child: CupertinoPicker(
                itemExtent: 40,
                useMagnifier: true,
                magnification: 1.08,
                scrollController: FixedExtentScrollController(
                  initialItem: draft,
                ),
                onSelectedItemChanged: (index) => draft = index,
                children: [
                  for (var hour = 0; hour < 24; hour++)
                    Center(
                      child: Text(
                        formatHour(hour),
                        style: context.tokens.text.numberSmall,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (start) {
        _start = picked;
      } else {
        _end = picked;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final now = ref.watch(nowProvider).value ?? DateTime.now();
    final preview = FastingPlan(
      enabled: _enabled,
      startHour: _start,
      endHour: _end,
      protocol: _protocol,
    );
    final status = preview.status(now);
    final valid = _end > _start;
    final statusLabel = !_enabled
        ? '三餐模式 · 随时记录'
        : '${status.isEatingWindow ? '进食窗口中' : '断食中'} · 剩 ${_clock(status.remaining(now))}';

    return AppDetailScaffold(
      title: '轻断食',
      bottomBar: PillButton(
        label: _saving ? '保存中…' : '保存设置',
        style: PillButtonStyle.primary,
        height: AppMetrics.primaryButtonHeight,
        expand: true,
        loading: _saving,
        onPressed: _saving || !_dirty ? null : _save,
      ),
      children: [
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.timelapse_rounded,
              iconColor: t.featureFasting,
              title: '启用轻断食',
              subtitle: '关闭后按三餐模式记录，不再提示断食窗口',
              trailing: FeatureSwitch(
                value: _enabled,
                color: t.featureFasting,
                onChanged: (value) => setState(() => _enabled = value),
              ),
            ),
          ],
        ),
        SizedBox(height: t.space.lg),
        const AppSectionTitle(title: '方案'),
        AppSegmentedControl<String>(
          values: const ['16:8', '18:6', '14:10', '20:4'],
          selected: _protocol,
          labelOf: (value) => value,
          onChanged: _applyPreset,
        ),
        SizedBox(height: t.space.lg),
        BentoCard(
          padding: EdgeInsets.all(t.space.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                statusLabel,
                style: t.text.bodyStrong.copyWith(
                  color: _enabled ? t.textPrimary : t.textSecondary,
                ),
              ),
              SizedBox(height: t.space.md),
              _FastingTimeline(
                startHour: _start,
                endHour: _end,
                now: now,
                color: _enabled ? t.featureFasting : t.textSecondary,
              ),
              SizedBox(height: t.space.sm),
              Text(
                valid
                    ? '${formatHour(_start)}–${formatHour(_end)} 进食 · '
                          '${24 - (_end - _start)} 小时断食'
                    : '结束时间需要晚于开始时间',
                style: t.text.caption.copyWith(
                  color: valid ? t.textSecondary : t.warningStrong,
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: t.space.lg),
        SettingsGroup(
          children: [
            SettingsValueRow(
              label: '开始时间',
              value: formatHour(_start),
              onTap: () => _pickHour(start: true),
            ),
            SettingsValueRow(
              label: '结束时间',
              value: formatHour(_end),
              onTap: () => _pickHour(start: false),
            ),
          ],
        ),
        SizedBox(height: t.space.lg),
        _TipCard(
          expanded: _tipExpanded,
          onToggle: () => setState(() => _tipExpanded = !_tipExpanded),
        ),
      ],
    );
  }
}

String _clock(Duration duration) {
  final safe = duration.isNegative ? Duration.zero : duration;
  final minutes = safe.inMinutes.remainder(60).toString().padLeft(2, '0');
  return '${safe.inHours}:$minutes';
}

/// 24-hour rail with an orange eating segment and a marker for "now".
class _FastingTimeline extends StatelessWidget {
  const _FastingTimeline({
    required this.startHour,
    required this.endHour,
    required this.now,
    required this.color,
  });

  final int startHour;
  final int endHour;
  final DateTime now;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      label: '24 小时时间条，进食窗口 ${formatHour(startHour)} 到 ${formatHour(endHour)}',
      child: Column(
        children: [
          SizedBox(
            height: 30,
            width: double.infinity,
            child: CustomPaint(
              painter: _TimelinePainter(
                startHour: startHour,
                endHour: endHour,
                minuteOfDay: now.hour * 60 + now.minute,
                color: color,
                track: t.track,
                marker: t.textPrimary,
              ),
            ),
          ),
          SizedBox(height: t.space.xs),
          Row(
            children: [
              for (final hour in const [0, 6, 12, 18, 24])
                Expanded(
                  child: Text(
                    '$hour',
                    textAlign: hour == 0
                        ? TextAlign.left
                        : hour == 24
                        ? TextAlign.right
                        : TextAlign.center,
                    style: t.text.nav.copyWith(color: t.textSecondary),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TimelinePainter extends CustomPainter {
  const _TimelinePainter({
    required this.startHour,
    required this.endHour,
    required this.minuteOfDay,
    required this.color,
    required this.track,
    required this.marker,
  });

  final int startHour;
  final int endHour;
  final int minuteOfDay;
  final Color color;
  final Color track;
  final Color marker;

  @override
  void paint(Canvas canvas, Size size) {
    const railHeight = 10.0;
    final top = (size.height - railHeight) / 2;
    final rail = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, top, size.width, railHeight),
      const Radius.circular(railHeight / 2),
    );
    canvas.drawRRect(rail, Paint()..color = track);

    if (endHour > startHour) {
      final left = size.width * (startHour * 60 / 1440);
      final right = size.width * (endHour * 60 / 1440);
      final segment = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, top, right - left, railHeight),
        const Radius.circular(railHeight / 2),
      );
      canvas.drawRRect(segment, Paint()..color = color);
    }

    final x = (size.width * (minuteOfDay / 1440)).clamp(0.0, size.width);
    final markerPaint = Paint()
      ..color = marker
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(x, top - 7),
      Offset(x, top + railHeight + 7),
      markerPaint,
    );
    canvas.drawCircle(
      Offset(x, top + railHeight / 2),
      3,
      Paint()..color = marker,
    );
  }

  @override
  bool shouldRepaint(covariant _TimelinePainter old) =>
      old.startHour != startHour ||
      old.endHour != endHour ||
      old.minuteOfDay != minuteOfDay ||
      old.color != color ||
      old.track != track ||
      old.marker != marker;
}

class _TipCard extends StatelessWidget {
  const _TipCard({required this.expanded, required this.onToggle});

  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return BentoCard(
      padding: EdgeInsets.symmetric(
        horizontal: t.space.lg,
        vertical: t.space.md,
      ),
      onTap: onToggle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '16:8 表示每天 16 小时断食、8 小时进食。',
                  maxLines: expanded ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.text.caption,
                ),
              ),
              SizedBox(width: t.space.sm),
              Text(expanded ? '收起' : '展开', style: t.text.link),
              Icon(
                expanded
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
                size: 18,
                color: t.accentStrong,
              ),
            ],
          ),
          AnimatedSize(
            duration: AppMotion.duration(context, AppMotion.chip),
            curve: AppMotion.easeOut,
            alignment: Alignment.topCenter,
            child: expanded
                ? Padding(
                    padding: EdgeInsets.only(top: t.space.sm),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '建议先从 14:10 或 16:8 开始；断食期间可以喝水、无糖茶或黑咖啡。',
                          style: t.text.caption.copyWith(height: 1.5),
                        ),
                        SizedBox(height: t.space.xs),
                        Text(
                          '孕期、哺乳期、低血糖、胃病或进食障碍人群不建议自行尝试。出现头晕、心慌等不适请停止。',
                          style: t.text.caption.copyWith(
                            color: t.warningStrong,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}
