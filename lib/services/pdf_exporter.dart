import 'package:path/path.dart' as p;

import 'library_service.dart';
import 'native_bridge.dart';

/// PDF 导出：把一部本地漫画的全部章节图片合成为单个 PDF。
class PdfExporter {
  final NativeBridge native;

  PdfExporter(this.native);

  Future<String> exportComic({
    required DownloadedComic comic,
    required LibraryService library,
    required String pdfDir,
    void Function(int done, int total)? onProgress,
  }) async {
    final chapters = await library.loadChapters(comic);
    final images = <String>[
      for (final chapter in chapters) ...chapter.imagePaths,
    ];
    if (images.isEmpty) {
      throw Exception('该漫画没有可导出的图片');
    }
    final safeName = _safeName(comic.name.isEmpty ? comic.albumId : comic.name);
    final target = p.join(pdfDir, '$safeName.pdf');
    return native.exportPdf(
      imagePaths: images,
      outputPath: target,
      onProgress: onProgress,
    );
  }

  static String _safeName(String name) {
    final sanitized = name
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return sanitized.isEmpty ? 'Unknown' : sanitized;
  }
}
