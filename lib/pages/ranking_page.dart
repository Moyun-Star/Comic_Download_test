import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../models/comic_models.dart';
import '../widgets/comic_widgets.dart';
import 'album_page.dart';

class RankingPage extends StatefulWidget {
  final AppState state;

  const RankingPage({super.key, required this.state});

  @override
  State<RankingPage> createState() => _RankingPageState();
}

class _RankingPageState extends State<RankingPage> {
  String _type = 'mv_t';
  int _page = 1;
  int _generation = 0;
  bool _loading = false;
  String _error = '';
  List<ComicItem> _items = <ComicItem>[];
  final Map<int, List<String>> _idsByPage = <int, List<String>>{};
  final ScrollController _scrollController = ScrollController();
  bool _hasNext = false;
  late int _layoutMode;

  /// 接口返回的 total 与实际条数经常不一致（日榜声明 83 部但两页共 108 部），
  /// 这里用真实去重条数校正后再展示。
  int _realTotal = 0;
  int _pageStart = 1;
  int _pageEnd = 0;
  int _pageSize = 80;

  int get _pageCount => _realTotal <= 0
      ? 1
      : ((_realTotal + _pageSize - 1) ~/ _pageSize).clamp(1, 9999);

  @override
  void initState() {
    super.initState();
    _layoutMode = ComicLayout.normalize(widget.state.config.value.layoutMode);
    _load();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final result = await widget.state.client.getRanking(_type, page: _page);
      if (!mounted || generation != _generation) return;
      _idsByPage.removeWhere((page, _) => page > _page);
      final knownIds = <String>{};
      for (var page = 1; page < _page; page++) {
        knownIds.addAll(_idsByPage[page] ?? const <String>[]);
      }
      final currentIds = result.items.map((item) => item.albumId).toList();
      final added = currentIds.where((id) => !knownIds.contains(id)).toSet();
      // 只展示本页新增的条目：接口末页会重复上一页内容，去重后条数才与总数一致。
      final addedItems = result.items
          .where((item) => added.contains(item.albumId))
          .toList();
      _idsByPage[_page] = addedItems.map((item) => item.albumId).toList();
      final previousCount = knownIds.length;
      knownIds.addAll(added);
      final uniqueCount = knownIds.length;
      final apiTotal = result.total;
      final realTotal = previousCount == 0
          ? (apiTotal > uniqueCount ? apiTotal : uniqueCount)
          : (uniqueCount > _realTotal ? uniqueCount : _realTotal);
      setState(() {
        _items = addedItems;
        _realTotal = realTotal;
        _pageStart = previousCount + 1;
        _pageEnd = uniqueCount;
        _pageSize = result.items.length > _pageSize
            ? result.items.length
            : _pageSize;
        _hasNext = addedItems.isNotEmpty && uniqueCount < apiTotal;
      });
      // 小榜单（接口 total 只有一两页）先探一次下一页，得到真实总数，
      // 避免第 1 页显示“共 83 部”而实际有 108 部。
      if (_page == 1 && _hasNext && apiTotal <= _pageSize * 2) {
        _probeRealTotal(result, generation);
      }
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _probeRealTotal(ComicPageResult first, int generation) async {
    try {
      final second = await widget.state.client.getRanking(_type, page: 2);
      if (!mounted || generation != _generation) return;
      final firstIds = first.items.map((item) => item.albumId).toSet();
      final extra = second.items
          .where((item) => !firstIds.contains(item.albumId))
          .toList();
      if (extra.isEmpty) return;
      setState(() {
        _realTotal = firstIds.length + extra.length;
      });
    } catch (_) {
      // 探测失败时保留接口给出的总数，不影响正常翻页。
    }
  }

  void _changePage(int page) {
    if (page < 1 || _loading || (page > _page && !_hasNext)) return;
    setState(() => _page = page);
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    _load();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _open(ComicItem item) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AlbumPage(
          state: widget.state,
          albumId: item.albumId,
          initialItem: item,
        ),
      ),
    );
  }

  void _setLayoutMode(int mode) {
    setState(() => _layoutMode = ComicLayout.normalize(mode));
    widget.state.config.save(
      widget.state.config.value.copyWith(layoutMode: mode),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'mv_t', label: Text('日榜')),
                    ButtonSegment(value: 'mv_w', label: Text('周榜')),
                    ButtonSegment(value: 'mv_m', label: Text('月榜')),
                  ],
                  selected: {_type},
                  showSelectedIcon: false,
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    padding: WidgetStatePropertyAll<EdgeInsets>(
                      EdgeInsets.symmetric(horizontal: 8),
                    ),
                    textStyle: WidgetStatePropertyAll<TextStyle>(
                      TextStyle(fontSize: 13),
                    ),
                  ),
                  onSelectionChanged: (selection) {
                    setState(() {
                      _type = selection.first;
                      _page = 1;
                      _hasNext = false;
                      _realTotal = 0;
                      _pageStart = 1;
                      _pageEnd = 0;
                      _idsByPage.clear();
                    });
                    _load();
                  },
                ),
              ),
              ComicLayoutButton(mode: _layoutMode, onChanged: _setLayoutMode),
              IconButton(
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.refresh),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ),
        if (_loading) const LinearProgressIndicator(),
        Expanded(child: _buildBody()),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              OutlinedButton.icon(
                onPressed: _page > 1 && !_loading
                    ? () => _changePage(_page - 1)
                    : null,
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  textStyle: const TextStyle(fontSize: 12),
                ),
                icon: const Icon(Icons.chevron_left, size: 18),
                label: const Text('上一页'),
              ),
              // 中间显示页码与当前页的条目区间，总数用去重后的真实条数。
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '第 $_page/$_pageCount 页',
                    style: const TextStyle(fontSize: 12),
                  ),
                  Text(
                    _pageEnd <= 0
                        ? '共 0 部'
                        : '第$_pageStart~$_pageEnd部 · 共${_realTotal > 0 ? _realTotal : _pageEnd}部',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(fontSize: 11),
                  ),
                ],
              ),
              OutlinedButton.icon(
                onPressed: !_loading && _hasNext && _items.isNotEmpty
                    ? () => _changePage(_page + 1)
                    : null,
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  textStyle: const TextStyle(fontSize: 12),
                ),
                icon: const Icon(Icons.chevron_right, size: 18),
                label: const Text('下一页'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBody() {
    if (_loading && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error.isNotEmpty && _items.isEmpty) {
      return MessagePanel(
        icon: Icons.cloud_off,
        message: _error,
        actionLabel: '重试',
        onAction: _load,
      );
    }
    if (_items.isEmpty) {
      return const MessagePanel(icon: Icons.inbox_outlined, message: '暂无推荐内容');
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ComicCollection(
        mode: _layoutMode,
        controller: _scrollController,
        itemCount: _items.length,
        cardBuilder: (_, index) => ComicCard(
          client: widget.state.client,
          item: _items[index],
          layoutMode: _layoutMode,
          onTap: () => _open(_items[index]),
        ),
        listBuilder: (_, index) => ComicListTile(
          client: widget.state.client,
          item: _items[index],
          onTap: () => _open(_items[index]),
        ),
      ),
    );
  }
}
