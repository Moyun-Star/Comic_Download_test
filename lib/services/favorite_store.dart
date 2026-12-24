import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/comic_models.dart';

/// 收藏夹本地缓存：保存服务器同步下来的分组与条目，支持离线查看。
class FavoriteStore extends ChangeNotifier {
  static const _key = 'flutter_favorites_v1';
  final SharedPreferences _prefs;
  FavoriteData _data = const FavoriteData();

  FavoriteStore(this._prefs);

  FavoriteData get data => _data;

  Future<void> load() async {
    final saved = _prefs.getString(_key);
    if (saved == null || saved.isEmpty) return;
    try {
      final json = Map<String, dynamic>.from(jsonDecode(saved) as Map);
      final folders = <FavoriteFolder>[];
      final rawFolders = json['folders'];
      if (rawFolders is List) {
        for (final rawFolder in rawFolders) {
          if (rawFolder is! Map) continue;
          final folder = Map<String, dynamic>.from(rawFolder);
          final items = <ComicItem>[];
          final rawItems = folder['items'];
          if (rawItems is List) {
            for (final rawItem in rawItems) {
              if (rawItem is! Map) continue;
              final item = Map<String, dynamic>.from(rawItem);
              final albumId = item['albumId']?.toString() ?? '';
              if (albumId.isEmpty) continue;
              items.add(
                ComicItem(
                  albumId: albumId,
                  name: item['name']?.toString() ?? '',
                  author: item['author']?.toString() ?? '',
                  coverUrl: item['coverUrl']?.toString() ?? '',
                ),
              );
            }
          }
          folders.add(
            FavoriteFolder(
              folderId: folder['folderId']?.toString() ?? '0',
              name: folder['name']?.toString() ?? '',
              items: items,
            ),
          );
        }
      }
      _data = FavoriteData(
        folders: folders,
        total: (json['total'] as num?)?.toInt() ?? 0,
        updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      _data = const FavoriteData();
    }
  }

  Future<void> save(FavoriteData data) async {
    _data = data;
    await _prefs.setString(_key, jsonEncode(_toJson(data)));
    notifyListeners();
  }

  bool contains(String albumId) {
    if (albumId.isEmpty) return false;
    return _data.folders.any(
      (folder) => folder.items.any((item) => item.albumId == albumId),
    );
  }

  /// 把单部漫画加入「默认收藏夹」（配合服务端收藏接口同步本地缓存）。
  Future<void> addComic(ComicItem item) async {
    if (contains(item.albumId)) return;
    final folders = <FavoriteFolder>[..._data.folders];
    final index = folders.indexWhere((folder) => folder.folderId == '0');
    if (index >= 0) {
      final folder = folders[index];
      folders[index] = FavoriteFolder(
        folderId: folder.folderId,
        name: folder.name.isEmpty ? '默认收藏夹' : folder.name,
        items: <ComicItem>[item, ...folder.items],
      );
    } else {
      folders.insert(
        0,
        FavoriteFolder(folderId: '0', name: '默认收藏夹', items: <ComicItem>[item]),
      );
    }
    await save(
      FavoriteData(
        folders: folders,
        total: _data.total + 1,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  /// 把单部漫画从本地收藏缓存中移除（配合服务端取消收藏）。
  Future<void> removeComic(String albumId) async {
    if (!contains(albumId)) return;
    var removed = 0;
    final folders = <FavoriteFolder>[];
    for (final folder in _data.folders) {
      final items = folder.items
          .where((item) => item.albumId != albumId)
          .toList();
      removed += folder.items.length - items.length;
      folders.add(
        FavoriteFolder(
          folderId: folder.folderId,
          name: folder.name,
          items: items,
        ),
      );
    }
    await save(
      FavoriteData(
        folders: folders,
        total: (_data.total - removed).clamp(0, 1 << 31),
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Future<void> clear() async {
    _data = const FavoriteData();
    await _prefs.remove(_key);
    notifyListeners();
  }

  static Map<String, dynamic> _toJson(FavoriteData data) {
    return <String, dynamic>{
      'total': data.total,
      'updatedAt': data.updatedAt,
      'folders': <Map<String, dynamic>>[
        for (final folder in data.folders)
          <String, dynamic>{
            'folderId': folder.folderId,
            'name': folder.name,
            'items': <Map<String, dynamic>>[
              for (final item in folder.items)
                <String, dynamic>{
                  'albumId': item.albumId,
                  'name': item.name,
                  'author': item.author,
                  if (item.coverUrl.isNotEmpty) 'coverUrl': item.coverUrl,
                },
            ],
          },
      ],
    };
  }
}
