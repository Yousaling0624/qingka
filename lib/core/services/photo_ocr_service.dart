import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import '../db/app_database.dart';
import 'food_name_matcher.dart';

/// Signature text scanner over a photo path, returning cleaned OCR text.
typedef PhotoOcrScanner = Future<String> Function(String imagePath);

/// One high-confidence food-library candidate derived from OCR packaging text.
class OcrFoodCandidate {
  const OcrFoodCandidate({required this.food, required this.score});

  final Food food;
  final double score;
}

/// Offline Chinese + English text recognition (ML Kit) with noise filtering
/// and packaging product candidate recall.
///
/// - Only runs on Android / iOS; on desktop, web and tests without an injected
///   [recognizeRaw] callback it silently returns an empty result.
/// - Recognition is bounded by [timeout] (default 3s) so a slow first model
///   load never stalls the VLM pipeline.
/// - Never throws to callers: plugin errors, missing files and timeouts are
///   caught and return `''` / `const []`.
class PhotoOcrService {
  PhotoOcrService({Future<String> Function(String imagePath)? recognizeRaw})
    : _recognizeRaw = recognizeRaw ?? _mlKitRecognize;

  /// Timeout for a single OCR pass (covers model init on first run).
  static const timeout = Duration(seconds: 3);

  /// Maximum cleaned text length passed downstream to prompts / matchers.
  static const maxChars = 240;

  final Future<String> Function(String imagePath) _recognizeRaw;

  /// Common English product names printed on chain packaging mapped to the
  /// canonical Chinese term in the local food library.
  static const Map<String, String> englishProductHints = {
    'whopper': '皇堡',
    'big whopper': '大皇堡',
    'bigmac': '巨无霸',
    'big mac': '巨无霸',
    'mcspicy': '麦辣鸡腿堡',
    'quarterpounder': '巨无霸',
    'quarter pounder': '巨无霸',
    'filetofish': '麦香鱼',
    'filet o fish': '麦香鱼',
    'mccrispy': '麦辣鸡翅',
    'mcnuggets': '麦乐鸡',
    'mcflurry': '麦旋风',
    'kfc': '肯德基',
    'burger king': '汉堡王',
    'burgerking': '汉堡王',
    'mcdonalds': '麦当劳',
    "mcdonald's": '麦当劳',
    'mcdonald': '麦当劳',
    'starbucks': '星巴克',
    'luckin': '瑞幸',
    'subway': '赛百味',
  };

  /// Pure noise tokens (barcodes, dates, lot codes, pure numeric clutter).
  static final RegExp _barcodeOrDigits = RegExp(
    r'^(?:\d{5,}|[a-z]{0,3}\d{4,}[a-z\d-]*|\d+[-/:]\d+[-/:.\d]*)$',
    caseSensitive: false,
  );

  static final RegExp _netWeight = RegExp(
    r'净含量[:：]?\s*\d+(?:\.\d+)?\s*(?:g|kg|ml|l|克|千克|毫升|升)',
    caseSensitive: false,
  );

  static final RegExp _weightUnit = RegExp(
    r'\b\d+(?:\.\d+)?\s*(?:g|kg|ml|l)\b',
    caseSensitive: false,
  );

  static final List<String> _noisePhrases = [
    '营养成分表',
    '配料表',
    '配料：',
    '生产日期',
    '保质期',
    '贮存条件',
    '储存条件',
    '制造商',
    '生产商',
    '地址：',
    '电话：',
    '官网',
    '扫一扫',
    '扫码',
    '客服热线',
    '净含量',
    '食用方法',
    '打开即食',
  ];

  static final RegExp _cjk = RegExp(r'[一-鿿]');

  /// Runs OCR on [imagePath], returning cleaned text (at most [maxChars]).
  Future<String> extractText(String imagePath) async {
    if (imagePath.trim().isEmpty) return '';
    try {
      final raw = await _recognizeRaw(imagePath).timeout(timeout);
      return cleanOcrText(raw);
    } catch (_) {
      return '';
    }
  }

  /// Returns cleaned lines without deduplicating character order, suitable for
  /// building candidate queries.
  static String cleanOcrText(String raw) {
    if (raw.trim().isEmpty) return '';
    final lines = <String>[];
    final seen = <String>{};
    for (final rawLine in raw.split(RegExp(r'[\r\n]+'))) {
      var line = rawLine.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (line.isEmpty) continue;

      // Drop non-text decorative symbols (★, emoji, pure punctuation lines).
      line = line.replaceAll(
        RegExp(r'[^\u4e00-\u9fa5a-zA-Z0-9\.\(\)（）%/＋+·&]'),
        ' ',
      );
      line = line.replaceAll(RegExp(r'\s+'), ' ').trim();

      // Strip standalone noise phrases (keeping net weight info below).
      for (final phrase in _noisePhrases) {
        if (line.contains(phrase) && line.length <= phrase.length + 4) {
          line = '';
          break;
        }
      }
      if (line.isEmpty) continue;

      // Drop pure numbers, barcodes, lot numbers and dates.
      final compact = line.replaceAll(' ', '');
      if (_barcodeOrDigits.hasMatch(compact)) continue;
      if (RegExp(r'^[\d\.\-/:%\s]+$').hasMatch(line)) continue;

      // Keep at least one Chinese character or a meaningful Latin word (>= 3
      // chars) so single stray letters or "3 2" wrapper marks do not dominate.
      final hasCjk = _cjk.hasMatch(line);
      final hasWord = RegExp(r'[a-zA-Z]{3,}').hasMatch(line);
      if (!hasCjk && !hasWord) continue;

      // Long barcode-like hex/alnum strings without CJK are also noise.
      if (!hasCjk && line.replaceAll(' ', '').length > 28) continue;

      final key = line.toLowerCase();
      if (seen.add(key)) lines.add(line);
    }
    var joined = lines.join('；');
    if (joined.length > maxChars) {
      joined = joined.substring(0, maxChars).trim();
    }
    return joined;
  }

  /// Scans local library rows matching OCR packaging clues and returns strong
  /// product candidates (e.g. `WHOPPER 大皇堡 ... BURGER KING` →
  /// `汉堡王大皇堡（天椒）`).
  ///
  /// Unlike raw `matchTopK`, this generates candidate query phrases combining
  /// brand + product aliases + English product hints + size/flavour tokens, so
  /// multi-block wrapper text (`大皇堡` on one line, `BURGER KING` on another)
  /// still recalls the exact branded item.
  Future<List<OcrFoodCandidate>> extractOcrFoodCandidates(
    AppDatabase db,
    String ocrText, {
    int limit = 5,
  }) async {
    if (ocrText.trim().isEmpty || limit <= 0) return const [];
    try {
      final queries = _buildOcrQueries(ocrText);
      if (queries.isEmpty) return const [];
      final byId = <String, OcrFoodCandidate>{};
      for (final entry in queries.entries) {
        final query = entry.key;
        final bonus = entry.value;
        final candidates = await FoodNameMatcher.matchTopK(db, query, limit: 5);
        for (final c in candidates) {
          if (c.kind == 'decomposed' || c.kind == 'combo_loose') continue;
          // Non-exact `score` candidates must have a high score to be trusted
          // from noisy OCR text.
          final confident =
              c.kind == 'exact' ||
              c.kind == 'combo' ||
              c.kind == 'loose' ||
              c.score >= 95;
          if (!confident) continue;
          final score = c.score + bonus;
          final prev = byId[c.food.id];
          if (prev == null || score > prev.score) {
            byId[c.food.id] = OcrFoodCandidate(food: c.food, score: score);
          }
        }
      }
      final hasSpicyHint = RegExp(r'辣|天椒').hasMatch(ocrText);
      double alignedScore(OcrFoodCandidate c) {
        var s = c.score;
        final isSpicy = c.food.name.contains('天椒') || c.food.name.contains('辣');
        if (hasSpicyHint) {
          s += isSpicy ? 25 : -15;
        } else {
          s += isSpicy ? -8 : 5;
        }
        return s;
      }

      final list = byId.values.toList()
        ..sort((a, b) {
          final cmp = alignedScore(b).compareTo(alignedScore(a));
          if (cmp != 0) return cmp;
          return a.food.name.length.compareTo(b.food.name.length);
        });
      return list.take(limit).toList();
    } catch (_) {
      return const [];
    }
  }

  static Map<String, double> _buildOcrQueries(String ocrText) {
    final compactLower = ocrText.toLowerCase().replaceAll(RegExp(r'\s+'), '');
    final brand = _detectBrand(ocrText);
    final hints = <String>{};
    for (final entry in englishProductHints.entries) {
      if (compactLower.contains(entry.key.replaceAll(' ', ''))) {
        final zh = entry.value;
        if (zh != '汉堡王' &&
            zh != '肯德基' &&
            zh != '麦当劳' &&
            zh != '星巴克' &&
            zh != '瑞幸' &&
            zh != '赛百味') {
          hints.add(zh);
        }
      }
    }

    // Split cleaned segments and pull product phrases out of longer lines.
    final segments = ocrText
        .split(RegExp(r'[；;\n]+'))
        .map((s) => s.trim())
        .where((s) => s.length >= 2 && s.length <= 40)
        .toList();

    // Remove net-weight units and noisy numbers before extracting CJK phrases.
    final cjkPhrases = <String>[];
    for (var seg in segments) {
      seg = seg
          .replaceAll(_netWeight, '')
          .replaceAll(_weightUnit, '')
          .replaceAll(RegExp(r'\d+(?:\.\d+)?'), ' ')
          .trim();
      final runs = seg
          .split(RegExp(r'[^一-鿿]+'))
          .map((r) => r.trim())
          .where((r) => r.length >= 2 && r.length <= 12)
          .toList();
      cjkPhrases.addAll(runs);
    }

    final queries = <String, double>{};
    void put(String q, double bonus) {
      final key = q.trim();
      if (key.length < 2) return;
      final prev = queries[key];
      if (prev == null || bonus > prev) queries[key] = bonus;
    }

    // Direct full cleaned text with brand stripped down to product core.
    if (brand != null) {
      for (final seg in segments) {
        var cleaned = seg;
        for (final b in brand.aliases) {
          cleaned = cleaned.replaceAll(
            RegExp(RegExp.escape(b), caseSensitive: false),
            ' ',
          );
        }
        cleaned = cleaned
            .replaceAll(_netWeight, '')
            .replaceAll(_weightUnit, '')
            .replaceAll(RegExp(r'\d+(?:\.\d+)?'), ' ')
            .replaceAll(RegExp(r'\s+'), '')
            .replaceAll(RegExp(r'[^一-鿿]'), '');
        if (cleaned.length >= 2 && cleaned.length <= 12) {
          put('${brand.canonical}$cleaned', 40);
          put(cleaned, 5);
        }
      }
    } else {
      for (final seg in cjkPhrases) {
        put(seg, 10);
      }
    }

    for (final hint in hints) {
      if (brand != null) {
        put('${brand.canonical}$hint', 35);
      } else {
        put(hint, 12);
      }
      for (final seg in cjkPhrases) {
        if (seg.contains(hint)) continue;
        // Combine modifier-bearing OCR segments with the English product core:
        // e.g. `辣` + `皇堡` -> `皇堡 辣` which matches `天椒` synonym group.
        if (seg.length <= 6 && seg != hint) {
          put('$hint$seg', brand != null ? 20 : 8);
        }
      }
      // If OCR mentions 辣 anywhere, combine product hint with 天椒 synonym.
      if (RegExp(r'辣|天椒').hasMatch(ocrText)) {
        if (brand != null) {
          put('${brand.canonical}$hint（天椒）', 45);
          put('${brand.canonical}$hint天椒', 45);
          if (hint == '皇堡' && compactLower.contains('大皇堡')) {
            put('${brand.canonical}大皇堡（天椒）', 50);
            put('${brand.canonical}大皇堡天椒', 50);
          }
        }
      }
    }

    // If brand + Chinese core is directly present in text (e.g. 汉堡王 大皇堡),
    // also try brand + phrase directly.
    if (brand != null) {
      for (final seg in cjkPhrases) {
        if (seg.contains(brand.canonical)) {
          put(seg, 30);
        } else if (seg.length <= 8) {
          put('${brand.canonical}$seg', 15);
        }
      }
    }

    return queries;
  }

  static ({String canonical, List<String> aliases})? _detectBrand(String text) {
    final compact = text.toLowerCase().replaceAll(RegExp(r'\s+'), '');
    for (final entry in FoodNameMatcher.brandAliases.entries) {
      for (final alias in entry.value) {
        final key = alias.toLowerCase().replaceAll(RegExp(r'\s+'), '');
        if (key.isNotEmpty && compact.contains(key)) {
          return (canonical: entry.key, aliases: entry.value);
        }
      }
    }
    return null;
  }

  static Future<String> _mlKitRecognize(String imagePath) async {
    if (kIsWeb) return '';
    if (!(Platform.isAndroid || Platform.isIOS)) return '';
    final recognizer = TextRecognizer(script: TextRecognitionScript.chinese);
    try {
      final result = await recognizer.processImage(
        InputImage.fromFilePath(imagePath),
      );
      return result.text;
    } finally {
      try {
        await recognizer.close();
      } catch (_) {}
    }
  }
}
