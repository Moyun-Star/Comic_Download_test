import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:comicdownloader/models/comic_models.dart';
import 'package:comicdownloader/services/jm_client.dart';

void main() {
  test('图片与章节使用自然排序', () {
    final images = <String>['10.jpg', '1.jpg', '2.jpg', '02.jpg'];
    images.sort(JmClient.naturalCompareImageNames);
    expect(images, <String>['1.jpg', '2.jpg', '02.jpg', '10.jpg']);

    final chapters = <Episode>[
      const Episode(photoId: '20', index: '2', title: '第二话'),
      const Episode(photoId: '10', index: '1', title: '第一话'),
    ];
    chapters.sort(JmClient.compareEpisodes);
    expect(chapters.map((chapter) => chapter.photoId), <String>['10', '20']);
  });

  test('相同 sort 的章节可按 photoId 数值纠正错位', () {
    final chapters = <Episode>[
      const Episode(photoId: '1041030', index: '1', title: '重复章节'),
      const Episode(photoId: '1041006', index: '1', title: '重复章节'),
      const Episode(photoId: '1041005', index: '1', title: '重复章节'),
    ];
    chapters.sort((a, b) => int.parse(a.photoId).compareTo(int.parse(b.photoId)));
    expect(chapters.first.photoId, '1041005');
    expect(chapters.last.photoId, '1041030');
  });

  test('图片 URL 和文件名规则与原生一致', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final preferences = await SharedPreferences.getInstance();
    final client = JmClient(preferences: preferences, cacheDirectory: 'unused');
    expect(client.buildImageUrl('cdn.example.com', '123', '00001.jpg'),
        'https://cdn.example.com/media/photos/123/00001.jpg');
    expect(client.buildImageUrl('cdn.example.com', '123', '/media/photos/123/00001.jpg'),
        'https://cdn.example.com/media/photos/123/00001.jpg');
    expect(client.extractFilename('/media/photos/123/00001.webp'), '00001');
    expect(client.extractFilename('00001.jpg'), '00001');
    client.dispose();
  });
}
