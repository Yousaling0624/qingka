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

class AiService {
  AiService({Dio? dio, FlutterSecureStorage? storage})
      : _dio = dio ??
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

  Future<AiConfig> loadConfig(AppDatabase db) async {
    final baseUrl =
        await db.getSetting(SettingsKeys.aiBaseUrl) ?? AiConfig.defaults.baseUrl;
    final model =
        await db.getSetting(SettingsKeys.aiModel) ?? AiConfig.defaults.model;
    final enabled =
        (await db.getSetting(SettingsKeys.aiEnabled)) != 'false';
    final dailyLimit = int.tryParse(
          await db.getSetting(SettingsKeys.aiDailyLimit) ?? '',
        ) ??
        AiConfig.defaults.dailyLimit;
    final apiKey = await _storage.read(key: _keyStorageKey) ?? '';
    return AiConfig(
      baseUrl: baseUrl,
      model: model,
      apiKey: apiKey,
      enabled: enabled,
      dailyLimit: dailyLimit,
    );
  }

  Future<void> saveConfig(AiConfig config, AppDatabase db) async {
    await db.setSetting(SettingsKeys.aiBaseUrl, config.baseUrl.trim());
    await db.setSetting(SettingsKeys.aiModel, config.model.trim());
    await db.setSetting(SettingsKeys.aiEnabled, config.enabled.toString());
    await db.setSetting(SettingsKeys.aiDailyLimit, config.dailyLimit.toString());
    if (config.apiKey.trim().isEmpty) {
      await _storage.delete(key: _keyStorageKey);
    } else {
      await _storage.write(key: _keyStorageKey, value: config.apiKey.trim());
    }
  }

  Future<void> clearApiKey() async {
    await _storage.delete(key: _keyStorageKey);
  }

  Future<void> testConnection(AiConfig config) async {
    if (!config.enabled) {
      throw AiException('AI 识别已在设置中关闭');
    }
    if (!config.hasKey) {
      throw AiException('请先填写 API Key');
    }
    final baseUrl = config.baseUrl.trim().replaceAll(RegExp(r'/$'), '');
    if (baseUrl.isEmpty || config.model.trim().isEmpty) {
      throw AiException('请填写 Base URL 和模型名');
    }
    final body = <String, dynamic>{
      'model': config.model.trim(),
      'temperature': 0,
      'max_tokens': 8,
      'messages': [
        {'role': 'user', 'content': '只回复 OK'},
      ],
    };
    if (baseUrl.contains('dashscope')) {
      body['enable_thinking'] = false;
    }
    try {
      final response = await _dio.post<dynamic>(
        '$baseUrl/chat/completions',
        data: body,
        options: Options(
          headers: {
            'Authorization': 'Bearer ${config.apiKey.trim()}',
            'Content-Type': 'application/json',
          },
        ),
      );
      if (response.statusCode != 200) {
        throw AiException('连接失败（${response.statusCode}）');
      }
    } on DioException catch (e) {
      throw AiException(_describeError(e));
    }
  }

  Future<AiFoodResult> analyzeImage({
    required String path,
    required AiConfig config,
    required AppDatabase db,
  }) async {
    if (!config.enabled) {
      throw AiException('AI 识别已在设置中关闭');
    }
    if (!config.hasKey) {
      await Future<void>.delayed(const Duration(milliseconds: 650));
      return mockResult();
    }

    final today = _dateKey(DateTime.now());
    final usedDate = await db.getSetting(SettingsKeys.aiRequestsDate);
    final usedCount = int.tryParse(
          await db.getSetting(SettingsKeys.aiRequestsCount) ?? '0',
        ) ??
        0;
    final used = usedDate == today ? usedCount : 0;
    if (used >= config.dailyLimit) {
      throw AiException('今日识别次数已用完（${config.dailyLimit} 次）');
    }

    final file = File(path);
    if (!await file.exists()) {
      throw AiException('图片文件不存在');
    }
    final bytes = await file.readAsBytes();
    final dataUrl = 'data:image/jpeg;base64,${base64Encode(bytes)}';
    final baseUrl = config.baseUrl.trim().replaceAll(RegExp(r'/$'), '');

    final body = <String, dynamic>{
      'model': config.model,
      'temperature': 0.2,
      'max_tokens': 700,
      'response_format': {'type': 'json_object'},
      'messages': [
        {
          'role': 'system',
          'content': _systemPrompt,
        },
        {
          'role': 'user',
          'content': [
            {
              'type': 'text',
              'text': '请分析这张食物照片，按菜品拆分并估算份量与营养。',
            },
            {
              'type': 'image_url',
              'image_url': {'url': dataUrl},
            },
          ],
        },
      ],
    };
    if (baseUrl.contains('dashscope')) {
      body['enable_thinking'] = false;
    }

    Response<dynamic> response;
    try {
      response = await _dio.post<dynamic>(
        '$baseUrl/chat/completions',
        data: body,
        options: Options(
          headers: {
            'Authorization': 'Bearer ${config.apiKey.trim()}',
            'Content-Type': 'application/json',
          },
        ),
      );
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final data = e.response?.data;
      if (status == 400 && data is Map && body.containsKey('response_format')) {
        body.remove('response_format');
        try {
          response = await _dio.post<dynamic>(
            '$baseUrl/chat/completions',
            data: body,
            options: Options(
              headers: {
                'Authorization': 'Bearer ${config.apiKey.trim()}',
                'Content-Type': 'application/json',
              },
            ),
          );
        } on DioException catch (retryError) {
          throw AiException(_describeError(retryError));
        }
      } else {
        throw AiException(_describeError(e));
      }
    }

    final content = _extractContent(response.data);
    final parsed = _parseContent(content);

    await db.setSetting(SettingsKeys.aiRequestsDate, today);
    await db.setSetting(SettingsKeys.aiRequestsCount, '${used + 1}');
    return parsed;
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
    );
    return const AiFoodResult(
      items: [kungPao, rice],
      note: '演示识别：接入模型后会替换为真实结果。',
      imageQuality: 'good',
      mock: true,
    );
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
      return '识别失败（$status）：$message';
    }
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      return '识别超时，请检查网络或代理';
    }
    return '识别失败：${e.message ?? e.type.name}';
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
    var text = content.trim();
    if (text.startsWith('```')) {
      text = text.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '');
      text = text.replaceFirst(RegExp(r'\s*```$'), '');
    }
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start < 0 || end <= start) {
      throw AiException('模型没有返回可解析的 JSON');
    }
    final json = jsonDecode(text.substring(start, end + 1));
    if (json is! Map) throw AiException('模型返回的 JSON 不是对象');
    final rawDishes = json['dishes'];
    if (rawDishes is! List || rawDishes.isEmpty) {
      throw AiException(
        json['note']?.toString() ?? '没有识别到食物，请换一张照片',
      );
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
      items.add(
        AiFoodItem(
          name: name,
          grams: grams,
          calories: calories,
          proteinG: _num(raw['protein_g'], 0).clamp(0, 500).toDouble(),
          fatG: _num(raw['fat_g'], 0).clamp(0, 500).toDouble(),
          carbsG: _num(raw['carbs_g'], 0).clamp(0, 500).toDouble(),
          sodiumMg: _num(raw['sodium_mg'], 0).clamp(0, 20000).toDouble(),
          confidence:
              _num(raw['confidence'], 0.6).clamp(0.0, 1.0).toDouble(),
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
              ? (raw['assumptions'] as List)
                  .map((e) => e.toString())
                  .toList()
              : const [],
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

  num _num(dynamic value, num fallback) {
    if (value is num) return value;
    if (value is String) return num.tryParse(value) ?? fallback;
    return fallback;
  }

  String _dateKey(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  static const _systemPrompt = '''
你是营养估算助手，只输出一个 JSON 对象，不要 markdown，不要思考过程。
分析图片中的食物，按菜品拆分，先识别可见食材和烹饪方式，再估算份量。
输出格式：
{"dishes":[{"name":"中文菜名","grams":220,"grams_range":[160,300],"calories":420,"calories_range":[320,540],"protein_g":28,"fat_g":26,"carbs_g":18,"sodium_mg":700,"confidence":0.7,"assumptions":["按餐馆做法估算","未包含米饭"]}],"note":"可选说明","image_quality":"good"}
要求：
- name 用中文；没有把握时给更宽的区间，并在 assumptions 说明。
- grams 是可食部分克数；钠是估算值。
- 如果图片不是食物，返回 {"dishes":[],"note":"未识别到食物"}。
- 不要输出任何 JSON 以外的文字。''';
}
