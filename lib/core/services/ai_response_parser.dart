import 'dart:convert';

/// Extracts the first usable JSON object from a model response.
///
/// Models may wrap JSON in markdown fences or thinking blocks, append prose,
/// emit trailing commas, or get cut off at the end. This parser keeps those
/// response-format concerns isolated from HTTP and prompt handling.
class AiResponseParser {
  const AiResponseParser._();

  /// Extracts and repairs the first usable JSON object in [content].
  static Map<String, dynamic>? extractJsonObject(String content) {
    var text = content.trim();
    if (text.isEmpty) return null;
    if (text.startsWith('```')) {
      text = text.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '');
      text = text.replaceFirst(RegExp(r'\s*```$'), '');
    }

    // Collect `{` positions with their brace depth so outermost candidates are
    // tried before nested `{` objects (e.g. a single item inside `dishes`).
    final positions = <(int, int)>[];
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
        continue;
      }
      if (ch == '"') {
        inString = true;
      } else if (ch == '{') {
        positions.add((i, depth));
        depth++;
      } else if (ch == '}' && depth > 0) {
        depth--;
      }
    }

    for (var targetDepth = 0; positions.isNotEmpty; targetDepth++) {
      var foundAnyAtDepth = false;
      for (final (index, positionDepth) in positions) {
        if (positionDepth != targetDepth) continue;
        foundAnyAtDepth = true;
        final candidate = _balancedObjectSubstring(text, index);
        if (candidate != null) {
          final decoded =
              _tryDecodeObject(candidate) ??
              _tryDecodeObject(_repairCommonJson(candidate));
          if (decoded != null) return decoded;
        }
        // Also try closing a truncated JSON object at this position before
        // descending into nested objects.
        final repaired = _closeTruncatedJson(text.substring(index));
        if (repaired != null) {
          final decoded =
              _tryDecodeObject(repaired) ??
              _tryDecodeObject(_repairCommonJson(repaired));
          if (decoded != null) return decoded;
        }
      }
      if (!foundAnyAtDepth) break;
    }
    return null;
  }

  static Map<String, dynamic>? _tryDecodeObject(String source) {
    try {
      final decoded = jsonDecode(source);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } on FormatException {
      return null;
    }
    return null;
  }

  /// Returns `source[start..end]` for the balanced `{...}` starting at [start]
  /// (ignoring braces inside strings), or null if unbalanced.
  static String? _balancedObjectSubstring(String source, int start) {
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = start; i < source.length; i++) {
      final ch = source[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
        continue;
      }
      if (ch == '"') {
        inString = true;
      } else if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) return source.substring(start, i + 1);
      }
    }
    return null;
  }

  static String _repairCommonJson(String source) {
    var text = source.replaceAll(RegExp(r'//[^\n\r]*|/\*[\s\S]*?\*/'), '');
    // Strip trailing commas before } or ].
    text = text.replaceAllMapped(RegExp(r',\s*([}\]])'), (m) => m[1]!);
    return text;
  }

  static String? _closeTruncatedJson(String source) {
    final closers = <String>[];
    var inString = false;
    var escaped = false;
    for (var i = 0; i < source.length; i++) {
      final ch = source[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
        continue;
      }
      if (ch == '"') {
        inString = true;
      } else if (ch == '{') {
        closers.add('}');
      } else if (ch == '[') {
        closers.add(']');
      } else if (ch == '}' || ch == ']') {
        final match = ch == '}' ? '}' : ']';
        final index = closers.lastIndexOf(match);
        if (index < 0) return null;
        closers.removeAt(index);
      }
    }
    if (closers.isEmpty && !inString) return null;
    var text = inString ? '$source"' : source;
    // Strip a dangling key ("...") or trailing comma before closing.
    text = text.replaceAll(RegExp(r',\s*"[^"\\]*"\s*$'), '');
    text = text.replaceAll(RegExp(r'\s*,\s*$'), '');
    text = text.replaceAll(RegExp(r':\s*$'), ':null');
    return '$text${closers.reversed.join()}';
  }
}
