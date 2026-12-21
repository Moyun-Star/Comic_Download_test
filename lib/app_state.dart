import 'dart:async';

import 'package:flutter/foundation.dart';

import 'services/download_manager.dart';
import 'services/history_store.dart';
import 'services/jm_client.dart';
import 'services/native_bridge.dart';
import 'services/settings_store.dart';

class AppState extends ChangeNotifier {
  final ConfigStore config;
  final HistoryStore history;
  final NativeBridge native;
  final String cacheDirectory;
  late final JmClient client;
  late final DownloadManager downloads;
  final List<String> logs = <String>[];
  bool initialized = false;
  bool initializing = false;
  bool isProbing = false;

  AppState({
    required this.config,
    required this.history,
    required this.native,
    required this.cacheDirectory,
  }) {
    client = JmClient(
      preferences: config.preferences,
      cacheDirectory: cacheDirectory,
      onLog: addLog,
      onProbeState: (value) {
        isProbing = value;
        notifyListeners();
      },
    );
    downloads = DownloadManager(
      client: client,
      native: native,
      configProvider: () => config.value,
      onLog: addLog,
    );
    config.addListener(notifyListeners);
    history.addListener(notifyListeners);
    downloads.addListener(notifyListeners);
  }

  Future<void> initialize() async {
    if (initialized || initializing) return;
    initializing = true;
    notifyListeners();
    try {
      await client.initialize();
      initialized = true;
      addLog('初始化完成，可以搜索、阅读或下载漫画');
    } catch (e) {
      addLog('初始化失败: $e');
    } finally {
      initializing = false;
      notifyListeners();
    }
  }

  void addLog(String message) {
    final now = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    logs.add('[${two(now.hour)}:${two(now.minute)}:${two(now.second)}] $message');
    if (logs.length > 300) logs.removeRange(0, logs.length - 300);
    notifyListeners();
  }

  Future<void> refreshDomains() async {
    await client.refreshDomainList();
    notifyListeners();
  }

  void selectDomain(String domain) {
    client.setPreferredImageDomain(domain);
    notifyListeners();
  }

  @override
  void dispose() {
    config.removeListener(notifyListeners);
    history.removeListener(notifyListeners);
    downloads.removeListener(notifyListeners);
    client.dispose();
    super.dispose();
  }
}
