import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/protocol.dart';
import '../../models/power_models.dart';

class AppSettings {
  final bool darkMode;
  final SeedTheme seedTheme;
  final DisplayFilterMode displayFilterMode;
  final UpdateSourceMode updateSourceMode;
  final String customUpdateMirror;
  final List<CustomSlot> customSlots;
  final List<double> voltagePresets;
  final List<double> currentPresets;

  const AppSettings({
    this.darkMode = false,
    this.seedTheme = SeedTheme.shadcn,
    this.displayFilterMode = DisplayFilterMode.steady,
    this.updateSourceMode = UpdateSourceMode.auto,
    this.customUpdateMirror = '',
    this.customSlots = kDefaultCustomSlots,
    this.voltagePresets = kDefaultVoltagePresets,
    this.currentPresets = kDefaultCurrentPresets,
  });

  AppSettings copyWith({
    bool? darkMode,
    SeedTheme? seedTheme,
    DisplayFilterMode? displayFilterMode,
    UpdateSourceMode? updateSourceMode,
    String? customUpdateMirror,
    List<CustomSlot>? customSlots,
    List<double>? voltagePresets,
    List<double>? currentPresets,
  }) {
    return AppSettings(
      darkMode: darkMode ?? this.darkMode,
      seedTheme: seedTheme ?? this.seedTheme,
      displayFilterMode: displayFilterMode ?? this.displayFilterMode,
      updateSourceMode: updateSourceMode ?? this.updateSourceMode,
      customUpdateMirror: customUpdateMirror ?? this.customUpdateMirror,
      customSlots: customSlots ?? this.customSlots,
      voltagePresets: voltagePresets ?? this.voltagePresets,
      currentPresets: currentPresets ?? this.currentPresets,
    );
  }
}

class SettingsRepository {
  static const _prefDarkKey = 'llc_m3_dark';
  static const _prefSeedKey = 'llc_m3_seed';
  static const _prefSlotsKey = 'llc_custom_slots';
  static const _prefVoltagePresetsKey = 'llc_voltage_presets';
  static const _prefCurrentPresetsKey = 'llc_current_presets';
  static const _prefDisplayFilterKey = 'llc_display_filter_mode';
  static const _prefUpdateSourceModeKey = 'llc_update_source_mode';
  static const _prefCustomUpdateMirrorKey = 'llc_custom_update_mirror';

  static List<double> normalizePresets(
    List<dynamic>? raw,
    List<double> defaults,
  ) {
    final result = List<double>.from(defaults);
    if (raw == null) return List.unmodifiable(result);
    for (var i = 0; i < result.length && i < raw.length; i++) {
      final item = raw[i];
      final num? parsed =
          item is num ? item : double.tryParse(item?.toString() ?? '');
      if (parsed != null && parsed.isFinite && parsed > 0) {
        result[i] = (parsed.toDouble() * 100).round() / 100.0;
      }
    }
    return List.unmodifiable(result);
  }

  static List<double> normalizeVoltagePresets(List<dynamic>? raw) =>
      normalizePresets(raw, kDefaultVoltagePresets);

  static List<double> normalizeCurrentPresets(List<dynamic>? raw) =>
      normalizePresets(raw, kDefaultCurrentPresets);

  Future<AppSettings> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final darkMode = prefs.getBool(_prefDarkKey) ?? false;
      final filterName = prefs.getString(_prefDisplayFilterKey) ?? 'steady';
      final displayFilterMode = DisplayFilterMode.values.firstWhere(
        (e) => e.name == filterName,
        orElse: () => DisplayFilterMode.steady,
      );
      final sourceName = prefs.getString(_prefUpdateSourceModeKey) ?? 'auto';
      final updateSourceMode = UpdateSourceMode.values.firstWhere(
        (e) => e.name == sourceName,
        orElse: () => UpdateSourceMode.auto,
      );
      final customUpdateMirror =
          (prefs.getString(_prefCustomUpdateMirrorKey) ?? '').trim();
      final seedName = prefs.getString(_prefSeedKey) ?? 'shadcn';
      final seedTheme = SeedTheme.values.firstWhere(
        (e) => e.name == seedName,
        orElse: () => SeedTheme.shadcn,
      );
      var customSlots = List<CustomSlot>.from(kDefaultCustomSlots);
      final rawSlots = prefs.getString(_prefSlotsKey);
      if (rawSlots != null && rawSlots.isNotEmpty) {
        final decoded = CustomSlot.decodeList(rawSlots);
        if (decoded.isNotEmpty) {
          customSlots = decoded;
        }
      }
      var voltagePresets = List<double>.from(kDefaultVoltagePresets);
      final rawPresets = prefs.getString(_prefVoltagePresetsKey);
      if (rawPresets != null && rawPresets.isNotEmpty) {
        final decoded = jsonDecode(rawPresets);
        if (decoded is List) {
          voltagePresets = normalizeVoltagePresets(decoded);
        }
      }
      var currentPresets = List<double>.from(kDefaultCurrentPresets);
      final rawCurrentPresets = prefs.getString(_prefCurrentPresetsKey);
      if (rawCurrentPresets != null && rawCurrentPresets.isNotEmpty) {
        final decoded = jsonDecode(rawCurrentPresets);
        if (decoded is List) {
          currentPresets = normalizeCurrentPresets(decoded);
        }
      }
      return AppSettings(
        darkMode: darkMode,
        seedTheme: seedTheme,
        displayFilterMode: displayFilterMode,
        updateSourceMode: updateSourceMode,
        customUpdateMirror: customUpdateMirror,
        customSlots: List.unmodifiable(customSlots),
        voltagePresets: List.unmodifiable(voltagePresets),
        currentPresets: List.unmodifiable(currentPresets),
      );
    } catch (_) {
      return const AppSettings();
    }
  }

  Future<void> saveDarkMode(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefDarkKey, value);
    } catch (_) {}
  }

  Future<void> saveDisplayFilterMode(DisplayFilterMode mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefDisplayFilterKey, mode.name);
    } catch (_) {}
  }

  Future<void> saveUpdateSourceConfig(
    UpdateSourceMode mode,
    String customMirror,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefUpdateSourceModeKey, mode.name);
      await prefs.setString(_prefCustomUpdateMirrorKey, customMirror.trim());
    } catch (_) {}
  }

  Future<void> saveSeedTheme(SeedTheme seed) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefSeedKey, seed.name);
      if (seed == SeedTheme.cyber) {
        await prefs.setBool(_prefDarkKey, true);
      }
    } catch (_) {}
  }

  Future<void> saveCustomSlots(List<CustomSlot> slots) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefSlotsKey, CustomSlot.encodeList(slots));
    } catch (_) {}
  }

  Future<void> saveVoltagePresets(List<double> presets) async {
    try {
      final normalized = normalizeVoltagePresets(presets);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefVoltagePresetsKey, jsonEncode(normalized));
    } catch (_) {}
  }

  Future<void> saveCurrentPresets(List<double> presets) async {
    try {
      final normalized = normalizeCurrentPresets(presets);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefCurrentPresetsKey, jsonEncode(normalized));
    } catch (_) {}
  }
}
