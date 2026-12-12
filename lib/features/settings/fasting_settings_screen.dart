import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/glass.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_tag.dart';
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
    final t = context.tokens;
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
                padding: EdgeInsets.fromLTRB(
                  t.space.lg,
                  t.space.sm,
                  t.space.lg,
                  t.space.xxs,
                ),
                child: Row(
                  children: [
                    AppIconButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: '返回',
                      onTap: () => context.pop(),
                    ),
                    SizedBox(width: t.space.md),
                    Expanded(
                      child: Text(
                        '轻断食',
                        style: t.text.pageTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(
                    t.space.page,
                    t.space.md,
                    t.space.page,
                    t.space.xxl,
                  ),
                  children: [
                    SettingsGroup(
                      children: [
                        SettingsTile(
                          icon: Icons.timelapse_rounded,
                          title: '启用轻断食',
                          subtitle: '关闭后按三餐模式记录，不再提示断食窗口',
                          trailing: Switch(
                            value: _enabled,
                            onChanged: (value) =>
                                setState(() => _enabled = value),
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: t.space.lg),
                    const SectionHeader(title: '选择方案'),
                    Wrap(
                      spacing: t.space.sm,
                      runSpacing: t.space.sm,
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
                    SizedBox(height: t.space.lg),
                    const SectionHeader(title: '进食窗口'),
                    AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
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
                              SizedBox(width: t.space.md),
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
                            SizedBox(height: t.space.sm),
                            Text(
                              '结束时间要晚于开始时间',
                              style: t.text.caption.copyWith(
                                color: t.warningStrong,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    SizedBox(height: t.space.lg),
                    AppCard(
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Text('现在', style: t.text.bodyStrong),
                              const Spacer(),
                              AppTag(
                                label: _enabled ? status.label : '三餐模式',
                                foreground: !_enabled
                                    ? t.textSecondary
                                    : status.isEatingWindow
                                    ? t.accentStrong
                                    : t.warningStrong,
                                background: !_enabled
                                    ? t.cardMuted
                                    : status.isEatingWindow
                                    ? t.accentSoft
                                    : t.warningSoft,
                                dot: true,
                              ),
                            ],
                          ),
                          SizedBox(height: t.space.md),
                          Text(
                            _enabled
                                ? (status.isEatingWindow
                                      ? '进食窗口剩余 ${formatDuration(status.remaining(now))}'
                                      : '距离下次进食 ${formatDuration(status.remaining(now))}')
                                : '随时可以记录，推荐仍然会参考今天的剩余额度。',
                            textAlign: TextAlign.center,
                            style: t.text.body,
                          ),
                          SizedBox(height: t.space.md),
                          Text(
                            '${formatHour(_start)}–${formatHour(_end)} 进食 · ${24 - (_end - _start)} 小时断食',
                            style: t.text.numberSmall.copyWith(
                              color: t.accentStrong,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: t.space.lg),
                    const SectionHeader(title: '小提示'),
                    AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '16:8 表示每天 16 小时断食、8 小时进食。建议先从 14:10 或 16:8 开始；断食期间可以喝水、无糖茶或黑咖啡。',
                            style: t.text.caption.copyWith(height: 1.6),
                          ),
                          SizedBox(height: t.space.sm),
                          Text(
                            '孕期、哺乳期、低血糖、胃病或进食障碍人群不建议自行尝试。出现头晕、心慌等不适请停止。',
                            style: t.text.caption.copyWith(
                              color: t.warningStrong,
                              height: 1.6,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  t.space.page,
                  t.space.sm,
                  t.space.page,
                  t.space.md,
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check_rounded, size: 19),
                    label: Text(_saving ? '保存中…' : '保存设置'),
                  ),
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
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: t.text.caption),
        SizedBox(height: t.space.xs),
        Container(
          padding: EdgeInsets.symmetric(horizontal: t.space.md),
          decoration: BoxDecoration(
            color: t.cardMuted,
            borderRadius: BorderRadius.circular(t.radii.small),
            border: Border.all(color: t.divider),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<int>(
              value: value,
              isExpanded: true,
              dropdownColor: t.card,
              borderRadius: BorderRadius.circular(t.radii.small),
              style: t.text.body,
              icon: Icon(
                Icons.expand_more_rounded,
                size: 18,
                color: t.textSecondary,
              ),
              items: [
                for (var hour = 0; hour < 24; hour++)
                  DropdownMenuItem(
                    value: hour,
                    child: Text(formatHour(hour), style: t.text.body),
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
