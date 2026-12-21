import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'jm_client.dart';

@immutable
class DownloadedComic {
  final String albumId;
  final String name;
  final String author;
  final int episodes;
  final int pageCount;
  final String dirPath;
  final String coverPath;
  final int modifiedAt;

  const DownloadedComic({
    required this.albumId,
    required this.name,
    required this.author,
    required this.episodes,
    required this.pageCount,
    required this.dirPath,
    required this.coverPath,
    required this.modifiedAt,
  });
}

@immutable
class LocalChapter {
  final String name;
  final String dirPath;
  final List<String> imagePaths;

  const LocalChapter({
    required this.name,
    required this.dirPath,
    required this.imagePaths,
  });

  int get pageCount => imagePaths.length;
}

class LibraryService {
  static const _extensions = <String>{'jpg', 'jpeg', 'png', 'webp'};

  Future<List<DownloadedComic>> scan(String rootPath) async {
    final root = Directory(rootPath);
    if (!await root.exists()) return <DownloadedComic>[];
    final dirs = await root.list().where((entity) => entity is Directory).cast<Directory>().toList();
    dirs.sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
    final result = <DownloadedComic>[];
    for (final dir in dirs) {
      final chapters = await _chapterDirectories(dir);
      var pageCount = 0;
      var episodes = 0;
      for (final chapter in chapters) {
        final images = await _imageFiles(chapter);
        if (images.isNotEmpty) {
          episodes++;
          pageCount += images.length;
        }
      }
      if (pageCount == 0) continue;

      var albumId = '';
      var name = p.basename(dir.path);
      var author = '';
      final infoFile = File(p.join(dir.path, 'comic_info.json'));
      if (await infoFile.exists()) {
        try {
          final info = jsonDecode(await infoFile.readAsString()) as Map<String, dynamic>;
          albumId = info['album_id']?.toString() ?? '';
          name = info['name']?.toString() ?? name;
          author = info['author']?.toString() ?? '';
        } catch (_) {}
      }
      if (albumId.isEmpty) albumId = p.basename(dir.path);
      var coverPath = p.join(dir.path, 'cover.jpg');
      if (!await File(coverPath).exists()) {
        coverPath = '';
        for (final chapter in chapters) {
          final images = await _imageFiles(chapter);
          if (images.isNotEmpty) {
            coverPath = images.first.path;
            break;
          }
        }
      }
      result.add(DownloadedComic(
        albumId: albumId,
        name: name,
        author: author,
        episodes: episodes,
        pageCount: pageCount,
        dirPath: dir.path,
        coverPath: coverPath,
        modifiedAt: dir.statSync().modified.millisecondsSinceEpoch,
      ));
    }
    return result;
  }

  Future<List<LocalChapter>> loadChapters(DownloadedComic comic) async {
    final dirs = await _chapterDirectories(Directory(comic.dirPath));
    final chapters = <LocalChapter>[];
    for (final dir in dirs) {
      final images = await _imageFiles(dir);
      if (images.isEmpty) continue;
      var name = p.basename(dir.path).replaceFirst(RegExp(r'^\d+_'), '');
      if (name.isEmpty) name = p.basename(dir.path);
      chapters.add(LocalChapter(
        name: name,
        dirPath: dir.path,
        imagePaths: images.map((file) => file.path).toList(),
      ));
    }
    return chapters;
  }

  Future<Map<String, dynamic>?> readComicInfo(DownloadedComic comic) async {
    try {
      final file = File(p.join(comic.dirPath, 'comic_info.json'));
      if (!await file.exists()) return null;
      return Map<String, dynamic>.from(jsonDecode(await file.readAsString()) as Map);
    } catch (_) {
      return null;
    }
  }

  Future<void> delete(DownloadedComic comic) async {
    final dir = Directory(comic.dirPath);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  Future<List<Directory>> _chapterDirectories(Directory dir) async {
    final dirs = await dir.list().where((entity) => entity is Directory).cast<Directory>().toList();
    dirs.sort((a, b) => JmClient.naturalCompareImageNames(
      '${p.basename(a.path)}.jpg',
      '${p.basename(b.path)}.jpg',
    ));
    return dirs;
  }

  Future<List<File>> _imageFiles(Directory dir) async {
    final files = await dir.list().where((entity) {
      return entity is File && _extensions.contains(p.extension(entity.path).toLowerCase().replaceFirst('.', ''));
    }).cast<File>().toList();
    files.sort((a, b) => JmClient.naturalCompareImageNames(a.path, b.path));
    return files;
  }
}
