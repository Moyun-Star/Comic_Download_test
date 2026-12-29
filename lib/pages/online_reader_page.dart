import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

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
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _listViewportKey = GlobalKey();
  final List<GlobalKey> _pageKeys = <GlobalKey>[];
  String? _pageKeysPhotoId;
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

  /// 临时诊断开关：把滚动模式的手势与滚动位置打到 logcat，定位“滑不动”。
  static const bool _diagScroll = true;
  double _dragDy = 0;

  void _logDiag(String message) {
    if (_diagScroll) debugPrint('[reader] $message');
  }

  /// 每页在列表中的固定高度：首次构建时按图片真实宽高比算定，之后不再变化。
  /// 高度恒定后，列表布局不会被图片加载顶动，页码与画面就不会脱节。
  final Map<int, double> _pageHeights = <int, double>{};

  /// 算页高时用的屏宽：折叠屏开合、转屏后宽度变了必须重算，
  /// 否则图片撑不满新的宽度，页与页之间就会露出黑边。
  double? _heightsWidth;

  /// 宽度变化重排后要恢复的滚动进度（0~1）。
  double? _reflowProgress;

  /// 布局尺寸变化的通知发生在布局过程中，不能直接 setState，推迟到帧后同步页码。
  bool _syncScheduled = false;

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
    _syncVisibleIndex();
    if (notification is ScrollEndNotification) {
      _logDiag(
        'end pixels=${notification.metrics.pixels.toStringAsFixed(0)} '
        'max=${notification.metrics.maxScrollExtent.toStringAsFixed(0)} '
        'idx=$_currentPage',
      );
    }
    return false;
  }

  void _onReaderPointerDown(PointerDownEvent event) {
    _dragStartY = event.position.dy;
    _dragDy = 0;
    _dragEdge = 0;
    if (_readingMode == 0) {
      _logDiag(
        'down y=${event.position.dy.toStringAsFixed(0)} '
        'pixels=${_lastMetrics?.pixels.toStringAsFixed(0)} '
        'idx=$_currentPage',
      );
    }
    // 只有手指按下时就已在章节首/尾，才允许拖动换章；
    // 避免快速滑动到章末时被误判为下拉/上拉而切换章节。
    if (_readingMode != 0) return;
    final metrics = _lastMetrics;
    if (metrics == null) return;
    if (metrics.pixels <= metrics.minScrollExtent + 0.5 &&
        _hasPreviousChapter) {
      _dragEdge = -1;
    } else if (metrics.pixels >= metrics.maxScrollExtent - 0.5 &&
        _hasNextChapter) {
      _dragEdge = 1;
    }
  }

  void _onReaderPointerMove(PointerMoveEvent event) {
    if (_readingMode != 0 || _dragStartY == null) return;
    final dy = event.position.dy - _dragStartY!;
    _dragDy = dy;
    if (_dragEdge == 0) return;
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
    if (_readingMode == 0) {
      _logDiag(
        'up dy=${_dragDy.toStringAsFixed(0)} '
        'pixels=${_lastMetrics?.pixels.toStringAsFixed(0)} '
        'idx=$_currentPage',
      );
    }
    _dragStartY = null;
    _dragEdge = 0;
    _dragDy = 0;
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
    _scheduleHideUi();
    _loadChapter(_chapterIndex, _currentPage);
  }

  @override
  void dispose() {
    _historyTimer?.cancel();
    _hideUiTimer?.cancel();
    _pullHintTick.dispose();
    _pageController.dispose();
    _scrollController.dispose();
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
      // 拖动下拉切换上一章时停在上一章末页，阅读方向才不会倒退。
      final target = toLastPage
          ? (photo.pageArr.isEmpty ? 0 : photo.pageArr.length - 1)
          : _currentPage.clamp(0, photo.pageArr.isEmpty ? 0 : photo.pageArr.length - 1);
      _pageHeights.clear();
      _reflowProgress = null;
      // 先把当前页的真实宽高比取到手，整话的页高一次算准，
      // 后续图片加载完成时高度不再变化，回翻不会被顶回原页。
      if (photo.pageArr.isNotEmpty) {
        await ReaderImageCache.ensureRatio(
          widget.state,
          photo,
          photo.pageArr[target],
        );
        if (!mounted) return;
      }
      setState(() {
        _currentPage = target;
        _photo = photo;
        _loading = false;
      });
      _saveHistory(_currentPage, immediate: true);
      _prefetchNeighbors(_currentPage);
      _logDiag(
        'load photo=${photo.photoId} pages=${photo.pageArr.length} '
        'ratio=${ReaderImageCache.ratioOfPhoto(photo.photoId)}',
      );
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

  /// 每页高度在首次构建时定稿：先到先用当时已知的图片比例算准，
  /// 之后无论图片何时加载完成，这一页的高度都不再变化。
  double _heightFor(int index, PhotoDetail photo) {
    final fixed = _pageHeights[index];
    if (fixed != null) return fixed;
    final width = _heightsWidth ?? MediaQuery.of(context).size.width;
    final key = ReaderImageCache.keyOf(
      widget.state,
      photo,
      photo.pageArr[index],
    );
    final height = width / ReaderImageCache.ratioFor(key, photo);
    _pageHeights[index] = height;
    return height;
  }

  /// 第 index 页的高度：与列表中的实际高度完全一致，用于位移换算。
  double _heightOf(int index, PhotoDetail photo) =>
      _pageHeights[index] ?? _heightFor(index, photo);

  /// 目标页对应的滚动位移（累加各页高度）。
  double _offsetOfPage(int target, PhotoDetail photo) {
    double offset = 0;
    for (int i = 0; i < target && i < photo.pageArr.length; i++) {
      offset += _heightOf(i, photo);
    }
    return offset;
  }

  /// 顶部可见页：滚动位移落在哪一页的区间内，当前页就是哪一页。
  /// 页高在构建时已定稿，位移与页高严格对应，
  /// 所以页码永远和画面对得上，不会出现页码变了画面没变。
  int _indexAtOffset(double pixels, PhotoDetail photo) {
    final count = photo.pageArr.length;
    double acc = 0;
    for (int i = 0; i < count; i++) {
      final height = _heightOf(i, photo);
      if (pixels < acc + height) return i;
      acc += height;
    }
    return count - 1;
  }

  void _scheduleSyncVisible() {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (!mounted) return;
      _syncVisibleIndex();
    });
  }

  void _syncVisibleIndex() {
    final photo = _photo;
    if (!mounted || _readingMode != 0 || photo == null) return;
    if (!_scrollController.hasClients) return;
    final index = _indexAtOffset(_scrollController.position.pixels, photo);
    final clamped = index.clamp(0, photo.pageArr.length - 1);
    if (clamped == _currentPage) return;
    _currentPage = clamped;
    setState(() {});
    _saveHistory(clamped);
    _prefetchNeighbors(clamped);
  }

  /// 预取当前页前后几页的图片：让这些页的真实尺寸在滚动到之前就确定，
  /// 滚动列表按真实高度计算总长度，快速翻页时才不会被占位高度卡住。
  void _prefetchNeighbors(int index) {
    final photo = _photo;
    if (photo == null) return;
    for (final offset in const [-3, -2, -1, 1, 2, 3, 4]) {
      final target = index + offset;
      if (target < 0 || target >= photo.pageArr.length) continue;
      ReaderImageCache.prefetch(widget.state, photo, photo.pageArr[target]);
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
    } else {
      _scrollToIndex(target);
    }
    _saveHistory(target, immediate: true);
  }

  /// 目标页的滚动位移：累加各页高度，与页码换算用同一套数据。
  void _scrollToIndex(int target) {
    if (!_scrollController.hasClients) return;
    final photo = _photo;
    if (photo == null) return;
    _applyScrollTo(target, photo);
    // 首次跳转可能被当时的最大滚动范围裁剪，落点不对就在帧后再跳一次。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _readingMode != 0 || !_scrollController.hasClients) {
        return;
      }
      final current = _photo;
      if (current == null) return;
      if (_indexAtOffset(_scrollController.position.pixels, current) != target) {
        _applyScrollTo(target, current);
      }
    });
  }

  void _applyScrollTo(int target, PhotoDetail photo) {
    final position = _scrollController.position;
    _scrollController.jumpTo(
      _offsetOfPage(target, photo).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
    _syncVisibleIndex();
  }

  /// 宽度变化（折叠屏开合、转屏）：页高全部作废按新宽度重算，并回到原阅读进度。
  void _handleWidthChange(double width) {
    _heightsWidth = width;
    _pageHeights.clear();
    _cachedScrollList = null;
    _cachedScrollPhotoId = null;
    final position =
        _scrollController.hasClients ? _scrollController.position : null;
    if (position != null && position.maxScrollExtent > 0) {
      _reflowProgress =
          (position.pixels / position.maxScrollExtent).clamp(0.0, 1.0);
    }
    _logDiag(
      'reflow width=$width progress=${_reflowProgress?.toStringAsFixed(3)}',
    );
  }

  void _restoreProgress(double progress) {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    _scrollController.jumpTo(
      (position.maxScrollExtent * progress).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
    _syncVisibleIndex();
    _logDiag(
      'restored progress=${progress.toStringAsFixed(3)} '
      'pixels=${position.pixels.toStringAsFixed(0)} idx=$_currentPage',
    );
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
    // 折叠屏开合、转屏会改变宽度：页高必须跟着重算，否则图片撑不满会露黑边。
    final width = MediaQuery.of(context).size.width;
    if (_heightsWidth == null) {
      _heightsWidth = width;
    } else if ((_heightsWidth! - width).abs() > 0.5) {
      _handleWidthChange(width);
    }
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
          onPressed: hasPrevious && !_loading ? () => _changeChapter(-1) : null,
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
          _prefetchNeighbors(index);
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
      if (_pageKeysPhotoId != photo.photoId ||
          _pageKeys.length != photo.pageArr.length) {
        _pageKeys
          ..clear()
          ..addAll(
            List<GlobalKey>.generate(photo.pageArr.length, (_) => GlobalKey()),
          );
        _pageKeysPhotoId = photo.photoId;
      }
      // 页高由图片自身比例决定：占位用同一话已知比例，尽量贴近真实高度。
      final list = ListView.builder(
        key: _listViewportKey,
        controller: _scrollController,
        itemCount: photo.pageArr.length,
        scrollCacheExtent: const ScrollCacheExtent.pixels(2400),
        itemBuilder: (_, index) => SizedBox(
          key: _pageKeys[index],
          height: _heightFor(index, photo),
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topCenter,
              maxHeight: double.infinity,
              child: OnlineReaderImage(
                key: ValueKey('${photo.photoId}_${photo.pageArr[index]}'),
                state: widget.state,
                photo: photo,
                imagePath: photo.pageArr[index],
                fit: BoxFit.fitWidth,
              ),
            ),
          ),
        ),
      );
      _cachedScrollList = showBar
          ? Scrollbar(controller: _scrollController, child: list)
          : list;
      _cachedScrollPhotoId = photo.photoId;
      _cachedScrollBar = showBar;
      // 新建的列表会沿用旧滚动位移：宽度变化重排后按原进度回到原位置，
      // 其余情况（换章等）按当前页重新定位。
      final reflow = _reflowProgress;
      _reflowProgress = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _readingMode != 0) return;
        if (reflow != null) {
          _restoreProgress(reflow);
        } else {
          _scrollToIndex(_currentPage);
        }
      });
    }
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) {
        _lastMetrics = notification.metrics;
        _scheduleSyncVisible();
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
  late String _key;
  late Future<File> _future;
  bool _ratioReported = false;

  @override
  void initState() {
    super.initState();
    _key = ReaderImageCache.keyOf(widget.state, widget.photo, widget.imagePath);
    _future = ReaderImageCache.load(
      _key,
      widget.state,
      widget.photo,
      widget.imagePath,
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          final file = snapshot.data!;
          return Image.file(
            file,
            fit: widget.fit,
            width: double.infinity,
            frameBuilder: _reportRatio,
            errorBuilder: (_, _, _) => _retry('图片显示失败', file),
          );
        }
        if (snapshot.hasError) return _retry(snapshot.error.toString());
        // 占位高度用本页已知比例，其次用本话比例；越接近真实高度，
        // 图片加载完成的瞬间对上方/下方内容的推动就越小。
        return AspectRatio(
          aspectRatio: ReaderImageCache.ratioFor(_key, widget.photo),
          child: const Center(child: CircularProgressIndicator()),
        );
      },
    );
  }

  /// 按真实渲染高度记录本页比例：这是最准的来源，且会持久化给下次使用。
  Widget _reportRatio(
    BuildContext context,
    Widget child,
    int? frame,
    bool wasSynchronouslyLoaded,
  ) {
    if (frame != null && !_ratioReported && widget.fit == BoxFit.fitWidth) {
      _ratioReported = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final size = context.size;
        if (size == null || size.width < 200 || size.height < 200) return;
        ReaderImageCache.rememberRatio(
          _key,
          widget.photo.photoId,
          size.width / size.height,
        );
      });
    }
    return child;
  }

  Widget _retry(String message, [File? file]) {
    return Container(
      height: 300,
      color: Colors.black,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(message, style: const TextStyle(color: Colors.white70)),
          TextButton(
            onPressed: () => setState(() {
              ReaderImageCache.invalidate(_key);
              // 清掉这张图的解码缓存，否则重试仍会复用之前失败的那份。
              if (file != null) {
                PaintingBinding.instance.imageCache.evict(FileImage(file));
              }
              _future = ReaderImageCache.load(
                _key,
                widget.state,
                widget.photo,
                widget.imagePath,
              );
            }),
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }
}

/// 在线阅读图片的共享缓存：同一张图只下载/解码一次，
/// 并记录图片宽高比，供加载占位与预取复用。
class ReaderImageCache {
  static final Map<String, Future<File>> _loading = {};
  /// 已下载结果对应的本地文件，用来校验缓存是否还有效（清理缓存后文件会消失）。
  static final Map<String, File> _files = {};
  static final Map<String, double> _ratios = {};
  static const String _prefsKey = 'reader_page_ratios_v1';
  static const int _maxEntries = 4000;
  static Future<void>? _prefsLoading;
  static Timer? _persistTimer;

  /// 同一话里各页尺寸基本一致：用已加载页的比例去估算未加载页的占位高度，
  /// 占位高度接近真实高度后，图片加载完成的瞬间就不会把页面顶得乱跳。
  static final Map<String, double> _photoRatios = {};

  static String keyOf(AppState state, PhotoDetail photo, String imagePath) {
    final client = state.client;
    final url = client.buildImageUrl(
      photo.imageDomain,
      photo.photoId,
      imagePath,
    );
    final filename = client.extractFilename(imagePath);
    final num = getScrambleNum(
      int.tryParse(photo.scrambleId) ?? 0,
      int.tryParse(photo.photoId) ?? 0,
      filename,
    );
    return md5.convert(utf8.encode('$url-$num')).toString();
  }

  /// 本页已知比例 → 本话已知比例 → 长条漫画兜底比例。
  static double ratioFor(String key, PhotoDetail photo) =>
      _ratios[key] ?? _photoRatios[photo.photoId] ?? 0.55;

  /// 记录一页真实宽高比（按真实渲染高度反推），并持久化。
  static void rememberRatio(String key, String photoId, double ratio) =>
      _remember(key, photoId, ratio);

  /// 本话页面的宽高比，用于决定滚动列表的槽位高度。
  static double? ratioOfPhoto(String photoId) => _photoRatios[photoId];

  static void _remember(String key, String photoId, double ratio) {
    if (!ratio.isFinite || ratio <= 0) return;
    _ratios[key] = ratio;
    _photoRatios[photoId] = ratio;
    _schedulePersist();
  }

  /// 已记录的比例会写盘，下次打开同一话就不必再猜占位高度。
  static Future<void> ensureLoaded() {
    return _prefsLoading ??= _loadPrefs();
  }

  static Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null && raw.isNotEmpty) {
        final data = jsonDecode(raw);
        if (data is Map) {
          data.forEach((dynamic k, dynamic v) {
            if (k is String && v is num && v > 0) _ratios[k] = v.toDouble();
          });
        }
      }
    } catch (_) {
      // 记录文件损坏时直接从零开始，不影响阅读。
    }
  }

  static void _schedulePersist() {
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(seconds: 2), _persist);
  }

  static Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // 只保留最近的记录，避免无限增长。
      final keys = _ratios.keys.toList();
      if (keys.length > _maxEntries) {
        for (final key in keys.sublist(0, keys.length - _maxEntries)) {
          _ratios.remove(key);
        }
      }
      await prefs.setString(_prefsKey, jsonEncode(_ratios));
    } catch (_) {
      // 写盘失败不影响阅读。
    }
  }

  /// 等待某一页的比例可用（必要时先下载），供章节切换时提前确定占位高度。
  static Future<double?> ensureRatio(
    AppState state,
    PhotoDetail photo,
    String imagePath,
  ) async {
    await ensureLoaded();
    final key = keyOf(state, photo, imagePath);
    final known = _ratios[key];
    if (known != null) {
      // 单页比例已知时补上本话比例，其他页的页高才能一次算准。
      if (photo.photoId.isNotEmpty) _photoRatios[photo.photoId] = known;
      return known;
    }
    if (photo.photoId.isEmpty) return null;
    try {
      final file = await load(key, state, photo, imagePath);
      return await _probeRatio(file, key, photo.photoId) ??
          _photoRatios[photo.photoId];
    } catch (_) {
      return _photoRatios[photo.photoId];
    }
  }

  /// 以极小宽度解码一次，低成本换取图片真实宽高比。
  static Future<double?> _probeRatio(
    File file,
    String key,
    String photoId,
  ) async {
    final known = _ratios[key];
    if (known != null) return known;
    ui.Codec? codec;
    ui.FrameInfo? frame;
    try {
      final bytes = await file.readAsBytes();
      codec = await ui.instantiateImageCodec(bytes, targetWidth: 32);
      frame = await codec.getNextFrame();
      final width = frame.image.width;
      final height = frame.image.height;
      if (width > 0 && height > 0) {
        final ratio = width / height;
        _remember(key, photoId, ratio);
        return ratio;
      }
    } catch (_) {
      // 探测失败就退回兜底比例。
    } finally {
      frame?.image.dispose();
      codec?.dispose();
    }
    return null;
  }

  static void invalidate(String key) {
    _loading.remove(key);
    _files.remove(key);
  }

  /// 清理缓存后调用：内存里的下载结果全部作废，下次阅读会重新下载。
  static void forgetAll() {
    _loading.clear();
    _files.clear();
  }

  /// 预取：失败不抛出，避免影响正常阅读。
  static void prefetch(AppState state, PhotoDetail photo, String imagePath) {
    final key = keyOf(state, photo, imagePath);
    load(key, state, photo, imagePath).then<void>((_) {}, onError: (_) {});
  }

  static Future<File> load(
    String key,
    AppState state,
    PhotoDetail photo,
    String imagePath,
  ) {
    final cached = _loading[key];
    if (cached != null) {
      // 清理缓存会删掉本地文件，命中的旧结果必须校验文件还在，
      // 否则会一直拿着指向已删除文件的 File，表现为图片加载失败。
      final file = _files[key];
      if (file == null || file.existsSync()) return cached;
      _loading.remove(key);
      _files.remove(key);
    }
    final future = _prepare(key, state, photo, imagePath);
    _loading[key] = future;
    future.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(_loading[key], future)) _loading.remove(key);
      },
    );
    return future;
  }

  static Future<File> _prepare(
    String key,
    AppState state,
    PhotoDetail photo,
    String imagePath,
  ) async {
    final client = state.client;
    final url = client.buildImageUrl(
      photo.imageDomain,
      photo.photoId,
      imagePath,
    );
    final filename = client.extractFilename(imagePath);
    final num = getScrambleNum(
      int.tryParse(photo.scrambleId) ?? 0,
      int.tryParse(photo.photoId) ?? 0,
      filename,
    );
    final file = File(p.join(state.cacheDirectory, 'reader_$key.webp'));
    if (await file.exists() && await file.length() > 0) {
      _files[key] = file;
      unawaited(_probeRatio(file, key, photo.photoId));
      return file;
    }
    final bytes = await client.downloadImage(url);
    if (num == 0 && isWebpBytes(bytes)) {
      await file.writeAsBytes(bytes, flush: true);
    } else {
      await state.native.decodeAndSaveImage(bytes, file.path, num);
    }
    _files[key] = file;
    unawaited(_probeRatio(file, key, photo.photoId));
    return file;
  }

}
