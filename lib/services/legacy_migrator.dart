import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'download_manager.dart';
import 'jm_client.dart';
import 'native_bridge.dart';

/// 旧版下载目录中的一部漫画。
class LegacyAlbum {
  final String path;
  final String name;
  final String rootPath;

  const LegacyAlbum({
    required this.path,
    required this.name,
    required this.rootPath,
  });
}

/// 迁移结果统计。
class LegacyMigrationResult {
  final int albumCount;
  final int fileCount;
  final int failedCount;
  final int infoFilled;
  final int coverFilled;

  const LegacyMigrationResult({
    required this.albumCount,
    required this.fileCount,
    required this.failedCount,
    required this.infoFilled,
    required this.coverFilled,
  });
}

/// 旧版下载内容迁移工具。
///
/// 旧版默认把漫画保存在公共目录 `Download/Comic_Download` 下，结构为
/// `漫画名/章节名/图片`；新版保存在当前下载目录，章节统一带 `%03d_` 前缀。
/// 本工具负责探测旧版目录、识别旧格式漫画、转换为新格式并补全封面与信息卡。
class LegacyMigrator {
  static const _extensions = <String>{'jpg', 'jpeg', 'png', 'webp'};
  static const _defaultRoots = <String>[
    '/storage/emulated/0/Download/Comic_Download',
    '/storage/emulated/0/Comic_Download',
    '/storage/emulated/0/Documents/Comic_Download',
  ];

  /// 查找旧版下载根目录：默认公共路径 + 旧版配置里记录的自定义路径。
  Future<List<String>> findRoots(
    String currentDir, {
    String legacyDir = '',
  }) async {
    final candidates = <String>{..._defaultRoots};
    if (legacyDir.trim().isNotEmpty) candidates.add(legacyDir.trim());
    final current = _canonical(currentDir);
    final roots = <String>[];
    for (final path in candidates) {
      final dir = Directory(path);
      if (!await dir.exists()) continue;
      if (_canonical(dir.path) == current) continue;
      roots.add(dir.path);
    }
    return roots;
  }

  /// 扫描若干根目录下的旧格式漫画。
  Future<List<LegacyAlbum>> scanAlbums(List<String> roots) async {
    final albums = <LegacyAlbum>[];
    for (final root in roots) {
      for (final dir in await _subDirectories(Directory(root))) {
        if (await _isLegacyAlbum(dir)) {
          albums.add(
            LegacyAlbum(
              path: dir.path,
              name: p.basename(dir.path),
              rootPath: root,
            ),
          );
        }
      }
    }
    return albums;
  }

  /// 扫描用户手动选择的目录：既支持「漫画根目录」，也支持直接选中某部漫画。
  Future<List<LegacyAlbum>> scanPath(String path) async {
    final dir = Directory(path);
    if (!await dir.exists()) return <LegacyAlbum>[];
    if (await _isLegacyAlbum(dir)) {
      return <LegacyAlbum>[
        LegacyAlbum(
          path: dir.path,
          name: p.basename(dir.path),
          rootPath: dir.parent.path,
        ),
      ];
    }
    return scanAlbums(<String>[dir.path]);
  }

  /// 执行迁移：转换为新格式移动到 [targetDir]，并补全缺失的封面与作者/简介。
  Future<LegacyMigrationResult> migrate({
    required List<LegacyAlbum> albums,
    required String targetDir,
    required JmClient client,
    required NativeBridge native,
    void Function(int done, int total, String name)? onProgress,
  }) async {
    await Directory(targetDir).create(recursive: true);
    var albumCount = 0;
    var fileCount = 0;
    var failedCount = 0;
    var infoFilled = 0;
    var coverFilled = 0;

    for (var index = 0; index < albums.length; index++) {
      final album = albums[index];
      onProgress?.call(index, albums.length, '正在迁移 ${album.name}');
      try {
        final albumDir = Directory(album.path);
        final oldInfo = await _readInfo(
          File(p.join(albumDir.path, 'comic_info.json')),
        );
        final infoName = (oldInfo['name']?.toString() ?? '').trim();
        final displayName = infoName.isNotEmpty ? infoName : album.name;
        final destAlbum = Directory(
          p.join(targetDir, DownloadManager.sanitizeFileName(displayName)),
        );
        if (_canonical(destAlbum.path) == _canonical(albumDir.path)) continue;
        await destAlbum.create(recursive: true);

        final leaves = await _leafImageDirs(albumDir);
        var chapterIndex = 0;
        for (final leaf in leaves) {
          final chapterName = _canonical(leaf.path) == _canonical(albumDir.path)
              ? displayName
              : p.basename(leaf.path);
          final destChapter = Directory(
            p.join(
              destAlbum.path,
              '${(chapterIndex + 1).toString().padLeft(3, '0')}_'
                  '${DownloadManager.sanitizeFileName(chapterName)}',
            ),
          );
          await destChapter.create(recursive: true);
          for (final image in await _imageFiles(leaf)) {
            final dest = File(p.join(destChapter.path, p.basename(image.path)));
            if (await _moveFile(image, dest)) {
              fileCount++;
            } else {
              failedCount++;
            }
          }
          chapterIndex++;
          await _deleteEmptyDirs(leaf);
        }

        var episodes = 0;
        var pages = 0;
        for (final chapter in await _subDirectories(destAlbum)) {
          final count = (await _imageFiles(chapter)).length;
          if (count > 0) {
            episodes++;
            pages += count;
          }
        }

        final destInfoFile = File(p.join(destAlbum.path, 'comic_info.json'));
        final merged = await _readInfo(destInfoFile);
        if ((merged['album_id']?.toString() ?? '').isEmpty) {
          merged['album_id'] = oldInfo['album_id']?.toString() ?? '';
        }
        if ((merged['name']?.toString() ?? '').isEmpty) {
          merged['name'] = displayName;
        }
        final oldAuthor = _normalizeAuthor(
          oldInfo['author']?.toString() ?? '',
        );
        if ((merged['author']?.toString() ?? '').trim().isEmpty &&
            oldAuthor.isNotEmpty) {
          merged['author'] = oldAuthor;
        }
        if ((merged['description']?.toString() ?? '').trim().isEmpty) {
          final oldDescription = oldInfo['description']?.toString() ?? '';
          if (oldDescription.trim().isNotEmpty) {
            merged['description'] = oldDescription;
          }
        }
        if (merged['tags'] is! List && oldInfo['tags'] is List) {
          merged['tags'] = oldInfo['tags'];
        }
        if ((merged['author']?.toString() ?? '').trim().isEmpty) {
          merged['legacy_migrated'] = true;
        }
        merged['episodes'] = episodes;
        merged['page_count'] = pages;
        await destInfoFile.writeAsString(jsonEncode(merged));

        final oldCover = File(p.join(albumDir.path, 'cover.jpg'));
        if (await _nonEmpty(oldCover)) {
          final destCover = File(p.join(destAlbum.path, 'cover.jpg'));
          if (!await _nonEmpty(destCover) &&
              !await _moveFile(oldCover, destCover)) {
            failedCount++;
          }
        }

        final oldInfoFile = File(p.join(albumDir.path, 'comic_info.json'));
        if (await oldInfoFile.exists()) await oldInfoFile.delete();
        await _deleteEmptyDirs(albumDir);
        albumCount++;

        onProgress?.call(index, albums.length, '正在补全 ${album.name} 的封面与信息');
        final filled = await _fillMissing(destAlbum, client, native);
        if (filled.infoFilled) infoFilled++;
        if (filled.coverFilled) coverFilled++;
      } catch (_) {
        failedCount++;
      }
    }
    onProgress?.call(albums.length, albums.length, '迁移完成');
    return LegacyMigrationResult(
      albumCount: albumCount,
      fileCount: fileCount,
      failedCount: failedCount,
      infoFilled: infoFilled,
      coverFilled: coverFilled,
    );
  }

  Future<({bool infoFilled, bool coverFilled})> _fillMissing(
    Directory albumDir,
    JmClient client,
    NativeBridge native,
  ) async {
    var infoFilled = false;
    var coverFilled = false;
    final infoFile = File(p.join(albumDir.path, 'comic_info.json'));
    var info = <String, dynamic>{};
    try {
      if (await infoFile.exists()) {
        info = Map<String, dynamic>.from(
          jsonDecode(await infoFile.readAsString()) as Map,
        );
      }
    } catch (_) {}
    final albumId = info['album_id']?.toString() ?? '';
    if (albumId.isEmpty) return (infoFilled: false, coverFilled: false);

    final legacyMarked = info['legacy_migrated'] == true;
    final hasAuthor = (info['author']?.toString() ?? '').trim().isNotEmpty;
    if (legacyMarked || !info.containsKey('author') || !hasAuthor) {
      try {
        final detail = await client.getAlbumDetail(albumId);
        if (detail.author.isNotEmpty) info['author'] = detail.author;
        if (detail.description.isNotEmpty) {
          info['description'] = detail.description;
        }
        if (detail.tags.isNotEmpty) info['tags'] = detail.tags;
        info.remove('legacy_migrated');
        await infoFile.writeAsString(jsonEncode(info));
        infoFilled = detail.author.isNotEmpty ||
            detail.description.isNotEmpty ||
            detail.tags.isNotEmpty;
      } catch (_) {}
    }

    final coverFile = File(p.join(albumDir.path, 'cover.jpg'));
    if (!await _nonEmpty(coverFile)) {
      try {
        final bytes = await client.downloadImage(
          client.getAlbumCoverUrl(albumId),
        );
        await native.decodeAndSaveImage(bytes, coverFile.path, 0);
        coverFilled = true;
      } catch (_) {}
    }
    return (infoFilled: infoFilled, coverFilled: coverFilled);
  }

  /// 旧格式判定：存在散图，或章节目录不是 `%03d_` 前缀的直接子目录。
  Future<bool> _isLegacyAlbum(Directory albumDir) async {
    final leaves = await _leafImageDirs(albumDir);
    if (leaves.isEmpty) return false;
    for (final leaf in leaves) {
      final isDirectChild = _canonical(leaf.parent.path) ==
          _canonical(albumDir.path);
      final hasPrefix = RegExp(r'^\d{3}_').hasMatch(p.basename(leaf.path));
      if (!isDirectChild || !hasPrefix) return true;
    }
    return false;
  }

  /// 收集所有直接包含图片的目录（叶子章节目录），兼容「漫画/漫画/图片」嵌套。
  Future<List<Directory>> _leafImageDirs(Directory dir) async {
    final leaves = <Directory>[];
    Future<void> walk(Directory current) async {
      if ((await _imageFiles(current)).isNotEmpty) leaves.add(current);
      for (final sub in await _subDirectories(current)) {
        await walk(sub);
      }
    }

    await walk(dir);
    return leaves;
  }

  Future<List<Directory>> _subDirectories(Directory dir) async {
    if (!await dir.exists()) return <Directory>[];
    final dirs = await dir
        .list()
        .where((entity) => entity is Directory)
        .cast<Directory>()
        .toList();
    dirs.sort(
      (a, b) => JmClient.naturalCompareImageNames(a.path, b.path),
    );
    return dirs;
  }

  Future<List<File>> _imageFiles(Directory dir) async {
    if (!await dir.exists()) return <File>[];
    final files = await dir.list().where((entity) {
      if (entity is! File) return false;
      if (p.basename(entity.path).toLowerCase() == 'cover.jpg') return false;
      final extension = p.extension(entity.path).toLowerCase().replaceFirst('.', '');
      return _extensions.contains(extension);
    }).cast<File>().toList();
    files.sort((a, b) => JmClient.naturalCompareImageNames(a.path, b.path));
    return files;
  }

  Future<Map<String, dynamic>> _readInfo(File file) async {
    if (!await file.exists()) return <String, dynamic>{};
    try {
      return Map<String, dynamic>.from(jsonDecode(await file.readAsString()) as Map);
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  /// 移动文件：优先 rename，跨分区失败时退化为复制后删除。
  Future<bool> _moveFile(File source, File dest) async {
    if (!await source.exists()) return true;
    try {
      if (await dest.exists()) {
        if (await dest.length() == await source.length()) {
          await source.delete();
          return true;
        }
        return false;
      }
      await dest.parent.create(recursive: true);
      try {
        await source.rename(dest.path);
        return true;
      } catch (_) {
        await source.copy(dest.path);
        await source.delete();
        return true;
      }
    } catch (_) {
      return false;
    }
  }

  Future<void> _deleteEmptyDirs(Directory dir) async {
    try {
      if (!await dir.exists()) return;
      for (final sub in await _subDirectories(dir)) {
        await _deleteEmptyDirs(sub);
      }
      final remaining = await dir.list().toList();
      if (remaining.isEmpty) await dir.delete();
    } catch (_) {}
  }

  Future<bool> _nonEmpty(File file) async {
    return await file.exists() && await file.length() > 0;
  }

  String _canonical(String path) {
    try {
      return Directory(path).resolveSymbolicLinksSync();
    } catch (_) {
      return p.canonicalize(path);
    }
  }

  String _normalizeAuthor(String author) {
    final trimmed = author.trim();
    if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is List) {
          return decoded
              .map((item) => item.toString().trim())
              .where((item) => item.isNotEmpty)
              .join(', ');
        }
      } catch (_) {
        return trimmed;
      }
    }
    return trimmed;
  }
}
