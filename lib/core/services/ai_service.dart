import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../db/app_database.dart';
import '../data/food_categories.dart';
import '../models/food_units.dart';
import '../models/local_model.dart';
import '../models/recognition_progress.dart';
import '../models/models.dart';
import 'ai_mock_results.dart';
import 'ai_prompts.dart';
import 'online_food_search_service.dart';
import 'photo_ocr_service.dart';
import 'ai_request_compat.dart';
import 'ai_response_parser.dart';
import 'local_model_runtime.dart';
import 'local_model_service.dart';

class AiException implements Exception {
  AiException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Normalizes an OpenAI-compatible base URL to an endpoint ending in `/v1`.
///
/// Trims the input, drops trailing slashes, collapses repeated trailing `/v1`
/// segments and appends `/v1` when it is missing. Values without a host are
/// returned trimmed but otherwise unchanged so the settings page can show its
/// own https validation message.
String normalizeAiBaseUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  final withoutTrailing = trimmed.replaceFirst(RegExp(r'/+$'), '');
  final uri = Uri.tryParse(withoutTrailing);
  if (uri == null || uri.host.isEmpty || uri.scheme.isEmpty) {
    return trimmed;
  }

  var path = uri.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  const v1 = '/v1';
  while (path.endsWith(v1) &&
      path.length > v1.length &&
      path.substring(0, path.length - v1.length).endsWith(v1)) {
    path = path.substring(0, path.length - v1.length);
  }
  if (!path.endsWith(v1)) path = '$path$v1';
  return '${uri.scheme}://${uri.authority}$path';
}

class AiService {
  AiService({
    Dio? dio,
    FlutterSecureStorage? storage,
    this._localModel,
    PhotoOcrService? photoOcrService,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 20),
               receiveTimeout: const Duration(seconds: 60),
             ),
           ),
       _storage = storage ?? const FlutterSecureStorage(),
       _photoOcr = photoOcrService ?? PhotoOcrService();

  final Dio _dio;
  final FlutterSecureStorage _storage;
  final LocalModelService? _localModel;
  final PhotoOcrService _photoOcr;
  static const _keyStorageKey = 'ai.apiKey';
  static const _modelsTimeout = Duration(seconds: 15);

  /// Stable per-service session id sent to OpenCode Go, whose gateway rejects
  /// chat requests missing `x-opencode-session` with `400 MissingSessionID`.
  final String _openCodeSessionId = _newOpenCodeSessionId();

  static String _newOpenCodeSessionId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return 'qingka-$hex';
  }

  Map<String, String> _requestHeaders(
    AiConfig config,
    String baseUrl, {
    bool json = false,
  }) {
    final headers = <String, String>{
      'Authorization': 'Bearer ${config.apiKey.trim()}',
    };
    if (json) headers['Content-Type'] = 'application/json';
    if (AiRequestCompatibility.isOpenCodeHost(baseUrl)) {
      headers['x-opencode-session'] = _openCodeSessionId;
      headers['User-Agent'] = 'qingka/1.0.0';
    }
    return headers;
  }

  // Reasoning models count chain-of-thought tokens against max_tokens. Small
  // budgets (e.g. 8 for a ping or 1200 for vision JSON) get spent entirely on
  // reasoning, leaving content empty or truncated.
  static const _minCloudMaxTokens = 4096;
  static const _maxCloudMaxTokens = 16384;

  static const _nonChatKeywords = <String>[
    'embedding',
    'whisper',
    'tts',
    'moderation',
    'image',
    'dall-e',
    'audio',
    'transcribe',
    'realtime',
  ];

  /// Parses an OpenAI-compatible `/models` payload into model ids.
  ///
  /// Throws [AiException] when the payload does not match
  /// `{"data": [{"id": "..."}]}`. Duplicate ids keep their first position.
  static List<String> parseModelIds(dynamic data) {
    if (data is! Map || data['data'] is! List) {
      throw AiException('模型列表返回格式不正确');
    }
    final ids = <String>[];
    for (final item in data['data'] as List) {
      if (item is! Map) throw AiException('模型列表返回格式不正确');
      final id = item['id'];
      if (id is! String || id.trim().isEmpty) {
        throw AiException('模型列表返回格式不正确');
      }
      final value = id.trim();
      if (!ids.contains(value)) ids.add(value);
    }
    return ids;
  }

  /// Keeps chat-capable models and drops embedding/audio/image endpoints.
  static List<String> filterChatModels(List<String> ids) {
    return ids
        .where((id) {
          final lower = id.toLowerCase();
          return !_nonChatKeywords.any(lower.contains);
        })
        .toList(growable: false);
  }

  Future<AiConfig> loadConfig(AppDatabase db) async {
    final baseUrl =
        await db.getSetting(SettingsKeys.aiBaseUrl) ??
        AiConfig.defaults.baseUrl;
    final model =
        await db.getSetting(SettingsKeys.aiModel) ?? AiConfig.defaults.model;
    final enabled = (await db.getSetting(SettingsKeys.aiEnabled)) != 'false';
    final engineRaw = await db.getSetting(SettingsKeys.aiEngine);
    final engine = engineRaw == AiEngine.local.name
        ? AiEngine.local
        : AiEngine.cloud;
    final strictRaw = await db.getSetting(SettingsKeys.strictFoodLibraryMatch);
    final bool? strictMatch = switch (strictRaw) {
      'true' => true,
      'false' => false,
      _ => null,
    };
    final cloudSearch =
        (await db.getSetting(SettingsKeys.cloudEnableSearch)) == 'true';
    final apiKey = await _storage.read(key: _keyStorageKey) ?? '';
    return AiConfig(
      baseUrl: baseUrl,
      model: model,
      apiKey: apiKey,
      enabled: enabled,
      engine: engine,
      strictFoodLibraryMatch: strictMatch,
      cloudEnableSearch: cloudSearch,
    );
  }

  Future<void> saveConfig(AiConfig config, AppDatabase db) async {
    await db.setSetting(
      SettingsKeys.aiBaseUrl,
      normalizeAiBaseUrl(config.baseUrl),
    );
    await db.setSetting(SettingsKeys.aiModel, config.model.trim());
    await db.setSetting(SettingsKeys.aiEnabled, config.enabled.toString());
    await db.setSetting(SettingsKeys.aiEngine, config.engine.name);
    await db.setSetting(
      SettingsKeys.cloudEnableSearch,
      config.cloudEnableSearch.toString(),
    );
    if (config.apiKey.trim().isEmpty) {
      await _storage.delete(key: _keyStorageKey);
    } else {
      await _storage.write(key: _keyStorageKey, value: config.apiKey.trim());
    }
  }

  /// Persists just the recognition engine preference. Kept separate from
  /// [saveConfig] so toggling between cloud and local takes effect immediately
  /// without saving half-edited connection fields.
  Future<void> saveEngine(AiEngine engine, AppDatabase db) async {
    await db.setSetting(SettingsKeys.aiEngine, engine.name);
  }

  Future<void> clearApiKey() async {
    await _storage.delete(key: _keyStorageKey);
  }

  /// Whether [config] can currently recognize food.
  ///
  /// In [AiEngine.local] mode a downloaded local model is required. In cloud
  /// mode either a usable cloud config or a downloaded local model works,
  /// because cloud failures automatically fall back to the local model.
  Future<bool> canRecognize(AiConfig config) async {
    if (!config.enabled) return false;
    if (config.engine == AiEngine.cloud && config.isChatReady) return true;
    return await _readyLocalTier() != null;
  }

  /// Returns the selected local tier when the device supports it and the
  /// model files are downloaded, otherwise null.
  Future<LocalModelTier?> _readyLocalTier() async {
    final local = _localModel;
    if (local == null) return null;
    await local.initialize();
    return local.isReady ? local.selectedTier : null;
  }

  String _localNotReadyMessage() =>
      '本地模型尚未就绪，请到「我的 → AI 功能 → 本地模型」下载模型，或切换到云端 API';

  String _combineFallbackError(AiException cloud, AiException local) {
    final fallbackTier = _localModel?.selectedTier;
    final buffer = StringBuffer('云端请求失败（${cloud.message}）');
    if (_isLocalVisionUnsupported(local) &&
        fallbackTier != null &&
        !fallbackTier.supportsVision) {
      buffer.write(
        '；当前本地回退档位「${fallbackTier.label}」不支持拍照，'
        '可在「本地模型」切换到「2B 主力档」后回退',
      );
    } else {
      buffer.write('，本地模型回退也失败：${local.message}');
    }
    return buffer.toString();
  }

  static bool _isLocalVisionUnsupported(AiException local) {
    return local.message == liteVisionUnsupportedMessage ||
        local.message == textOnlyVisionUnsupportedMessage;
  }

  /// Runs a recognition request using the configured engine.
  ///
  /// - [AiEngine.local]: only [local] is called; cloud is never contacted.
  /// - [AiEngine.cloud]: [cloud] is tried first. Any cloud failure (network,
  ///   HTTP error, malformed response or an incomplete config) automatically
  ///   retries on the downloaded local model when one is ready.
  /// - Without a key and without a local model, [withoutCloud] keeps the
  ///   existing demo/error behavior.
  Future<T> _runRecognition<T>({
    required AiConfig config,
    required Future<T> Function() cloud,
    required Future<T> Function(LocalModelTier tier, {required bool fallback})
    local,
    required Future<T> Function() withoutCloud,
    void Function(RecognitionProgress)? onProgress,
  }) async {
    final localTier = await _readyLocalTier();

    if (config.engine == AiEngine.local) {
      if (localTier == null) throw AiException(_localNotReadyMessage());
      return local(localTier, fallback: false);
    }

    if (!config.isChatReady) {
      if (localTier != null) {
        if (config.hasKey || config.baseUrl.trim().isNotEmpty) {
          onProgress?.call(
            RecognitionProgress(
              stage: RecognitionStage.fallbackToLocal,
              message: config.isChatReady ? '切换到本地模型识别' : '云端未配置完整，使用本地模型离线识别',
            ),
          );
        }
        return local(localTier, fallback: true);
      }
      if (!config.hasKey) {
        return withoutCloud();
      }
    }

    try {
      return await cloud();
    } on AiException catch (cloudError) {
      if (localTier == null) rethrow;
      onProgress?.call(
        const RecognitionProgress(
          stage: RecognitionStage.fallbackToLocal,
          message: '云端识别异常，正在切换本地模型',
        ),
      );
      try {
        return await local(localTier, fallback: true);
      } on AiException catch (localError) {
        throw AiException(_combineFallbackError(cloudError, localError));
      } on LocalModelException catch (localError) {
        throw AiException(
          _combineFallbackError(cloudError, AiException(localError.message)),
        );
      }
    }
  }

  Future<String> _localComplete({
    required LocalModelTier tier,
    required List<LocalPromptMessage> messages,
    required int maxTokens,
    double temperature = 0.1,
    bool jsonMode = true,
    void Function(RecognitionProgress)? onProgress,
  }) async {
    final local = _localModel;
    if (local == null) throw AiException('本地模型未初始化');
    try {
      return await local.complete(
        tier: tier,
        messages: messages,
        maxTokens: maxTokens,
        temperature: temperature,
        jsonMode: jsonMode,
        onProgress: onProgress,
      );
    } on LocalModelException catch (error) {
      throw AiException(error.message);
    }
  }

  /// Fetches the models available to the configured key.
  ///
  /// A 401/403, a timeout and a malformed payload each produce a distinct
  /// [AiException]. An empty model list is valid.
  Future<List<String>> fetchModels(AiConfig config) async {
    final baseUrl = normalizeAiBaseUrl(config.baseUrl);
    if (baseUrl.isEmpty) throw AiException('请填写 Base URL');
    if (!config.hasKey) throw AiException('请先填写 API Key');
    try {
      final response = await _dio
          .get<dynamic>(
            '$baseUrl/models',
            options: Options(
              headers: _requestHeaders(config, baseUrl),
              sendTimeout: _modelsTimeout,
              receiveTimeout: _modelsTimeout,
            ),
          )
          .timeout(_modelsTimeout);
      final status = response.statusCode;
      if (status != null && (status < 200 || status >= 300)) {
        throw AiException('请求失败（$status）');
      }
      return filterChatModels(parseModelIds(response.data));
    } on DioException catch (e) {
      throw AiException(_describeError(e));
    } on TimeoutException {
      throw AiException('请求超时，请检查网络或代理');
    }
  }

  /// Two-step connection test: list models, then call the chosen model.
  ///
  /// Deliberately ignores [AiConfig.enabled] and the daily quota so a disabled
  /// or exhausted configuration can still be verified.
  Future<void> testConnection(AiConfig config) async {
    final baseUrl = normalizeAiBaseUrl(config.baseUrl);
    final model = config.model.trim();
    if (baseUrl.isEmpty || model.isEmpty) {
      throw AiException('请填写 Base URL 和模型名');
    }
    if (!config.hasKey) throw AiException('请先填写 API Key');
    final normalized = config.copyWith(baseUrl: baseUrl, model: model);

    try {
      await fetchModels(normalized);
    } on AiException catch (e) {
      throw AiException('第一步 /models 失败：${e.message}');
    } catch (e) {
      throw AiException('第一步 /models 失败：$e');
    }

    try {
      await _postChat(
        config: normalized,
        baseUrl: baseUrl,
        messages: [
          {'role': 'user', 'content': '只回复 OK'},
        ],
        temperature: 0,
        maxTokens: _minCloudMaxTokens,
        jsonMode: false,
        visionRequest: false,
        timeout: const Duration(seconds: 30),
      );
    } on AiException catch (e) {
      throw AiException('第二步模型调用失败：${e.message}');
    } catch (e) {
      throw AiException('第二步模型调用失败：$e');
    }
  }

  /// Sends an OpenAI-compatible chat completion and returns the message text.
  ///
  /// The app deliberately does not impose a call quota: usage limits belong to
  /// the API provider, and local counters would silently break recording or
  /// recommendations. Repeated background work is still deduplicated by the
  /// callers' caches.
  Future<String> chatCompletion({
    required AiConfig config,
    required List<Map<String, dynamic>> messages,
    double? temperature = 0.2,
    int maxTokens = 700,
    bool jsonMode = false,
    bool visionRequest = false,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    if (!config.enabled) {
      throw AiException('AI 功能已在设置中关闭');
    }
    final baseUrl = normalizeAiBaseUrl(config.baseUrl);
    if (baseUrl.isEmpty) throw AiException('请填写 Base URL');
    final model = config.model.trim();
    if (model.isEmpty) throw AiException('请填写模型名');
    if (!config.hasKey) throw AiException('请先填写 API Key');
    return _postChat(
      config: config.copyWith(baseUrl: baseUrl, model: model),
      baseUrl: baseUrl,
      messages: messages,
      temperature: temperature,
      maxTokens: maxTokens,
      jsonMode: jsonMode,
      visionRequest: visionRequest,
      timeout: timeout,
    );
  }

  Future<AiFoodResult> analyzeImage({
    required String path,
    required AiConfig config,
    void Function(RecognitionProgress)? onProgress,
  }) async {
    if (!config.enabled) {
      throw AiException('AI 功能已在设置中关闭');
    }
    onProgress?.call(
      const RecognitionProgress(
        stage: RecognitionStage.preparingImage,
        message: '正在预处理照片',
      ),
    );
    final file = File(path);
    if (!await file.exists()) {
      throw AiException('图片文件不存在');
    }

    // Offline OCR runs after image preparation and never blocks recognition
    // on failure or timeout. It enriches the local prompt and downstream
    // multi-path library matching.
    onProgress?.call(
      const RecognitionProgress(
        stage: RecognitionStage.scanningText,
        message: '正在离线识别包装文字',
      ),
    );
    String ocrText = '';
    try {
      ocrText = await _photoOcr.extractText(path);
    } catch (_) {
      ocrText = '';
    }

    Future<AiFoodResult> localOp(
      LocalModelTier tier, {
      required bool fallback,
    }) async {
      if (!tier.supportsVision) {
        throw AiException(
          tier == LocalModelTier.lite
              ? liteVisionUnsupportedMessage
              : textOnlyVisionUnsupportedMessage,
        );
      }
      final content = await _localComplete(
        tier: tier,
        messages: [
          const LocalPromptMessage.system(AiPrompts.localPhotoSystem),
          LocalPromptMessage.user(
            AiPrompts.localPhotoInstruction(
              ocrText: ocrText.isEmpty ? null : ocrText,
            ),
            imagePath: path,
          ),
        ],
        maxTokens: 700,
        temperature: 0.1,
        onProgress: onProgress,
      );
      onProgress?.call(
        const RecognitionProgress(
          stage: RecognitionStage.generating,
          message: '正在整理菜品识别结果',
        ),
      );
      final parsed = _parseContent(content);
      return AiFoodResult(
        items: parsed.items,
        note: parsed.note,
        imageQuality: parsed.imageQuality,
        ocrText: ocrText.isEmpty ? null : ocrText,
        local: true,
        fallbackFromCloud: fallback,
      );
    }

    Future<AiFoodResult> cloudOp() async {
      final dataUrl = await _imageDataUrl(file);
      onProgress?.call(
        const RecognitionProgress(
          stage: RecognitionStage.generating,
          message: '正在请求云端视觉模型',
          maxTokens: 1200,
        ),
      );
      final content = await chatCompletion(
        config: config,
        maxTokens: 1200,
        jsonMode: true,
        visionRequest: true,
        timeout: const Duration(seconds: 90),
        messages: <Map<String, dynamic>>[
          {'role': 'system', 'content': AiPrompts.system},
          {
            'role': 'user',
            'content': <Map<String, dynamic>>[
              {'type': 'text', 'text': AiPrompts.photoInstruction},
              {
                'type': 'image_url',
                'image_url': {'url': dataUrl},
              },
            ],
          },
        ],
      );
      final parsed = _parseContent(content);
      return AiFoodResult(
        items: parsed.items,
        note: parsed.note,
        imageQuality: parsed.imageQuality,
        ocrText: ocrText.isEmpty ? null : ocrText,
      );
    }

    return _runRecognition(
      config: config,
      cloud: cloudOp,
      local: localOp,
      onProgress: onProgress,
      withoutCloud: () async {
        await Future<void>.delayed(const Duration(milliseconds: 650));
        return mockResult();
      },
    );
  }

  /// Reads a packaged nutrition label and returns per-100g nutrition plus a
  /// sensible serving. Uses the 2B local vision tier when selected or when the
  /// cloud request fails.
  Future<FoodEstimate> analyzeNutritionLabel({
    required String path,
    required AiConfig config,
  }) async {
    if (!config.enabled) {
      throw AiException('AI 功能已在设置中关闭');
    }
    final file = File(path);
    if (!await file.exists()) {
      throw AiException('图片文件不存在');
    }

    Future<FoodEstimate> localOp(
      LocalModelTier tier, {
      required bool fallback,
    }) async {
      if (!tier.supportsVision) {
        throw AiException(
          tier == LocalModelTier.lite
              ? liteVisionUnsupportedMessage
              : textOnlyVisionUnsupportedMessage,
        );
      }
      final content = await _localComplete(
        tier: tier,
        messages: [
          LocalPromptMessage.system(AiPrompts.label),
          LocalPromptMessage.user(
            '请识别这张包装营养成分表，把营养值统一换算为每 100g。',
            imagePath: path,
          ),
        ],
        maxTokens: 420,
        temperature: 0.05,
      );
      return parseNutritionLabel(
        content,
        local: true,
        fallbackFromCloud: fallback,
      );
    }

    Future<FoodEstimate> cloudOp() async {
      final dataUrl = await _imageDataUrl(file);
      final content = await chatCompletion(
        config: config,
        maxTokens: 600,
        jsonMode: true,
        temperature: 0.05,
        visionRequest: true,
        timeout: const Duration(seconds: 90),
        messages: <Map<String, dynamic>>[
          {'role': 'system', 'content': AiPrompts.label},
          {
            'role': 'user',
            'content': <Map<String, dynamic>>[
              {'type': 'text', 'text': '请识别这张包装营养成分表，把营养值统一换算为每 100g。'},
              {
                'type': 'image_url',
                'image_url': {'url': dataUrl},
              },
            ],
          },
        ],
      );
      return parseNutritionLabel(content);
    }

    return _runRecognition(
      config: config,
      cloud: cloudOp,
      local: localOp,
      withoutCloud: () async =>
          throw AiException('拍营养表需要配置 API Key，或下载 2B 主力档本地模型'),
    );
  }

  /// Parses a nutrition-label OCR response. Values are normalized so
  /// [FoodEstimate.caloriesPer100g] and friends always return per-100g data.
  static FoodEstimate parseNutritionLabel(
    String content, {
    bool local = false,
    bool fallbackFromCloud = false,
  }) {
    final json = decodeJsonObject(content);
    if (json == null) {
      throw AiException('无法解析营养表，请拍清晰一些再试');
    }
    double read(List<String> keys, {double fallback = 0}) {
      for (final key in keys) {
        final value = json[key];
        if (value == null) continue;
        final parsed = _num(value, double.nan).toDouble();
        if (parsed.isFinite) return parsed;
      }
      return fallback;
    }

    final nameText = json['name']?.toString().trim() ?? '';
    final name = nameText.isEmpty ? '包装食品' : nameText;
    var calories = read(const ['calories', 'energy_kcal']);
    if (calories <= 0) {
      final kj = read(const ['energy_kj']);
      if (kj > 0) calories = kj / 4.184;
    }
    if (!calories.isFinite || calories <= 0) {
      throw AiException('没有从营养表中读到热量，请拍清晰一些再试');
    }
    final protein = read(const ['protein_g', 'protein']).clamp(0.0, 500.0);
    final fat = read(const ['fat_g', 'fat']).clamp(0.0, 500.0);
    final carbs = read(const ['carbs_g', 'carbs', 'carbohydrate_g'])
        .clamp(0.0, 500.0);
    final sodium = read(const ['sodium_mg', 'sodium']).clamp(0.0, 20000.0);

    final servingGrams = read(const [
      'serving_grams',
      'serving_size_g',
      'net_content_g',
    ], fallback: 100).clamp(1.0, 3000.0).toDouble();
    var units = parseUnits(json['units']);
    final labelText =
        (json['serving_label'] ?? json['portion_label'])?.toString().trim() ??
        '';
    if (units.isEmpty && servingGrams != 100) {
      units = [FoodUnit(label: '份', grams: servingGrams)];
    }
    final portionGrams = units.isNotEmpty ? units.first.grams : servingGrams;
    final ratio = portionGrams / 100;
    final category = FoodCategories.normalizeOrNull(
      json['category']?.toString(),
    );
    final portionLabel = labelText.isNotEmpty
        ? labelText
        : units.isNotEmpty
        ? '1${units.first.label}'
        : (portionGrams == 100 ? '100 g' : '1 份');
    return FoodEstimate(
      name: name,
      grams: portionGrams,
      calories: (calories * ratio).clamp(0.0, 5000.0).toDouble(),
      proteinG: (protein * ratio).clamp(0.0, 500.0).toDouble(),
      fatG: (fat * ratio).clamp(0.0, 500.0).toDouble(),
      carbsG: (carbs * ratio).clamp(0.0, 500.0).toDouble(),
      sodiumMg: (sodium * ratio).clamp(0.0, 20000.0).toDouble(),
      category: category,
      portionLabel: portionLabel,
      units: units,
      confidence: _num(json['confidence'], 0.7).clamp(0.0, 1.0).toDouble(),
      assumptions: (json['assumptions'] is List)
          ? (json['assumptions'] as List).map((e) => e.toString()).toList()
          : const [],
      local: local,
      fallbackFromCloud: fallbackFromCloud,
    );
  }

  /// Estimates one dish from its name, without a photo.
  ///
  /// The model may return nutrition for a different reference portion; the
  /// result is normalized to [grams] so the caller can rely on the portion it
  /// asked for.
  Future<AiFoodItem> estimateDish({
    required String name,
    required double grams,
    required AiConfig config,
  }) async {
    final query = name.trim();
    if (query.isEmpty) throw AiException('请填写菜名');
    if (!config.enabled) throw AiException('AI 功能已在设置中关闭');
    final safeGrams = grams.clamp(1.0, 3000.0).toDouble();
    final userPrompt = '菜名：$query\n份量：${safeGrams.round()}g';

    Future<AiFoodItem> localOp(
      LocalModelTier tier, {
      required bool fallback,
    }) async {
      final content = await _localComplete(
        tier: tier,
        messages: [
          LocalPromptMessage.system(AiPrompts.estimate),
          LocalPromptMessage.user(userPrompt),
        ],
        maxTokens: 400,
        temperature: 0.05,
      );
      final item = parseFoodEstimate(
        content,
        fallbackName: query,
        fallbackGrams: safeGrams,
      );
      return item.copyWith(
        assumptions: [...item.assumptions, '本地模型估算'],
        local: true,
        fallbackFromCloud: fallback,
      );
    }

    Future<AiFoodItem> cloudOp() async {
      final content = await chatCompletion(
        config: config,
        maxTokens: 500,
        jsonMode: true,
        temperature: 0.1,
        timeout: const Duration(seconds: 30),
        messages: <Map<String, dynamic>>[
          {'role': 'system', 'content': AiPrompts.estimate},
          {'role': 'user', 'content': userPrompt},
        ],
      );
      return parseFoodEstimate(
        content,
        fallbackName: query,
        fallbackGrams: safeGrams,
      );
    }

    return _runRecognition(
      config: config,
      cloud: cloudOp,
      local: localOp,
      withoutCloud: () async => throw AiException('请先配置 API Key 或下载本地模型'),
    );
  }

  /// Estimates a typical serving (grams, common units and nutrition) for a
  /// named dish. Used when creating a custom food so the model picks a
  /// sensible portion such as 1 个汤包 ≈ 35g instead of defaulting to 100g.
  Future<FoodEstimate> estimateDishProfile({
    required String name,
    required AiConfig config,
  }) async {
    final query = name.trim();
    if (query.isEmpty) throw AiException('请填写菜名');
    if (!config.enabled) throw AiException('AI 功能已在设置中关闭');

    Future<FoodEstimate> localOp(
      LocalModelTier tier, {
      required bool fallback,
    }) async {
      final content = await _localComplete(
        tier: tier,
        messages: [
          LocalPromptMessage.system(AiPrompts.profile),
          LocalPromptMessage.user('菜名：$query'),
        ],
        maxTokens: 500,
        temperature: 0.05,
      );
      final estimate = parseFoodProfile(content, fallbackName: query);
      return estimate.copyWith(
        assumptions: [...estimate.assumptions, '本地模型估算'],
        local: true,
        fallbackFromCloud: fallback,
      );
    }

    Future<FoodEstimate> cloudOp() async {
      final content = await chatCompletion(
        config: config,
        maxTokens: 600,
        jsonMode: true,
        temperature: 0.1,
        timeout: const Duration(seconds: 30),
        messages: <Map<String, dynamic>>[
          {'role': 'system', 'content': AiPrompts.profile},
          {'role': 'user', 'content': '菜名：$query'},
        ],
      );
      return parseFoodProfile(content, fallbackName: query);
    }

    return _runRecognition(
      config: config,
      cloud: cloudOp,
      local: localOp,
      withoutCloud: () async => throw AiException('请先配置 API Key 或下载本地模型'),
    );
  }

  /// Parses the serving-profile estimate response. Kept static for tests.
  static FoodEstimate parseFoodProfile(
    String content, {
    required String fallbackName,
  }) {
    final json = decodeJsonObject(content);
    if (json == null) {
      throw AiException('无法解析营养估算结果，请稍后重试');
    }
    final name = (json['name']?.toString().trim().isNotEmpty ?? false)
        ? json['name'].toString().trim()
        : fallbackName;
    final rawGrams = _num(json['grams'], 100).clamp(1.0, 3000.0).toDouble();
    var units = parseUnits(json['units']);
    final labelText = json['portion_label']?.toString().trim() ?? '';
    if (units.isEmpty && labelText.isNotEmpty) {
      final legacy = legacyUnitFromPortionLabel(labelText, rawGrams);
      if (legacy != null) units = [legacy];
    }
    final servingGrams = units.isNotEmpty ? units.first.grams : rawGrams;
    final ratio = servingGrams / rawGrams;
    final calories = _num(json['calories'], 0).toDouble();
    if (!calories.isFinite || calories <= 0) {
      throw AiException('无法估算「$name」的营养，请稍后重试');
    }
    final category = FoodCategories.normalizeOrNull(
      json['category']?.toString(),
    );
    final label = labelText.isNotEmpty
        ? labelText
        : units.isNotEmpty
        ? '1${units.first.label}'
        : '1 份';
    return FoodEstimate(
      name: name,
      grams: servingGrams,
      calories: (calories * ratio).clamp(0.0, 5000.0).toDouble(),
      proteinG: (_num(json['protein_g'], 0) * ratio)
          .clamp(0.0, 500.0)
          .toDouble(),
      fatG: (_num(json['fat_g'], 0) * ratio).clamp(0.0, 500.0).toDouble(),
      carbsG: (_num(json['carbs_g'], 0) * ratio).clamp(0.0, 500.0).toDouble(),
      sodiumMg: (_num(json['sodium_mg'], 0) * ratio)
          .clamp(0.0, 20000.0)
          .toDouble(),
      category: category,
      portionLabel: label,
      units: units,
      confidence: _num(json['confidence'], 0.6).clamp(0.0, 1.0).toDouble(),
      assumptions: (json['assumptions'] is List)
          ? (json['assumptions'] as List).map((e) => e.toString()).toList()
          : const [],
    );
  }

  /// Parses a list of `{label, grams}` unit objects, dropping invalid or
  /// duplicate entries.
  static List<FoodUnit> parseUnits(dynamic raw) {
    if (raw is! List) return const [];
    final units = <FoodUnit>[];
    final labels = <String>{};
    for (final entry in raw) {
      if (entry is! Map) continue;
      final label = entry['label']?.toString().trim() ?? '';
      final grams = _num(entry['grams'], 0).toDouble();
      if (label.isEmpty || !grams.isFinite || grams < 0.1 || grams > 3000) {
        continue;
      }
      if (!labels.add(label)) continue;
      units.add(FoodUnit(label: label, grams: grams));
      if (units.length >= 6) break;
    }
    return units;
  }

  /// Parses the name-only estimate response. Kept static for unit tests.
  static AiFoodItem parseFoodEstimate(
    String content, {
    required String fallbackName,
    required double fallbackGrams,
  }) {
    final json = decodeJsonObject(content);
    if (json == null) {
      throw AiException('无法解析营养估算结果，请稍后重试');
    }
    final name = (json['name']?.toString().trim().isNotEmpty ?? false)
        ? json['name'].toString().trim()
        : fallbackName;
    final requested = fallbackGrams.clamp(1.0, 3000.0).toDouble();
    final returned = _num(
      json['grams'],
      requested,
    ).clamp(1.0, 3000.0).toDouble();
    final ratio = requested / returned;
    final calories = _num(json['calories'], 0).toDouble();
    if (!calories.isFinite || calories <= 0) {
      throw AiException('无法估算「$name」的营养，请稍后重试');
    }
    final category = FoodCategories.normalizeOrNull(
      json['category']?.toString(),
    );
    return AiFoodItem(
      name: name,
      grams: requested,
      calories: (calories * ratio).clamp(0.0, 5000.0).toDouble(),
      proteinG: (_num(json['protein_g'], 0) * ratio)
          .clamp(0.0, 500.0)
          .toDouble(),
      fatG: (_num(json['fat_g'], 0) * ratio).clamp(0.0, 500.0).toDouble(),
      carbsG: (_num(json['carbs_g'], 0) * ratio).clamp(0.0, 500.0).toDouble(),
      sodiumMg: (_num(json['sodium_mg'], 0) * ratio)
          .clamp(0.0, 20000.0)
          .toDouble(),
      confidence: _num(json['confidence'], 0.6).clamp(0.0, 1.0).toDouble(),
      assumptions: (json['assumptions'] is List)
          ? (json['assumptions'] as List).map((e) => e.toString()).toList()
          : const [],
      category: category,
    );
  }

  /// Parses a free-form meal description such as "中午吃了两碗米饭和番茄炒蛋".
  ///
  /// [draft] is the current pending list; follow-up messages can add, change
  /// or remove entries, and the model returns the complete updated list.
  /// Without a cloud config or local model a fixed demo result is returned
  /// like [analyzeImage].
  Future<AiDescribeResult> describeMeal({
    required String message,
    required List<AiFoodItem> draft,
    required AiConfig config,
    void Function(RecognitionProgress)? onProgress,
  }) async {
    final text = message.trim();
    if (text.isEmpty) throw AiException('先说说你吃了什么');
    if (!config.enabled) {
      throw AiException('AI 功能已在设置中关闭');
    }
    final draftJson = jsonEncode([
      for (final item in draft)
        {
          'name': item.name,
          if (item.quantity != null) 'quantity': item.quantity,
          if (item.unit != null && item.unit!.isNotEmpty) 'unit': item.unit,
          'grams': item.grams,
        },
    ]);

    Future<AiDescribeResult> localOp(
      LocalModelTier tier, {
      required bool fallback,
    }) async {
      if (tier == LocalModelTier.lite) {
        final issue = liteDescribeIssue(text, draft);
        if (issue != null) throw AiException(issue);
        final content = await _localComplete(
          tier: tier,
          messages: [
            LocalPromptMessage.system(AiPrompts.liteDescribe),
            LocalPromptMessage.user('最新一句话：$text'),
          ],
          maxTokens: 260,
          temperature: 0.05,
          onProgress: onProgress,
        );
        final parsed = parseDescribeResult(content);
        final items = collapseLiteItems(parsed.items, text);
        if (items == null) {
          throw AiException(liteMultiItemMessage);
        }
        return AiDescribeResult(
          items: items,
          mealType: parsed.mealType,
          reply: parsed.reply,
          note: parsed.note,
          local: true,
          fallbackFromCloud: fallback,
        );
      }
      final content = await _localComplete(
        tier: tier,
        messages: [
          LocalPromptMessage.system(AiPrompts.describe),
          LocalPromptMessage.user('当前待记录清单：$draftJson\n最新一句话：$text'),
        ],
        maxTokens: 900,
        temperature: 0.1,
        onProgress: onProgress,
      );
      final parsed = parseDescribeResult(content);
      return AiDescribeResult(
        items: parsed.items,
        mealType: parsed.mealType,
        reply: parsed.reply,
        note: parsed.note,
        local: true,
        fallbackFromCloud: fallback,
      );
    }

    Future<AiDescribeResult> cloudOp() async {
      onProgress?.call(
        const RecognitionProgress(
          stage: RecognitionStage.analyzingText,
          message: '正在请求云端模型理解描述',
        ),
      );
      final content = await chatCompletion(
        config: config,
        maxTokens: 1200,
        temperature: 0.1,
        jsonMode: true,
        timeout: const Duration(seconds: 45),
        messages: <Map<String, dynamic>>[
          {'role': 'system', 'content': AiPrompts.describe},
          {'role': 'user', 'content': '当前待记录清单：$draftJson\n最新一句话：$text'},
        ],
      );
      return parseDescribeResult(content);
    }

    return _runRecognition(
      config: config,
      cloud: cloudOp,
      local: localOp,
      onProgress: onProgress,
      withoutCloud: () async {
        await Future<void>.delayed(const Duration(milliseconds: 650));
        return mockDescribe();
      },
    );
  }

  /// Keeps a 0.8B lite response to the single food the user described.
  ///
  /// The tier rejects multi-food input before inference, so more than one
  /// returned item is a tiny-model artifact: duplicated entries, the prompt's
  /// example slipping in, or a split of the same dish. Entries unrelated to
  /// [text] are dropped, nested duplicates collapse to the more specific name,
  /// and multiple distinct foods that match [text] still return null so the
  /// caller reports [liteMultiItemMessage].
  static List<AiFoodItem>? collapseLiteItems(
    List<AiFoodItem> items,
    String text,
  ) {
    if (items.length <= 1) return items;
    String normalize(String value) => value.replaceAll(RegExp(r'\s+'), '');
    final query = normalize(text);
    final deduped = <String, AiFoodItem>{};
    for (final item in items) {
      final key = normalize(item.name);
      if (key.isEmpty) continue;
      deduped.putIfAbsent(key, () => item);
    }
    if (deduped.length == 1) return deduped.values.toList();
    var relevant = deduped.values.where((item) {
      final name = normalize(item.name);
      return query.contains(name) || name.contains(query);
    }).toList();
    if (relevant.isEmpty) return null;
    if (relevant.length > 1) {
      final names = relevant.map((item) => normalize(item.name)).toList();
      final nested = names.every(
        (a) => names.every((b) => a.contains(b) || b.contains(a)),
      );
      if (!nested) return null;
      relevant.sort(
        (a, b) => normalize(b.name).length.compareTo(normalize(a.name).length),
      );
    }
    return [relevant.first];
  }

  /// Parses the JSON returned by [describeMeal]. Kept static for unit tests.
  ///
  /// A missing or non-list `items` field is treated as a malformed response so
  /// the caller never wipes the pending draft on an unexpected payload. An
  /// empty list is valid (the user may have deleted everything or only asked
  /// a question) as long as the model explains it in `reply`.
  static AiDescribeResult parseDescribeResult(String content) {
    final json = decodeJsonObject(content);
    if (json == null) {
      throw AiException('无法解析记录内容，请稍后重试');
    }
    final rawItems = json['items'];
    if (rawItems is! List) {
      throw AiException('无法解析记录内容，请稍后重试');
    }
    final items = <AiFoodItem>[];
    for (final raw in rawItems) {
      if (raw is! Map) continue;
      final name = raw['name']?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      final grams = _num(raw['grams'], 100).clamp(1, 3000).toDouble();
      final unitText = raw['unit']?.toString().trim() ?? '';
      final unit = unitText.isEmpty ? null : unitText;
      final rawQuantity = _num(raw['quantity'], 0).toDouble();
      final quantity = unit != null && rawQuantity.isFinite && rawQuantity > 0
          ? rawQuantity.clamp(0.01, 100.0).toDouble()
          : null;
      final category = FoodCategories.normalizeOrNull(
        raw['category']?.toString(),
      );
      items.add(
        AiFoodItem(
          name: name,
          grams: grams,
          calories: _num(raw['calories'], 0).clamp(0, 5000).toDouble(),
          proteinG: _num(raw['protein_g'], 0).clamp(0, 500).toDouble(),
          fatG: _num(raw['fat_g'], 0).clamp(0, 500).toDouble(),
          carbsG: _num(raw['carbs_g'], 0).clamp(0, 500).toDouble(),
          sodiumMg: _num(raw['sodium_mg'], 0).clamp(0, 20000).toDouble(),
          confidence: _num(raw['confidence'], 0.6).clamp(0.0, 1.0).toDouble(),
          assumptions: (raw['assumptions'] is List)
              ? (raw['assumptions'] as List).map((e) => e.toString()).toList()
              : const [],
          category: category,
          quantity: quantity,
          unit: unit,
        ),
      );
    }
    final mealRaw = json['meal_type']?.toString().trim();
    final mealType =
        const {'breakfast', 'lunch', 'dinner', 'snack'}.contains(mealRaw)
        ? mealRaw
        : null;
    final replyText = json['reply']?.toString().trim() ?? '';
    final noteText = json['note']?.toString().trim() ?? '';
    if (items.isEmpty && replyText.isEmpty) {
      throw AiException('没有听懂你吃了什么，请换个说法再试一次');
    }
    return AiDescribeResult(
      items: items,
      mealType: mealType,
      reply: replyText.isEmpty ? null : replyText,
      note: noteText.isEmpty ? null : noteText,
    );
  }

  AiDescribeResult mockDescribe() => AiMockResults.describe;

  AiFoodResult mockResult() => AiMockResults.image;

  Future<String> _postChat({
    required AiConfig config,
    required String baseUrl,
    required List<Map<String, dynamic>> messages,
    required double? temperature,
    required int maxTokens,
    required bool jsonMode,
    required bool visionRequest,
    required Duration timeout,
  }) async {
    var effectiveMaxTokens = maxTokens
        .clamp(_minCloudMaxTokens, _maxCloudMaxTokens)
        .toInt();
    var effectiveTemperature = temperature;
    var withJsonMode = jsonMode;
    var useCompletionTokens = false;

    Future<Response<dynamic>> send() {
      final body = <String, dynamic>{
        'model': config.model.trim(),
        'temperature': ?effectiveTemperature,
        if (useCompletionTokens)
          'max_completion_tokens': effectiveMaxTokens
        else
          'max_tokens': effectiveMaxTokens,
        'messages': messages,
        if (withJsonMode) 'response_format': {'type': 'json_object'},
        ...?OnlineFoodSearchService.cloudSearchExtraBody(config: config),
      };
      return _dio
          .post<dynamic>(
            '$baseUrl/chat/completions',
            data: body,
            options: Options(
              headers: _requestHeaders(config, baseUrl, json: true),
              sendTimeout: timeout,
              receiveTimeout: timeout,
            ),
          )
          .timeout(timeout);
    }

    // Retry independently for each rejected parameter (OpenAI reasoning models
    // reject `temperature` and `max_tokens`, many third-party gateways reject
    // `response_format`), and double the budget (up to [_maxCloudMaxTokens])
    // when reasoning tokens consume the cap.
    var retriedJsonMode = false;
    var retriedTemperature = false;
    var retriedTokenParam = false;

    while (true) {
      final Response<dynamic> candidate;
      try {
        candidate = await send();
      } on DioException catch (e) {
        final text = '${e.response?.data ?? ''} ${e.message ?? ''}'
            .toLowerCase();
        final isParamError = AiRequestCompatibility.rejectsJsonMode(text);
        if (visionRequest && _isVisionUnsupported(e) && !isParamError) {
          throw AiException('当前模型不支持图片输入，请切换到支持视觉的模型');
        }
        final status = e.response?.statusCode;
        if (status == 400 || status == 422) {
          if (withJsonMode &&
              !retriedJsonMode &&
              AiRequestCompatibility.rejectsJsonMode(text)) {
            withJsonMode = false;
            retriedJsonMode = true;
            continue;
          }
          if (effectiveTemperature != null &&
              !retriedTemperature &&
              AiRequestCompatibility.rejectsTemperature(text)) {
            // Reasoning models (o-series, gpt-5, deepseek-reasoner) only accept
            // their default temperature; omit it rather than sending a value.
            effectiveTemperature = null;
            retriedTemperature = true;
            continue;
          }
          if (!useCompletionTokens &&
              !retriedTokenParam &&
              AiRequestCompatibility.rejectsMaxTokens(text)) {
            useCompletionTokens = true;
            retriedTokenParam = true;
            continue;
          }
        }
        // Some gateways surface reasoning budget exhaustion as HTTP 502 with
        // an "empty reply ... spent on reasoning" message instead of a 200 with
        // finish_reason=length. Treat those like a truncated reply and retry
        // with a larger token budget.
        if (effectiveMaxTokens < _maxCloudMaxTokens &&
            AiRequestCompatibility.isReasoningBudgetError(text)) {
          effectiveMaxTokens = (effectiveMaxTokens * 2)
              .clamp(0, _maxCloudMaxTokens)
              .toInt();
          continue;
        }
        throw AiException(_describeError(e));
      } on TimeoutException {
        throw AiException('请求超时，请检查网络或代理');
      }

      final status = candidate.statusCode;
      if (status != null && (status < 200 || status >= 300)) {
        throw AiException('请求失败（$status）');
      }
      if (effectiveMaxTokens < _maxCloudMaxTokens &&
          _isTruncatedOrEmptyCompletion(candidate.data)) {
        effectiveMaxTokens = (effectiveMaxTokens * 2)
            .clamp(0, _maxCloudMaxTokens)
            .toInt();
        continue;
      }
      return _extractContent(candidate.data, jsonMode: jsonMode);
    }
  }

  bool _isTruncatedOrEmptyCompletion(dynamic data) {
    if (data is! Map) return false;
    final choices = data['choices'];
    if (choices is! List || choices.isEmpty) return false;
    final first = choices.first;
    if (first is! Map) return false;
    final message = first['message'];
    // When reasoning_content already carries a complete JSON answer, use it
    // directly instead of spending a second request.
    if (message is Map &&
        message['content'] is String &&
        decodeJsonObject(message['content'] as String) == null &&
        message['reasoning_content'] is String &&
        decodeJsonObject(message['reasoning_content'] as String) != null) {
      return false;
    }
    if (first['finish_reason']?.toString() == 'length') return true;
    if (message is Map) {
      final content = message['content'];
      if (content == null || (content is String && content.trim().isEmpty)) {
        return true;
      }
    }
    return false;
  }

  bool _isVisionUnsupported(DioException e) {
    final status = e.response?.statusCode;
    if (status != 400 && status != 422) return false;
    final data = e.response?.data;
    final String body;
    if (data == null) {
      body = '';
    } else if (data is String) {
      body = data;
    } else {
      body = _stringify(data);
    }
    final haystack =
        '${e.message ?? ''} ${e.response?.statusMessage ?? ''} $body'
            .toLowerCase();
    return AiRequestCompatibility.rejectsImages(haystack);
  }

  String _stringify(dynamic data) {
    try {
      return jsonEncode(data);
    } catch (_) {
      return data.toString();
    }
  }

  String _describeError(DioException e) {
    final status = e.response?.statusCode;
    if (status == 401 || status == 403) {
      return 'API Key 无效或无权限（$status）';
    }
    if (status == 429) {
      return '请求太频繁或额度不足（429）';
    }
    if (status != null) {
      final data = e.response?.data;
      String message;
      if (data is Map) {
        final error = data['error'];
        if (error is Map && error['message'] != null) {
          message = '${error['message']}';
        } else if (error is String) {
          message = error;
        } else {
          message = '${data['message'] ?? data}';
        }
      } else {
        message = data?.toString() ?? '未知错误';
      }
      return '请求失败（$status）：$message';
    }
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout) {
      return '请求超时，请检查网络或代理';
    }
    return '请求失败：${e.message ?? e.type.name}';
  }

  Future<String> _imageDataUrl(File file) async {
    try {
      final bytes = await file.readAsBytes();
      return 'data:image/jpeg;base64,${base64Encode(bytes)}';
    } on FileSystemException catch (error) {
      throw AiException('读取图片失败：${error.message}');
    }
  }

  String _extractContent(dynamic data, {bool jsonMode = false}) {
    if (data is! Map) throw AiException('返回格式不是 JSON 对象');
    if (data['error'] != null) {
      final error = data['error'];
      final detail = error is Map
          ? (error['message'] ?? error['code'] ?? error).toString()
          : error.toString();
      throw AiException('模型返回错误：$detail');
    }
    final choices = data['choices'];
    if (choices is! List || choices.isEmpty) {
      throw AiException('模型没有返回结果');
    }
    final first = choices.first;
    if (first is! Map) throw AiException('模型返回格式不正确');
    final message = first['message'];
    final content = message is Map ? message['content'] : null;
    var text = '';
    if (content is String) {
      text = content;
    } else if (content is List) {
      final parts = <String>[];
      for (final part in content) {
        if (part is Map && part['text'] is String) {
          parts.add(part['text'] as String);
        } else if (part is String) {
          parts.add(part);
        }
      }
      if (parts.isNotEmpty) text = parts.join('\n');
    }

    if (jsonMode && decodeJsonObject(text) == null) {
      // Reasoning models put thinking into `reasoning_content` when `content`
      // is empty or an answer ends mid-stream; salvage a JSON block from it
      // before giving up so callers don't lose a valid answer.
      final reasoning = message is Map ? message['reasoning_content'] : null;
      if (reasoning is String && decodeJsonObject(reasoning) != null) {
        return reasoning;
      }
    }
    if (text.trim().isNotEmpty) return text;
    final finishReason = first['finish_reason']?.toString();
    if (finishReason == 'length') {
      throw AiException('模型输出达到长度上限被截断，未返回完整内容');
    }
    throw AiException('模型返回内容为空');
  }

  AiFoodResult _parseContent(String content) {
    final json = decodeJsonObject(content);
    if (json == null) {
      throw AiException(
        content.trim().isEmpty ? '模型没有返回内容，请检查模型是否支持图片识别' : '模型没有返回可解析的 JSON',
      );
    }
    final rawDishes = json['dishes'];
    if (rawDishes is! List || rawDishes.isEmpty) {
      throw AiException(json['note']?.toString() ?? '没有识别到食物，请换一张照片');
    }
    final items = <AiFoodItem>[];
    for (final raw in rawDishes) {
      if (raw is! Map) continue;
      final name = raw['name']?.toString().trim();
      if (name == null || name.isEmpty) continue;
      final grams = _num(raw['grams'], 100).clamp(1, 3000).toDouble();
      final calories = _num(raw['calories'], 0).clamp(0, 5000).toDouble();
      final range = raw['grams_range'];
      final calRange = raw['calories_range'];
      final category = FoodCategories.normalizeOrNull(
        raw['category']?.toString(),
      );
      final unitText = raw['unit']?.toString().trim() ?? '';
      final unit = unitText.isEmpty ? null : unitText;
      final rawQty = _num(raw['quantity'], 0).toDouble();
      final quantity = unit != null && rawQty.isFinite && rawQty > 0
          ? rawQty.clamp(0.01, 100.0).toDouble()
          : null;
      final rawAlternatives = raw['alternatives'];
      final alternatives = <String>[];
      if (rawAlternatives is List) {
        for (final e in rawAlternatives) {
          final alt = e.toString().trim();
          if (alt.isNotEmpty && alt != name && !alternatives.contains(alt)) {
            alternatives.add(alt);
          }
        }
      }
      items.add(
        AiFoodItem(
          name: name,
          grams: grams,
          calories: calories,
          proteinG: _num(raw['protein_g'], 0).clamp(0, 500).toDouble(),
          fatG: _num(raw['fat_g'], 0).clamp(0, 500).toDouble(),
          carbsG: _num(raw['carbs_g'], 0).clamp(0, 500).toDouble(),
          sodiumMg: _num(raw['sodium_mg'], 0).clamp(0, 20000).toDouble(),
          confidence: _num(raw['confidence'], 0.6).clamp(0.0, 1.0).toDouble(),
          gramsMin: range is List && range.length >= 2
              ? _num(range[0], grams).toDouble()
              : null,
          gramsMax: range is List && range.length >= 2
              ? _num(range[1], grams).toDouble()
              : null,
          caloriesMin: calRange is List && calRange.length >= 2
              ? _num(calRange[0], calories).toDouble()
              : null,
          caloriesMax: calRange is List && calRange.length >= 2
              ? _num(calRange[1], calories).toDouble()
              : null,
          assumptions: (raw['assumptions'] is List)
              ? (raw['assumptions'] as List).map((e) => e.toString()).toList()
              : const [],
          category: category,
          quantity: quantity,
          unit: unit,
          alternatives: alternatives.take(3).toList(),
          bbox: parseBbox(raw['bbox']),
          units: parseUnits(raw['units']),
          portionLabel: raw['portion_label']?.toString().trim().isEmpty ?? true
              ? null
              : raw['portion_label'].toString().trim(),
        ),
      );
    }
    if (items.isEmpty) {
      throw AiException('没有识别到食物，请换一张照片');
    }
    return AiFoodResult(
      items: items,
      note: json['note']?.toString(),
      imageQuality: json['image_quality']?.toString(),
    );
  }

  /// Accepts `[x, y, width, height]` in normalized 0-1 coordinates (or a
  /// same-shaped map) and clamps the region to the image. Returns null when
  /// the region is missing or degenerate.
  static List<double>? parseBbox(dynamic value) {
    double? read(dynamic source, List<String> keys) {
      if (source is List && source.length >= 4) {
        final index = switch (keys.first) {
          'x' || 'left' => 0,
          'y' || 'top' => 1,
          'w' || 'width' => 2,
          _ => 3,
        };
        return _num(source[index], 0).toDouble();
      }
      if (source is Map) {
        for (final key in keys) {
          final raw = source[key];
          if (raw is num) return raw.toDouble();
          if (raw is String) {
            final parsed = double.tryParse(raw);
            if (parsed != null) return parsed;
          }
        }
      }
      return null;
    }

    final x = read(value, const ['x', 'left']);
    final y = read(value, const ['y', 'top']);
    final w = read(value, const ['w', 'width']);
    final h = read(value, const ['h', 'height']);
    if (x == null || y == null || w == null || h == null) return null;
    if (![x, y, w, h].every((v) => v.isFinite)) return null;
    final left = x.clamp(0.0, 0.99);
    final top = y.clamp(0.0, 0.99);
    final width = w.clamp(0.01, 1.0 - left);
    final height = h.clamp(0.01, 1.0 - top);
    if (width < 0.02 || height < 0.02) return null;
    return [left, top, width, height];
  }

  static Map<String, dynamic>? decodeJsonObject(String content) {
    var text = _stripThinkingBlocks(content).trim();
    if (text.isEmpty) return null;
    return AiResponseParser.extractJsonObject(text);
  }

  static String _stripThinkingBlocks(String content) {
    var text = content.replaceAll(
      RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false),
      '',
    );
    final lastClose = text.toLowerCase().lastIndexOf('</think>');
    if (lastClose >= 0) {
      text = text.substring(lastClose + '</think>'.length);
    }
    final openThink = text.toLowerCase().indexOf('<think>');
    if (openThink >= 0) {
      text = text.substring(0, openThink);
    }
    return text;
  }

  static num _num(dynamic value, num fallback) {
    if (value is num) return value;
    if (value is String) return num.tryParse(value) ?? fallback;
    return fallback;
  }
}
