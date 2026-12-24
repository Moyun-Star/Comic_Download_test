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

  Future<void> _toggleFavorite(AlbumDetail album, bool inFavorites) async {
    if (_favoriting) return;
    if (inFavorites) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('取消收藏'),
          content: Text('将从 JM 收藏夹中移除《${album.name}》，是否继续？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('移除'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    setState(() => _favoriting = true);
    try {
      await widget.state.setFavorite(
        _favoriteItem(album),
        favorite: !inFavorites,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(inFavorites ? '已取消收藏' : '已加入收藏夹')),
        );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
    } finally {
      if (mounted) setState(() => _favoriting = false);
    }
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
            animation: widget.state.favorites,
            builder: (context, _) {
              final current = _album;
              final inFavorites =
                  current != null &&
                  widget.state.favorites.contains(current.albumId);
              return IconButton(
                tooltip: inFavorites ? '取消收藏' : '收藏',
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
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 132,
                    height: 184,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: ComicImage(
                        client: widget.state.client,
                        url: coverUrl,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          album.name,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text('ID: ${album.albumId}'),
                        if (album.author.isNotEmpty)
                          AuthorLink(
                            author: album.author,
                            onSearch: (author) => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => AuthorWorksPage(
                                  state: widget.state,
                                  author: author,
                                ),
                              ),
                            ),
                          ),
                        Text('章节: ${album.episodes.length}'),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: widget.state.downloads.isDownloading
                              ? null
                              : () {
                                  widget.state.downloads.start(album.albumId);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('已加入下载，可在主页查看进度'),
                                    ),
                                  );
                                },
                          icon: const Icon(Icons.download),
                          label: const Text('下载整本'),
                        ),
                        if (history != null)
                          TextButton.icon(
                            onPressed: () => _openReader(
                              history.chapterIndex,
                              history.pageIndex,
                            ),
                            icon: const Icon(Icons.history),
                            label: Text(
                              '继续 ${history.chapterTitle} · 第${history.pageIndex + 1}页',
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (widget.state.downloads.comicId == album.albumId &&
                  widget.state.downloads.phase != '空闲') ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(value: widget.state.downloads.progress),
                Text(widget.state.downloads.phase),
              ],
              if (album.tags.isNotEmpty) ...[
                const SizedBox(height: 16),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: album.tags
                      .map(
                        (tag) => ActionChip(
                          label: Text(tag),
                          onPressed: () => _openTagSearch(tag),
                        ),
                      )
                      .toList(),
                ),
              ],
              if (album.description.isNotEmpty) ...[
                const SizedBox(height: 20),
                const Text(
                  '简介',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                ExpandableText(album.description, maxLines: 5),
              ],
              const SizedBox(height: 20),
              Text(
                '章节列表（${album.episodes.length}）',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (groupCount > 1) ...[
                const SizedBox(height: 8),
                ChapterGroupBar(
                  total: chapterCount,
                  currentIndex: currentChapterIndex,
                  selectedGroup: selectedGroup,
                  onSelected: (group) =>
                      setState(() => _selectedGroup = group),
                ),
              ],
              const SizedBox(height: 6),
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
          );
        },
      ),
    );
  }
}
