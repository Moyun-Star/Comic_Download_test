import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/comic_models.dart';
import 'image_processor.dart';
import 'jm_client.dart';
import 'native_bridge.dart';
import 'settings_store.dart';

class DownloadCancelled implements Exception {
  const DownloadCancelled();
}

class DownloadManager extends ChangeNotifier {
  final JmClient client;
  final NativeBridge native;
  final AppConfig Function() configProvider;
  final void Function(String message) onLog;

  bool isDownloading = false;
  String comicId = '';
  String phase = '空闲';
  int total = 0;
  int received = 0;
  int errors = 0;
  List<int> missingChapters = <int>[];
  bool _cancelRequested = false;

  DownloadManager({
    required this.client,
    required this.native,
    required this.configProvider,
    required this.onLog,
  });

  double? get progress {
    if (total <= 0) return null;
    return ((received + errors) / total).clamp(0.0, 1.0);
  }

  void cancel() {
    if (!isDownloading) return;
    _cancelRequested = true;
    phase = '正在取消...';
    notifyListeners();
    _updateService(text: phase);
  }

  Future<void> start(String input) async {
    if (isDownloading) return;
    final id = normalizeId(input);
    if (id.isEmpty) {
      onLog('请输入漫画 ID 或 JM 车牌号');
      return;
    }

    final config = configProvider();
    isDownloading = true;
    _cancelRequested = false;
    comicId = id;
    total = 0;
    received = 0;
    errors = 0;
    missingChapters = <int>[];
    phase = '正在准备下载...';
    notifyListeners();

    try {
      try {
        await native.startDownloadService(id);
      } catch (e) {
        onLog('前台服务启动失败，将继续尝试下载: $e');
      }
      if (config.username.isNotEmpty) {
        phase = '正在登录...';
        notifyListeners();
        if (!await client.login(config.username, config.password)) {
          throw Exception('登录失败，请检查账号密码');
        }
      } else {
        onLog('提示: 未配置账号密码，游客下载可能被服务器限速');
      }

      if (!client.isImageDomainProbeFresh) {
        phase = '测速中...';
        notifyListeners();
      }
      await client.ensureImageDomainsProbed();
      _checkCancelled();

      phase = '获取漫画详情...';
      _updateService(text: phase);
      final album = await client.getAlbumDetail(id);
      if (album.episodes.isEmpty) throw Exception('该漫画没有章节');
      onLog('本子: ${album.name}, 章节: ${album.episodes.length}');

      final albumDir = Directory(p.join(config.downloadDir, sanitizeFileName(album.name)));
      await albumDir.create(recursive: true);
      final infoFile = File(p.join(albumDir.path, 'comic_info.json'));
      await _saveComicInfo(infoFile, id, album, album.pageCount);

      final coverFile = File(p.join(albumDir.path, 'cover.jpg'));
      final coverFuture = _downloadCover(album.albumId, coverFile);

      phase = '获取章节详情...';
      _updateService(text: phase);
      final details = await Future.wait(album.episodes.asMap().entries.map((entry) {
        return _fetchPhotoWithRetry(entry.value, entry.key);
      }));
      _checkCancelled();
      final photos = details.whereType<PhotoDetail>().toList();
      if (photos.isEmpty) throw Exception('获取章节详情失败，请检查网络后重试');
      missingChapters.sort();
      if (missingChapters.isNotEmpty) {
        onLog('缺失章节: ${missingChapters.map((index) => '第 $index 话').join('、')}');
      }

      total = photos.fold(0, (sum, photo) => sum + photo.pageArr.length);
      phase = '下载中...';
      notifyListeners();
      _updateService(text: '准备下载 $total 张图片');
      onLog('开始并发下载 (${config.maxConcurrent} 并发)，总页数: $total');

      final jobs = <_ImageJob>[];
      for (var epIdx = 0; epIdx < photos.length; epIdx++) {
        final photo = photos[epIdx];
        final chapterName = '${(epIdx + 1).toString().padLeft(3, '0')}_${sanitizeFileName(photo.name)}';
        final saveDir = Directory(p.join(albumDir.path, chapterName));
        await saveDir.create(recursive: true);
        for (var imgIdx = 0; imgIdx < photo.pageArr.length; imgIdx++) {
          jobs.add(_ImageJob(epIdx, imgIdx, photo, photo.pageArr[imgIdx], saveDir));
        }
      }

      var cursor = 0;
      Future<void> worker() async {
        while (!_cancelRequested) {
          if (cursor >= jobs.length) return;
          final job = jobs[cursor++];
          try {
            await _downloadImageJob(job, coverFile);
            received++;
          } on DownloadCancelled {
            return;
          } catch (e) {
            if (_cancelRequested) return;
            errors++;
            onLog('图片下载失败: $e');
          }
          phase = '下载中 $received/$total，错误 $errors';
          notifyListeners();
          if (received % 10 == 0 || received + errors == total) {
            onLog('已处理 ${received + errors} / $total 张');
            _updateService(
              text: '$received/$total 张，错误 $errors',
              progress: received + errors,
              max: total,
              indeterminate: false,
            );
          }
        }
      }

      final workerCount = config.maxConcurrent.clamp(1, 50);
      await Future.wait(List.generate(workerCount, (_) => worker()));
      _checkCancelled();
      await coverFuture;
      await _saveComicInfo(infoFile, id, album, received);

      final missingText = missingChapters.isEmpty
          ? ''
          : '，缺失章节: ${missingChapters.map((index) => '第 $index 话').join('、')}';
      if (received == 0 && errors == 0) {
        throw Exception('未获取到任何图片，请检查网络连接和漫画编号');
      }
      phase = errors > 0 ? '下载完成（存在错误）' : '下载完成';
      final message = '漫画 $id 下载完成 (共 $received 张, 错误 $errors 个$missingText)';
      onLog(message);
      await _finishService(message);
    } on DownloadCancelled {
      phase = '已取消';
      onLog('下载已取消，已下载内容会保留');
      await _finishService('下载已取消，已下载内容会保留');
    } catch (e) {
      if (_cancelRequested) {
        phase = '已取消';
        onLog('下载已取消，已下载内容会保留');
        await _finishService('下载已取消，已下载内容会保留');
      } else {
        final message = e.toString().replaceFirst('Exception: ', '');
        phase = '下载失败';
        onLog('下载失败: $message');
        await _finishService('下载失败: $message');
      }
    } finally {
      isDownloading = false;
      _cancelRequested = false;
      notifyListeners();
    }
  }

  Future<PhotoDetail?> _fetchPhotoWithRetry(Episode episode, int index) async {
    var waitMs = 800;
    for (var attempt = 0; attempt <= 2; attempt++) {
      _checkCancelled();
      try {
        return await client.getPhotoDetail(episode.photoId);
      } catch (e) {
        if (_cancelRequested) throw const DownloadCancelled();
        if (attempt < 2) {
          onLog('获取第 ${episode.index} 话详情失败，${waitMs}ms 后重试');
          await Future<void>.delayed(Duration(milliseconds: waitMs));
          waitMs *= 2;
        } else {
          errors++;
          missingChapters.add(int.tryParse(episode.index) ?? index + 1);
          onLog('获取第 ${episode.index} 话详情失败: $e，已跳过');
          notifyListeners();
          return null;
        }
      }
    }
    return null;
  }

  Future<void> _downloadImageJob(_ImageJob job, File coverFile) async {
    _checkCancelled();
    final filename = client.extractFilename(job.imagePath);
    final savePath = File(p.join(job.saveDir.path, '$filename.webp'));
    final legacyPath = File(p.join(job.saveDir.path, '$filename.jpg'));
    if (await _nonEmpty(savePath) || await _nonEmpty(legacyPath)) return;

    final imageUrl = client.buildImageUrl(
      job.photo.imageDomain,
      job.photo.photoId,
      job.imagePath,
    );
    final bytes = await client.downloadImage(imageUrl);
    _checkCancelled();
    final scrambleId = int.tryParse(job.photo.scrambleId) ?? 0;
    final aid = int.tryParse(job.photo.photoId) ?? 0;
    final num = getScrambleNum(scrambleId, aid, filename);
    if (num == 0 && isWebpBytes(bytes)) {
      await savePath.writeAsBytes(bytes, flush: true);
    } else {
      await native.decodeAndSaveImage(bytes, savePath.path, num);
    }

    if (job.episodeIndex == 0 && job.imageIndex == 0 && !await _nonEmpty(coverFile)) {
      try {
        await native.decodeAndSaveImage(bytes, coverFile.path, num);
        onLog('已使用第一页作为封面');
      } catch (_) {}
    }
  }

  Future<void> _downloadCover(String albumId, File coverFile) async {
    if (await _nonEmpty(coverFile)) return;
    try {
      final bytes = await client.downloadImage(client.getAlbumCoverUrl(albumId));
      if (_cancelRequested || await _nonEmpty(coverFile)) return;
      await native.decodeAndSaveImage(bytes, coverFile.path, 0);
      onLog('封面下载完成');
    } catch (e) {
      if (!_cancelRequested) onLog('封面下载失败，将使用首页作为封面: $e');
    }
  }

  Future<bool> _nonEmpty(File file) async {
    return await file.exists() && await file.length() > 0;
  }

  Future<void> _saveComicInfo(
    File file,
    String id,
    AlbumDetail album,
    int pageCount,
  ) async {
    await file.writeAsString(jsonEncode(<String, dynamic>{
      'album_id': id,
      'name': album.name,
      'author': album.author,
      'episodes': album.episodes.length,
      'page_count': pageCount,
      if (album.tags.isNotEmpty) 'tags': album.tags,
      if (album.description.isNotEmpty) 'description': album.description,
    }));
  }

  void _checkCancelled() {
    if (_cancelRequested) throw const DownloadCancelled();
  }

  void _updateService({
    required String text,
    int progress = -1,
    int max = 0,
    bool indeterminate = true,
  }) {
    unawaited(native.updateDownloadService(
      title: '正在下载 $comicId',
      text: text,
      progress: progress,
      max: max,
      indeterminate: indeterminate,
    ).catchError((_) {}));
  }

  Future<void> _finishService(String text) async {
    try {
      await native.finishDownloadService(text);
    } catch (_) {}
  }

  static String normalizeId(String input) {
    var id = input.trim();
    if (id.length >= 2 && id.substring(0, 2).toLowerCase() == 'jm') {
      id = id.substring(2);
    }
    return id;
  }

  static String sanitizeFileName(String name) {
    final sanitized = name
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (sanitized.isEmpty || RegExp(r'^\.+$').hasMatch(sanitized)) return 'Unknown';
    return sanitized;
  }
}

class _ImageJob {
  final int episodeIndex;
  final int imageIndex;
  final PhotoDetail photo;
  final String imagePath;
  final Directory saveDir;

  const _ImageJob(
    this.episodeIndex,
    this.imageIndex,
    this.photo,
    this.imagePath,
    this.saveDir,
  );
}
