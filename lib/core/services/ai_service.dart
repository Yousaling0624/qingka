import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../db/app_database.dart';
import '../models/models.dart';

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
  AiService({Dio? dio, FlutterSecureStorage? storage})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 60),
            ),
          ),
      _storage = storage ?? const FlutterSecureStorage();

  final Dio _dio;
  final FlutterSecureStorage _storage;
  static const _keyStorageKey = 'ai.apiKey';
  static const _modelsTimeout = Duration(seconds: 15);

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
    final apiKey = await _storage.read(key: _keyStorageKey) ?? '';
    return AiConfig(
      baseUrl: baseUrl,
      model: model,
      apiKey: apiKey,
      enabled: enabled,
    );
  }

  Future<void> saveConfig(AiConfig config, AppDatabase db) async {
    await db.setSetting(
      SettingsKeys.aiBaseUrl,
      normalizeAiBaseUrl(config.baseUrl),
    );
    await db.setSetting(SettingsKeys.aiModel, config.model.trim());
    await db.setSetting(SettingsKeys.aiEnabled, config.enabled.toString());
    if (config.apiKey.trim().isEmpty) {
      await _storage.delete(key: _keyStorageKey);
    } else {
      await _storage.write(key: _keyStorageKey, value: config.apiKey.trim());
    }
  }

  Future<void> clearApiKey() async {
    await _storage.delete(key: _keyStorageKey);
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
              headers: {'Authorization': 'Bearer ${config.apiKey.trim()}'},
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
        maxTokens: 8,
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
    double temperature = 0.2,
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
  }) async {
    if (!config.enabled) {
      throw AiException('AI 功能已在设置中关闭');
    }
    if (!config.hasKey) {
      await Future<void>.delayed(const Duration(milliseconds: 650));
      return mockResult();
    }

    final file = File(path);
    if (!await file.exists()) {
      throw AiException('图片文件不存在');
    }
    final bytes = await file.readAsBytes();
    final dataUrl = 'data:image/jpeg;base64,${base64Encode(bytes)}';
    final content = await chatCompletion(
      config: config,
      maxTokens: 700,
      jsonMode: true,
      visionRequest: true,
      messages: <Map<String, dynamic>>[
        {'role': 'system', 'content': _systemPrompt},
        {
          'role': 'user',
          'content': <Map<String, dynamic>>[
            {
              'type': 'text',
              'text': '请分析这张食物照片，优先按整餐识别；盖饭、便当、面食套餐请合并成一条记录，再估算份量与营养。',
            },
            {
              'type': 'image_url',
              'image_url': {'url': dataUrl},
            },
          ],
        },
      ],
    );
    return _parseContent(content);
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
    if (!config.hasKey) throw AiException('请先填写 API Key');
    final safeGrams = grams.clamp(1.0, 3000.0).toDouble();
    final content = await chatCompletion(
      config: config,
      maxTokens: 500,
      jsonMode: true,
      temperature: 0.1,
      timeout: const Duration(seconds: 30),
      messages: <Map<String, dynamic>>[
        {'role': 'system', 'content': _estimatePrompt},
        {'role': 'user', 'content': '菜名：$query\n份量：${safeGrams.round()}g'},
      ],
    );
    return parseFoodEstimate(
      content,
      fallbackName: query,
      fallbackGrams: safeGrams,
    );
  }

  /// Parses the name-only estimate response. Kept static for unit tests.
  static AiFoodItem parseFoodEstimate(
    String content, {
    required String fallbackName,
    required double fallbackGrams,
  }) {
    final json = _decodeJsonObject(content);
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
    final category = json['category']?.toString().trim();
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
      category: category == null || category.isEmpty ? null : category,
    );
  }

  AiFoodResult mockResult() {
    const kungPao = AiFoodItem(
      name: '宫保鸡丁',
      grams: 220,
      calories: 440,
      proteinG: 33,
      fatG: 26.4,
      carbsG: 17.6,
      sodiumMg: 1540,
      confidence: 0.72,
      gramsMin: 160,
      gramsMax: 300,
      caloriesMin: 320,
      caloriesMax: 540,
      assumptions: ['按餐馆做法估算', '未包含米饭'],
      category: '菜品',
    );
    const rice = AiFoodItem(
      name: '米饭',
      grams: 150,
      calories: 174,
      proteinG: 3.9,
      fatG: 0.45,
      carbsG: 38.85,
      sodiumMg: 3,
      confidence: 0.9,
      gramsMin: 120,
      gramsMax: 200,
      caloriesMin: 140,
      caloriesMax: 230,
      assumptions: ['按一碗估算'],
      category: '主食',
    );
    return const AiFoodResult(
      items: [kungPao, rice],
      note: '演示识别：接入模型后会替换为真实结果。',
      imageQuality: 'good',
      mock: true,
    );
  }

  Future<String> _postChat({
    required AiConfig config,
    required String baseUrl,
    required List<Map<String, dynamic>> messages,
    required double temperature,
    required int maxTokens,
    required bool jsonMode,
    required bool visionRequest,
    required Duration timeout,
  }) async {
    Future<Response<dynamic>> send(bool withJsonMode) {
      final body = <String, dynamic>{
        'model': config.model.trim(),
        'temperature': temperature,
        'max_tokens': maxTokens,
        'messages': messages,
        if (withJsonMode) 'response_format': {'type': 'json_object'},
      };
      return _dio
          .post<dynamic>(
            '$baseUrl/chat/completions',
            data: body,
            options: Options(
              headers: {
                'Authorization': 'Bearer ${config.apiKey.trim()}',
                'Content-Type': 'application/json',
              },
              sendTimeout: timeout,
              receiveTimeout: timeout,
            ),
          )
          .timeout(timeout);
    }

    Response<dynamic> response;
    try {
      response = await send(jsonMode);
    } on DioException catch (e) {
      if (visionRequest && _isVisionUnsupported(e)) {
        throw AiException('当前模型不支持图片输入，请切换到支持视觉的模型');
      }
      if (jsonMode && e.response?.statusCode == 400) {
        try {
          response = await send(false);
        } on DioException catch (retryError) {
          if (visionRequest && _isVisionUnsupported(retryError)) {
            throw AiException('当前模型不支持图片输入，请切换到支持视觉的模型');
          }
          throw AiException(_describeError(retryError));
        } on TimeoutException {
          throw AiException('请求超时，请检查网络或代理');
        }
      } else {
        throw AiException(_describeError(e));
      }
    } on TimeoutException {
      throw AiException('请求超时，请检查网络或代理');
    }

    final status = response.statusCode;
    if (status != null && (status < 200 || status >= 300)) {
      throw AiException('请求失败（$status）');
    }
    return _extractContent(response.data);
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
    return haystack.contains('image') ||
        haystack.contains('vision') ||
        haystack.contains('multimodal');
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

  String _extractContent(dynamic data) {
    if (data is! Map) throw AiException('返回格式不是 JSON 对象');
    final choices = data['choices'];
    if (choices is! List || choices.isEmpty) {
      throw AiException('模型没有返回结果');
    }
    final message = choices.first['message'];
    final content = message is Map ? message['content'] : null;
    if (content is String) return content;
    if (content is List) {
      final parts = <String>[];
      for (final part in content) {
        if (part is Map && part['text'] is String) {
          parts.add(part['text'] as String);
        }
      }
      if (parts.isNotEmpty) return parts.join('\n');
    }
    throw AiException('模型返回内容为空');
  }

  AiFoodResult _parseContent(String content) {
    final json = _decodeJsonObject(content);
    if (json == null) {
      throw AiException('模型没有返回可解析的 JSON');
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
      final category = raw['category']?.toString().trim();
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
          category: category == null || category.isEmpty ? null : category,
          bbox: parseBbox(raw['bbox']),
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

  static Map<String, dynamic>? _decodeJsonObject(String content) {
    var text = content.trim();
    if (text.startsWith('```')) {
      text = text.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '');
      text = text.replaceFirst(RegExp(r'\s*```$'), '');
    }
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    try {
      final json = jsonDecode(text.substring(start, end + 1));
      return json is Map<String, dynamic> ? json : null;
    } on FormatException {
      return null;
    }
  }

  static num _num(dynamic value, num fallback) {
    if (value is num) return value;
    if (value is String) return num.tryParse(value) ?? fallback;
    return fallback;
  }

  static const _systemPrompt = '''
你是营养估算助手，只输出一个 JSON 对象，不要 markdown，不要思考过程。
分析图片中的食物，优先按整餐识别；如果是一份盖饭、便当、面食或套餐，把米饭和配菜并入同一道菜，不要拆成多个分项；只有明显分开的多道菜才拆分。先识别可见食材和烹饪方式，再估算份量。
输出格式：
{"dishes":[{"name":"中文菜名","category":"菜品","grams":220,"grams_range":[160,300],"calories":420,"calories_range":[320,540],"protein_g":28,"fat_g":26,"carbs_g":18,"sodium_mg":700,"confidence":0.7,"bbox":[0.12,0.18,0.42,0.4],"assumptions":["按餐馆做法估算","未包含米饭"]}],"note":"可选说明","image_quality":"good"}
要求：
- name 用中文；没有把握时给更宽的区间，并在 assumptions 说明。
- category 只能是：主食/肉蛋/水产/蔬菜/水果/豆奶/菜品/套餐/汤粥/零食/饮品/调味。
- grams 是可食部分克数；钠是估算值。
- bbox 是该菜品在图片中的区域，使用 0-1 归一化坐标 [x, y, 宽, 高]；无法确定时省略。
- 如果图片不是食物，返回 {"dishes":[],"note":"未识别到食物"}。
- 不要输出任何 JSON 以外的文字。''';

  static const _estimatePrompt = '''
你是营养估算助手，只输出一个 JSON 对象，不要 markdown，不要思考过程。
根据用户给出的菜名和份量，按中国常见做法估算可食部分的营养。
输出格式：
{"name":"菜名","category":"菜品","grams":170,"calories":260,"protein_g":15,"fat_g":12,"carbs_g":20,"sodium_mg":680,"confidence":0.6,"assumptions":["按家常做法估算"]}
要求：
- name 使用用户给出的菜名。
- category 只能是：主食/肉蛋/水产/蔬菜/水果/豆奶/菜品/套餐/汤粥/零食/饮品/调味。
- grams 与用户给出的份量一致；营养值是这一份的总量，不是每 100g。
- confidence 在 0-1 之间；没有把握时在 assumptions 说明。
- 不要输出任何 JSON 以外的文字。''';
}
