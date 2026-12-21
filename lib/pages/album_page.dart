import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../models/comic_models.dart';
import '../widgets/comic_widgets.dart';
import 'author_works_page.dart';
import 'online_reader_page.dart';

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
    );
  }

  @override
  Widget build(BuildContext context) {
    final album = _album;
    return Scaffold(
      appBar: AppBar(
        title: Text(album?.name ?? '漫画详情'),
        actions: [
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
                      .map((tag) => Chip(label: Text(tag)))
                      .toList(),
                ),
              ],
              if (album.description.isNotEmpty) ...[
                const SizedBox(height: 16),
                const Text('简介', style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                SelectableText(album.description),
              ],
              const SizedBox(height: 20),
              Text(
                '章节列表（${album.episodes.length}）',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              ...album.episodes.asMap().entries.map((entry) {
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
