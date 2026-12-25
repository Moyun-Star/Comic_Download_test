import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../models/comic_models.dart';
import '../services/library_service.dart';
import '../widgets/comic_widgets.dart';
import 'album_page.dart';
import 'local_library_pages.dart';

/// 收藏夹：从服务器同步 JM 收藏，按分组展示并支持批量下载。
class FavoritesPage extends StatefulWidget {
  final AppState state;

  const FavoritesPage({super.key, required this.state});

  @override
  State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends State<FavoritesPage> {
  // 底部操作栏按钮较多，统一收紧内边距。
  static const ButtonStyle _compactButton = ButtonStyle(
    visualDensity: VisualDensity.compact,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
  final Set<String> _selected = <String>{};
  bool _syncing = false;
  bool _selectionMode = false;
  bool _removing = false;
  bool _moving = false;
  String _syncMessage = '';
  late int _layoutMode;

  /// 本地缓存超过该时长即与服务器对账，保证和网页端一致。
  static const Duration _syncTtl = Duration(minutes: 3);

  /// 灰度矩阵：未下载的漫画整体置灰，已下载的保持高亮。
  static const List<double> _greyMatrix = <double>[
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0, 0, 0, 1, 0, //
  ];

  final LibraryService _library = LibraryService();
  final Set<String> _collapsedFolders = <String>{};
  bool _collapseInitialised = false;
  final Map<String, DownloadedComic> _downloaded = <String, DownloadedComic>{};
  bool _indexReady = false;
  bool _scanningDownloads = false;

  @override
  void initState() {
    super.initState();
    _layoutMode = ComicLayout.normalize(widget.state.config.value.layoutMode);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _autoSync();
      _ensureDownloadedIndex();
    });
  }

  /// 读取本地已下载漫画，用于区分高亮（已下载）与灰色（未下载）。
  Future<void> _ensureDownloadedIndex() async {
    if (_scanningDownloads) return;
    _scanningDownloads = true;
    try {
      final comics = await _library.scan(widget.state.config.value.downloadDir);
      if (!mounted) return;
      setState(() {
        _downloaded
          ..clear()
          ..addEntries(
            comics.map((comic) => MapEntry<String, DownloadedComic>(
                  comic.albumId,
                  comic,
                )),
          );
        _indexReady = true;
      });
    } catch (_) {
      if (mounted) setState(() => _indexReady = true);
    } finally {
      _scanningDownloads = false;
    }
  }

  /// 未下载的漫画灰度显示，点击只提示需要联网。
  bool _notDownloaded(ComicItem item) =>
      _indexReady && !_downloaded.containsKey(item.albumId);

  /// 断网且未下载的漫画才置灰；联网时全部高亮。
  bool _offlineLocked(ComicItem item) =>
      _indexReady && !widget.state.networkOk && _notDownloaded(item);

  /// 断网时点击未下载漫画，提示先联网。
  Future<void> _showOfflineHint(ComicItem item) async {
    await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('该漫画未下载'),
        content: Text(
          '《${item.name}》还没有下载到本地，当前没有网络。\n'
          '请先连接网络后再阅读，或到「已下载」中查看离线漫画。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  /// 进入页面时自动同步：本地有未同步的本地改动或缓存过期就向服务器拉一次。
  Future<void> _autoSync() async {
    if (!mounted || _syncing) return;
    if (widget.state.config.value.username.trim().isEmpty) return;
    final updatedAt = widget.state.favorites.data.updatedAt;
    final fresh =
        updatedAt > 0 &&
        DateTime.now().millisecondsSinceEpoch - updatedAt <
            _syncTtl.inMilliseconds;
    if (fresh && !widget.state.favoritesDirty) return;
    await _sync(silent: true);
  }

  void _setLayoutMode(int mode) {
    setState(() => _layoutMode = ComicLayout.normalize(mode));
    widget.state.config.save(
      widget.state.config.value.copyWith(layoutMode: mode),
    );
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  static String _formatSyncTime(int millis) {
    final time = DateTime.fromMillisecondsSinceEpoch(millis);
    String two(int value) => value.toString().padLeft(2, '0');
    final now = DateTime.now();
    final sameDay =
        now.year == time.year &&
        now.month == time.month &&
        now.day == time.day;
    final hm = '${two(time.hour)}:${two(time.minute)}';
    return sameDay ? hm : '${two(time.month)}-${two(time.day)} $hm';
  }

  Future<void> _sync({bool silent = false}) async {
    if (_syncing) return;
    setState(() {
      _syncing = true;
      _syncMessage = '正在同步收藏夹...';
    });
    try {
      final data = await widget.state.syncFavorites(
        onProgress: (message) {
          if (mounted) setState(() => _syncMessage = message);
        },
      );
      if (!silent) _toast('收藏夹已更新，共 ${data.count} 部');
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _openComic(ComicItem item) async {
    if (_selectionMode) {
      _toggle(item);
      return;
    }
    if (!_indexReady) {
      _ensureDownloadedIndex();
      _toast('正在读取本地漫画，请稍后再试');
      return;
    }
    final local = _downloaded[item.albumId];
    if (local == null) {
      // 未下载且断网：提示先联网（联网时直接在线阅读）。
      if (!widget.state.networkOk) {
        await _showOfflineHint(item);
        return;
      }
    } else if (!widget.state.networkOk) {
      // 已下载且离线：直接读本地文件。
      if (!mounted) return;
      Navigator.of(context)
          .push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  LocalChaptersPage(state: widget.state, comic: local),
            ),
          )
          .then((_) {
            if (!mounted) return;
            setState(() {});
            // 返回后重新扫描，下载完成的漫画立即变为高亮。
            _ensureDownloadedIndex();
          });
      return;
    }
    if (!mounted) return;
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => AlbumPage(
              state: widget.state,
              albumId: item.albumId,
              initialItem: item,
            ),
          ),
        )
        .then((_) {
          if (!mounted) return;
          setState(() {});
          _ensureDownloadedIndex();
        });
  }

  void _toggle(ComicItem item) {
    setState(() {
      if (!_selected.remove(item.albumId)) {
        _selected.add(item.albumId);
      }
    });
  }

  Future<void> _downloadSelected() async {
    if (_selected.isEmpty) return;
    final ids = _selected.toList();
    setState(() {
      _selected.clear();
      _selectionMode = false;
    });
    _toast('已加入下载队列：${ids.length} 部');
    await widget.state.enqueueDownloads(ids);
  }

  Future<void> _removeSelected() async {
    if (_selected.isEmpty || _removing) return;
    if (_blockedByWriteGuard()) return;
    final items = <ComicItem>[];
    for (final folder in widget.state.favorites.data.folders) {
      for (final item in folder.items) {
        if (_selected.contains(item.albumId)) items.add(item);
      }
    }
    if (items.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('取消收藏'),
        content: Text('将从 JM 收藏夹中移除选中的 ${items.length} 部漫画，是否继续？'),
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
    setState(() => _removing = true);
    try {
      final failures = await widget.state.removeFavorites(items);
      if (!mounted) return;
      final removed = items.length - failures.length;
      setState(() {
        _selected.clear();
        _selectionMode = false;
      });
      _toast(
        failures.isEmpty
            ? '已取消收藏 $removed 部'
            : '已取消收藏 $removed 部，失败 ${failures.length} 部\n${failures.join('\n')}',
      );
      // 操作后与服务器对账，保证网页端与本机展示一致。
      await _sync(silent: true);
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }

  /// 取用于选择面板的分组列表，本地为空时向服务器拉取一次。
  Future<List<FavoriteFolder>> _folderChoices() async {
    final local = widget.state.favorites.data.folders
        .where((folder) => folder.name.isNotEmpty)
        .toList();
    if (local.isNotEmpty) return local;
    try {
      return await widget.state.refreshFavoriteFolders();
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
      return local;
    }
  }

  /// 写操作统一入口：未配置账号或离线时直接提示，不进入任何流程。
  bool _blockedByWriteGuard() {
    final reason = widget.state.favoriteWriteBlockedReason;
    if (reason == null) return false;
    _toast(reason);
    return true;
  }

  Future<void> _createFolder() async {
    if (_blockedByWriteGuard()) return;
    final name = await showFavoriteFolderNameDialog(context, title: '新建收藏夹');
    if (name == null) return;
    try {
      await widget.state.createFavoriteFolder(name);
      _toast('已新建收藏夹：$name');
      if (mounted) setState(() {});
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _renameFolder(FavoriteFolder folder) async {
    if (_blockedByWriteGuard()) return;
    final name = await showFavoriteFolderNameDialog(
      context,
      title: '重命名收藏夹',
      initialValue: folder.name,
      confirmLabel: '保存',
    );
    if (name == null || name == folder.name) return;
    try {
      await widget.state.renameFavoriteFolder(folder.folderId, name);
      _toast('已重命名为：$name');
      if (mounted) setState(() {});
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _deleteFolder(FavoriteFolder folder) async {
    if (_blockedByWriteGuard()) return;
    if (folder.count > 0) {
      _toast('「${folder.name}」还有 ${folder.count} 部漫画，请先移动或移除后再删除');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除收藏夹'),
        content: Text('确定删除空收藏夹「${folder.name}」吗？'),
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
    try {
      await widget.state.deleteFavoriteFolder(folder);
      _toast('已删除收藏夹');
      if (mounted) setState(() {});
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  /// 把选中的漫画移动到指定收藏夹（目标选「默认收藏夹」即为移出当前分组）。
  Future<void> _moveSelected() async {
    if (_selected.isEmpty || _moving) return;
    if (_blockedByWriteGuard()) return;
    final folders = await _folderChoices();
    if (!mounted) return;
    final choice = await showFavoriteFolderPicker(
      context,
      title: '移动选中的 ${_selected.length} 部到',
      folders: folders,
    );
    if (choice == null || !mounted) return;
    var targetFolderId = choice;
    if (choice == favoritePickCreate) {
      final name = await showFavoriteFolderNameDialog(context, title: '新建收藏夹');
      if (name == null) return;
      final knownIds = widget.state.favorites.data.folders
          .map((folder) => folder.folderId)
          .toSet();
      try {
        final refreshed = await widget.state.createFavoriteFolder(name);
        final created = refreshed
            .where((folder) => !knownIds.contains(folder.folderId))
            .firstOrNull;
        if (created == null) {
          _toast('收藏夹已创建，但未获取到分组信息，请稍后重试');
          return;
        }
        targetFolderId = created.folderId;
      } catch (e) {
        _toast(e.toString().replaceFirst('Exception: ', ''));
        return;
      }
    }
    final ids = _selected.toList();
    setState(() => _moving = true);
    final failures = <String>[];
    try {
      for (final id in ids) {
        try {
          await widget.state.moveFavoriteToFolder(id, targetFolderId);
        } catch (e) {
          failures.add(
            'JM$id: ${e.toString().replaceFirst('Exception: ', '')}',
          );
        }
      }
    } finally {
      if (mounted) setState(() => _moving = false);
    }
    if (!mounted) return;
    setState(() {
      _selected.clear();
      _selectionMode = false;
    });
    _toast(
      failures.isEmpty
          ? '已移动 ${ids.length} 部'
          : '已移动 ${ids.length - failures.length} 部，失败 ${failures.length} 部\n'
                '${failures.join('\n')}',
    );
    await _sync(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[
        widget.state,
        widget.state.favorites,
        widget.state.config,
        widget.state.downloads,
      ]),
      builder: (context, _) {
        final data = widget.state.favorites.data;
        final allIds = <String>[
          for (final folder in data.folders)
            for (final item in folder.items) item.albumId,
        ];
        final allSelected =
            allIds.isNotEmpty && _selected.length == allIds.length;
        // 未配置账号或离线时只允许浏览，禁止任何收藏夹改动。
        final blocked = widget.state.favoriteWriteBlockedReason;
        return Scaffold(
          appBar: AppBar(
            title: const Text('收藏夹'),
            actions: [
              ComicLayoutButton(mode: _layoutMode, onChanged: _setLayoutMode),
              IconButton(
                tooltip: blocked ?? '新建收藏夹',
                onPressed: _syncing || blocked != null ? null : _createFolder,
                icon: const Icon(Icons.create_new_folder_outlined),
              ),
              IconButton(
                tooltip: '同步收藏夹',
                onPressed: _syncing ? null : _sync,
                icon: _syncing
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync),
              ),
            ],
          ),
          body: Column(
            children: [
              if (blocked != null)
                Container(
                  width: double.infinity,
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.lock_outline,
                        size: 16,
                        color: Theme.of(context).colorScheme.outline,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '$blocked（当前仅可浏览）',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Row(
                  children: [
                    TextButton.icon(
                      onPressed: allIds.isEmpty
                          ? null
                          : () {
                              setState(() {
                                _selectionMode = !_selectionMode;
                                if (!_selectionMode) _selected.clear();
                              });
                            },
                      icon: Icon(
                        _selectionMode ? Icons.close : Icons.checklist,
                      ),
                      label: Text(_selectionMode ? '取消' : '选择'),
                    ),
                    if (_selectionMode) ...[
                      TextButton(
                        onPressed: () {
                          setState(() {
                            if (allSelected) {
                              _selected.clear();
                            } else {
                              _selected
                                ..clear()
                                ..addAll(allIds);
                            }
                          });
                        },
                        child: Text(allSelected ? '反选' : '全选'),
                      ),
                      Text(
                        '已选 ${_selected.length} 部',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                    const Spacer(),
                    if (data.count > 0)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '共 ${data.count} 部',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          if (data.updatedAt > 0)
                            Text(
                              '同步于 ${_formatSyncTime(data.updatedAt)}',
                              style: TextStyle(
                                fontSize: 10,
                                color: Theme.of(context).colorScheme.outline,
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
              if (_syncing) ...[
                const LinearProgressIndicator(),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _syncMessage,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
              ],
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () => _sync(silent: true),
                  child: _buildBody(data),
                ),
              ),
              if (_selectionMode)
                SafeArea(
                  child: Container(
                    color: Theme.of(context).colorScheme.surfaceContainer,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Expanded(child: Text('已选 ${_selected.length} 部')),
                        TextButton(
                          style: _compactButton,
                          onPressed: _selected.isEmpty || _moving || blocked != null
                              ? null
                              : _moveSelected,
                          child: _moving
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Text('移动到'),
                        ),
                        TextButton(
                          style: _compactButton,
                          onPressed: _selected.isEmpty || _removing || blocked != null
                              ? null
                              : _removeSelected,
                          child: _removing
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Text('取消收藏'),
                        ),
                        const SizedBox(width: 4),
                        FilledButton.icon(
                          style: _compactButton,
                          onPressed: _selected.isEmpty
                              ? null
                              : _downloadSelected,
                          icon: const Icon(Icons.download),
                          label: const Text('下载'),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  /// 让空状态也可下拉刷新。
  Widget _scrollable(Widget child) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: child,
        ),
      ),
    );
  }

  Widget _buildBody(FavoriteData data) {
    if (data.folders.isEmpty) {
      return _scrollable(
        MessagePanel(
          icon: Icons.star_border,
          message:
              '还没有收藏数据\n'
              '下拉或点击右上角同步按钮，登录后从服务器拉取 JM 收藏夹',
          actionLabel: _syncing ? null : '更新收藏夹',
          onAction: _syncing ? null : _sync,
        ),
      );
    }
    final visibleFolders = data.folders
        .where(
          (folder) =>
              folder.items.isNotEmpty ||
              (folder.folderId != '0' && folder.name.isNotEmpty),
        )
        .toList();
    if (visibleFolders.isEmpty) {
      return _scrollable(
        const MessagePanel(
          icon: Icons.inbox_outlined,
          message: '收藏夹暂无漫画',
        ),
      );
    }
    // 首次展示时只展开第一个收藏夹，其余折叠。
    if (!_collapseInitialised) {
      _collapseInitialised = true;
      _collapsedFolders.addAll(
        visibleFolders.skip(1).map((folder) => folder.folderId),
      );
    }
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      itemCount: visibleFolders.length,
      itemBuilder: (_, index) => _buildFolder(visibleFolders[index]),
    );
  }

  Widget _buildFolder(FavoriteFolder folder) {
    final theme = Theme.of(context);
    final name = folder.name.isEmpty ? '默认收藏夹' : folder.name;
    final editable =
        folder.folderId != '0' &&
        folder.name.isNotEmpty &&
        widget.state.favoriteWriteBlockedReason == null;
    final collapsed = _collapsedFolders.contains(folder.folderId);
    void toggleCollapse() {
      setState(() {
        if (!_collapsedFolders.remove(folder.folderId)) {
          _collapsedFolders.add(folder.folderId);
        }
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: toggleCollapse,
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
            child: Row(
              children: [
                Icon(
                  collapsed ? Icons.chevron_right : Icons.expand_more,
                  size: 18,
                  color: theme.colorScheme.outline,
                ),
                const SizedBox(width: 2),
                Icon(
                  collapsed ? Icons.folder_outlined : Icons.folder_open_outlined,
                  size: 16,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${folder.count} 部',
                  style: TextStyle(
                    fontSize: 11,
                    color: theme.colorScheme.outline,
                  ),
                ),
                // 固定宽度的尾部槽位，保证「三个点」始终贴最右侧。
                SizedBox(
                  width: 36,
                  height: 32,
                  child: editable
                      ? Align(
                          alignment: Alignment.centerRight,
                          child: PopupMenuButton<String>(
                            tooltip: '收藏夹操作',
                            icon: const Icon(Icons.more_horiz, size: 18),
                            padding: EdgeInsets.zero,
                            onSelected: (value) {
                              if (value == 'rename') {
                                _renameFolder(folder);
                              } else if (value == 'delete') {
                                _deleteFolder(folder);
                              }
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem<String>(
                                value: 'rename',
                                child: Text('重命名'),
                              ),
                              PopupMenuItem<String>(
                                value: 'delete',
                                child: Text('删除'),
                              ),
                            ],
                          ),
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
        if (collapsed)
          const SizedBox.shrink()
        else ...[
          if (folder.items.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Text(
                '空收藏夹，可在其他分组选择漫画后「移动到」这里',
                style: TextStyle(
                  fontSize: 12,
                  color: theme.colorScheme.outline,
                ),
              ),
            ),
          if (ComicLayout.isList(_layoutMode))
            ...folder.items.map(_buildListTile)
          else
            LayoutBuilder(
              builder: (context, constraints) {
                const spacing = 10.0;
                final columns = ComicLayout.columns(
                  _layoutMode,
                  constraints.maxWidth,
                );
                final width =
                    (constraints.maxWidth - spacing * (columns - 1)) / columns;
                return Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: [
                    for (final item in folder.items)
                      SizedBox(
                        width: width,
                        height: width / ComicLayout.aspectRatio(_layoutMode),
                        child: _buildGridCard(item),
                      ),
                  ],
                );
              },
            ),
        ],
        const SizedBox(height: 6),
      ],
    );
  }

  /// 卡片形态的选择标记：尺寸随大/中/小卡片同步变化，统一半透明底让勾选状态清晰可见。
  Widget _selectionMark(bool selected, ComicItem item) {
    final double size = switch (ComicLayout.normalize(_layoutMode)) {
      ComicLayout.large => 28,
      ComicLayout.small => 18,
      _ => 23,
    };
    return Semantics(
      label: '选择',
      checked: selected,
      button: true,
      child: GestureDetector(
        onTap: () => _toggle(item),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: selected
                ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.85)
                : Colors.black.withValues(alpha: 0.45),
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.9),
              width: size / 14,
            ),
          ),
          child: selected
              ? Icon(Icons.check, size: size * 0.7, color: Colors.white)
              : null,
        ),
      ),
    );
  }

  Widget _buildGridCard(ComicItem item) {
    final selected = _selected.contains(item.albumId);
    final downloaded = _downloaded.containsKey(item.albumId);
    final locked = _offlineLocked(item);
    final tile = Stack(
      fit: StackFit.expand,
      children: [
        ComicCard(
          client: widget.state.client,
          item: item,
          layoutMode: _layoutMode,
          onTap: () => _openComic(item),
        ),
        if (_indexReady)
          Positioned(
            left: 4,
            top: 4,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: downloaded
                    ? Theme.of(context).colorScheme.primary
                    : Colors.black54,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                downloaded ? '已下载' : '未下载',
                style: const TextStyle(fontSize: 10, color: Colors.white),
              ),
            ),
          ),
        if (_selectionMode)
          Positioned(
            top: 4,
            right: 4,
            child: _selectionMark(selected, item),
          ),
      ],
    );
    if (!locked) return tile;
    // 未下载：整张卡片（含徽标与勾选）灰度 + 降低不透明度。
    return Opacity(
      opacity: 0.55,
      child: ColorFiltered(
        colorFilter: const ColorFilter.matrix(_greyMatrix),
        child: tile,
      ),
    );
  }

  Widget _buildListTile(ComicItem item) {
    final selected = _selected.contains(item.albumId);
    final theme = Theme.of(context);
    final downloaded = _downloaded.containsKey(item.albumId);
    final locked = _offlineLocked(item);
    final card = Card(
      clipBehavior: Clip.antiAlias,
      color: selected ? theme.colorScheme.primaryContainer : null,
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: () => _openComic(item),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              SizedBox(
                width: 64,
                height: 96,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: ComicImage(
                    client: widget.state.client,
                    url: item.coverUrl,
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
                      item.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'ID: ${item.albumId}'
                      '${item.author.isEmpty ? '' : '\n${item.author}'}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                    if (!downloaded)
                      Text(
                        locked ? '未下载 · 断网不可阅读' : '未下载 · 点击在线阅读',
                        style: TextStyle(
                          fontSize: 11,
                          color: theme.colorScheme.outline,
                        ),
                      ),
                  ],
                ),
              ),
              if (_selectionMode)
                Checkbox(
                  value: selected,
                  onChanged: (_) => _toggle(item),
                )
              else
                const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
    if (!locked) return card;
    // 未下载：整行灰度并降低不透明度，和已下载行形成明显对比。
    return Opacity(
      opacity: 0.55,
      child: ColorFiltered(
        colorFilter: const ColorFilter.matrix(_greyMatrix),
        child: card,
      ),
    );
  }
}
