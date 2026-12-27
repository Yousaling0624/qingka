import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../db/app_database.dart';
import '../models/models.dart';
import '../providers.dart' show aiServiceProvider, databaseProvider;
import '../services/ai_service.dart';

final aiSettingsRepositoryProvider = Provider<AiSettingsRepository>((ref) {
  return AiSettingsRepository(
    ref.watch(databaseProvider),
    ref.watch(aiServiceProvider),
  );
});

class AiSettingsRepository {
  AiSettingsRepository(this._db, this._ai);

  final AppDatabase _db;
  final AiService _ai;

  Future<void> saveEngine(AiEngine engine) => _ai.saveEngine(engine, _db);

  Future<void> saveConfig(AiConfig config) async {
    await _ai.saveConfig(config, _db);
    await _db.setSettings(const {
      SettingsKeys.aiCopyDate: '',
      SettingsKeys.aiCopySignature: '',
      SettingsKeys.aiCopyAttemptSignature: '',
      SettingsKeys.aiCopyGreeting: '',
      SettingsKeys.aiCopyTip: '',
      SettingsKeys.aiTargetsSignature: '',
      SettingsKeys.aiTargetsCache: '',
      SettingsKeys.aiTargetsUpdatedAt: '',
    });
  }
}
