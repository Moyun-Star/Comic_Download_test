import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:comicdownloader/models/comic_models.dart';
import 'package:comicdownloader/services/download_manager.dart';
import 'package:comicdownloader/services/jm_client.dart';
import 'package:comicdownloader/services/update_checker.dart';
import 'package:comicdownloader/widgets/comic_widgets.dart';
import 'package:comicdownloader/widgets/update_dialog.dart';

class _FakeClient extends Fake implements JmClient {
  @override
  Future<Uint8List> downloadImage(String imageUrl) =>
      Completer<Uint8List>().future;
}

void main() {
  test('漫画 ID 规范化与文件名清理兼容原生格式', () {
    expect(DownloadManager.normalizeId(' JM1461140 '), '1461140');
    expect(DownloadManager.normalizeId('1041005'), '1041005');
    expect(DownloadManager.sanitizeFileName('  第1话:/测试?  '), '第1话__测试_');
    expect(DownloadManager.sanitizeFileName('...'), 'Unknown');
  });

  testWidgets('列表封面保持 64×96 竖向尺寸', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ComicListTile(
            client: _FakeClient(),
            item: const ComicItem(albumId: '1461140', name: '测试漫画'),
            onTap: () {},
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(ComicImage)), const Size(64, 96));
  });

  test('作者搜索清理 JSON 数组与前缀', () {
    expect(AuthorLink.normalize('作者: ["作者A", "作者B"]'), '作者A, 作者B');
    expect(AuthorLink.normalize('["にゃんにゃんファクトリー"]'), 'にゃんにゃんファクトリー');
    expect(AuthorLink.normalize('作者：普通作者'), '普通作者');
  });

  test('复制漫画信息保持原生格式并清理作者', () {
    expect(
      formatComicInfo(
        name: '测试漫画',
        author: '作者: ["作者A", "作者B"]',
        id: '1461140',
      ),
      '{\n漫画名：测试漫画\n作者：作者A, 作者B\nID：1461140\n}',
    );
  });

  testWidgets('漫画信息弹窗复制名称作者和 ID', (tester) async {
    String? copiedText;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final arguments = call.arguments as Map;
        copiedText = arguments['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SizedBox())),
    );
    final context = tester.element(find.byType(Scaffold));
    showComicInfoDialog(
      context: context,
      name: '测试漫画',
      author: '作者: ["作者A", "作者B"]',
      id: '1461140',
      details: '章节: 1',
    );
    await tester.pumpAndSettle();

    expect(find.text('ID: 1461140'), findsOneWidget);
    await tester.tap(find.text('复制信息'));
    await tester.pump();
    expect(copiedText, '{\n漫画名：测试漫画\n作者：作者A, 作者B\nID：1461140\n}');
    expect(find.text('已复制漫画信息'), findsOneWidget);

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    await tester.pumpAndSettle();
  });

  test('下载线路包含主线路与镜像且按地址去重', () {
    final lines = UpdateChecker.parseLines('https://a/main.apk', [
      {'name': 'GitHub 镜像', 'url': 'https://b/mirror.apk'},
      {'url': 'https://a/main.apk'},
      {'name': '', 'url': 'https://c/apk'},
      'bad',
    ]);
    expect(lines.map((line) => line.name), ['主线路', 'GitHub 镜像', '镜像线路']);
    expect(lines.map((line) => line.url), [
      'https://a/main.apk',
      'https://b/mirror.apk',
      'https://c/apk',
    ]);
    expect(UpdateChecker.parseLines('https://a/main.apk', null).length, 1);
  });

  testWidgets('更新弹窗按 mirrors 列出多条下载线路', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showUpdateDialog(
              context,
              const UpdateInfo(
                version: '2.27.1',
                versionCode: 88,
                downloadUrl: 'https://a/main.apk',
                releaseNotes: '测试更新内容',
                lines: [
                  DownloadLine(name: '蓝奏云（提取码 7arr）', url: 'https://a/1'),
                  DownloadLine(name: 'GitHub 镜像', url: 'https://a/2'),
                ],
              ),
              showAutoRemind: true,
            ),
            child: const Text('检查更新'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.textContaining('最新版本：2.27.1'), findsOneWidget);
    expect(find.text('蓝奏云（提取码 7arr）'), findsOneWidget);
    expect(find.text('GitHub 镜像'), findsOneWidget);
    expect(find.text('不再自动提醒'), findsOneWidget);
  });

  test('版本号按数字段比较', () {
    expect(UpdateChecker.compareVersion('2.26.3', '2.26.2'), greaterThan(0));
    expect(UpdateChecker.compareVersion('2.26.3', '2.26.3'), 0);
    expect(UpdateChecker.compareVersion('2.26', '2.26.1'), lessThan(0));
    expect(UpdateChecker.compareVersion('2.26.3', '2.26'), greaterThan(0));
  });
}
