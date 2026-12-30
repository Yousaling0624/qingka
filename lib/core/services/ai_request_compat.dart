/// Classifies provider error text that signals an unsupported request option.
///
/// The classification is isolated here so retry behavior can be unit tested
/// without constructing HTTP responses.
class AiRequestCompatibility {
  const AiRequestCompatibility._();

  static bool rejectsJsonMode(String errorText) {
    final text = errorText.toLowerCase();
    return text.contains('response_format') || text.contains('json_object');
  }

  static bool rejectsTemperature(String errorText) =>
      errorText.toLowerCase().contains('temperature');

  static bool rejectsMaxTokens(String errorText) =>
      errorText.toLowerCase().contains('max_completion_tokens');

  static bool rejectsImages(String errorText) {
    final text = errorText.toLowerCase();
    return text.contains('image') ||
        text.contains('vision') ||
        text.contains('multimodal');
  }

  static bool isReasoningBudgetError(String errorText) {
    final text = errorText.toLowerCase();
    if (!text.contains('reasoning')) return false;
    return text.contains('empty reply') ||
        text.contains('cut at its length') ||
        text.contains('spent on reasoning') ||
        text.contains('reasoning tokens') ||
        text.contains('reasoning budget');
  }

  /// Whether [baseUrl] points at OpenCode Go (`opencode.ai` or a subdomain).
  ///
  /// Its gateway rejects chat requests without a stable `x-opencode-session`
  /// header and a custom `User-Agent` (`400 MissingSessionID`).
  static bool isOpenCodeHost(String baseUrl) {
    final host = Uri.tryParse(baseUrl)?.host.toLowerCase() ?? '';
    return host == 'opencode.ai' || host.endsWith('.opencode.ai');
  }
}
