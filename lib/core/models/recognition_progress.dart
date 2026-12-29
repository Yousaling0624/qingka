/// Stages surfaced while recognizing a meal from photo or text description.
enum RecognitionStage {
  preparingImage,
  scanningText,
  loadingModel,
  loadingLora,
  encodingVision,
  analyzingText,
  generating,
  matchingLibrary,
  searchingOnline,
  fallbackToLocal,
  done,
}

extension RecognitionStageLabel on RecognitionStage {
  String get label => switch (this) {
    RecognitionStage.preparingImage => '预处理图片',
    RecognitionStage.scanningText => '识别包装文字',
    RecognitionStage.loadingModel => '加载本地模型',
    RecognitionStage.loadingLora => '挂载 LoRA 适配器',
    RecognitionStage.encodingVision => '视觉编码分析',
    RecognitionStage.analyzingText => '理解食物描述',
    RecognitionStage.generating => '生成识别结果',
    RecognitionStage.matchingLibrary => '匹配本地食物库',
    RecognitionStage.searchingOnline => '联网查询营养',
    RecognitionStage.fallbackToLocal => '切换本地模型',
    RecognitionStage.done => '完成',
  };

  String get defaultMessage => switch (this) {
    RecognitionStage.preparingImage => '正在读取并压缩照片',
    RecognitionStage.scanningText => '正在离线扫描包装与标签文字',
    RecognitionStage.loadingModel => '正在把本地模型载入内存（首次较慢）',
    RecognitionStage.loadingLora => '正在挂载中餐 LoRA 适配器',
    RecognitionStage.encodingVision => '正在分析画面中的菜品与份量',
    RecognitionStage.analyzingText => '正在拆解食物名称与份量描述',
    RecognitionStage.generating => '模型正在输出结构化识别结果',
    RecognitionStage.matchingLibrary => '正在查询本地食物库并核对营养',
    RecognitionStage.searchingOnline => '正在联网查询真实包装营养数据',
    RecognitionStage.fallbackToLocal => '云端请求异常，正在切换本地模型识别',
    RecognitionStage.done => '识别完成',
  };
}

/// Snapshot of recognition progress for loading indicators and step lists.
class RecognitionProgress {
  const RecognitionProgress({
    required this.stage,
    this.message,
    this.generatedTokens = 0,
    this.maxTokens = 0,
    this.currentItem,
  });

  final RecognitionStage stage;
  final String? message;
  final int generatedTokens;
  final int maxTokens;
  final String? currentItem;

  String get effectiveMessage => (message != null && message!.isNotEmpty)
      ? message!
      : stage.defaultMessage;

  double? get fraction {
    if (maxTokens <= 0) return null;
    return (generatedTokens / maxTokens).clamp(0.0, 1.0);
  }

  RecognitionProgress copyWith({
    RecognitionStage? stage,
    String? message,
    int? generatedTokens,
    int? maxTokens,
    String? currentItem,
  }) => RecognitionProgress(
    stage: stage ?? this.stage,
    message: message ?? this.message,
    generatedTokens: generatedTokens ?? this.generatedTokens,
    maxTokens: maxTokens ?? this.maxTokens,
    currentItem: currentItem ?? this.currentItem,
  );
}

/// Ordered step checklist for rendering recognition progress as stages.
class RecognitionStepPlan {
  const RecognitionStepPlan._();

  static const List<RecognitionStage> photoLocal = [
    RecognitionStage.preparingImage,
    RecognitionStage.scanningText,
    RecognitionStage.loadingModel,
    RecognitionStage.encodingVision,
    RecognitionStage.generating,
    RecognitionStage.matchingLibrary,
  ];

  static const List<RecognitionStage> photoCloud = [
    RecognitionStage.preparingImage,
    RecognitionStage.scanningText,
    RecognitionStage.generating,
    RecognitionStage.matchingLibrary,
  ];

  static const List<RecognitionStage> textLocal = [
    RecognitionStage.loadingModel,
    RecognitionStage.analyzingText,
    RecognitionStage.generating,
    RecognitionStage.matchingLibrary,
  ];

  static const List<RecognitionStage> textCloud = [
    RecognitionStage.analyzingText,
    RecognitionStage.generating,
    RecognitionStage.matchingLibrary,
  ];

  static List<RecognitionStage> planFor({
    required bool isPhoto,
    required bool isLocal,
  }) {
    if (isPhoto) return isLocal ? photoLocal : photoCloud;
    return isLocal ? textLocal : textCloud;
  }

  /// Index of the active step in [plan]; steps before it are complete.
  /// Handles `fallbackToLocal`, `loadingLora` and `preparingImage` gracefully.
  static int activeIndex(
    RecognitionProgress? progress,
    List<RecognitionStage> plan,
  ) {
    if (progress == null) return 0;
    final stage = progress.stage;
    if (stage == RecognitionStage.done) return plan.length;
    final direct = plan.indexOf(stage);
    if (direct >= 0) return direct;
    switch (stage) {
      case RecognitionStage.preparingImage:
        return 0;
      case RecognitionStage.scanningText:
        final idx = plan.indexOf(RecognitionStage.scanningText);
        if (idx >= 0) return idx;
        final prep = plan.indexOf(RecognitionStage.preparingImage);
        return prep >= 0 ? (prep + 1).clamp(0, plan.length - 1) : 0;
      case RecognitionStage.loadingLora:
        return plan
            .indexOf(RecognitionStage.loadingModel)
            .clamp(0, plan.length - 1);
      case RecognitionStage.fallbackToLocal:
        return 0;
      case RecognitionStage.encodingVision:
      case RecognitionStage.analyzingText:
        return plan.indexOf(RecognitionStage.generating) > 0
            ? plan.indexOf(RecognitionStage.generating) - 1
            : 0;
      case RecognitionStage.searchingOnline:
      case RecognitionStage.generating:
      case RecognitionStage.loadingModel:
      case RecognitionStage.matchingLibrary:
      case RecognitionStage.done:
        return 0;
    }
  }
}
