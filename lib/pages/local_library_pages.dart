import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../app_state.dart';
import '../services/history_store.dart';
import '../services/library_service.dart';
import '../widgets/chapter_group_bar.dart';
import '../widgets/comic_widgets.dart';
import 'author_works_page.dart';
import 'tag_works_page.dart';

class LocalChaptersPage extends StatefulWidget {
  final AppState state;
  final DownloadedComic comic;
  final int initialChapterIndex;
  final int initialPageIndex;

  const LocalChaptersPage({
    super.key,
    required this.state,
    required this.comic,
    this.initialChapterIndex = 0,
    this.initialPageIndex = 0,
  });

  @override
  State<LocalChaptersPage> createState() => _LocalChaptersPageState();
}

class _LocalChaptersPageState extends State<LocalChaptersPage> {
  List<LocalChapter> _chapters = <LocalChapter>[];
  List<String> _tags = const <String>[];
  String _description = '';
  bool _loading = true;
  int? _selectedGroup;
  int _detailTab = 0;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _loadChapters();
  }

  Future<void> _loadChapters() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final library = LibraryService();
      final chapters = await library.loadChapters(widget.comic);
      final info = await library.readComicInfo(widget.comic);
      if (!mounted) return;
      final rawTags = info?['tags'];
      setState(() {
        _chapters = chapters;
        _tags = rawTags is List
            ? rawTags.map((tag) => tag.toString()).toList()
            : const <String>[];
        _description = info?['description']?.toString() ?? '';
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  HistoryItem? _continueHistory() {
    for (final item in widget.state.history.items) {
      if (item.albumId == widget.comic.albumId &&
          item.chapterIndex >= 0 &&
          item.chapterIndex < _chapters.length &&
          _chapters[item.chapterIndex].pageCount > 0) {
        return item;
      }
    }
    return null;
  }

  Future<void> _openReader(int chapterIndex, int pageIndex) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => LocalReaderPage(
          state: widget.state,
          comic: widget.comic,
          chapters: _chapters,
          initialChapterIndex: chapterIndex,
          initialPageIndex: pageIndex,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _showInfo() async {
    final info = await LibraryService().readComicInfo(widget.comic);
    if (!mounted) return;
    final rawTags = info?['tags'];
    await showComicInfoDialog(
      context: context,
      name: widget.comic.name,
      author: widget.comic.author,
      id: widget.comic.albumId,
      details: '章节: ${widget.comic.episodes}\n页数: ${widget.comic.pageCount}',
      tags: rawTags is List
          ? rawTags.map((tag) => tag.toString()).toList()
          : const <String>[],
      description: info?['description']?.toString() ?? '',
      cover:
          widget.comic.coverPath.isNotEmpty &&
              File(widget.comic.coverPath).existsSync()
          ? Image.file(
              File(widget.comic.coverPath),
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
    final chapterCount = _loading ? widget.comic.episodes : _chapters.length;
    final pageCount = _loading
        ? widget.comic.pageCount
        : _chapters.fold<int>(0, (total, chapter) => total + chapter.pageCount);
    final history = _continueHistory();
    // 章节按位置每 20 章分组（与章节号码无关）。
    const groupSize = 20;
    final chapterTotal = _chapters.length;
    final groupCount = (chapterTotal + groupSize - 1) ~/ groupSize;
    final currentChapterIndex = history?.chapterIndex;
    final currentGroup = currentChapterIndex == null
        ? null
        : currentChapterIndex ~/ groupSize;
    final selectedGroup = groupCount == 0
        ? 0
        : (_selectedGroup ?? currentGroup ?? 0)
              .clamp(0, groupCount - 1)
              .toInt();
    final continueChapter = history == null
        ? null
        : _chapters[history.chapterIndex];
    final coverPath = widget.comic.coverPath;
    final hasCover = coverPath.isNotEmpty && File(coverPath).existsSync();
    // 与在线阅读详情页保持同一套信息卡 + 章节卡片样式。
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.comic.name),
        actions: [
          IconButton(
            tooltip: '漫画信息',
            onPressed: _showInfo,
            icon: const Icon(Icons.info_outline),
          ),
          IconButton(
            tooltip: '刷新',
            onPressed: _loading ? null : _loadChapters,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 封面、名称、作者、编号、简介、标签统一收进信息卡。
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 124,
                        height: 172,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: hasCover
                              ? Image.file(
                                  File(coverPath),
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => const ColoredBox(
                                    color: Colors.black12,
                                    child: Icon(Icons.book_outlined),
                                  ),
                                )
                              : const ColoredBox(
                                  color: Colors.black12,
                                  child: Icon(Icons.book_outlined),
                                ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.comic.name,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                height: 1.3,
                              ),
                            ),
                            const SizedBox(height: 6),
                            if (widget.comic.author.isNotEmpty)
                              AuthorLink(
                                author: widget.comic.author,
                                onSearch: (author) => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => AuthorWorksPage(
                                      state: widget.state,
                                      author: author,
                                    ),
                                  ),
                                ),
                              ),
                            Text(
                              '编号: ${widget.comic.albumId}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            Text(
                              '共 $chapterCount 章 · $pageCount 页',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (_tags.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: _tags
                          .map(
                            (tag) => ActionChip(
                              label: Text(tag),
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _openTagSearch(tag),
                            ),
                          )
                          .toList(),
                    ),
                  ],
                  if (_description.isNotEmpty) ...[
                    const Divider(height: 22),
                    const Text(
                      '简介',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    ExpandableText(_description, maxLines: 5),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          // 章节列表与评论互不影响，用分段按钮切换。
          SegmentedButton<int>(
            segments: const <ButtonSegment<int>>[
              ButtonSegment<int>(
                value: 0,
                label: Text('章节列表'),
                icon: Icon(Icons.menu_book_outlined, size: 18),
              ),
              ButtonSegment<int>(
                value: 1,
                label: Text('评论'),
                icon: Icon(Icons.forum_outlined, size: 18),
              ),
            ],
            selected: <int>{_detailTab},
            showSelectedIcon: false,
            onSelectionChanged: (value) =>
                setState(() => _detailTab = value.first),
          ),
          const SizedBox(height: 10),
          if (_detailTab == 1)
            AlbumCommentSection(
              client: widget.state.client,
              albumId: widget.comic.albumId,
            )
          else ...[
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error.isNotEmpty)
              MessagePanel(
                icon: Icons.folder_off,
                message: _error,
                actionLabel: '重试',
                onAction: _loadChapters,
              )
            else if (_chapters.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: Text('暂无本地章节')),
              )
            else ...[
              if (groupCount > 1) ...[
                ChapterGroupBar(
                  total: chapterTotal,
                  currentIndex: currentChapterIndex,
                  selectedGroup: selectedGroup,
                  onSelected: (group) => setState(() => _selectedGroup = group),
                ),
                const SizedBox(height: 8),
              ],
              ..._chapters.asMap().entries
                  .where(
                    (entry) =>
                        entry.key >= selectedGroup * groupSize &&
                        entry.key < (selectedGroup + 1) * groupSize,
                  )
                  .map((entry) {
                final index = entry.key;
                final chapter = entry.value;
                final isLastRead = history?.chapterIndex == index;
                final pageIndex = index == widget.initialChapterIndex
                    ? widget.initialPageIndex
                    : 0;
                return Card(
                  margin: const EdgeInsets.symmetric(vertical: 3),
                  color: isLastRead
                      ? Theme.of(context).colorScheme.primaryContainer
                      : null,
                  child: ListTile(
                    leading: CircleAvatar(
                      child: Text(
                        '${index + 1}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    title: Text(chapter.name),
                    subtitle: Text('${chapter.pageCount} 页'),
                    trailing: const Icon(Icons.menu_book_outlined),
                    onTap: () => _openReader(index, pageIndex),
                  ),
                );
              }),
            ],
          ],
          // 给右下角固定的阅读按钮留出空间。
          const SizedBox(height: 88),
        ],
      ),
      // 阅读按钮固定在右下角，切换章节/评论时位置不变。
      floatingActionButton: _chapters.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: () => continueChapter == null
                  ? _openReader(
                      0,
                      widget.initialPageIndex.clamp(
                        0,
                        _chapters.first.pageCount > 0
                            ? _chapters.first.pageCount - 1
                            : 0,
                      ),
                    )
                  : _openReader(
                      history!.chapterIndex,
                      history.pageIndex.clamp(0, continueChapter.pageCount - 1),
                    ),
              icon: const Icon(Icons.play_circle_outline),
              label: Text(continueChapter == null ? '开始阅读' : '继续阅读'),
            ),
    );
  }
}

class LocalReaderPage extends StatefulWidget {
  final AppState state;
  final DownloadedComic comic;
  final List<LocalChapter> chapters;
  final int initialChapterIndex;
  final int initialPageIndex;

  const LocalReaderPage({
    super.key,
    required this.state,
    required this.comic,
    required this.chapters,
    this.initialChapterIndex = 0,
    this.initialPageIndex = 0,
  });

  @override
  State<LocalReaderPage> createState() => _LocalReaderPageState();
}

class _LocalReaderPageState extends State<LocalReaderPage> {
  final ItemScrollController _itemScrollController = ItemScrollController();
  final ItemPositionsListener _positionsListener =
      ItemPositionsListener.create();
  late PageController _pageController;
  late int _chapterIndex;
  late int _currentPage;
  late int _readingMode;
  var _viewRevision = 0;
  Timer? _historyTimer;
  Timer? _hideUiTimer;
  bool _readerUiVisible = true;
  bool _sliderDragging = false;
  int? _sliderPreviewPage;

  /// 滚动模式拖动换章：拖到章节首/尾后继续拖动，超出阈值再松手才切换。
  static const double _pullThreshold = 160;
  double _pullExtent = 0;
  int _pullDirection = 0;
  double? _dragStartY;
  int _dragEdge = 0;
  ScrollMetrics? _lastMetrics;

  /// 只驱动拖动提示刷新，避免整页重建导致画面闪动。
  final ValueNotifier<int> _pullHintTick = ValueNotifier<int>(0);

  void _notifyPullHint() {
    if (mounted) _pullHintTick.value++;
  }

  bool get _hasPreviousChapter => _chapterIndex > 0;

  bool get _hasNextChapter => _chapterIndex < widget.chapters.length - 1;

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

  LocalChapter get _chapter => widget.chapters[_chapterIndex];

  @override
  void initState() {
    super.initState();
    _chapterIndex = widget.chapters.isEmpty
        ? 0
        : widget.initialChapterIndex.clamp(0, widget.chapters.length - 1);
    _currentPage = _clampPage(widget.initialPageIndex);
    _readingMode = widget.state.config.value.readingMode;
    _pageController = PageController(initialPage: _currentPage);
    _positionsListener.itemPositions.addListener(_onPositionsChanged);
    _scheduleHideUi();
    if (widget.chapters.isNotEmpty && _chapter.pageCount > 0) {
      _saveHistory(_currentPage, immediate: true);
    }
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

  int _clampPage(int pageIndex) {
    if (widget.chapters.isEmpty || _chapter.pageCount == 0) return 0;
    return pageIndex.clamp(0, _chapter.pageCount - 1);
  }

  void _resetPageController() {
    _pageController.dispose();
    _pageController = PageController(initialPage: _currentPage);
  }

  void _openChapter(int index, int pageIndex) {
    if (index < 0 || index >= widget.chapters.length) return;
    _historyTimer?.cancel();
    setState(() {
      _chapterIndex = index;
      _currentPage = _clampPage(pageIndex);
      _viewRevision++;
      _resetPageController();
    });
    if (_chapter.pageCount > 0) _saveHistory(_currentPage, immediate: true);
  }

  void _changeChapter(int offset, {bool toLastPage = false}) {
    final target = _chapterIndex + offset;
    if (target < 0 || target >= widget.chapters.length) return;
    // 拖动下拉切换上一章时停在上一章末页，阅读方向才不会倒退。
    final lastPage = widget.chapters[target].pageCount - 1;
    _openChapter(target, toLastPage ? lastPage : 0);
  }

  void _switchReadingMode() {
    setState(() {
      _readingMode = _readingMode == 0 ? 1 : 0;
      _viewRevision++;
      _resetPageController();
    });
  }

  void _onPositionsChanged() {
    if (_readingMode != 0 ||
        widget.chapters.isEmpty ||
        _chapter.pageCount == 0) {
      return;
    }
    final visible = _positionsListener.itemPositions.value.where((position) {
      return position.itemTrailingEdge > 0 && position.itemLeadingEdge < 1;
    }).toList();
    if (visible.isEmpty) return;
    final first = visible.reduce(
      (a, b) => a.itemLeadingEdge < b.itemLeadingEdge ? a : b,
    );
    final index = first.index.clamp(0, _chapter.pageCount - 1);
    if (index == _currentPage) return;
    setState(() => _currentPage = index);
    _saveHistory(index);
  }

  void _saveHistory(int pageIndex, {bool immediate = false}) {
    _historyTimer?.cancel();
    void save() {
      widget.state.history.add(
        albumId: widget.comic.albumId,
        albumName: widget.comic.name,
        photoId: '',
        chapterIndex: _chapterIndex,
        chapterTitle: _chapter.name,
        pageIndex: pageIndex,
        coverUrl: '',
      );
    }

    if (immediate) {
      save();
    } else {
      _historyTimer = Timer(const Duration(milliseconds: 500), save);
    }
  }

  void _showChapters() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.of(sheetContext).size.height * 0.72,
        child: ListView.builder(
          itemCount: widget.chapters.length,
          itemBuilder: (_, index) {
            final chapter = widget.chapters[index];
            return ListTile(
              selected: index == _chapterIndex,
              title: Text(chapter.name),
              subtitle: Text('${chapter.pageCount} 页'),
              onTap: () {
                Navigator.pop(sheetContext);
                _openChapter(index, 0);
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
    if (widget.chapters.isEmpty) {
      return Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: const Text('本地阅读'),
        ),
        body: const Center(
          child: Text('暂无本地章节', style: TextStyle(color: Colors.white)),
        ),
      );
    }

    final chapter = _chapter;
    final pageCount = chapter.pageCount;
    final hasPrevious = _chapterIndex > 0;
    final hasNext = _chapterIndex < widget.chapters.length - 1;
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
                  child: _buildReader(chapter),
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
                  chapter,
                  pageCount,
                  hasPrevious: hasPrevious,
                  hasNext: hasNext,
                ),
              ),
            if (pageCount > 0 && _readerUiVisible)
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
            else if (pageCount > 0)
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
    LocalChapter chapter,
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
        '${chapter.name}${pageCount > 0 ? ' · ${_currentPage + 1}/$pageCount' : ''}',
        style: const TextStyle(fontSize: 15),
      ),
      actions: [
        IconButton(
          tooltip: '上一章',
          onPressed: hasPrevious ? () => _changeChapter(-1) : null,
          icon: const Icon(Icons.skip_previous),
        ),
        IconButton(
          tooltip: '章节列表',
          onPressed: _showChapters,
          icon: const Icon(Icons.list_alt),
        ),
        IconButton(
          tooltip: _readingMode == 0 ? '切换翻页模式' : '切换滚动模式',
          onPressed: pageCount == 0 ? null : _switchReadingMode,
          icon: Icon(
            _readingMode == 0 ? Icons.auto_stories : Icons.view_stream,
          ),
        ),
        IconButton(
          tooltip: '下一章',
          onPressed: hasNext ? () => _changeChapter(1) : null,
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

  Widget _buildReader(LocalChapter chapter) {
    if (chapter.imagePaths.isEmpty) {
      return const Center(
        child: Text('本章暂无图片', style: TextStyle(color: Colors.white)),
      );
    }
    if (_readingMode == 1) {
      return PageView.builder(
        key: ValueKey('local_pages_${_chapterIndex}_$_viewRevision'),
        controller: _pageController,
        reverse: widget.state.config.value.rightToLeft,
        itemCount: chapter.pageCount,
        onPageChanged: (index) {
          setState(() => _currentPage = index);
          _saveHistory(index, immediate: true);
        },
        itemBuilder: (_, index) => Center(
          child: LocalFileImage(
            key: ValueKey('local_page_${chapter.imagePaths[index]}'),
            imagePath: chapter.imagePaths[index],
            fit: BoxFit.contain,
          ),
        ),
      );
    }

    final list = ScrollablePositionedList.builder(
      key: ValueKey('local_scroll_${_chapterIndex}_$_viewRevision'),
      itemScrollController: _itemScrollController,
      itemPositionsListener: _positionsListener,
      initialScrollIndex: _currentPage,
      itemCount: chapter.pageCount,
      itemBuilder: (_, index) => LocalFileImage(
        key: ValueKey('local_scroll_${chapter.imagePaths[index]}'),
        imagePath: chapter.imagePaths[index],
        fit: BoxFit.fitWidth,
      ),
    );
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) {
        _lastMetrics = notification.metrics;
        return false;
      },
      child: widget.state.config.value.showScrollBar
          ? Scrollbar(child: list)
          : list,
    );
  }
}

class LocalFileImage extends StatefulWidget {
  final String imagePath;
  final BoxFit fit;

  const LocalFileImage({super.key, required this.imagePath, required this.fit});

  @override
  State<LocalFileImage> createState() => _LocalFileImageState();
}

class _LocalFileImageState extends State<LocalFileImage> {
  var _retryRevision = 0;

  void _retry() {
    FileImage(File(widget.imagePath)).evict();
    setState(() => _retryRevision++);
  }

  @override
  Widget build(BuildContext context) {
    return Image.file(
      File(widget.imagePath),
      key: ValueKey('${widget.imagePath}_$_retryRevision'),
      width: double.infinity,
      fit: widget.fit,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded || frame != null) return child;
        return const SizedBox(
          height: 300,
          child: Center(child: CircularProgressIndicator()),
        );
      },
      errorBuilder: (_, _, _) => Container(
        height: 300,
        color: Colors.black,
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('图片加载失败', style: TextStyle(color: Colors.white70)),
            TextButton(onPressed: _retry, child: const Text('重试')),
          ],
        ),
      ),
    );
  }
}
