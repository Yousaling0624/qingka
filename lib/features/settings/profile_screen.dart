import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/db/app_database.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/glass.dart';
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
                        '个人资料',
                        style: TextStyle(
                          fontSize: AppFontSizes.s21,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    FilledButton(
                      onPressed: _saving ? null : _save,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 38),
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.s18,
                        ),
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
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '性别',
                            style: TextStyle(
                              fontSize: AppFontSizes.s12,
                              color: AppColors.muted,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.s8),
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
                          const SizedBox(height: AppSpacing.s14),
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
                              const SizedBox(width: AppSpacing.s10),
                              Expanded(child: _field(_height, '身高', 'cm')),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.s12),
                          Row(
                            children: [
                              Expanded(child: _field(_weight, '当前体重', 'kg')),
                              const SizedBox(width: AppSpacing.s10),
                              Expanded(child: _field(_goal, '目标体重', 'kg')),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s14),
                    GlassCard(
                      radius: AppRadii.r24,
                      padding: const EdgeInsets.all(AppSpacing.s16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '日常活动量',
                            style: TextStyle(
                              fontSize: AppFontSizes.s14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.s10),
                          Wrap(
                            spacing: AppSpacing.s8,
                            runSpacing: 8,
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
                          const SizedBox(height: AppSpacing.s14),
                          Row(
                            children: [
                              const Text(
                                '减重速度',
                                style: TextStyle(
                                  fontSize: AppFontSizes.s13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const Spacer(),
                              Text(
                                '${_weeklyRate.toStringAsFixed(2)} kg / 周',
                                style: const TextStyle(
                                  fontSize: AppFontSizes.s12,
                                  color: AppColors.mint,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                          Slider(
                            value: _weeklyRate,
                            min: -1.0,
                            max: -0.25,
                            divisions: 3,
                            activeColor: AppColors.mint,
                            inactiveColor: Colors.white12,
                            label: '${_weeklyRate.toStringAsFixed(2)} kg/周',
                            onChanged: (value) =>
                                setState(() => _weeklyRate = value),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s14),
                    const GlassCard(
                      radius: AppRadii.r20,
                      padding: EdgeInsets.all(AppSpacing.s15),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            size: 17,
                            color: AppColors.muted,
                          ),
                          SizedBox(width: AppSpacing.s9),
                          Expanded(
                            child: Text(
                              '修改资料后，每日热量和宏量目标不会自动变化。到「每日目标」里点一次自动计算即可。',
                              style: TextStyle(
                                fontSize: AppFontSizes.s10_5,
                                color: AppColors.muted,
                                height: 1.5,
                              ),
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
