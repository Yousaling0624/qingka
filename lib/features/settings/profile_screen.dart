import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/db/app_database.dart';
import '../../core/providers.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/glass.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/common.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  late final TextEditingController _age;
  late final TextEditingController _height;
  late final TextEditingController _weight;
  late final TextEditingController _goal;
  late String _sex;
  late String _activity;
  late double _weeklyRate;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final profile = ref.read(profileProvider).value;
    _age = TextEditingController(
      text: profile == null
          ? '30'
          : (DateTime.now().year - profile.birthYear).toString(),
    );
    _height = TextEditingController(
      text: profile?.heightCm.toStringAsFixed(0) ?? '175',
    );
    _weight = TextEditingController(
      text: profile?.weightKg.toStringAsFixed(1) ?? '75',
    );
    _goal = TextEditingController(
      text: profile?.goalWeightKg.toStringAsFixed(1) ?? '65',
    );
    _sex = profile?.sex ?? 'male';
    _activity = profile?.activityLevel ?? 'moderate';
    _weeklyRate = profile?.weeklyRateKg ?? -0.5;
  }

  @override
  void dispose() {
    _age.dispose();
    _height.dispose();
    _weight.dispose();
    _goal.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final age = int.tryParse(_age.text.trim());
    final height = double.tryParse(_height.text.trim());
    final weight = double.tryParse(_weight.text.trim());
    final goal = double.tryParse(_goal.text.trim());
    if (age == null || age < 14 || age > 80) {
      showAppSnack(context, '年龄请在 14–80 岁之间', error: true);
      return;
    }
    if (height == null || height < 120 || height > 220) {
      showAppSnack(context, '身高请在 120–220 cm 之间', error: true);
      return;
    }
    if (weight == null || weight < 30 || weight > 250) {
      showAppSnack(context, '体重请在 30–250 kg 之间', error: true);
      return;
    }
    if (goal == null || goal < 30 || goal > 250) {
      showAppSnack(context, '目标体重请在 30–250 kg 之间', error: true);
      return;
    }
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(databaseProvider)
          .saveProfile(
            ProfilesCompanion(
              sex: Value(_sex),
              birthYear: Value(DateTime.now().year - age),
              heightCm: Value(height),
              weightKg: Value(weight),
              goalWeightKg: Value(goal),
              activityLevel: Value(_activity),
              weeklyRateKg: Value(_weeklyRate),
            ),
          );
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(
        const SnackBar(content: Text('资料已保存；目标可在每日目标里重新计算')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, '保存失败：$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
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
                        '个人资料',
                        style: t.text.pageTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    SizedBox(width: t.space.sm),
                    FilledButton(
                      onPressed: _saving ? null : _save,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 40),
                        padding: EdgeInsets.symmetric(horizontal: t.space.lg),
                      ),
                      child: _saving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('保存'),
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
                    const SectionHeader(title: '基本信息'),
                    AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('性别', style: t.text.caption),
                          SizedBox(height: t.space.sm),
                          SizedBox(
                            width: double.infinity,
                            child: SegmentedButton<String>(
                              segments: const [
                                ButtonSegment(
                                  value: 'male',
                                  label: Text('男生'),
                                  icon: Icon(Icons.male_rounded, size: 18),
                                ),
                                ButtonSegment(
                                  value: 'female',
                                  label: Text('女生'),
                                  icon: Icon(Icons.female_rounded, size: 18),
                                ),
                              ],
                              selected: {_sex},
                              showSelectedIcon: false,
                              expandedInsets: EdgeInsets.zero,
                              onSelectionChanged: (value) =>
                                  setState(() => _sex = value.first),
                            ),
                          ),
                          SizedBox(height: t.space.lg),
                          Row(
                            children: [
                              Expanded(
                                child: _field(
                                  _age,
                                  '年龄',
                                  '岁',
                                  keyboardType: TextInputType.number,
                                ),
                              ),
                              SizedBox(width: t.space.md),
                              Expanded(child: _field(_height, '身高', 'cm')),
                            ],
                          ),
                          SizedBox(height: t.space.md),
                          Row(
                            children: [
                              Expanded(child: _field(_weight, '当前体重', 'kg')),
                              SizedBox(width: t.space.md),
                              Expanded(child: _field(_goal, '目标体重', 'kg')),
                            ],
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: t.space.lg),
                    const SectionHeader(title: '活动与速度'),
                    AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('日常活动量', style: t.text.cardTitle),
                          SizedBox(height: t.space.md),
                          Wrap(
                            spacing: t.space.sm,
                            runSpacing: t.space.sm,
                            children: [
                              for (final option in const [
                                ('sedentary', '久坐'),
                                ('light', '轻度'),
                                ('moderate', '中度'),
                                ('active', '活跃'),
                              ])
                                GlassPill(
                                  label: option.$2,
                                  selected: _activity == option.$1,
                                  onTap: () =>
                                      setState(() => _activity = option.$1),
                                ),
                            ],
                          ),
                          SizedBox(height: t.space.lg),
                          Divider(height: 1, color: t.divider),
                          SizedBox(height: t.space.lg),
                          Row(
                            children: [
                              Text('减重速度', style: t.text.bodyStrong),
                              const Spacer(),
                              Text(
                                '${_weeklyRate.toStringAsFixed(2)} kg / 周',
                                style: t.text.numberSmall.copyWith(
                                  color: t.accentStrong,
                                ),
                              ),
                            ],
                          ),
                          Slider(
                            value: _weeklyRate,
                            min: -1.0,
                            max: -0.25,
                            divisions: 3,
                            label: '${_weeklyRate.toStringAsFixed(2)} kg/周',
                            onChanged: (value) =>
                                setState(() => _weeklyRate = value),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: t.space.lg),
                    AppCard(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            size: 18,
                            color: t.textSecondary,
                          ),
                          SizedBox(width: t.space.sm),
                          Expanded(
                            child: Text(
                              '修改资料后，每日热量和宏量目标不会自动变化。到「每日目标」里点一次自动计算即可。',
                              style: t.text.caption.copyWith(height: 1.6),
                            ),
                          ),
                        ],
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

  Widget _field(
    TextEditingController controller,
    String label,
    String suffix, {
    TextInputType? keyboardType,
  }) {
    return TextField(
      controller: controller,
      keyboardType:
          keyboardType ?? const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(labelText: label, suffixText: suffix),
    );
  }
}
