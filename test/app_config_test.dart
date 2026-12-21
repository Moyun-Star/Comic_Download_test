import 'package:flutter_test/flutter_test.dart';

import 'package:comicdownloader/services/image_processor.dart';
import 'package:comicdownloader/services/settings_store.dart';

void main() {
  test('配置 JSON 往返保留下载与阅读设置', () {
    const config = AppConfig(
      username: 'user',
      password: 'password',
      downloadDir: '/storage/emulated/0/Android/data/com.moyun.comicdownloader/files/Comic_Download',
      retryTimes: 7,
      readingMode: 1,
      rightToLeft: true,
      buttonChapterSwitch: true,
      showScrollBar: false,
      autoUpdateCheck: false,
      maxConcurrent: 24,
      themeMode: 2,
      themePreset: 1,
    );
    final restored = AppConfig.fromJson(config.toJson(), '/fallback');
    expect(restored.username, 'user');
    expect(restored.downloadDir, config.downloadDir);
    expect(restored.retryTimes, 7);
    expect(restored.readingMode, 1);
    expect(restored.rightToLeft, isTrue);
    expect(restored.maxConcurrent, 24);
    expect(restored.themeMode, 2);
    expect(restored.autoUpdateCheck, isFalse);
  });

  test('图片分段算法与原生边界一致', () {
    expect(getScrambleNum(220980, 146114, '00001'), 0);
    expect(getScrambleNum(220980, 268000, '00001'), 10);
    final modern = getScrambleNum(220980, 1041005, '00001');
    expect(modern, greaterThanOrEqualTo(2));
    expect(modern, lessThanOrEqualTo(18));
    expect(modern.isEven, isTrue);
  });
}
