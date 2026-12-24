import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../app_state.dart';
import '../models/comic_models.dart';
import '../services/image_processor.dart';

class OnlineReaderPage extends StatefulWidget {
  final AppState state;
  final AlbumDetail album;
  final int initialChapterIndex;
  final int initialPageIndex;

  const OnlineReaderPage({
    super.key,
    required this.state,
    required this.album,
    this.initialChapterIndex = 0,
    this.initialPageIndex = 0,
  });

  @override
  State<OnlineReaderPage> createState() => _OnlineReaderPageState();
}

class _OnlineReaderPageState extends State<OnlineReaderPage> {
  final ItemScrollController _itemScrollController = ItemScrollController();
  final ItemPositionsListener _positionsListener =
      ItemPositionsListener.create();
  late PageController _pageController;
  late int _chapterIndex;
  late int _currentPage;
  late int _readingMode;
  PhotoDetail? _photo;
  bool _loading = true;
  String _error = '';
  Timer? _historyTimer;
  Timer? _hideUiTimer;
  bool _readerUiVisible = true;
  bool _sliderDragging = false;
  int? _sliderPreviewPage;

  /// 滚动模式拖动换章：按手指净位移计算，反向回拖会实时减小，松手才切换。
  static const double _pullThreshold = 160;
  double _pullExtent = 0;
  int _pullDirection = 0;
  double? _dragStartY;
  int _dragEdge = 0;
  ScrollMetrics? _lastMetrics;

  /// 缓存滚动模式的列表实例，滚动中刷新页码时不重建列表，避免列表手势被重置。
  Widget? _cachedScrollList;
  String? _cachedScrollPhotoId;
  bool? _cachedScrollBar;

  /// 只驱动拖动提示刷新，避免整页重建导致画面闪动。
  final ValueNotifier<int> _pullHintTick = ValueNotifier<int>(0);

  void _notifyPullHint() {
    if (mounted) _pullHintTick.value++;
  }

  bool get _hasPreviousChapter => _chapterIndex > 0;

  bool get _hasNextChapter => _chapterIndex < widget.album.episodes.length - 1;

  bool get _pullReady => _pullExtent >= _pullThreshold;

  bool _handleScrollNotification(ScrollNotification notification) {
    _lastMetrics = notification.metrics;
    return false;
  }

  void _onReaderPointerDown(PointerDownEvent event) {
    _dragStartY = event.position.dy;
    _dragEdge = 0;
    // 只有手指按下时就已在章节首/尾，才允许拖动换章；
    // 避免快速滑动到章末时被误判为下拉/上拉而切换章节。
    if (_readingMode != 0) return;
    final metrics = _lastMetrics;
    if (metrics == null) return;
    if (metrics.pixels <= metrics.minScrollExtent + 0.5 && _hasPreviousChapter) {
      _dragEdge = -1;
    } else if (metrics.pixels >= metrics.maxScrollExtent - 0.5 &&
        _hasNextChapter) {
      _dragEdge = 1;
    }
  }

  void _onReaderPointerMove(PointerMoveEvent event) {
    if (_readingMode != 0 || _dragStartY == null) return;
    if (_dragEdge == 0) return;
    final dy = event.position.dy - _dragStartY!;
    // 净位移模式：回拖会同步减小，回到起点即取消换章。
    final extent = _dragEdge < 0 ? dy : -dy;
    final direction = extent > 0 ? _dragEdge : 0;
    if (direction != _pullDirection) {
      _pullDirection = direction;
      _notifyPullHint();
    }
    _setPullExtent(extent);
  }

  void _setPullExtent(double value) {
    final wasReady = _pullReady;
    _pullExtent = value.clamp(0.0, _pullThreshold * 1.5);
    if (wasReady != _pullReady) _notifyPullHint();
  }

  void _resetPull() {
    _pullDirection = 0;
    _pullExtent = 0;
    _notifyPullHint();
  }

  void _endReaderDrag() {
    _dragStartY = null;
    _dragEdge = 0;
    _finishPull();
  }

  /// 松手时才判断是否换章，避免拖动过程中就触发。
  void _finishPull() {
    if (_pullDirection == 0) return;
    final direction = _pullDirection;
    final ready = _pullReady;
    _resetPull();
    if (ready) _changeChapter(direction, toLastPage: direction < 0);
  }

  /// 提示气泡内容，外层必须是 Positioned，避免 Stack 尺寸塌缩。
  Widget _buildPullHintContent() {
    final isPrevious = _pullDirection < 0;
    return Align(
      alignment: isPrevious ? Alignment.topCenter : Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.only(
          top: isPrevious ? 72 : 0,
          bottom: isPrevious ? 0 : 72,
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xCC000000),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Text(
            isPrevious
                ? (_pullReady ? '松手加载上一章' : '下拉加载上一章')
                : (_pullReady ? '松手加载下一章' : '上拉加载下一章'),
            style: TextStyle(
              color: _pullReady
                  ? Theme.of(context).colorScheme.primary
                  : Colors.white70,
              fontSize: 13,
            ),
          ),
        ),
      ),
    );
  }

  Episode get _episode => widget.album.episodes[_chapterIndex];

  @override
  void initState() {
    super.initState();
    _chapterIndex = widget.initialChapterIndex.clamp(
      0,
      widget.album.episodes.length - 1,
    );
    _currentPage = widget.initialPageIndex;
    _readingMode = widget.state.config.value.readingMode;
    _pageController = PageController(initialPage: _currentPage);
    _positionsListener.itemPositions.addListener(_onPositionsChanged);
    _scheduleHideUi();
    _loadChapter(_chapterIndex, _currentPage);
  }

  @override
  void dispose() {
    _historyTimer?.cancel();
    _hideUiTimer?.cancel();
    _positionsListener.itemPositions.removeListener(_onPositionsChanged);
    _pullHintTick.dispose();
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _loadChapter(
    int index,
    int pageIndex, {
    bool toLastPage = false,
  }) async {
    if (index < 0 || index >= widget.album.episodes.length) return;
    _historyTimer?.cancel();
    setState(() {
      _chapterIndex = index;
      _currentPage = pageIndex;
      _photo = null;
      _loading = true;
      _error = '';
    });
    try {
      final photo = await widget.state.client.getPhotoDetail(_episode.photoId);
      if (!mounted) return;
      setState(() {
        // 拖动下拉切换上一章时停在上一章末页，阅读方向才不会倒退。
        _currentPage = toLastPage
            ? (photo.pageArr.isEmpty ? 0 : photo.pageArr.length - 1)
            : _currentPage.clamp(0, photo.pageArr.length - 1);
        _photo = photo;
        _loading = false;
      });
      _saveHistory(_currentPage, immediate: true);
      if (_readingMode == 1) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _pageController.hasClients) {
            _pageController.jumpToPage(_currentPage);
          }
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  void _onPositionsChanged() {
    final photo = _photo;
    if (_readingMode != 0 || photo == null) return;
    final positions = _positionsListener.itemPositions.value;
    if (positions.isEmpty) return;
    final first = positions
        .where(
          (position) =>
              position.itemTrailingEdge > 0 && position.itemLeadingEdge < 1,
        )
        .reduce((a, b) => a.itemLeadingEdge < b.itemLeadingEdge ? a : b);
    final index = first.index.clamp(0, photo.pageArr.length - 1);
    if (index != _currentPage) {
      _currentPage = index;
      if (mounted) setState(() {});
      _saveHistory(index);
    }
  }

  void _saveHistory(int pageIndex, {bool immediate = false}) {
    _historyTimer?.cancel();
    void save() {
      widget.state.history.add(
        albumId: widget.album.albumId,
        albumName: widget.album.name,
        photoId: _episode.photoId,
        chapterIndex: _chapterIndex,
        chapterTitle: _episode.title.isEmpty
            ? '第 ${_episode.index} 话'
            : _episode.title,
        pageIndex: pageIndex,
        coverUrl: widget.state.client.getAlbumCoverUrl(widget.album.albumId),
      );
    }

    if (immediate) {
      save();
    } else {
      _historyTimer = Timer(const Duration(milliseconds: 500), save);
    }
  }

  void _changeChapter(int offset, {bool toLastPage = false}) {
    final target = _chapterIndex + offset;
    if (target < 0 || target >= widget.album.episodes.length) return;
    _loadChapter(target, 0, toLastPage: toLastPage);
  }

  void _showChapters() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.of(sheetContext).size.height * 0.72,
        child: ListView.builder(
          itemCount: widget.album.episodes.length,
          itemBuilder: (_, index) {
            final episode = widget.album.episodes[index];
            return ListTile(
              selected: index == _chapterIndex,
              title: Text(
                episode.title.isEmpty ? '第 ${episode.index} 话' : episode.title,
              ),
              subtitle: Text('章节 ID: ${episode.photoId}'),
              onTap: () {
                Navigator.pop(sheetContext);
                _loadChapter(index, 0);
              },
            );
          },
        ),
      ),
    );
  }

  void _scheduleHideUi() {
    _hideUiTimer?.cancel();
    if (!_readerUiVisible || _sliderDragging) return;
    _hideUiTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _readerUiVisible = false);
    });
  }

  void _onReaderTap(TapUpDetails details) {
    final height = MediaQuery.of(context).size.height;
    final y = details.globalPosition.dy;
    if (y < height * 0.3 || y > height * 0.7) return;
    setState(() => _readerUiVisible = !_readerUiVisible);
    if (_readerUiVisible) _scheduleHideUi();
  }

  void _jumpToPage(int page, int pageCount) {
    if (pageCount <= 0) return;
    final target = page.clamp(0, pageCount - 1);
    setState(() {
      _currentPage = target;
      _sliderPreviewPage = null;
    });
    if (_readingMode == 1) {
      if (_pageController.hasClients) _pageController.jumpToPage(target);
    } else if (_itemScrollController.isAttached) {
      _itemScrollController.jumpTo(index: target);
    }
    _saveHistory(target, immediate: true);
  }

  Widget _buildReaderBottomBar(int pageCount) {
    final displayPage = (_sliderPreviewPage ?? _currentPage).clamp(
      0,
      pageCount - 1,
    );
    return Material(
      color: const Color(0xB3000000),
      child: SizedBox(
        height: 56,
        child: Row(
          children: [
            Expanded(
              child: Slider(
                value: displayPage.toDouble(),
                min: 0,
                max: pageCount > 1 ? (pageCount - 1).toDouble() : 1,
                divisions: pageCount > 1 ? pageCount - 1 : null,
                label: '${displayPage + 1}/$pageCount',
                onChangeStart: pageCount > 1
                    ? (_) {
                        _sliderDragging = true;
                        _hideUiTimer?.cancel();
                      }
                    : null,
                onChanged: pageCount > 1
                    ? (value) {
                        final target = value.round();
                        setState(() => _sliderPreviewPage = target);
                        if (_readingMode == 0) _jumpToPage(target, pageCount);
                      }
                    : null,
                onChangeEnd: pageCount > 1
                    ? (value) {
                        _sliderDragging = false;
                        _jumpToPage(value.round(), pageCount);
                        _scheduleHideUi();
                      }
                    : null,
              ),
            ),
            SizedBox(
              width: 100,
              child: Text(
                '第 ${displayPage + 1} / $pageCount 页',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final photo = _photo;
    final pageCount = photo?.pageArr.length ?? 0;
    final hasPrevious = _chapterIndex > 0;
    final hasNext = _chapterIndex < widget.album.episodes.length - 1;
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTapUp: _onReaderTap,
        child: Stack(
          children: [
            Positioned.fill(
              child: Listener(
                onPointerDown: _onReaderPointerDown,
                onPointerMove: _onReaderPointerMove,
                onPointerUp: (_) => _endReaderDrag(),
                onPointerCancel: (_) => _endReaderDrag(),
                child: NotificationListener<ScrollNotification>(
                  onNotification: _handleScrollNotification,
                  child: _buildBody(photo),
                ),
              ),
            ),
            if (_readingMode == 0)
              Positioned.fill(
                child: IgnorePointer(
                  child: ValueListenableBuilder<int>(
                    valueListenable: _pullHintTick,
                    builder: (_, _, _) => _pullDirection == 0
                        ? const SizedBox.shrink()
                        : _buildPullHintContent(),
                  ),
                ),
              ),
            // 菜单栏以半透明浮层覆盖在画面上，避免显示/隐藏时挤压阅读区域。
            if (_readerUiVisible)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: _buildOverlayTopBar(
                  pageCount,
                  hasPrevious: hasPrevious,
                  hasNext: hasNext,
                ),
              ),
            if (pageCount > 0 && !_loading && _readerUiVisible)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildReaderBottomBar(pageCount),
                      if (widget.state.config.value.buttonChapterSwitch)
                        _buildChapterSwitchBar(
                          hasPrevious: hasPrevious,
                          hasNext: hasNext,
                        ),
                    ],
                  ),
                ),
              )
            else if (pageCount > 0 && !_loading)
              Positioned(
                right: 0,
                bottom: 0,
                child: Container(
                  color: const Color(0x99333333),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  child: Text(
                    '${_currentPage + 1}/$pageCount',
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 半透明顶部菜单，浮在阅读画面上方。
  Widget _buildOverlayTopBar(
    int pageCount, {
    required bool hasPrevious,
    required bool hasNext,
  }) {
    return AppBar(
      backgroundColor: const Color(0xB3000000),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      foregroundColor: Colors.white,
      title: Text(
        '${_episode.title.isEmpty ? '第 ${_episode.index} 话' : _episode.title}'
        '${pageCount > 0 ? ' · ${_currentPage + 1}/$pageCount' : ''}',
        style: const TextStyle(fontSize: 15),
      ),
      actions: [
        IconButton(
          tooltip: '上一章',
          onPressed: hasPrevious && !_loading
              ? () => _changeChapter(-1)
              : null,
          icon: const Icon(Icons.skip_previous),
        ),
        IconButton(
          tooltip: '章节列表',
          onPressed: _showChapters,
          icon: const Icon(Icons.list_alt),
        ),
        IconButton(
          tooltip: _readingMode == 0 ? '切换翻页模式' : '切换滚动模式',
          onPressed: pageCount == 0
              ? null
              : () {
                  setState(() {
                    _readingMode = _readingMode == 0 ? 1 : 0;
                    _cachedScrollList = null;
                    _cachedScrollPhotoId = null;
                  });
                  if (_readingMode == 1) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted && _pageController.hasClients) {
                        _pageController.jumpToPage(_currentPage);
                      }
                    });
                  }
                },
          icon: Icon(
            _readingMode == 0 ? Icons.auto_stories : Icons.view_stream,
          ),
        ),
        IconButton(
          tooltip: '下一章',
          onPressed: hasNext && !_loading ? () => _changeChapter(1) : null,
          icon: const Icon(Icons.skip_next),
        ),
      ],
    );
  }

  /// 半透明底部换章栏，浮在画面上方。
  Widget _buildChapterSwitchBar({
    required bool hasPrevious,
    required bool hasNext,
  }) {
    return Material(
      color: const Color(0xB3000000),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              onPressed: hasPrevious ? () => _changeChapter(-1) : null,
              icon: const Icon(Icons.arrow_back),
              label: const Text('上一章'),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              onPressed: hasNext ? () => _changeChapter(1) : null,
              icon: const Icon(Icons.arrow_forward),
              label: const Text('下一章'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(PhotoDetail? photo) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error.isNotEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error, style: const TextStyle(color: Colors.white)),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => _loadChapter(_chapterIndex, _currentPage),
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    if (photo == null || photo.pageArr.isEmpty) {
      return const Center(
        child: Text('本章暂无图片', style: TextStyle(color: Colors.white)),
      );
    }
    if (_readingMode == 1) {
      return PageView.builder(
        controller: _pageController,
        reverse: widget.state.config.value.rightToLeft,
        itemCount: photo.pageArr.length,
        onPageChanged: (index) {
          setState(() => _currentPage = index);
          _saveHistory(index, immediate: true);
        },
        itemBuilder: (_, index) => OnlineReaderImage(
          key: ValueKey('${photo.photoId}_${photo.pageArr[index]}'),
          state: widget.state,
          photo: photo,
          imagePath: photo.pageArr[index],
          fit: BoxFit.contain,
        ),
      );
    }
    final showBar = widget.state.config.value.showScrollBar;
    if (_cachedScrollList == null ||
        _cachedScrollPhotoId != photo.photoId ||
        _cachedScrollBar != showBar) {
      final list = ScrollablePositionedList.builder(
        key: ValueKey(photo.photoId),
        itemScrollController: _itemScrollController,
        itemPositionsListener: _positionsListener,
        initialScrollIndex: _currentPage,
        itemCount: photo.pageArr.length,
        itemBuilder: (_, index) => OnlineReaderImage(
          key: ValueKey('${photo.photoId}_${photo.pageArr[index]}'),
          state: widget.state,
          photo: photo,
          imagePath: photo.pageArr[index],
          fit: BoxFit.fitWidth,
        ),
      );
      _cachedScrollList = showBar ? Scrollbar(child: list) : list;
      _cachedScrollPhotoId = photo.photoId;
      _cachedScrollBar = showBar;
    }
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) {
        _lastMetrics = notification.metrics;
        return false;
      },
      child: _cachedScrollList!,
    );
  }
}

class OnlineReaderImage extends StatefulWidget {
  final AppState state;
  final PhotoDetail photo;
  final String imagePath;
  final BoxFit fit;

  const OnlineReaderImage({
    super.key,
    required this.state,
    required this.photo,
    required this.imagePath,
    required this.fit,
  });

  @override
  State<OnlineReaderImage> createState() => _OnlineReaderImageState();
}

class _OnlineReaderImageState extends State<OnlineReaderImage> {
  late Future<File> _future;

  @override
  void initState() {
    super.initState();
    _future = _prepare();
  }

  Future<File> _prepare() async {
    final client = widget.state.client;
    final url = client.buildImageUrl(
      widget.photo.imageDomain,
      widget.photo.photoId,
      widget.imagePath,
    );
    final filename = client.extractFilename(widget.imagePath);
    final num = getScrambleNum(
      int.tryParse(widget.photo.scrambleId) ?? 0,
      int.tryParse(widget.photo.photoId) ?? 0,
      filename,
    );
    final key = md5.convert(utf8.encode('$url-$num')).toString();
    final file = File(p.join(widget.state.cacheDirectory, 'reader_$key.webp'));
    if (await file.exists() && await file.length() > 0) return file;
    final bytes = await client.downloadImage(url);
    if (num == 0 && isWebpBytes(bytes)) {
      await file.writeAsBytes(bytes, flush: true);
    } else {
      await widget.state.native.decodeAndSaveImage(bytes, file.path, num);
    }
    return file;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          return Image.file(
            snapshot.data!,
            fit: widget.fit,
            width: double.infinity,
            errorBuilder: (_, _, _) => _retry('图片显示失败'),
          );
        }
        if (snapshot.hasError) return _retry(snapshot.error.toString());
        // 仅加载占位时使用页面比例，加载完成后按图片原始比例完整显示。
        return const AspectRatio(
          aspectRatio: 0.7,
          child: Center(child: CircularProgressIndicator()),
        );
      },
    );
  }

  Widget _retry(String message) {
    return Container(
      height: 300,
      color: Colors.black,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(message, style: const TextStyle(color: Colors.white70)),
          TextButton(
            onPressed: () => setState(() => _future = _prepare()),
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }
}
