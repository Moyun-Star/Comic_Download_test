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

  /// 本地发生过收藏变更（收藏/取消/移动），下次打开收藏夹时需与服务器对账。
  bool favoritesDirty = false;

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
    startNetworkMonitor();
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
    try {
      if (!await client.login(account.username, account.password)) {
        throw Exception('登录失败，请检查账号密码');
      }
      final data = await client.favoriteAll(onProgress: onProgress);
      await favorites.save(data);
      favoritesDirty = false;
      _setNetworkOk(true);
      addLog('收藏夹同步完成：共 ${data.count} 部');
      return data;
    } catch (e) {
      _noteError(e);
      rethrow;
    }
  }

  /// 是否已配置账号密码（收藏夹读写都依赖登录）。
  bool get hasAccount =>
      config.value.username.trim().isNotEmpty &&
      config.value.password.trim().isNotEmpty;

  /// 最近一次联网是否成功；收藏类操作失败后置 false，成功后恢复。
  bool networkOk = true;

  /// 收藏夹写操作的拦截原因，返回 null 表示允许修改。
  String? get favoriteWriteBlockedReason {
    if (!hasAccount) return '请先在设置中填写账号密码，收藏夹需登录后才能修改';
    if (!networkOk) return '当前没有网络连接，无法修改收藏夹';
    return null;
  }

  void _setNetworkOk(bool value) {
    if (networkOk == value) return;
    networkOk = value;
    notifyListeners();
  }

  Timer? _networkTimer;

  /// 自动检测联网状态：每 8 秒探测一次，网络变化立即刷新界面（收藏夹灰度等）。
  void startNetworkMonitor() {
    if (_networkTimer != null) return;
    unawaited(_refreshNetwork());
    _networkTimer = Timer.periodic(
      const Duration(seconds: 8),
      (_) => unawaited(_refreshNetwork()),
    );
  }

  Future<void> _refreshNetwork() async {
    final ok = await client.probeNetwork();
    _setNetworkOk(ok);
  }

  static bool _isNetworkError(Object error) {
    final text = error.toString();
    return text.contains('SocketException') ||
        text.contains('Failed host lookup') ||
        text.contains('所有 API 域名均请求失败') ||
        text.contains('TimeoutException') ||
        text.contains('Connection');
  }

  void _noteError(Object error) {
    if (_isNetworkError(error)) _setNetworkOk(false);
  }

  /// 收藏夹写操作必须登录且有网络，否则直接拦截，不发请求也不改本地缓存。
  void _ensureFavoriteWritable() {
    final reason = favoriteWriteBlockedReason;
    if (reason != null) throw Exception(reason);
  }

  Future<void> _ensureLoggedIn() async {
    _ensureFavoriteWritable();
    final account = config.value;
    try {
      if (!await client.login(account.username, account.password)) {
        throw Exception('登录失败，请检查账号密码');
      }
      _setNetworkOk(true);
    } catch (e) {
      _noteError(e);
      rethrow;
    }
  }

  /// 执行收藏夹写请求，并维护网络可用状态。
  Future<T> _write<T>(Future<T> Function() action) async {
    try {
      final value = await action();
      _setNetworkOk(true);
      return value;
    } catch (e) {
      _noteError(e);
      rethrow;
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
    await _write(() => client.setFavorite(item.albumId, favorite: favorite));
    favoritesDirty = true;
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

  /// 重新拉取收藏夹分组结构（不重新拉取条目），并写回本地缓存。
  Future<List<FavoriteFolder>> _reloadFavoriteFolders() async {
    final folders = await _write(client.favoriteFolders);
    await favorites.syncFolders(folders);
    return favorites.data.folders
        .where((folder) => folder.name.isNotEmpty)
        .toList();
  }

  /// 刷新收藏夹列表（用于详情页收藏时选择分组）。
  Future<List<FavoriteFolder>> refreshFavoriteFolders() async {
    await _ensureLoggedIn();
    return _reloadFavoriteFolders();
  }

  /// 新建收藏夹，返回刷新后的分组列表（服务端不返回新夹 FID）。
  Future<List<FavoriteFolder>> createFavoriteFolder(String name) async {
    await _ensureLoggedIn();
    await _write(() => client.createFavoriteFolder(name));
    addLog('已新建收藏夹：$name');
    return _reloadFavoriteFolders();
  }

  Future<void> renameFavoriteFolder(String folderId, String name) async {
    await _ensureLoggedIn();
    await _write(() => client.renameFavoriteFolder(folderId, name));
    await favorites.renameFolder(folderId, name);
    addLog('收藏夹已改名：$name');
  }

  /// 删除收藏夹（服务端要求夹内为空）。
  Future<void> deleteFavoriteFolder(FavoriteFolder folder) async {
    await _ensureLoggedIn();
    await _write(() => client.deleteFavoriteFolder(folder.folderId));
    await favorites.removeFolder(folder.folderId);
    addLog('已删除收藏夹：${folder.name}');
  }

  /// 把已收藏的漫画移入目标收藏夹（'0' 表示默认收藏夹）。
  Future<void> moveFavoriteToFolder(
    String albumId,
    String targetFolderId,
  ) async {
    await _ensureLoggedIn();
    await _write(
      () => targetFolderId == '0'
          ? client.moveFavoriteToDefault(albumId)
          : client.moveFavoriteAlbum(albumId, targetFolderId),
    );
    await favorites.moveComic(albumId, targetFolderId);
    favoritesDirty = true;
    addLog('已移动收藏：JM$albumId');
  }

  /// 收藏漫画并放入指定收藏夹；已收藏时只做移动。
  Future<void> favoriteToFolder(ComicItem item, String folderId) async {
    if (favorites.contains(item.albumId)) {
      await moveFavoriteToFolder(item.albumId, folderId);
      return;
    }
    await _ensureLoggedIn();
    await _write(() => client.setFavorite(item.albumId, favorite: true));
    await favorites.addComic(item);
    favoritesDirty = true;
    addLog('已加入收藏夹：JM${item.albumId}');
    if (folderId.isNotEmpty && folderId != '0') {
      try {
        await _write(() => client.moveFavoriteAlbum(item.albumId, folderId));
        await favorites.moveComic(item.albumId, folderId);
      } catch (e) {
        throw Exception(
          '已加入默认收藏夹，但移入目标收藏夹失败：'
          '${e.toString().replaceFirst('Exception: ', '')}',
        );
      }
    }
  }

  /// 批量取消收藏（登录一次，逐部处理），返回失败的条目描述。
  Future<List<String>> removeFavorites(List<ComicItem> items) async {
    if (items.isEmpty) return const <String>[];
    await _ensureLoggedIn();
    final failures = <String>[];
    var removed = 0;
    for (final item in items) {
      try {
        await _write(() => client.setFavorite(item.albumId, favorite: false));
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
    if (removed > 0) favoritesDirty = true;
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
