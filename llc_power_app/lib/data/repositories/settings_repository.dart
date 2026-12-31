import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/protocol.dart';
import '../../models/power_models.dart';

class AppSettings {
  final bool darkMode;
  final SeedTheme seedTheme;
  final AppColorStyle colorStyle;
  final bool pureBlack;
  final AppGlassMode glassMode;
  final bool sidebarExpanded;
  final DisplayFilterMode displayFilterMode;
  final UpdateSourceMode updateSourceMode;
  final String customUpdateMirror;
  final List<CustomSlot> customSlots;
  final List<double> voltagePresets;
  final List<double> currentPresets;
  final String lastBleAddress;
  final String trendScaleMode; // 'overview' | 'detail'
  final String trendWindow; // 'all' | 'w120' | 'w30'
  final bool trendTall;
  final bool viAutoSend;
  final int lastFanDuty;
  final double? lastTargetV;
  final double? lastTargetI;

  const AppSettings({
    this.darkMode = false,
    this.seedTheme = SeedTheme.shadcn,
    this.colorStyle = AppColorStyle.vivid,
    this.pureBlack = false,
    this.glassMode = AppGlassMode.standard,
    this.sidebarExpanded = true,
    this.displayFilterMode = DisplayFilterMode.steady,
    this.updateSourceMode = UpdateSourceMode.auto,
    this.customUpdateMirror = '',
    this.customSlots = kDefaultCustomSlots,
    this.voltagePresets = kDefaultVoltagePresets,
    this.currentPresets = kDefaultCurrentPresets,
    this.lastBleAddress = '',
    this.trendScaleMode = 'detail',
    this.trendWindow = 'w120',
    this.trendTall = false,
    this.viAutoSend = false,
    this.lastFanDuty = 50,
    this.lastTargetV,
    this.lastTargetI,
  });

  AppSettings copyWith({
    bool? darkMode,
    SeedTheme? seedTheme,
    AppColorStyle? colorStyle,
    bool? pureBlack,
    AppGlassMode? glassMode,
    bool? sidebarExpanded,
    DisplayFilterMode? displayFilterMode,
    UpdateSourceMode? updateSourceMode,
    String? customUpdateMirror,
    List<CustomSlot>? customSlots,
    List<double>? voltagePresets,
    List<double>? currentPresets,
    String? lastBleAddress,
    String? trendScaleMode,
    String? trendWindow,
    bool? trendTall,
    bool? viAutoSend,
    int? lastFanDuty,
    double? lastTargetV,
    double? lastTargetI,
  }) {
    return AppSettings(
      darkMode: darkMode ?? this.darkMode,
      seedTheme: seedTheme ?? this.seedTheme,
      colorStyle: colorStyle ?? this.colorStyle,
      pureBlack: pureBlack ?? this.pureBlack,
      glassMode: glassMode ?? this.glassMode,
      sidebarExpanded: sidebarExpanded ?? this.sidebarExpanded,
      displayFilterMode: displayFilterMode ?? this.displayFilterMode,
      updateSourceMode: updateSourceMode ?? this.updateSourceMode,
      customUpdateMirror: customUpdateMirror ?? this.customUpdateMirror,
      customSlots: customSlots ?? this.customSlots,
      voltagePresets: voltagePresets ?? this.voltagePresets,
      currentPresets: currentPresets ?? this.currentPresets,
      lastBleAddress: lastBleAddress ?? this.lastBleAddress,
      trendScaleMode: trendScaleMode ?? this.trendScaleMode,
      trendWindow: trendWindow ?? this.trendWindow,
      trendTall: trendTall ?? this.trendTall,
      viAutoSend: viAutoSend ?? this.viAutoSend,
      lastFanDuty: lastFanDuty ?? this.lastFanDuty,
      lastTargetV: lastTargetV ?? this.lastTargetV,
      lastTargetI: lastTargetI ?? this.lastTargetI,
    );
  }
}

class SettingsRepository {
  static const _prefDarkKey = 'llc_m3_dark';
  static const _prefSeedKey = 'llc_m3_seed';
  static const _prefColorStyleKey = 'llc_prism_color_style';
  static const _prefPureBlackKey = 'llc_prism_pure_black';
  static const _prefGlassModeKey = 'llc_prism_glass_mode';
  static const _prefSidebarExpandedKey = 'llc_prism_sidebar_expanded';
  static const _prefSlotsKey = 'llc_custom_slots';
  static const _prefVoltagePresetsKey = 'llc_voltage_presets';
  static const _prefCurrentPresetsKey = 'llc_current_presets';
  static const _prefDisplayFilterKey = 'llc_display_filter_mode';
  static const _prefUpdateSourceModeKey = 'llc_update_source_mode';
  static const _prefCustomUpdateMirrorKey = 'llc_custom_update_mirror';
  static const _prefLastBleAddressKey = 'llc_last_ble_address';
  static const _prefTrendScaleModeKey = 'llc_trend_scale_mode';
  static const _prefTrendWindowKey = 'llc_trend_window';
  static const _prefTrendTallKey = 'llc_trend_tall';
  static const _prefViAutoSendKey = 'llc_vi_auto_send';
  static const _prefLastFanDutyKey = 'llc_last_fan_duty';
  static const _prefLastTargetVKey = 'llc_last_target_v';
  static const _prefLastTargetIKey = 'llc_last_target_i';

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
      final pureBlack = prefs.getBool(_prefPureBlackKey) ?? false;
      final sidebarExpanded = prefs.getBool(_prefSidebarExpandedKey) ?? true;
      final styleName = prefs.getString(_prefColorStyleKey) ?? 'vivid';
      final colorStyle = AppColorStyle.values.firstWhere(
        (e) => e.name == styleName,
        orElse: () => AppColorStyle.vivid,
      );
      final glassName = prefs.getString(_prefGlassModeKey) ?? 'standard';
      final glassMode = AppGlassMode.values.firstWhere(
        (e) => e.name == glassName,
        orElse: () => AppGlassMode.standard,
      );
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
      final lastBleAddress =
          (prefs.getString(_prefLastBleAddressKey) ?? '').trim();
      final rawScale = prefs.getString(_prefTrendScaleModeKey) ?? 'detail';
      final trendScaleMode = rawScale == 'overview' ? 'overview' : 'detail';
      final rawWin = prefs.getString(_prefTrendWindowKey) ?? 'w120';
      final trendWindow =
          (rawWin == 'all' || rawWin == 'w30') ? rawWin : 'w120';
      final trendTall = prefs.getBool(_prefTrendTallKey) ?? false;
      final viAutoSend = prefs.getBool(_prefViAutoSendKey) ?? false;
      final lastFanDuty = (prefs.getInt(_prefLastFanDutyKey) ?? 50).clamp(0, 100);
      final lastTargetV = prefs.getDouble(_prefLastTargetVKey);
      final lastTargetI = prefs.getDouble(_prefLastTargetIKey);
      return AppSettings(
        darkMode: darkMode,
        seedTheme: seedTheme,
        colorStyle: colorStyle,
        pureBlack: pureBlack,
        glassMode: glassMode,
        sidebarExpanded: sidebarExpanded,
        displayFilterMode: displayFilterMode,
        updateSourceMode: updateSourceMode,
        customUpdateMirror: customUpdateMirror,
        customSlots: List.unmodifiable(customSlots),
        voltagePresets: List.unmodifiable(voltagePresets),
        currentPresets: List.unmodifiable(currentPresets),
        lastBleAddress: lastBleAddress,
        trendScaleMode: trendScaleMode,
        trendWindow: trendWindow,
        trendTall: trendTall,
        viAutoSend: viAutoSend,
        lastFanDuty: lastFanDuty,
        lastTargetV: lastTargetV,
        lastTargetI: lastTargetI,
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

  Future<void> saveColorStyle(AppColorStyle style) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefColorStyleKey, style.name);
    } catch (_) {}
  }

  Future<void> savePureBlack(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefPureBlackKey, value);
    } catch (_) {}
  }

  Future<void> saveGlassMode(AppGlassMode mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefGlassModeKey, mode.name);
    } catch (_) {}
  }

  Future<void> saveSidebarExpanded(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefSidebarExpandedKey, value);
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

  Future<void> saveLastBleAddress(String address) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefLastBleAddressKey, address.trim());
    } catch (_) {}
  }

  Future<void> saveTrendPreferences({
    String? scaleMode,
    String? window,
    bool? tall,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (scaleMode != null) {
        await prefs.setString(_prefTrendScaleModeKey, scaleMode);
      }
      if (window != null) {
        await prefs.setString(_prefTrendWindowKey, window);
      }
      if (tall != null) {
        await prefs.setBool(_prefTrendTallKey, tall);
      }
    } catch (_) {}
  }

  Future<void> saveControlDraft({
    bool? viAutoSend,
    int? fanDuty,
    double? lastTargetV,
    double? lastTargetI,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (viAutoSend != null) {
        await prefs.setBool(_prefViAutoSendKey, viAutoSend);
      }
      if (fanDuty != null) {
        await prefs.setInt(_prefLastFanDutyKey, fanDuty.clamp(0, 100));
      }
      if (lastTargetV != null && lastTargetV.isFinite) {
        await prefs.setDouble(_prefLastTargetVKey, lastTargetV);
      }
      if (lastTargetI != null && lastTargetI.isFinite) {
        await prefs.setDouble(_prefLastTargetIKey, lastTargetI);
      }
    } catch (_) {}
  }
}
