import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../services/history_store.dart';
import '../services/library_service.dart';
import '../widgets/comic_widgets.dart';
import 'album_page.dart';
import 'local_library_pages.dart';

class HistoryPage extends StatefulWidget {
  final AppState state;

  const HistoryPage({super.key, required this.state});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  final Set<String> _selected = <String>{};
  final LibraryService _library = LibraryService();
  List<DownloadedComic> _localComics = <DownloadedComic>[];
  bool _selectionMode = false;

  @override
  void initState() {
    super.initState();
    _loadLocal();
  }

  Future<void> _loadLocal() async {
    final comics = await _library.scan(widget.state.config.value.downloadDir);
    if (mounted) setState(() => _localComics = comics);
  }

  void _open(HistoryItem item) {
    DownloadedComic? local;
    for (final comic in _localComics) {
      if (comic.albumId == item.albumId || comic.name == item.albumName) {
        local = comic;
        break;
      }
    }
    if (local != null) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => LocalChaptersPage(
            state: widget.state,
            comic: local!,
            initialChapterIndex: item.chapterIndex,
            initialPageIndex: item.pageIndex,
          ),
        ),
      );
    } else {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AlbumPage(
            state: widget.state,
            albumId: item.albumId,
            initialChapterIndex: item.chapterIndex,
            initialPageIndex: item.pageIndex,
            autoOpenReader: true,
          ),
        ),
      );
    }
  }

  Future<void> _deleteSelected() async {
    if (_selected.isEmpty) return;
    final confirmed = await _confirm(
      '删除选中的 ${_selected.length} 条阅读记录？\n不会删除已下载漫画。',
    );
    if (confirmed != true) return;
    for (final id in _selected.toList()) {
      await widget.state.history.remove(id);
    }
    if (!mounted) return;
    setState(() {
      _selected.clear();
      _selectionMode = false;
    });
  }

  Future<void> _clearAll() async {
    final confirmed = await _confirm('确认清除全部阅读记录？\n不会删除已下载漫画。');
    if (confirmed == true) {
      await widget.state.history.clear();
      if (mounted) setState(() => _selectionMode = false);
    }
  }

  Future<bool?> _confirm(String message) => showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('清除阅读记录'),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('确认'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.state.history,
      builder: (context, _) {
        final items = widget.state.history.items;
        final theme = Theme.of(context);
        // 顶栏文字按钮需跟随 AppBar 前景色，默认的主色在主题底色上会发灰。
        final barForeground =
            theme.appBarTheme.foregroundColor ?? theme.colorScheme.onSurface;
        final barButtonStyle = TextButton.styleFrom(
          foregroundColor: barForeground,
          disabledForegroundColor: barForeground.withValues(alpha: 0.38),
        );
        return Scaffold(
          appBar: AppBar(
            title: const Text('阅读历史'),
            actions: [
              TextButton(
                style: barButtonStyle,
                onPressed: items.isEmpty
                    ? null
                    : () {
                        setState(() {
                          _selectionMode = !_selectionMode;
                          if (!_selectionMode) _selected.clear();
                        });
                      },
                child: Text(_selectionMode ? '取消' : '选择'),
              ),
              if (_selectionMode)
                TextButton(
                  style: barButtonStyle,
                  onPressed: () {
                    setState(() {
                      if (_selected.length == items.length) {
                        _selected.clear();
                      } else {
                        _selected
                          ..clear()
                          ..addAll(items.map((item) => item.albumId));
                      }
                    });
                  },
                  child: Text(_selected.length == items.length ? '反选' : '全选'),
                ),
              IconButton(
                tooltip: '清除阅读记录',
                onPressed: items.isEmpty ? null : _clearAll,
                icon: const Icon(Icons.delete_sweep_outlined),
              ),
            ],
          ),
          body: items.isEmpty
              ? const MessagePanel(icon: Icons.history, message: '暂无阅读历史')
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: items.length,
                  // 卡片默认无外边距，用间隔把相邻记录区分开。
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, index) => _buildHistoryCard(items[index]),
                ),
          bottomNavigationBar: _selectionMode
              ? SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '当前已选中${_selected.length}/${items.length}本漫画',
                          ),
                        ),
                        FilledButton(
                          onPressed: _selected.isEmpty ? null : _deleteSelected,
                          child: const Text('删除'),
                        ),
                      ],
                    ),
                  ),
                )
              : null,
        );
      },
    );
  }

  Widget _buildHistoryCard(HistoryItem item) {
    final selected = _selected.contains(item.albumId);
    final time = DateTime.fromMillisecondsSinceEpoch(item.readAt);
    String two(int value) => value.toString().padLeft(2, '0');
    return Card(
      color: selected ? Theme.of(context).colorScheme.primaryContainer : null,
      child: ListTile(
        contentPadding: const EdgeInsets.all(8),
        leading: SizedBox(
          width: 58,
          height: 82,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: item.coverUrl.isEmpty
                ? const ColoredBox(color: Colors.grey, child: Icon(Icons.book))
                : ComicImage(client: widget.state.client, url: item.coverUrl),
          ),
        ),
        title: Text(
          item.albumName,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${item.chapterTitle} · 第${item.pageIndex + 1}页\n'
          '${time.year}-${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}',
        ),
        trailing: _selectionMode
            ? Checkbox(
                value: selected,
                onChanged: (_) => setState(() {
                  selected
                      ? _selected.remove(item.albumId)
                      : _selected.add(item.albumId);
                }),
              )
            : const Icon(Icons.chevron_right),
        onTap: () {
          if (_selectionMode) {
            setState(() {
              selected
                  ? _selected.remove(item.albumId)
                  : _selected.add(item.albumId);
            });
          } else {
            _open(item);
          }
        },
      ),
    );
  }
}
