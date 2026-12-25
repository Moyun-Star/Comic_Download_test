import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_bridge.dart';

@immutable
class AppConfig {
  final String username;
  final String password;
  final String downloadDir;
  final int retryTimes;
  final bool showHistoryButton;
  final int readingMode;
  final bool rightToLeft;
  final bool buttonChapterSwitch;
  final bool showScrollBar;
  final int imageQuality;
  final bool forcePortrait;
  final bool autoUpdateCheck;
  final bool autoCleanCache;
  final int maxConcurrent;
  /// 界面缩放百分比（50-150）：整体放大/缩小 UI 与字体。
  final int uiScalePercent;
  /// 字体缩放百分比（50-150）：仅缩放文字。
  final int fontScalePercent;
  /// 预设档位缩放百分比（90/100/115/130），自定义缩放关闭时生效。
  final int presetScalePercent;
  /// 是否使用自定义缩放（true 时用下面两个滑块，false 时用预设档位）。
  final bool customScale;
  /// 作品列表显示模式：0=大卡片 1=中卡片 2=小卡片 3=列表
  final int layoutMode;
  final int themeMode;
  final int themePreset;
  final int customBarLight;
  final int customBgLight;
  final int customBarDark;
  final int customBgDark;

  const AppConfig({
    this.username = '',
    this.password = '',
    required this.downloadDir,
    this.retryTimes = 5,
    this.showHistoryButton = true,
    this.readingMode = 0,
    this.rightToLeft = false,
    this.buttonChapterSwitch = false,
    this.showScrollBar = true,
    this.imageQuality = 2,
    this.forcePortrait = false,
    this.autoUpdateCheck = true,
    this.autoCleanCache = true,
    this.maxConcurrent = 32,
    this.uiScalePercent = 100,
    this.fontScalePercent = 100,
    this.customScale = false,
    this.presetScalePercent = 100,
    this.layoutMode = 0,
    this.themeMode = 0,
    this.themePreset = 0,
    this.customBarLight = 0xff5b67f1,
    this.customBgLight = 0xfff5f6fa,
    this.customBarDark = 0xff5b67f1,
    this.customBgDark = 0xff121212,
  });

  AppConfig copyWith({
    String? username,
    String? password,
    String? downloadDir,
    int? retryTimes,
    bool? showHistoryButton,
    int? readingMode,
    bool? rightToLeft,
    bool? buttonChapterSwitch,
    bool? showScrollBar,
    int? imageQuality,
    bool? forcePortrait,
    bool? autoUpdateCheck,
    bool? autoCleanCache,
    int? maxConcurrent,
    int? uiScalePercent,
    int? fontScalePercent,
    bool? customScale,
    int? presetScalePercent,
    int? layoutMode,
    int? themeMode,
    int? themePreset,
    int? customBarLight,
    int? customBgLight,
    int? customBarDark,
    int? customBgDark,
  }) {
    return AppConfig(
      username: username ?? this.username,
      password: password ?? this.password,
      downloadDir: downloadDir ?? this.downloadDir,
      retryTimes: retryTimes ?? this.retryTimes,
      showHistoryButton: showHistoryButton ?? this.showHistoryButton,
      readingMode: readingMode ?? this.readingMode,
      rightToLeft: rightToLeft ?? this.rightToLeft,
      buttonChapterSwitch: buttonChapterSwitch ?? this.buttonChapterSwitch,
      showScrollBar: showScrollBar ?? this.showScrollBar,
      imageQuality: imageQuality ?? this.imageQuality,
      forcePortrait: forcePortrait ?? this.forcePortrait,
      autoUpdateCheck: autoUpdateCheck ?? this.autoUpdateCheck,
      autoCleanCache: autoCleanCache ?? this.autoCleanCache,
      maxConcurrent: maxConcurrent ?? this.maxConcurrent,
      uiScalePercent: uiScalePercent ?? this.uiScalePercent,
      fontScalePercent: fontScalePercent ?? this.fontScalePercent,
      customScale: customScale ?? this.customScale,
      presetScalePercent: presetScalePercent ?? this.presetScalePercent,
      layoutMode: layoutMode ?? this.layoutMode,
      themeMode: themeMode ?? this.themeMode,
      themePreset: themePreset ?? this.themePreset,
      customBarLight: customBarLight ?? this.customBarLight,
      customBgLight: customBgLight ?? this.customBgLight,
      customBarDark: customBarDark ?? this.customBarDark,
      customBgDark: customBgDark ?? this.customBgDark,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'username': username,
    'password': password,
    'downloadDir': downloadDir,
    'retryTimes': retryTimes,
    'showHistoryButton': showHistoryButton,
    'readingMode': readingMode,
    'rightToLeft': rightToLeft,
    'buttonChapterSwitch': buttonChapterSwitch,
    'showScrollBar': showScrollBar,
    'imageQuality': imageQuality,
    'forcePortrait': forcePortrait,
    'autoUpdateCheck': autoUpdateCheck,
    'autoCleanCache': autoCleanCache,
    'maxConcurrent': maxConcurrent,
    'uiScalePercent': uiScalePercent,
    'fontScalePercent': fontScalePercent,
    'customScale': customScale,
    'presetScalePercent': presetScalePercent,
    'layoutMode': layoutMode,
    'themeMode': themeMode,
    'themePreset': themePreset,
    'customBarLight': customBarLight,
    'customBgLight': customBgLight,
    'customBarDark': customBarDark,
    'customBgDark': customBgDark,
  };

  factory AppConfig.fromJson(Map<String, dynamic> json, String defaultDir) {
    int integer(String key, int fallback) =>
        (json[key] as num?)?.toInt() ?? fallback;
    bool boolean(String key, bool fallback) => json[key] as bool? ?? fallback;
    String text(String key) => json[key]?.toString() ?? '';
    final customScale = boolean('customScale', false);
    // 预设档位只接受固定值；自定义值独立保存，切换档位时不受影响。
    const presets = <int>[90, 100, 115, 130];
    final presetScale = integer('presetScalePercent', 100);
    final uiScale = integer('uiScalePercent', 100).clamp(50, 150);
    final fontScale = integer('fontScalePercent', 100).clamp(50, 150);
    return AppConfig(
      username: text('username'),
      password: text('password'),
      downloadDir: text('downloadDir').isEmpty
          ? defaultDir
          : text('downloadDir'),
      retryTimes: integer('retryTimes', 5).clamp(1, 99),
      showHistoryButton: boolean('showHistoryButton', true),
      readingMode: integer('readingMode', 0).clamp(0, 1),
      rightToLeft: boolean('rightToLeft', false),
      buttonChapterSwitch: boolean('buttonChapterSwitch', false),
      showScrollBar: boolean('showScrollBar', true),
      imageQuality: integer('imageQuality', 2).clamp(0, 3),
      forcePortrait: boolean('forcePortrait', false),
      autoUpdateCheck: boolean('autoUpdateCheck', true),
      autoCleanCache: boolean('autoCleanCache', true),
      maxConcurrent: integer('maxConcurrent', 32).clamp(1, 50),
      uiScalePercent: uiScale,
      fontScalePercent: fontScale,
      customScale: customScale,
      presetScalePercent:
          presets.contains(presetScale) ? presetScale : 100,
      layoutMode: integer('layoutMode', 0).clamp(0, 3),
      themeMode: integer('themeMode', 0).clamp(0, 2),
      themePreset: integer('themePreset', 0).clamp(0, 2),
      customBarLight: integer('customBarLight', 0xff5b67f1),
      customBgLight: integer('customBgLight', 0xfff5f6fa),
      customBarDark: integer('customBarDark', 0xff5b67f1),
      customBgDark: integer('customBgDark', 0xff121212),
    );
  }
}

class ConfigStore extends ChangeNotifier {
  static const _key = 'flutter_app_config_v1';
  final SharedPreferences _prefs;
  final String defaultDownloadDir;
  final NativeBridge _native;
  late AppConfig _value;
  String legacyHistoryJson = '';

  ConfigStore(this._prefs, this.defaultDownloadDir, this._native);

  AppConfig get value => _value;
  SharedPreferences get preferences => _prefs;

  Future<void> load() async {
    final saved = _prefs.getString(_key);
    if (saved != null && saved.isNotEmpty) {
      try {
        _value = AppConfig.fromJson(
          Map<String, dynamic>.from(jsonDecode(saved) as Map),
          defaultDownloadDir,
        );
      } catch (_) {
        _value = AppConfig(downloadDir: defaultDownloadDir);
      }
    } else {
      final legacy = await _native.readLegacyData();
      final raw = legacy['config'];
      final config = raw is Map
          ? raw.map((key, value) => MapEntry(key.toString(), value))
          : <String, dynamic>{};
      _value = AppConfig.fromJson(config, defaultDownloadDir);
      _value = _value.copyWith(
        themeMode: switch (legacy['themeMode']?.toString()) {
          'LIGHT' => 1,
          'DARK' => 2,
          _ => 0,
        },
        themePreset: switch (legacy['themePreset']?.toString()) {
          'CLASSIC' => 1,
          'CUSTOM' => 2,
          _ => 0,
        },
        customBarLight: _legacyColor(
          legacy['customBarLight'],
          _value.customBarLight,
        ),
        customBgLight: _legacyColor(
          legacy['customBgLight'],
          _value.customBgLight,
        ),
        customBarDark: _legacyColor(
          legacy['customBarDark'],
          _value.customBarDark,
        ),
        customBgDark: _legacyColor(legacy['customBgDark'], _value.customBgDark),
      );
      legacyHistoryJson = legacy['historyJson']?.toString() ?? '';
      await save(_value);
    }
    if (!await Directory(_value.downloadDir).exists()) {
      try {
        await Directory(_value.downloadDir).create(recursive: true);
      } catch (_) {
        _value = _value.copyWith(downloadDir: defaultDownloadDir);
        await Directory(defaultDownloadDir).create(recursive: true);
        await save(_value);
      }
    }
  }

  int _legacyColor(dynamic value, int fallback) {
    final parsed = int.tryParse(value?.toString() ?? '', radix: 16);
    return parsed == null ? fallback : 0xff000000 | parsed;
  }

  Future<void> save(AppConfig config) async {
    _value = config.copyWith(
      retryTimes: config.retryTimes.clamp(1, 99),
      maxConcurrent: config.maxConcurrent.clamp(1, 50),
    );
    await _prefs.setString(_key, jsonEncode(_value.toJson()));
    await _native.setForcePortrait(_value.forcePortrait);
    notifyListeners();
  }
}
