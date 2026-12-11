import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/glass.dart';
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
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final plan = ref.read(fastingPlanProvider);
    _enabled = plan.enabled;
    _start = plan.startHour;
    _end = plan.endHour;
    _protocol = plan.protocol;
  }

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

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final preview = FastingPlan(
      enabled: _enabled,
      startHour: _start,
      endHour: _end,
      protocol: _protocol,
    );
    final status = preview.status(now);
    final valid = _end > _start;

    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.s16,
                  AppSpacing.s8,
                  AppSpacing.s16,
                  AppSpacing.s4,
                ),
                child: Row(
                  children: [
                    GlassIconButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: '返回',
                      onTap: () => context.pop(),
                    ),
                    const SizedBox(width: AppSpacing.s12),
                    const Expanded(
                      child: Text(
                        '轻断食',
                        style: TextStyle(
                          fontSize: AppFontSizes.s21,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.s20,
                    AppSpacing.s10,
                    AppSpacing.s20,
                    AppSpacing.s32,
                  ),
                  children: [
                    GlassCard(
                      radius: AppRadii.r24,
                      padding: const EdgeInsets.all(AppSpacing.s16),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.timelapse_rounded,
                            size: 21,
                            color: AppColors.mint,
                          ),
                          const SizedBox(width: AppSpacing.s12),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '启用轻断食',
                                  style: TextStyle(
                                    fontSize: AppFontSizes.s14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                SizedBox(height: AppSpacing.s2),
                                Text(
                                  '关闭后按三餐模式记录，不再提示断食窗口',
                                  style: TextStyle(
                                    fontSize: AppFontSizes.s10_5,
                                    color: AppColors.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Switch.adaptive(
                            value: _enabled,
                            activeThumbColor: AppColors.mint,
                            onChanged: (value) =>
                                setState(() => _enabled = value),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s16),
                    const Text(
                      '选择方案',
                      style: TextStyle(
                        fontSize: AppFontSizes.s13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s8),
                    Wrap(
                      spacing: AppSpacing.s8,
                      runSpacing: 8,
                      children: [
                        for (final protocol in const [
                          '16:8',
                          '18:6',
                          '14:10',
                          '20:4',
                        ])
                          GlassPill(
                            label: protocol,
                            selected: _protocol == protocol,
                            onTap: () => _applyPreset(protocol),
                          ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.s14),
                    GlassCard(
                      radius: AppRadii.r24,
                      padding: const EdgeInsets.all(AppSpacing.s16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '进食窗口',
                            style: TextStyle(
                              fontSize: AppFontSizes.s14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.s10),
                          Row(
                            children: [
                              Expanded(
                                child: _HourDropdown(
                                  label: '开始',
                                  value: _start,
                                  onChanged: (value) =>
                                      setState(() => _start = value),
                                ),
                              ),
                              const SizedBox(width: AppSpacing.s10),
                              Expanded(
                                child: _HourDropdown(
                                  label: '结束',
                                  value: _end,
                                  onChanged: (value) =>
                                      setState(() => _end = value),
                                ),
                              ),
                            ],
                          ),
                          if (!valid) ...[
                            const SizedBox(height: AppSpacing.s8),
                            const Text(
                              '结束时间要晚于开始时间',
                              style: TextStyle(
                                fontSize: AppFontSizes.s10_5,
                                color: AppColors.orange,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s14),
                    GlassCard(
                      radius: AppRadii.r24,
                      tint: AppColors.mint,
                      padding: const EdgeInsets.all(AppSpacing.s18),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              const Text(
                                '现在',
                                style: TextStyle(
                                  fontSize: AppFontSizes.s12,
                                  color: AppColors.muted,
                                ),
                              ),
                              const Spacer(),
                              Text(
                                _enabled ? status.label : '三餐模式',
                                style: TextStyle(
                                  fontSize: AppFontSizes.s12,
                                  fontWeight: FontWeight.w700,
                                  color: _enabled
                                      ? status.isEatingWindow
                                            ? AppColors.mint
                                            : AppColors.orange
                                      : AppColors.muted,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.s10),
                          Text(
                            _enabled
                                ? (status.isEatingWindow
                                      ? '进食窗口剩余 ${formatDuration(status.remaining(now))}'
                                      : '距离下次进食 ${formatDuration(status.remaining(now))}')
                                : '随时可以记录，推荐仍然会参考今天的剩余额度。',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: AppFontSizes.s12,
                              color: AppColors.muted,
                              height: 1.5,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.s10),
                          Text(
                            '${formatHour(_start)}–${formatHour(_end)} 进食 · ${24 - (_end - _start)} 小时断食',
                            style: const TextStyle(
                              fontSize: AppFontSizes.s11,
                              color: AppColors.mint,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s14),
                    const GlassCard(
                      radius: AppRadii.r20,
                      padding: EdgeInsets.all(AppSpacing.s15),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '小提示',
                            style: TextStyle(
                              fontSize: AppFontSizes.s13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          SizedBox(height: AppSpacing.s7),
                          Text(
                            '16:8 表示每天 16 小时断食、8 小时进食。建议先从 14:10 或 16:8 开始；断食期间可以喝水、无糖茶或黑咖啡。',
                            style: TextStyle(
                              fontSize: AppFontSizes.s10_5,
                              color: AppColors.muted,
                              height: 1.55,
                            ),
                          ),
                          SizedBox(height: AppSpacing.s7),
                          Text(
                            '孕期、哺乳期、低血糖、胃病或进食障碍人群不建议自行尝试。出现头晕、心慌等不适请停止。',
                            style: TextStyle(
                              fontSize: AppFontSizes.s10_5,
                              color: AppColors.orange,
                              height: 1.55,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s18),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _saving ? null : _save,
                        icon: _saving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.check_rounded, size: 19),
                        label: Text(_saving ? '保存中…' : '保存设置'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HourDropdown extends StatelessWidget {
  const _HourDropdown({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: AppFontSizes.s11,
            color: AppColors.muted,
          ),
        ),
        const SizedBox(height: AppSpacing.s6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.s12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.055),
            borderRadius: BorderRadius.circular(AppRadii.r16),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<int>(
              value: value,
              isExpanded: true,
              dropdownColor: AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadii.r16),
              icon: const Icon(
                Icons.expand_more_rounded,
                size: 18,
                color: AppColors.muted,
              ),
              items: [
                for (var hour = 0; hour < 24; hour++)
                  DropdownMenuItem(
                    value: hour,
                    child: Text(
                      formatHour(hour),
                      style: const TextStyle(fontSize: AppFontSizes.s13),
                    ),
                  ),
              ],
              onChanged: (value) {
                if (value != null) onChanged(value);
              },
            ),
          ),
        ),
      ],
    );
  }
}
