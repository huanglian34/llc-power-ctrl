import 'package:shared_preferences/shared_preferences.dart';

import '../../core/protocol.dart';
import '../../models/power_models.dart';

class AppSettings {
  final bool darkMode;
  final SeedTheme seedTheme;
  final bool safeOutputGuard;
  final DisplayFilterMode displayFilterMode;
  final List<CustomSlot> customSlots;

  const AppSettings({
    this.darkMode = false,
    this.seedTheme = SeedTheme.shadcn,
    this.safeOutputGuard = true,
    this.displayFilterMode = DisplayFilterMode.steady,
    this.customSlots = kDefaultCustomSlots,
  });

  AppSettings copyWith({
    bool? darkMode,
    SeedTheme? seedTheme,
    bool? safeOutputGuard,
    DisplayFilterMode? displayFilterMode,
    List<CustomSlot>? customSlots,
  }) {
    return AppSettings(
      darkMode: darkMode ?? this.darkMode,
      seedTheme: seedTheme ?? this.seedTheme,
      safeOutputGuard: safeOutputGuard ?? this.safeOutputGuard,
      displayFilterMode: displayFilterMode ?? this.displayFilterMode,
      customSlots: customSlots ?? this.customSlots,
    );
  }
}

class SettingsRepository {
  static const _prefDarkKey = 'llc_m3_dark';
  static const _prefSeedKey = 'llc_m3_seed';
  static const _prefSlotsKey = 'llc_custom_slots';
  static const _prefSafeOutputKey = 'llc_safe_output_guard';
  static const _prefDisplayFilterKey = 'llc_display_filter_mode';

  Future<AppSettings> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final darkMode = prefs.getBool(_prefDarkKey) ?? false;
      final safeOutputGuard = prefs.getBool(_prefSafeOutputKey) ?? true;
      final filterName = prefs.getString(_prefDisplayFilterKey) ?? 'steady';
      final displayFilterMode = DisplayFilterMode.values.firstWhere(
        (e) => e.name == filterName,
        orElse: () => DisplayFilterMode.steady,
      );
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
      return AppSettings(
        darkMode: darkMode,
        seedTheme: seedTheme,
        safeOutputGuard: safeOutputGuard,
        displayFilterMode: displayFilterMode,
        customSlots: List.unmodifiable(customSlots),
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

  Future<void> saveSafeOutputGuard(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefSafeOutputKey, value);
    } catch (_) {}
  }

  Future<void> saveDisplayFilterMode(DisplayFilterMode mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefDisplayFilterKey, mode.name);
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
}
