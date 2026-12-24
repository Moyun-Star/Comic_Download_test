import 'dart:async';

import 'package:flutter/foundation.dart';

import 'models/comic_models.dart';
import 'services/download_manager.dart';
import 'services/favorite_store.dart';
import 'services/history_store.dart';
import 'services/jm_client.dart';
import 'services/native_bridge.dart';
import 'services/settings_store.dart';

class AppState extends ChangeNotifier {
  final ConfigStore config;
  final HistoryStore history;
  final FavoriteStore favorites;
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
    required this.favorites,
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
    favorites.addListener(notifyListeners);
    downloads.addListener(notifyListeners);
    downloads.addListener(_onDownloadStateChanged);
  }

  bool _wasDownloading = false;

  /// 下载结束后自动清理缓存，避免在线图片缓存长期堆积。
  void _onDownloadStateChanged() {
    final downloading = downloads.isDownloading;
    if (_wasDownloading && !downloading) {
      unawaited(_autoCleanCache(reason: '下载完成后'));
    }
    _wasDownloading = downloading;
  }

  Future<void> _autoCleanCache({String reason = ''}) async {
    if (!config.value.autoCleanCache) return;
    try {
      final freed = await native.maintainCache();
      if (freed > 0) {
        addLog('$reason自动清理缓存，释放 ${(freed / 1024 / 1024).toStringAsFixed(1)} MB');
      }
    } catch (e) {
      addLog('自动清理缓存失败: $e');
    }
  }

  Future<void> initialize() async {
    if (initialized || initializing) return;
    initializing = true;
    notifyListeners();
    try {
      await client.initialize();
      initialized = true;
      addLog('初始化完成，可以搜索、阅读或下载漫画');
      unawaited(_autoCleanCache(reason: '启动时'));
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

  /// 登录并拉取服务器收藏夹，成功后写入本地缓存。
  Future<FavoriteData> syncFavorites({
    void Function(String message)? onProgress,
  }) async {
    final account = config.value;
    if (account.username.trim().isEmpty) {
      throw Exception('请先在设置中填写账号密码，收藏夹需要登录后同步');
    }
    onProgress?.call('正在登录...');
    if (!await client.login(account.username, account.password)) {
      throw Exception('登录失败，请检查账号密码');
    }
    final data = await client.favoriteAll(onProgress: onProgress);
    await favorites.save(data);
    addLog('收藏夹同步完成：共 ${data.count} 部');
    return data;
  }

  Future<void> _ensureLoggedIn() async {
    final account = config.value;
    if (account.username.trim().isEmpty) {
      throw Exception('请先在设置中填写账号密码，收藏需要登录');
    }
    if (!await client.login(account.username, account.password)) {
      throw Exception('登录失败，请检查账号密码');
    }
  }

  /// 收藏 / 取消收藏单部漫画：先写服务器，成功后再更新本地缓存。
  Future<void> setFavorite(ComicItem item, {required bool favorite}) async {
    if (favorite && favorites.contains(item.albumId)) {
      throw Exception('已经在收藏夹中');
    }
    if (!favorite && !favorites.contains(item.albumId)) {
      throw Exception('该漫画不在收藏夹中');
    }
    await _ensureLoggedIn();
    await client.setFavorite(item.albumId, favorite: favorite);
    if (favorite) {
      await favorites.addComic(item);
      addLog('已加入收藏夹：JM${item.albumId}');
    } else {
      await favorites.removeComic(item.albumId);
      addLog('已取消收藏：JM${item.albumId}');
    }
  }

  Future<void> addFavorite(ComicItem item) =>
      setFavorite(item, favorite: true);

  Future<void> removeFavorite(ComicItem item) =>
      setFavorite(item, favorite: false);

  /// 批量取消收藏（登录一次，逐部处理），返回失败的条目描述。
  Future<List<String>> removeFavorites(List<ComicItem> items) async {
    if (items.isEmpty) return const <String>[];
    await _ensureLoggedIn();
    final failures = <String>[];
    var removed = 0;
    for (final item in items) {
      try {
        await client.setFavorite(item.albumId, favorite: false);
        await favorites.removeComic(item.albumId);
        removed++;
      } catch (e) {
        failures.add(
          'JM${item.albumId}: ${e.toString().replaceFirst('Exception: ', '')}',
        );
      }
    }
    addLog(
      '批量取消收藏完成：成功 $removed 部'
      '${failures.isEmpty ? '' : '，失败 ${failures.length} 部'}',
    );
    if (removed == 0 && failures.isNotEmpty) {
      throw Exception(failures.first);
    }
    return failures;
  }

  final List<String> _downloadQueue = <String>[];
  bool _queueRunning = false;

  /// 待下载队列长度（收藏夹批量下载时用于展示）。
  int get pendingDownloadCount => _downloadQueue.length;

  /// 依次下载多部漫画（当前下载完成后自动开始下一部）。
  Future<void> enqueueDownloads(Iterable<String> albumIds) async {
    final ids = albumIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toList();
    if (ids.isEmpty) return;
    _downloadQueue.addAll(ids);
    addLog('已加入下载队列：${ids.length} 部');
    notifyListeners();
    if (_queueRunning) return;
    _queueRunning = true;
    try {
      while (_downloadQueue.isNotEmpty) {
        while (downloads.isDownloading) {
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        final id = _downloadQueue.removeAt(0);
        notifyListeners();
        await downloads.start(id);
      }
    } finally {
      _queueRunning = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    config.removeListener(notifyListeners);
    history.removeListener(notifyListeners);
    favorites.removeListener(notifyListeners);
    downloads.removeListener(notifyListeners);
    downloads.removeListener(_onDownloadStateChanged);
    client.dispose();
    super.dispose();
  }
}
