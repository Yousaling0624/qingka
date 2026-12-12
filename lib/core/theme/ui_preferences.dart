import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'accent_palette.dart';

/// Local UI-only preferences. They live in shared_preferences rather than the
/// SQLite settings table because they are device appearance choices, not user
/// data, and must be available before the database opens.
@immutable
class UiPreferences {
  const UiPreferences({
    this.themeMode = ThemeMode.light,
    this.accentId = 'teal',
    this.accentSeed = AccentPalette.defaultSeed,
  });

  final ThemeMode themeMode;
  final String accentId;
  final Color accentSeed;

  bool get isCustomAccent => accentId == 'custom';

  AccentPreset get preset => AccentPreset.byId(accentId);

  String get accentLabel =>
      isCustomAccent ? '自定义' : AccentPreset.byId(accentId).label;

  UiPreferences copyWith({
    ThemeMode? themeMode,
    String? accentId,
    Color? accentSeed,
  }) {
    return UiPreferences(
      themeMode: themeMode ?? this.themeMode,
      accentId: accentId ?? this.accentId,
      accentSeed: accentSeed ?? this.accentSeed,
    );
  }
}

/// Thin storage wrapper. [UiPreferencesStore.memory] keeps widget tests and
/// previews working without the shared_preferences plugin.
class UiPreferencesStore {
  UiPreferencesStore(this._prefs);

  UiPreferencesStore.memory() : _prefs = null;

  final SharedPreferences? _prefs;

  static const _themeModeKey = 'ui.themeMode';
  static const _accentIdKey = 'ui.accent';
  static const _customAccentKey = 'ui.accentCustom';

  UiPreferences load() {
    final rawMode = _prefs?.getString(_themeModeKey);
    final themeMode = switch (rawMode) {
      'dark' => ThemeMode.dark,
      'system' => ThemeMode.system,
      _ => ThemeMode.light,
    };

    final accentId = _prefs?.getString(_accentIdKey) ?? AccentPreset.teal.id;
    final custom = _prefs?.getInt(_customAccentKey);
    final seed = accentId == 'custom' && custom != null
        ? Color(custom)
        : AccentPreset.byId(accentId).seed;

    return UiPreferences(
      themeMode: themeMode,
      accentId: accentId,
      accentSeed: seed,
    );
  }

  Future<void> saveThemeMode(ThemeMode mode) async {
    final value = switch (mode) {
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
      ThemeMode.light => 'light',
    };
    await _prefs?.setString(_themeModeKey, value);
  }

  Future<void> saveAccent(String id, Color seed) async {
    await _prefs?.setString(_accentIdKey, id);
    await _prefs?.setInt(_customAccentKey, seed.toARGB32());
  }
}
