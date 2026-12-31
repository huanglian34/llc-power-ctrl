import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/repositories/settings_repository.dart';
import '../models/power_models.dart';

/// Override to `false` in widget tests to skip SharedPreferences & port scans.
final autoInitProvider = Provider<bool>((ref) => true);

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => SettingsRepository(),
);

class SettingsNotifier extends Notifier<AppSettings> {
  Future<void>? _loadFuture;

  @override
  AppSettings build() {
    if (ref.read(autoInitProvider)) {
      _loadFuture = _load();
      unawaited(_loadFuture);
    }
    return const AppSettings();
  }

  /// Ensures initial persisted settings have finished loading before callers
  /// such as startup update checks read `updateSourceMode` / `customUpdateMirror`.
  Future<void> ensureLoaded() async {
    final pending = _loadFuture;
    if (pending != null) {
      await pending;
    }
  }

  Future<void> _load() async {
    final loaded = await ref.read(settingsRepositoryProvider).load();
    if (!ref.mounted) return;
    state = loaded;
  }

  Future<void> toggleDarkMode() async {
    final next = !state.darkMode;
    state = state.copyWith(darkMode: next);
    await ref.read(settingsRepositoryProvider).saveDarkMode(next);
  }

  Future<void> setColorStyle(AppColorStyle style) async {
    state = state.copyWith(colorStyle: style);
    await ref.read(settingsRepositoryProvider).saveColorStyle(style);
  }

  Future<void> setPureBlack(bool value) async {
    state = state.copyWith(pureBlack: value);
    await ref.read(settingsRepositoryProvider).savePureBlack(value);
  }

  Future<void> setGlassMode(AppGlassMode mode) async {
    state = state.copyWith(glassMode: mode);
    await ref.read(settingsRepositoryProvider).saveGlassMode(mode);
  }

  Future<void> setSidebarExpanded(bool expanded) async {
    state = state.copyWith(sidebarExpanded: expanded);
    await ref.read(settingsRepositoryProvider).saveSidebarExpanded(expanded);
  }

  Future<void> setDisplayFilterMode(DisplayFilterMode mode) async {
    state = state.copyWith(displayFilterMode: mode);
    await ref.read(settingsRepositoryProvider).saveDisplayFilterMode(mode);
  }

  Future<void> saveUpdateSourceConfig(
    UpdateSourceMode mode,
    String customMirror,
  ) async {
    final trimmed = customMirror.trim();
    state = state.copyWith(
      updateSourceMode: mode,
      customUpdateMirror: trimmed,
    );
    await ref
        .read(settingsRepositoryProvider)
        .saveUpdateSourceConfig(mode, trimmed);
  }

  Future<void> setSeedTheme(SeedTheme seed) async {
    final forceDark = seed == SeedTheme.cyber && !state.darkMode;
    state = state.copyWith(
      seedTheme: seed,
      darkMode: forceDark ? true : state.darkMode,
    );
    await ref.read(settingsRepositoryProvider).saveSeedTheme(seed);
  }

  Future<void> saveCustomSlots(List<CustomSlot> slots) async {
    final normalized = List<CustomSlot>.unmodifiable(
      slots.map(
        (s) => CustomSlot(
          name: s.name.trim().isEmpty ? '未命名命令' : s.name.trim(),
          mode: (s.mode == 'FRAME' || s.mode == 'HEX' || s.mode == 'ASCII')
              ? s.mode
              : 'FRAME',
          data: s.data,
        ),
      ),
    );
    state = state.copyWith(customSlots: normalized);
    await ref.read(settingsRepositoryProvider).saveCustomSlots(normalized);
  }

  Future<void> saveVoltagePresets(List<double> presets) async {
    final normalized = SettingsRepository.normalizeVoltagePresets(presets);
    state = state.copyWith(voltagePresets: normalized);
    await ref.read(settingsRepositoryProvider).saveVoltagePresets(normalized);
  }

  Future<void> saveCurrentPresets(List<double> presets) async {
    final normalized = SettingsRepository.normalizeCurrentPresets(presets);
    state = state.copyWith(currentPresets: normalized);
    await ref.read(settingsRepositoryProvider).saveCurrentPresets(normalized);
  }

  Future<void> setLastBleAddress(String address) async {
    final trimmed = address.trim();
    if (trimmed == state.lastBleAddress) return;
    state = state.copyWith(lastBleAddress: trimmed);
    await ref.read(settingsRepositoryProvider).saveLastBleAddress(trimmed);
  }

  Future<void> saveTrendPreferences({
    String? scaleMode,
    String? window,
    bool? tall,
  }) async {
    state = state.copyWith(
      trendScaleMode: scaleMode ?? state.trendScaleMode,
      trendWindow: window ?? state.trendWindow,
      trendTall: tall ?? state.trendTall,
    );
    await ref.read(settingsRepositoryProvider).saveTrendPreferences(
          scaleMode: scaleMode,
          window: window,
          tall: tall,
        );
  }

  Future<void> saveControlDraft({
    bool? viAutoSend,
    int? fanDuty,
    double? lastTargetV,
    double? lastTargetI,
  }) async {
    state = state.copyWith(
      viAutoSend: viAutoSend ?? state.viAutoSend,
      lastFanDuty: fanDuty != null ? fanDuty.clamp(0, 100) : state.lastFanDuty,
      lastTargetV: lastTargetV ?? state.lastTargetV,
      lastTargetI: lastTargetI ?? state.lastTargetI,
    );
    await ref.read(settingsRepositoryProvider).saveControlDraft(
          viAutoSend: viAutoSend,
          fanDuty: fanDuty,
          lastTargetV: lastTargetV,
          lastTargetI: lastTargetI,
        );
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
);
