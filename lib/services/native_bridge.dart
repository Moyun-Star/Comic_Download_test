import 'package:flutter/services.dart';

class NativeBridge {
  static const _channel = MethodChannel('com.moyun.comicdownloader/native');

  Future<String> getDefaultDownloadDir() async {
    return await _channel.invokeMethod<String>('getDefaultDownloadDir') ?? '';
  }

  /// 打开 Android 系统目录选择器；取消选择时返回 null。
  Future<String?> pickDownloadDirectory() {
    return _channel.invokeMethod<String>('pickDownloadDirectory');
  }

  /// 是否已获得「所有文件访问」权限（读取公共 Download 目录需要）。
  Future<bool> hasAllFilesAccess() async {
    return await _channel.invokeMethod<bool>('hasAllFilesAccess') ?? false;
  }

  /// 跳转系统设置申请「所有文件访问」权限，返回用户授权后的结果。
  Future<bool> requestAllFilesAccess() async {
    return await _channel.invokeMethod<bool>('requestAllFilesAccess') ?? false;
  }

  Future<String> getImageCacheDir() async {
    return await _channel.invokeMethod<String>('getImageCacheDir') ?? '';
  }

  Future<Map<String, dynamic>> readLegacyData() async {
    final data = await _channel.invokeMethod<dynamic>('readLegacyData');
    if (data is! Map) return <String, dynamic>{};
    return data.map((key, value) => MapEntry(key.toString(), value));
  }

  Future<void> decodeAndSaveImage(
    Uint8List bytes,
    String outputPath,
    int num,
  ) async {
    await _channel.invokeMethod<void>('decodeAndSaveImage', <String, dynamic>{
      'bytes': bytes,
      'outputPath': outputPath,
      'num': num,
    });
  }

  Future<int> getCacheSize() async {
    return await _channel.invokeMethod<int>('getCacheSize') ?? 0;
  }

  Future<bool> clearCache() async {
    return await _channel.invokeMethod<bool>('clearCache') ?? false;
  }

  Future<void> startDownloadService(String comicId) async {
    await _channel.invokeMethod<void>('startDownloadService', <String, dynamic>{
      'comicId': comicId,
    });
  }

  Future<void> updateDownloadService({
    required String title,
    required String text,
    int progress = -1,
    int max = 0,
    bool indeterminate = true,
  }) async {
    await _channel.invokeMethod<void>(
      'updateDownloadService',
      <String, dynamic>{
        'title': title,
        'text': text,
        'progress': progress,
        'max': max,
        'indeterminate': indeterminate,
      },
    );
  }

  Future<void> finishDownloadService(String text) async {
    await _channel.invokeMethod<void>(
      'finishDownloadService',
      <String, dynamic>{'text': text},
    );
  }

  Future<void> stopDownloadService() async {
    await _channel.invokeMethod<void>('stopDownloadService');
  }

  Future<void> setForcePortrait(bool enabled) async {
    await _channel.invokeMethod<void>('setForcePortrait', <String, dynamic>{
      'enabled': enabled,
    });
  }
}
