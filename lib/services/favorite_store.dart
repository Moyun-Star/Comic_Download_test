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

  /// 把单部漫画加入收藏缓存（默认进入「默认收藏夹」，可指定目标分组）。
  Future<void> addComic(ComicItem item, {String folderId = '0'}) async {
    if (contains(item.albumId)) return;
    final folders = <FavoriteFolder>[..._data.folders];
    final index = folders.indexWhere((folder) => folder.folderId == folderId);
    if (index >= 0) {
      final folder = folders[index];
      folders[index] = FavoriteFolder(
        folderId: folder.folderId,
        name: folder.name,
        items: <ComicItem>[item, ...folder.items],
      );
    } else {
      folders.insert(
        folderId == '0' ? 0 : folders.length,
        FavoriteFolder(
          folderId: folderId,
          name: folderId == '0' ? '默认收藏夹' : '',
          items: <ComicItem>[item],
        ),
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

  /// 该漫画所在的收藏夹 ID（未收藏时返回 null）。
  String? folderIdOf(String albumId) {
    for (final folder in _data.folders) {
      if (folder.items.any((item) => item.albumId == albumId)) {
        return folder.folderId;
      }
    }
    return null;
  }

  /// 用服务器返回的收藏夹列表刷新分组结构，保留已有条目。
  Future<void> syncFolders(List<FavoriteFolder> folders) async {
    final existing = <String, FavoriteFolder>{
      for (final folder in _data.folders) folder.folderId: folder,
    };
    final next = <FavoriteFolder>[];
    final defaultFolder = existing['0'];
    if (defaultFolder != null) next.add(defaultFolder);
    final seen = <String>{'0'};
    for (final folder in folders) {
      if (folder.folderId.isEmpty || !seen.add(folder.folderId)) continue;
      final old = existing[folder.folderId];
      next.add(
        FavoriteFolder(
          folderId: folder.folderId,
          name: folder.name,
          items: old?.items ?? const <ComicItem>[],
        ),
      );
    }
    await save(
      FavoriteData(
        folders: next,
        total: next.fold<int>(0, (sum, folder) => sum + folder.count),
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Future<void> renameFolder(String folderId, String name) async {
    var changed = false;
    final folders = <FavoriteFolder>[];
    for (final folder in _data.folders) {
      if (folder.folderId == folderId) {
        changed = true;
        folders.add(
          FavoriteFolder(
            folderId: folder.folderId,
            name: name,
            items: folder.items,
          ),
        );
      } else {
        folders.add(folder);
      }
    }
    if (!changed) return;
    await save(
      FavoriteData(
        folders: folders,
        total: _data.total,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Future<void> removeFolder(String folderId) async {
    if (!_data.folders.any((folder) => folder.folderId == folderId)) return;
    final folders = _data.folders
        .where((folder) => folder.folderId != folderId)
        .toList();
    await save(
      FavoriteData(
        folders: folders,
        total: folders.fold<int>(0, (sum, folder) => sum + folder.count),
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  /// 把已收藏的漫画移动到另一个收藏夹（目标不存在时按空名补建分组）。
  Future<void> moveComic(String albumId, String targetFolderId) async {
    ComicItem? item;
    final folders = <FavoriteFolder>[];
    for (final folder in _data.folders) {
      final kept = <ComicItem>[];
      for (final candidate in folder.items) {
        if (candidate.albumId == albumId) {
          item ??= candidate;
        } else {
          kept.add(candidate);
        }
      }
      folders.add(
        FavoriteFolder(
          folderId: folder.folderId,
          name: folder.name,
          items: kept,
        ),
      );
    }
    final current = item;
    if (current == null) return;
    final index = folders.indexWhere(
      (folder) => folder.folderId == targetFolderId,
    );
    if (index >= 0) {
      final folder = folders[index];
      folders[index] = FavoriteFolder(
        folderId: folder.folderId,
        name: folder.name.isEmpty && folder.folderId == '0'
            ? '默认收藏夹'
            : folder.name,
        items: <ComicItem>[current, ...folder.items],
      );
    } else {
      folders.add(
        FavoriteFolder(
          folderId: targetFolderId,
          name: targetFolderId == '0' ? '默认收藏夹' : '',
          items: <ComicItem>[current],
        ),
      );
    }
    await save(
      FavoriteData(
        folders: folders,
        total: folders.fold<int>(0, (sum, folder) => sum + folder.count),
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
