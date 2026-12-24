import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app_state.dart';
import '../services/library_service.dart';
import '../services/pdf_exporter.dart';
import '../widgets/comic_widgets.dart';
import 'author_works_page.dart';
import 'local_library_pages.dart';
import 'tag_works_page.dart';

class DownloadedPage extends StatefulWidget {
  final AppState state;

  const DownloadedPage({super.key, required this.state});

  @override
  State<DownloadedPage> createState() => DownloadedPageState();
}

class DownloadedPageState extends State<DownloadedPage> {
  final LibraryService _library = LibraryService();
  late final PdfExporter _pdfExporter = PdfExporter(widget.state.native);
  List<DownloadedComic> _comics = <DownloadedComic>[];
  final Set<String> _selected = <String>{};
  bool _loading = true;
  bool _selectionMode = false;
  bool _exporting = false;
  String _exportStatus = '';
  double? _exportProgress;
  String _error = '';
  late int _layoutMode;

  @override
  void initState() {
    super.initState();
    _layoutMode = ComicLayout.normalize(widget.state.config.value.layoutMode);
    refresh();
  }

  void _setLayoutMode(int mode) {
    setState(() => _layoutMode = ComicLayout.normalize(mode));
    widget.state.config.save(
      widget.state.config.value.copyWith(layoutMode: mode),
    );
  }

  Future<void> refresh() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final comics = await _library.scan(widget.state.config.value.downloadDir);
      if (!mounted) return;
      setState(() {
        _comics = comics;
        _selected.removeWhere(
          (path) => comics.every((comic) => comic.dirPath != path),
        );
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _open(DownloadedComic comic) {
    final history = widget.state.history.items
        .where((item) => item.albumId == comic.albumId)
        .firstOrNull;
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => LocalChaptersPage(
              state: widget.state,
              comic: comic,
              initialChapterIndex: history?.chapterIndex ?? 0,
              initialPageIndex: history?.pageIndex ?? 0,
            ),
          ),
        )
        .then((_) => refresh());
  }

  void _toggle(DownloadedComic comic) {
    setState(() {
      if (_selected.contains(comic.dirPath)) {
        _selected.remove(comic.dirPath);
      } else {
        _selected.add(comic.dirPath);
      }
    });
  }

  Future<void> _deleteSelected() async {
    final selected = _comics
        .where((comic) => _selected.contains(comic.dirPath))
        .toList();
    if (selected.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除已下载漫画'),
        content: Text('确认删除选中的 ${selected.length} 部漫画？\n将删除漫画文件本体，此操作无法撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    for (final comic in selected) {
      await _library.delete(comic);
    }
    if (!mounted) return;
    setState(() {
      _selected.clear();
      _selectionMode = false;
    });
    await refresh();
  }

  Future<void> _exportSelectedPdf() async {
    if (_exporting) return;
    final selected = _comics
        .where((comic) => _selected.contains(comic.dirPath))
        .toList();
    if (selected.isEmpty) return;
    final pdfDir = p.join(widget.state.config.value.downloadDir, 'PDF');
    setState(() {
      _exporting = true;
      _exportStatus = '准备导出...';
      _exportProgress = null;
    });
    var exported = 0;
    final failures = <String>[];
    try {
      for (var i = 0; i < selected.length; i++) {
        final comic = selected[i];
        if (!mounted) return;
        setState(() {
          _exportStatus = '正在导出 ${i + 1}/${selected.length}：${comic.name}';
          _exportProgress = null;
        });
        try {
          await _pdfExporter.exportComic(
            comic: comic,
            library: _library,
            pdfDir: pdfDir,
            onProgress: (done, total) {
              if (!mounted) return;
              setState(() {
                _exportStatus = '${comic.name}  $done/$total 页';
                _exportProgress = total > 0 ? done / total : null;
              });
            },
          );
          exported++;
        } catch (e) {
          failures.add(
            '${comic.name}: ${e.toString().replaceFirst('PlatformException: ', '')}',
          );
        }
      }
      if (!mounted) return;
      setState(() {
        _exporting = false;
        _exportStatus = '';
        _exportProgress = null;
      });
      final message = failures.isEmpty
          ? '已导出 $exported 部 PDF\n目录: $pdfDir'
          : '导出完成 $exported 部，失败 ${failures.length} 部\n${failures.join('\n')}';
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted && _exporting) {
        setState(() {
          _exporting = false;
          _exportStatus = '';
          _exportProgress = null;
        });
      }
    }
  }

  Future<void> _showInfo(DownloadedComic comic) async {
    final info = await _library.readComicInfo(comic);
    if (!mounted) return;
    final rawTags = info?['tags'];
    await showComicInfoDialog(
      context: context,
      name: comic.name,
      author: comic.author,
      id: comic.albumId,
      details: '章节: ${comic.episodes}\n页数: ${comic.pageCount}',
      tags: rawTags is List
          ? rawTags.map((tag) => tag.toString()).toList()
          : const <String>[],
      description: info?['description']?.toString() ?? '',
      cover: comic.coverPath.isNotEmpty && File(comic.coverPath).existsSync()
          ? Image.file(
              File(comic.coverPath),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const ColoredBox(
                color: Colors.black12,
                child: Icon(Icons.book_outlined),
              ),
            )
          : null,
      onAuthorSearch: (author) => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AuthorWorksPage(state: widget.state, author: author),
        ),
      ),
      onTagSearch: _openTagSearch,
    );
  }

  void _openTagSearch(String tag) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TagWorksPage(state: widget.state, tag: tag),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.state.history,
      builder: (context, _) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Row(
              children: [
                TextButton.icon(
                  onPressed: _comics.isEmpty
                      ? null
                      : () {
                          setState(() {
                            _selectionMode = !_selectionMode;
                            if (!_selectionMode) _selected.clear();
                          });
                        },
                  icon: Icon(_selectionMode ? Icons.close : Icons.checklist),
                  label: Text(_selectionMode ? '取消' : '选择'),
                ),
                if (_selectionMode) ...[
                  TextButton(
                    onPressed: () {
                      setState(() {
                        if (_selected.length == _comics.length) {
                          _selected.clear();
                        } else {
                          _selected
                            ..clear()
                            ..addAll(_comics.map((comic) => comic.dirPath));
                        }
                      });
                    },
                    child: Text(
                      _selected.length == _comics.length ? '反选' : '全选',
                    ),
                  ),
                ],
                const Spacer(),
                ComicLayoutButton(mode: _layoutMode, onChanged: _setLayoutMode),
                IconButton(
                  onPressed: _loading ? null : refresh,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
          ),
          if (_loading) const LinearProgressIndicator(),
          if (_exporting) ...[
            LinearProgressIndicator(value: _exportProgress),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _exportStatus,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
          ],
          Expanded(child: _buildBody()),
          if (_selectionMode)
            SafeArea(
              child: Container(
                color: Theme.of(context).colorScheme.surfaceContainer,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '当前已选中${_selected.length}/${_comics.length}本漫画',
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _selected.isEmpty || _exporting
                          ? null
                          : _exportSelectedPdf,
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: const Text('导出 PDF'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: _selected.isEmpty ? null : _deleteSelected,
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('删除'),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading && _comics.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error.isNotEmpty && _comics.isEmpty) {
      return MessagePanel(
        icon: Icons.folder_off,
        message: _error,
        actionLabel: '重试',
        onAction: refresh,
      );
    }
    if (_comics.isEmpty) {
      return MessagePanel(
        icon: Icons.folder_open,
        message: '暂无已下载漫画\n下载路径: ${widget.state.config.value.downloadDir}',
      );
    }
    return ComicCollection(
      mode: _layoutMode,
      itemCount: _comics.length,
      cardBuilder: (_, index) => _buildComicCard(_comics[index]),
      listBuilder: (_, index) => _buildComicListTile(_comics[index]),
    );
  }

  /// 列表模式下的单行样式，保留选择模式勾选框与长按进入选择。
  Widget _buildComicListTile(DownloadedComic comic) {
    final selected = _selected.contains(comic.dirPath);
    final history = widget.state.history.items
        .where((item) => item.albumId == comic.albumId)
        .firstOrNull;
    return Card(
      clipBehavior: Clip.antiAlias,
      color: selected ? Theme.of(context).colorScheme.primaryContainer : null,
      child: InkWell(
        onTap: () => _selectionMode ? _toggle(comic) : _open(comic),
        onLongPress: () {
          if (!_selectionMode) setState(() => _selectionMode = true);
          _toggle(comic);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              SizedBox(
                width: 72,
                height: 100,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: comic.coverPath.isNotEmpty
                      ? Image.file(
                          File(comic.coverPath),
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const ColoredBox(
                            color: Colors.grey,
                            child: Icon(Icons.broken_image_outlined),
                          ),
                        )
                      : const ColoredBox(
                          color: Colors.grey,
                          child: Icon(Icons.book_outlined),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      comic.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'ID: ${comic.albumId}\n${comic.episodes} 章 · ${comic.pageCount} 页'
                      '${history == null ? '' : ' · 读到第${history.pageIndex + 1}页'}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (_selectionMode)
                Checkbox(value: selected, onChanged: (_) => _toggle(comic))
              else
                IconButton(
                  tooltip: '漫画信息',
                  onPressed: () => _showInfo(comic),
                  icon: const Icon(Icons.info_outline, size: 20),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildComicCard(DownloadedComic comic) {
    final selected = _selected.contains(comic.dirPath);
    // 小卡片宽度窄，压缩文字行数并把信息按钮叠在封面上，避免封面被文字挤扁。
    final compact = _layoutMode == ComicLayout.small;
    // 小卡片与中卡片把详情按钮叠在封面右下角，避免与下方文字重叠。
    final overlayInfo =
        _layoutMode == ComicLayout.small || _layoutMode == ComicLayout.medium;
    final history = widget.state.history.items
        .where((item) => item.albumId == comic.albumId)
        .firstOrNull;
    // 大卡片优先保证封面完整显示，不用 cover 裁切。
    final fullCover = _layoutMode == ComicLayout.large;
    return Card(
      clipBehavior: Clip.antiAlias,
      color: selected ? Theme.of(context).colorScheme.primaryContainer : null,
      child: InkWell(
        onTap: () => _selectionMode ? _toggle(comic) : _open(comic),
        onLongPress: () {
          if (!_selectionMode) setState(() => _selectionMode = true);
          _toggle(comic);
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (comic.coverPath.isNotEmpty)
                    Image.file(
                      File(comic.coverPath),
                      fit: fullCover ? BoxFit.contain : BoxFit.cover,
                      errorBuilder: (_, _, _) => const ColoredBox(
                        color: Colors.grey,
                        child: Icon(Icons.broken_image_outlined),
                      ),
                    )
                  else
                    const ColoredBox(
                      color: Colors.grey,
                      child: Icon(Icons.book_outlined),
                    ),
                  if (overlayInfo && !_selectionMode)
                    Positioned(
                      right: 4,
                      bottom: 4,
                      child: InkResponse(
                        onTap: () => _showInfo(comic),
                        radius: 16,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: const BoxDecoration(
                            color: Colors.black45,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.info_outline,
                            size: 16,
                            color: Colors.white,
                            shadows: <Shadow>[
                              Shadow(color: Colors.black87, blurRadius: 3),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (_selectionMode)
                    Positioned(
                      top: 4,
                      right: 4,
                      child: Checkbox(
                        value: selected,
                        onChanged: (_) => _toggle(comic),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                compact ? 5 : 8,
                compact ? 5 : 7,
                5,
                2,
              ),
              // 标题固定高度，保证各卡片封面高度一致。
              child: SizedBox(
                height: compact ? 15 : 34,
                child: Text(
                  comic.name,
                  maxLines: compact ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: ComicLayout.titleFontSize(_layoutMode),
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 5 : 8),
              // 章节信息固定两行高度；大/中卡片的详情按钮平移到这一行，横向位置不变。
              child: SizedBox(
                height: compact ? 14 : 32,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      height: compact ? 14 : 32,
                      child: Text(
                        compact
                            ? '${comic.episodes}章 · ${comic.pageCount}页'
                            : '${comic.episodes} 章 · ${comic.pageCount} 页${history == null ? '' : '\n读到第${history.pageIndex + 1}页'}',
                        maxLines: compact ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontSize: ComicLayout.subtitleFontSize(_layoutMode),
                          height: 1.3,
                        ),
                      ),
                    ),
                    if (!overlayInfo)
                      Positioned(
                        right: 0,
                        top: -6,
                        child: IconButton(
                          tooltip: '漫画信息',
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.all(4),
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          onPressed: () => _showInfo(comic),
                          icon: const Icon(Icons.info_outline, size: 20),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            SizedBox(height: compact ? 4 : 6),
          ],
        ),
      ),
    );
  }
}
