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
import '../../core/widgets/fasting_plan_picker.dart';

class FastingSettingsScreen extends ConsumerStatefulWidget {
  const FastingSettingsScreen({super.key});

  @override
  ConsumerState<FastingSettingsScreen> createState() =>
      _FastingSettingsScreenState();
}

class _FastingSettingsScreenState extends ConsumerState<FastingSettingsScreen> {
  late bool _enabled;
  late int _start;
  late FastingMealPlan _mealPlan;

  late final bool _initialEnabled;
  late final int _initialStart;
  late final FastingMealPlan _initialMealPlan;

  bool _saving = false;
  bool _tipExpanded = false;

  @override
  void initState() {
    super.initState();
    final plan = ref.read(fastingPlanProvider);
    _enabled = plan.enabled;
    _start = plan.startHour;
    _mealPlan = plan.mealPlan;
    _initialEnabled = _enabled;
    _initialStart = _start;
    _initialMealPlan = _mealPlan;
  }

  bool get _dirty =>
      _enabled != _initialEnabled ||
      _start != _initialStart ||
      _mealPlan != _initialMealPlan;

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final preview = FastingPlan(
      enabled: _enabled,
      startHour: _start,
      mealPlan: _mealPlan,
    );
    try {
      final db = ref.read(databaseProvider);
      await db.setSetting(SettingsKeys.fastingEnabled, _enabled.toString());
      await db.setSetting(SettingsKeys.fastingStartHour, _start.toString());
      await db.setSetting(
        SettingsKeys.fastingEndHour,
        preview.endHour.toString(),
      );
      await db.setSetting(SettingsKeys.fastingMealPlan, _mealPlan.storageValue);
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(const SnackBar(content: Text('轻断食设置已保存')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, '保存失败：$e', error: true);
    }
  }

  Future<void> _pickStartHour() async {
    var draft = _start;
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
                Text('开始时间', style: context.tokens.text.section),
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
    setState(() => _start = picked);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final now = ref.watch(nowProvider).value ?? DateTime.now();
    final preview = FastingPlan(
      enabled: _enabled,
      startHour: _start,
      mealPlan: _mealPlan,
    );
    final status = preview.status(now);
    final statusLabel = !_enabled
        ? '三餐模式 · 随时记录'
        : '${status.isEatingWindow ? '进食窗口中' : '断食中'} · 剩 ${_clock(status.remaining(now))}';

    return AppDetailScaffold(
      title: '轻断食',
      subtitle: '16:8 · 固定 8 小时进食窗口',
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
        SizedBox(height: t.space.xl),
        const AppSectionTitle(
          title: '16:8 进食窗口',
          subtitle: '固定 16 小时断食 · 8 小时进食',
        ),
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
                endHour: preview.endHour,
                now: now,
                color: _enabled ? t.featureFasting : t.textSecondary,
              ),
              SizedBox(height: t.space.sm),
              Text(
                '${formatHour(_start)}–${formatHour(preview.endHour)} 进食 · '
                '${FastingPlan.fastingHours} 小时断食',
                style: t.text.caption,
              ),
            ],
          ),
        ),
        SizedBox(height: t.space.md),
        SettingsGroup(
          children: [
            SettingsValueRow(
              label: '开始时间',
              value: formatHour(_start),
              onTap: _pickStartHour,
            ),
            SettingsValueRow(
              label: '结束时间',
              value: formatHour(preview.endHour),
              showChevron: false,
              trailing: Text(
                '自动 +${FastingPlan.eatingHours} 小时',
                style: t.text.caption,
              ),
            ),
          ],
        ),
        SizedBox(height: t.space.xl),
        const AppSectionTitle(
          title: '选择方案',
          subtitle: '两种都按 16:8 执行，选更贴近你习惯的一种',
        ),
        FastingPlanPicker(
          selected: _mealPlan,
          startHour: _start,
          onChanged: (plan) => setState(() => _mealPlan = plan),
        ),
        SizedBox(height: t.space.xl),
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

    final start = startHour * 60;
    final end = endHour * 60;
    final paint = Paint()..color = color;
    if (end > start) {
      final left = size.width * (start / 1440);
      final right = size.width * (end / 1440);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, top, right - left, railHeight),
          const Radius.circular(railHeight / 2),
        ),
        paint,
      );
    } else {
      final startLeft = size.width * (start / 1440);
      final endRight = size.width * (end / 1440);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(startLeft, top, size.width - startLeft, railHeight),
          const Radius.circular(railHeight / 2),
        ),
        paint,
      );
      if (endRight > 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(0, top, endRight, railHeight),
            const Radius.circular(railHeight / 2),
          ),
          paint,
        );
      }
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
                          '把进食集中在固定的 8 小时窗口内，其余 16 小时只喝水、无糖茶或黑咖啡。',
                          style: t.text.caption.copyWith(height: 1.5),
                        ),
                        SizedBox(height: t.space.xs),
                        Text(
                          '两套方案都按 16:8 执行：吃三餐更容易坚持，吃两餐更接近常见做法；不必纠结精确百分比，规律和每餐质量更重要。',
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
