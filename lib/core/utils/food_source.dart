/// Human-readable nutrition source metadata for foods.
///
/// Stored `Foods.source` values are short machine keys (`curated`, `cnf`,
/// `chain`, `estimate`, `ai`, `custom`, `barcode`); the UI uses this mapping
/// to label where the nutrition numbers come from instead of silently mixing
/// estimates with reference data.
class FoodSourceInfo {
  const FoodSourceInfo({
    required this.label,
    required this.shortLabel,
    required this.description,
    required this.estimated,
  });

  /// Full source name shown in detail sheets and forms.
  final String label;

  /// Compact label appended to food rows.
  final String shortLabel;

  final String description;

  /// True when the numbers are estimates rather than reference values.
  final bool estimated;
}

FoodSourceInfo foodSourceInfo(String source) {
  return switch (source.trim().toLowerCase()) {
    'cnf' => const FoodSourceInfo(
      label: '中国食物成分表',
      shortLabel: '成分表',
      description: '基础营养数据整理自《中国食物成分表（第6版）》公开整理数据，每 100g 数值供参考',
      estimated: false,
    ),
    'curated' => const FoodSourceInfo(
      label: '精选食物库',
      shortLabel: '精选',
      description: '按常见家常做法与份量整理的自建营养数据，每 100g 数值供参考',
      estimated: false,
    ),
    'chain' => const FoodSourceInfo(
      label: '连锁餐饮',
      shortLabel: '连锁',
      description: '整理自连锁品牌公开的营养信息，每 100g 数值供参考',
      estimated: false,
    ),
    'estimate' => const FoodSourceInfo(
      label: '份量估算',
      shortLabel: '估算',
      description: '连锁菜品、整餐或套餐按常见配方与份量估算，实际营养随做法和份量变化',
      estimated: true,
    ),
    'ai' => const FoodSourceInfo(
      label: 'AI 估算',
      shortLabel: 'AI 估算',
      description: '由 AI 按菜名或照片估算，请按实际份量微调',
      estimated: true,
    ),
    'custom' => const FoodSourceInfo(
      label: '自定义',
      shortLabel: '自定义',
      description: '由你手动填写或修改的营养数据',
      estimated: false,
    ),
    'barcode' => const FoodSourceInfo(
      label: '条码营养库',
      shortLabel: '条码',
      description:
          '来自 Open Food Facts、国家营养标签库与追溯平台等公开条码库，每 100g 数值供参考，可按包装营养成分表微调',
      estimated: false,
    ),
    _ => const FoodSourceInfo(
      label: '本地食物库',
      shortLabel: '食物库',
      description: '来自本地食物库，每 100g 数值供参考',
      estimated: false,
    ),
  };
}
