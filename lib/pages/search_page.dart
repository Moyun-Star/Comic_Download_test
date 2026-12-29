import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../models/comic_models.dart';
import '../widgets/comic_widgets.dart';
import 'album_page.dart';

class SearchPage extends StatefulWidget {
  final AppState state;
  final String initialQuery;
  final int initialMainTag;
  final bool autoSearch;

  const SearchPage({
    super.key,
    required this.state,
    this.initialQuery = '',
    this.initialMainTag = 0,
    this.autoSearch = false,
  });

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final TextEditingController _query = TextEditingController();
  final FocusNode _focus = FocusNode();
  int _mainTag = 0;
  // 默认按最新排序。
  String _order = 'mr';
  String _time = 'a';
  int _page = 1;
  int _total = 0;
  int _generation = 0;
  bool _loading = false;
  bool _searched = false;
  bool _hasNext = false;
  String _error = '';
  List<ComicItem> _items = <ComicItem>[];
  final Set<String> _seenIds = <String>{};
  int _loadedCount = 0;
  late int _layoutMode;

  @override
  void initState() {
    super.initState();
    _layoutMode = ComicLayout.normalize(widget.state.config.value.layoutMode);
    _query.text = widget.initialQuery;
    _mainTag = widget.initialMainTag;
    if (widget.autoSearch && widget.initialQuery.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _search();
      });
    }
  }

  void _setLayoutMode(int mode) {
    setState(() => _layoutMode = ComicLayout.normalize(mode));
    widget.state.config.save(
      widget.state.config.value.copyWith(layoutMode: mode),
    );
  }

  @override
  void dispose() {
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _search({bool resetPaging = false}) async {
    final query = _query.text.trim();
    if (query.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请输入搜索内容或车牌号')));
      return;
    }
    _focus.unfocus();
    if (resetPaging) {
      _page = 1;
      _seenIds.clear();
      _loadedCount = 0;
      _hasNext = false;
    }
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _searched = true;
      _error = '';
    });
    try {
      final result = await widget.state.client.searchAlbums(
        query,
        mainTag: _mainTag,
        page: _page,
        order: _order,
        time: _time,
      );
      if (!mounted || generation != _generation) return;
      // 搜索接口翻到末页后会重复返回最后一页内容，用去重 ID 累计数判断是否还有下一页。
      final added = result.items
          .map((item) => item.albumId)
          .where((id) => !_seenIds.contains(id))
          .toSet();
      _seenIds.addAll(added);
      final hasNext =
          result.items.isNotEmpty &&
          added.isNotEmpty &&
          result.total > 0 &&
          _loadedCount + added.length < result.total;
      setState(() {
        _items = result.items;
        _total = result.total;
        _loadedCount += added.length;
        _hasNext = hasNext;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _items = <ComicItem>[];
        _hasNext = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  void _changePage(int page) {
    if (page < 1 || _loading) return;
    if (page > _page && !_hasNext) return;
    setState(() => _page = page);
    _search();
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

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _query,
                      focusNode: _focus,
                      decoration: InputDecoration(
                        hintText: '搜索作品、作者、标签或车牌号',
                        border: const OutlineInputBorder(),
                        isDense: true,
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: IconButton(
                          onPressed: () {
                            _query.clear();
                            _seenIds.clear();
                            _loadedCount = 0;
                            _page = 1;
                            setState(() {
                              _items = <ComicItem>[];
                              _searched = false;
                              _hasNext = false;
                              _error = '';
                            });
                          },
                          icon: const Icon(Icons.clear),
                        ),
                      ),
                      onSubmitted: (_) => _search(resetPaging: true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _loading
                        ? null
                        : () => _search(resetPaging: true),
                    child: const Text('搜索'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // 样式切换按钮与三个较小的筛选下拉同行，输入框独占上一行。
              Row(
                children: [
                  Expanded(
                    child: _filterMenu<int>(
                      value: _mainTag,
                      items: const {
                        0: '全站',
                        1: '作品',
                        2: '作者',
                        3: '标签',
                        4: '角色',
                      },
                      onChanged: (value) => _mainTag = value,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _filterMenu<String>(
                      value: _order,
                      items: const {
                        'mr': '最新',
                        'mv': '浏览',
                        'mp': '图片',
                        'tf': '喜欢',
                        'tr': '评分',
                      },
                      onChanged: (value) => _order = value,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _filterMenu<String>(
                      value: _time,
                      items: const {'t': '今天', 'w': '本周', 'm': '本月', 'a': '全部'},
                      onChanged: (value) => _time = value,
                    ),
                  ),
                  ComicLayoutButton(
                    mode: _layoutMode,
                    onChanged: _setLayoutMode,
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_loading) const LinearProgressIndicator(),
        Expanded(child: _buildBody()),
        if (_searched)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                OutlinedButton(
                  onPressed: _page > 1 && !_loading
                      ? () => _changePage(_page - 1)
                      : null,
                  child: const Text('上一页'),
                ),
                Text('第 $_page 页${_total > 0 ? ' · $_total 条' : ''}'),
                OutlinedButton(
                  onPressed: !_loading && _hasNext
                      ? () => _changePage(_page + 1)
                      : null,
                  child: const Text('下一页'),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _filterMenu<T>({
    required T value,
    required Map<T, String> items,
    required ValueChanged<T> onChanged,
  }) {
    // 用可伸缩的下拉框均分宽度，避免固定宽度的 DropdownMenu 超出屏幕。
    return DropdownButtonFormField<T>(
      initialValue: value,
      isDense: true,
      isExpanded: true,
      iconSize: 20,
      decoration: const InputDecoration(
        border: OutlineInputBorder(),
        contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        isDense: true,
      ),
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 13),
      items: items.entries
          .map(
            (entry) => DropdownMenuItem<T>(
              value: entry.key,
              child: Text(entry.value, overflow: TextOverflow.ellipsis),
            ),
          )
          .toList(),
      onChanged: (selected) {
        if (selected == null) return;
        setState(() {
          onChanged(selected);
          _page = 1;
        });
      },
    );
  }

  Widget _buildBody() {
    if (_loading && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error.isNotEmpty) {
      return MessagePanel(
        icon: Icons.cloud_off,
        message: _error,
        actionLabel: '重试',
        onAction: _search,
      );
    }
    if (!_searched) {
      return const MessagePanel(
        icon: Icons.search,
        message: '输入关键词开始搜索\n直接输入数字车牌可定位漫画',
      );
    }
    if (_items.isEmpty) {
      return const MessagePanel(
        icon: Icons.inbox_outlined,
        message: '没有找到相关漫画',
      );
    }
    return ComicCollection(
      mode: _layoutMode,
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
    );
  }
}
