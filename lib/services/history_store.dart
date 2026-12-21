import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

@immutable
class HistoryItem {
  final String albumId;
  final String albumName;
  final String photoId;
  final int chapterIndex;
  final String chapterTitle;
  final int pageIndex;
  final String coverUrl;
  final int readAt;

  const HistoryItem({
    required this.albumId,
    required this.albumName,
    required this.photoId,
    required this.chapterIndex,
    required this.chapterTitle,
    required this.pageIndex,
    this.coverUrl = '',
    required this.readAt,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'albumId': albumId,
        'albumName': albumName,
        'photoId': photoId,
        'chapterIndex': chapterIndex,
        'chapterTitle': chapterTitle,
        'pageIndex': pageIndex,
        'coverUrl': coverUrl,
        'readAt': readAt,
      };

  factory HistoryItem.fromJson(Map<String, dynamic> json) => HistoryItem(
        albumId: json['albumId']?.toString() ?? '',
        albumName: json['albumName']?.toString() ?? '',
        photoId: json['photoId']?.toString() ?? '',
        chapterIndex: (json['chapterIndex'] as num?)?.toInt() ?? 0,
        chapterTitle: json['chapterTitle']?.toString() ?? '',
        pageIndex: (json['pageIndex'] as num?)?.toInt() ?? 0,
        coverUrl: json['coverUrl']?.toString() ?? '',
        readAt: (json['readAt'] as num?)?.toInt() ?? 0,
      );
}

class HistoryStore extends ChangeNotifier {
  static const _key = 'flutter_reading_history_v1';
  final SharedPreferences _prefs;
  List<HistoryItem> _items = <HistoryItem>[];

  HistoryStore(this._prefs);

  List<HistoryItem> get items => List.unmodifiable(_items);

  Future<void> load({String legacyJson = ''}) async {
    final saved = _prefs.getString(_key);
    final source = saved?.isNotEmpty == true ? saved! : legacyJson;
    if (source.isEmpty) return;
    try {
      _items = (jsonDecode(source) as List)
          .whereType<Map>()
          .map((json) => HistoryItem.fromJson(Map<String, dynamic>.from(json)))
          .where((item) => item.albumId.isNotEmpty)
          .toList()
        ..sort((a, b) => b.readAt.compareTo(a.readAt));
      if (_items.length > 100) _items = _items.take(100).toList();
      if (saved == null) await _save();
    } catch (_) {
      _items = <HistoryItem>[];
    }
  }

  Future<void> add({
    required String albumId,
    required String albumName,
    required String photoId,
    required int chapterIndex,
    required String chapterTitle,
    required int pageIndex,
    String coverUrl = '',
  }) async {
    if (albumId.isEmpty) return;
    _items = _items.where((item) => item.albumId != albumId).toList();
    _items.insert(0, HistoryItem(
      albumId: albumId,
      albumName: albumName,
      photoId: photoId,
      chapterIndex: chapterIndex,
      chapterTitle: chapterTitle,
      pageIndex: pageIndex,
      coverUrl: coverUrl,
      readAt: DateTime.now().millisecondsSinceEpoch,
    ));
    if (_items.length > 100) _items = _items.take(100).toList();
    await _save();
  }

  Future<void> remove(String albumId) async {
    _items = _items.where((item) => item.albumId != albumId).toList();
    await _save();
  }

  Future<void> clear() async {
    _items = <HistoryItem>[];
    await _save();
  }

  Future<void> _save() async {
    await _prefs.setString(
      _key,
      jsonEncode(_items.map((item) => item.toJson()).toList()),
    );
    notifyListeners();
  }
}
