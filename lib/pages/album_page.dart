import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../models/comic_models.dart';
import '../widgets/chapter_group_bar.dart';
import '../widgets/comic_widgets.dart';
import 'author_works_page.dart';
import 'online_reader_page.dart';
import 'tag_works_page.dart';

class AlbumPage extends StatefulWidget {
  final AppState state;
  final String albumId;
  final ComicItem? initialItem;
  final int initialChapterIndex;
  final int initialPageIndex;
  final bool autoOpenReader;

  const AlbumPage({
    super.key,
    required this.state,
    required this.albumId,
    this.initialItem,
    this.initialChapterIndex = 0,
    this.initialPageIndex = 0,
    this.autoOpenReader = false,
  });

  @override
  State<AlbumPage> createState() => _AlbumPageState();
}

class _AlbumPageState extends State<AlbumPage> {
  AlbumDetail? _album;
  bool _loading = true;
  bool _readerOpened = false;
  bool _favoriting = false;
  int? _selectedGroup;
  int _detailTab = 0;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final album = await widget.state.client.getAlbumDetail(widget.albumId);
      if (!mounted) return;
      setState(() => _album = album);
      if (widget.autoOpenReader && !_readerOpened) {
        _readerOpened = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _openReader(widget.initialChapterIndex, widget.initialPageIndex);
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openReader(int chapterIndex, [int pageIndex = 0]) {
    final album = _album;
    if (album == null || album.episodes.isEmpty) return;
    final safeIndex = chapterIndex.clamp(0, album.episodes.length - 1);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OnlineReaderPage(
          state: widget.state,
          album: album,
          initialChapterIndex: safeIndex,
          initialPageIndex: pageIndex,
        ),
      ),
    );
  }

  ComicItem _favoriteItem(AlbumDetail album) => ComicItem(
        albumId: album.albumId,
        name: album.name,
        author: album.author,
        tags: album.tags,
        coverUrl: widget.state.client.getAlbumCoverUrl(album.albumId),
      );

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _runFavoriteAction(Future<void> Function() action, String done) async {
    setState(() => _favoriting = true);
    try {
      await action();
      _toast(done);
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _favoriting = false);
    }
  }

  /// 收藏按钮：未收藏时选择目标收藏夹，已收藏时可移除或移动到其他收藏夹。
  Future<void> _toggleFavorite(AlbumDetail album, bool inFavorites) async {
    if (_favoriting) return;
    // 未配置账号或离线时不允许改动收藏夹，只提示原因。
    final blocked = widget.state.favoriteWriteBlockedReason;
    if (blocked != null) {
      _toast(blocked);
      return;
    }
    final currentFolderId = widget.state.favorites.folderIdOf(album.albumId);
    var folders = widget.state.favorites.data.folders
        .where((folder) => folder.name.isNotEmpty)
        .toList();
    if (folders.isEmpty) {
      // 本地还没有分组信息时先向服务器拉一次，失败则只提供默认收藏夹。
      setState(() => _favoriting = true);
      try {
        folders = await widget.state.refreshFavoriteFolders();
      } catch (_) {
        folders = const <FavoriteFolder>[];
      } finally {
        if (mounted) setState(() => _favoriting = false);
      }
      if (!mounted) return;
    }
    final choice = await showFavoriteFolderPicker(
      context,
      title: inFavorites ? '已收藏《${album.name}》' : '收藏《${album.name}》到',
      folders: folders,
      currentFolderId: inFavorites ? (currentFolderId ?? '0') : null,
      allowRemove: inFavorites,
      createLabel: inFavorites ? '新建收藏夹并移入' : '新建收藏夹',
    );
    if (choice == null || !mounted) return;
    if (choice == favoritePickRemove) {
      await _runFavoriteAction(
        () => widget.state.setFavorite(_favoriteItem(album), favorite: false),
        '已取消收藏',
      );
      return;
    }
    var targetFolderId = choice;
    if (choice == favoritePickCreate) {
      final name = await showFavoriteFolderNameDialog(context, title: '新建收藏夹');
      if (name == null || !mounted) return;
      final knownIds = widget.state.favorites.data.folders
          .map((folder) => folder.folderId)
          .toSet();
      setState(() => _favoriting = true);
      try {
        final refreshed = await widget.state.createFavoriteFolder(name);
        final created = refreshed
            .where((folder) => !knownIds.contains(folder.folderId))
            .firstOrNull;
        if (created == null) {
          targetFolderId = '0';
          _toast('收藏夹已创建，未获取到分组信息，已放入默认收藏夹');
        } else {
          targetFolderId = created.folderId;
        }
      } catch (e) {
        _toast(e.toString().replaceFirst('Exception: ', ''));
        return;
      } finally {
        if (mounted) setState(() => _favoriting = false);
      }
      if (!mounted) return;
    }
    await _runFavoriteAction(
      () => widget.state.favoriteToFolder(_favoriteItem(album), targetFolderId),
      inFavorites ? '已移动到目标收藏夹' : '已加入收藏夹',
    );
  }

  Future<void> _showInfo(AlbumDetail album) {
    return showComicInfoDialog(
      context: context,
      name: album.name,
      author: album.author,
      id: album.albumId,
      details: '章节: ${album.episodes.length}',
      tags: album.tags,
      description: album.description,
      cover: ComicImage(
        client: widget.state.client,
        url: widget.state.client.getAlbumCoverUrl(album.albumId),
      ),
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
    final album = _album;
    return Scaffold(
      appBar: AppBar(
        title: Text(album?.name ?? '漫画详情'),
        actions: [
          AnimatedBuilder(
            animation: Listenable.merge(<Listenable>[
              widget.state,
              widget.state.favorites,
            ]),
            builder: (context, _) {
              final current = _album;
              final inFavorites =
                  current != null &&
                  widget.state.favorites.contains(current.albumId);
              final blocked = widget.state.favoriteWriteBlockedReason;
              return IconButton(
                tooltip: blocked ?? (inFavorites ? '取消收藏' : '收藏'),
                onPressed: current == null || _favoriting
                    ? null
                    : () => _toggleFavorite(current, inFavorites),
                icon: Icon(inFavorites ? Icons.star : Icons.star_border),
              );
            },
          ),
          IconButton(
            tooltip: '漫画信息',
            onPressed: album == null ? null : () => _showInfo(album),
            icon: const Icon(Icons.info_outline),
          ),
          IconButton(
            tooltip: '刷新',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: widget.state,
        builder: (context, _) {
          if (_loading && album == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (_error.isNotEmpty && album == null) {
            return MessagePanel(
              icon: Icons.cloud_off,
              message: _error,
              actionLabel: '重试',
              onAction: _load,
            );
          }
          if (album == null) return const SizedBox.shrink();
          final coverUrl = widget.initialItem?.coverUrl.isNotEmpty == true
              ? widget.initialItem!.coverUrl
              : widget.state.client.getAlbumCoverUrl(album.albumId);
          final history = widget.state.history.items
              .where((item) => item.albumId == album.albumId)
              .firstOrNull;
          // 章节按位置每 20 章分组（与章节号码无关）。
          const groupSize = 20;
          final chapterCount = album.episodes.length;
          final groupCount = (chapterCount + groupSize - 1) ~/ groupSize;
          final currentChapterIndex =
              history != null &&
                  history.chapterIndex >= 0 &&
                  history.chapterIndex < chapterCount
              ? history.chapterIndex
              : null;
          final currentGroup = currentChapterIndex == null
              ? null
              : currentChapterIndex ~/ groupSize;
          final selectedGroup = groupCount == 0
              ? 0
              : (_selectedGroup ?? currentGroup ?? 0)
                    .clamp(0, groupCount - 1)
                    .toInt();
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // 封面、名称、作者、编号、简介、标签收进同一张信息卡，排版更紧凑统一。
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
                              child: ComicImage(
                                client: widget.state.client,
                                url: coverUrl,
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  album.name,
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                    height: 1.3,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                if (album.author.isNotEmpty)
                                  AuthorLink(
                                    author: album.author,
                                    onSearch: (author) =>
                                        Navigator.of(context).push(
                                          MaterialPageRoute<void>(
                                            builder: (_) => AuthorWorksPage(
                                              state: widget.state,
                                              author: author,
                                            ),
                                          ),
                                        ),
                                  ),
                                Text(
                                  '编号: ${album.albumId}',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                Text(
                                  '共 ${album.episodes.length} 章',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                const SizedBox(height: 10),
                                FilledButton.tonalIcon(
                                  onPressed:
                                      widget.state.downloads.isDownloading
                                      ? null
                                      : () {
                                          widget.state.downloads.start(
                                            album.albumId,
                                          );
                                          ScaffoldMessenger.of(
                                            context,
                                          ).showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                '已加入下载，可在主页查看进度',
                                              ),
                                            ),
                                          );
                                        },
                                  icon: const Icon(Icons.download, size: 18),
                                  label: const Text('下载整本'),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (widget.state.downloads.comicId == album.albumId &&
                          widget.state.downloads.phase != '空闲') ...[
                        const SizedBox(height: 12),
                        LinearProgressIndicator(
                          value: widget.state.downloads.progress,
                        ),
                        Text(
                          widget.state.downloads.phase,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                      if (album.tags.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: album.tags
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
                      if (album.description.isNotEmpty) ...[
                        const Divider(height: 22),
                        const Text(
                          '简介',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 6),
                        ExpandableText(album.description, maxLines: 5),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              // 章节列表与评论是两套独立功能，用分段按钮切换。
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
                  albumId: album.albumId,
                )
              else ...[
                if (groupCount > 1) ...[
                  ChapterGroupBar(
                    total: chapterCount,
                    currentIndex: currentChapterIndex,
                    selectedGroup: selectedGroup,
                    onSelected: (group) =>
                        setState(() => _selectedGroup = group),
                  ),
                  const SizedBox(height: 8),
                ],
                ...album.episodes.asMap().entries
                    .where(
                      (entry) =>
                          entry.key >= selectedGroup * groupSize &&
                          entry.key < (selectedGroup + 1) * groupSize,
                    )
                    .map((entry) {
                  final index = entry.key;
                  final episode = entry.value;
                  final isLastRead = history?.chapterIndex == index;
                  return Card(
                    margin: const EdgeInsets.symmetric(vertical: 3),
                    color: isLastRead
                        ? Theme.of(context).colorScheme.primaryContainer
                        : null,
                    child: ListTile(
                      leading: CircleAvatar(
                        child: Text(
                          episode.index,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      title: Text(
                        episode.title.isEmpty
                            ? '第 ${episode.index} 话'
                            : episode.title,
                      ),
                      subtitle: Text('章节 ID: ${episode.photoId}'),
                      trailing: const Icon(Icons.menu_book_outlined),
                      onTap: () => _openReader(index),
                    ),
                  );
                }),
              ],
              // 给右下角固定的阅读按钮留出空间。
              const SizedBox(height: 88),
            ],
          );
        },
      ),
      // 阅读按钮固定在右下角，切换章节/评论时位置不变。
      floatingActionButton: AnimatedBuilder(
        animation: widget.state,
        builder: (context, _) {
          final current = _album;
          if (current == null || current.episodes.isEmpty) {
            return const SizedBox.shrink();
          }
          final history = widget.state.history.items
              .where((item) => item.albumId == current.albumId)
              .firstOrNull;
          return FloatingActionButton.extended(
            onPressed: () => history == null
                ? _openReader(0)
                : _openReader(history.chapterIndex, history.pageIndex),
            icon: Icon(
              history == null ? Icons.play_arrow : Icons.play_circle_outline,
            ),
            label: Text(history == null ? '开始阅读' : '继续阅读'),
          );
        },
      ),
    );
  }
}
