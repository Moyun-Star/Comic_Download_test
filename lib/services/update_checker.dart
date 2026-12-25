import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// 当前正式版版本号，需与 pubspec.yaml 的 version 保持一致。
const String appVersion = '2.27.3';
const int appVersionCode = 90;

/// 界面展示用的版本号：测试通道构建带 beta 后缀，便于和正式版区分。
String get displayVersion =>
    updateChannel == 'test' ? '$appVersion-beta' : appVersion;

/// 一条下载线路（主地址或镜像）。
@immutable
class DownloadLine {
  final String name;
  final String url;

  const DownloadLine({required this.name, required this.url});
}

@immutable
class UpdateInfo {
  final String version;
  final int versionCode;
  final String downloadUrl;
  final String releaseNotes;

  /// 可选下载线路：首项为主线路，其余为镜像。
  final List<DownloadLine> lines;

  const UpdateInfo({
    required this.version,
    required this.versionCode,
    required this.downloadUrl,
    required this.releaseNotes,
    this.lines = const <DownloadLine>[],
  });
}

/// 更新检查通道：默认读生产库；构建时加 `--dart-define=UPDATE_CHANNEL=test` 改读测试库。
const String updateChannel = String.fromEnvironment(
  'UPDATE_CHANNEL',
  defaultValue: 'production',
);

/// 源码仓库：测试通道指向 GitHub 测试源码库，正式通道指向 Gitee 正式源码库。
const String sourceRepositoryUrl = updateChannel == 'test'
    ? 'https://github.com/Moyun-Star/Comic_Download_test'
    : 'https://gitee.com/moyun_star/comic-downloader';

/// 设置页「源代码」入口的副标题，随通道切换。
String get sourceRepositorySubtitle =>
    updateChannel == 'test' ? '查看测试版 GitHub 源码仓库' : '查看正式版 Gitee 源码仓库';

const String _productionVersionJson =
    'https://gitee.com/moyun_star/comic-downloader-update/raw/master/version.json';
const String _testVersionJson =
    'https://gitee.com/moyun_star/comic-downloader-update/raw/master/version-test.json';

class UpdateChecker {
  static const versionJsonUrl = updateChannel == 'test'
      ? _testVersionJson
      : _productionVersionJson;
  static const fallbackDownloadUrl =
      'https://url69.ctfile.com/f/66587869-17569919214481-2af008?p=uA1gMzYW';

  Future<UpdateInfo> fetch() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client
          .getUrl(Uri.parse(versionJsonUrl))
          .timeout(const Duration(seconds: 8));
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'ComicDownloader-Flutter',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('检查更新失败: HTTP ${response.statusCode}');
      }
      final text = await utf8.decoder.bind(response).join();
      final root = jsonDecode(text) as Map<String, dynamic>;
      final android = root['android'] as Map<String, dynamic>?;
      final version = android?['latestVersion']?.toString().trim() ?? '';
      if (android == null || version.isEmpty) throw Exception('版本信息格式不正确');
      final primary =
          android['downloadUrl']?.toString().trim().isNotEmpty == true
          ? android['downloadUrl'].toString().trim()
          : fallbackDownloadUrl;
      return UpdateInfo(
        version: version,
        versionCode: (android['versionCode'] as num?)?.toInt() ?? 0,
        downloadUrl: primary,
        releaseNotes: android['releaseNotes']?.toString() ?? '',
        lines: parseLines(primary, android['mirrors']),
      );
    } finally {
      client.close(force: true);
    }
  }

  /// 主线路 + `mirrors` 镜像列表，按 URL 去重。
  @visibleForTesting
  static List<DownloadLine> parseLines(String primary, Object? mirrors) {
    final lines = <DownloadLine>[DownloadLine(name: '主线路', url: primary)];
    if (mirrors is List) {
      for (final item in mirrors) {
        if (item is! Map) continue;
        final url = item['url']?.toString().trim() ?? '';
        if (url.isEmpty || lines.any((line) => line.url == url)) continue;
        final name = item['name']?.toString().trim();
        lines.add(
          DownloadLine(
            name: name?.isNotEmpty == true ? name! : '镜像线路',
            url: url,
          ),
        );
      }
    }
    return lines;
  }

  static int compareVersion(String a, String b) {
    final left = a.split('.').map((part) => int.tryParse(part) ?? 0).toList();
    final right = b.split('.').map((part) => int.tryParse(part) ?? 0).toList();
    final length = left.length > right.length ? left.length : right.length;
    for (var i = 0; i < length; i++) {
      final x = i < left.length ? left[i] : 0;
      final y = i < right.length ? right[i] : 0;
      if (x != y) return x.compareTo(y);
    }
    return 0;
  }
}
