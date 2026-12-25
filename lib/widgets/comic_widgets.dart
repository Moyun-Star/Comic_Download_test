import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/comic_models.dart';
import '../services/jm_client.dart';

class ComicImage extends StatefulWidget {
  final JmClient client;
  final String url;
  final BoxFit fit;
  final double? width;
  final double? height;

  const ComicImage({
    super.key,
    required this.client,
    required this.url,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
  });

  @override
  State<ComicImage> createState() => _ComicImageState();
}

class _ComicImageState extends State<ComicImage> {
  late Future<Uint8List> _future;

  @override
  void initState() {
    super.initState();
    _future = widget.client.downloadImage(widget.url);
  }

  @override
  void didUpdateWidget(covariant ComicImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _future = widget.client.downloadImage(widget.url);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          return Image.memory(
            snapshot.data!,
            fit: widget.fit,
            width: widget.width,
            height: widget.height,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const _ImageError(),
          );
        }
        if (snapshot.hasError) return const _ImageError();
        return Container(
          width: widget.width,
          height: widget.height,
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: const Center(
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        );
      },
    );
  }
}

class _ImageError extends StatelessWidget {
  const _ImageError();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: const Center(child: Icon(Icons.broken_image_outlined, size: 36)),
    );
  }
}

/// 作品列表显示模式：大卡片 → 中卡片 → 小卡片 → 列表 轮流切换。
class ComicLayout {
  ComicLayout._();

  static const int large = 0;
  static const int medium = 1;
  static const int small = 2;
  static const int list = 3;
  static const int count = 4;

  static const List<String> names = <String>['大卡片', '中卡片', '小卡片', '列表'];

  static int normalize(int mode) => mode < 0 || mode >= count ? large : mode;

  /// 下一个显示模式（列表之后回到大卡片）。
  static int next(int mode) => (normalize(mode) + 1) % count;

  static bool isList(int mode) => normalize(mode) == list;

  /// 卡片模式下每行数量：大=2、中=3、小=4；平板加宽时相应增加。
  static int columns(int mode, double width) {
    final wide = width >= 700;
    return switch (normalize(mode)) {
      medium => wide ? 5 : 3,
      small => wide ? 6 : 4,
      _ => wide ? 4 : 2,
    };
  }

  /// 卡片宽高比（数值越小卡片越高，封面占比越大）。在线与已下载卡片共用：
  /// 大卡片封面区接近正方形（配合 contain 完整显示），中/小卡片封面宽高比约 0.74~0.77。
  static double aspectRatio(int mode) => switch (normalize(mode)) {
    medium => 0.47,
    small => 0.55,
    _ => 0.66,
  };

  /// 图标块数对应实际列数：大卡片=2 列（2×2 共 4 块）、中卡片=3 列（3×2 共 6 块）、
  /// 小卡片最密（3×3 共 9 块），列表为横条。
  /// 卡片标题字号随卡片变小而递减，中卡片介于大卡片与小卡片之间。
  static double titleFontSize(int mode) => switch (normalize(mode)) {
    small => 11,
    medium => 12,
    _ => 13,
  };

  /// 卡片副标题（作者 / 章节页数）字号，同样随卡片变小而递减。
  static double subtitleFontSize(int mode) => switch (normalize(mode)) {
    small => 10,
    medium => 11,
    _ => 12,
  };

  static IconData icon(int mode) => switch (normalize(mode)) {
    medium => Icons.view_module,
    small => Icons.apps,
    list => Icons.view_list,
    _ => Icons.grid_view,
  };
}

/// 循环切换显示模式的按钮，图标反映当前模式。
class ComicLayoutButton extends StatelessWidget {
  final int mode;
  final ValueChanged<int> onChanged;

  const ComicLayoutButton({
    super.key,
    required this.mode,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final current = ComicLayout.normalize(mode);
    final next = ComicLayout.next(current);
    return IconButton(
      tooltip: '当前${ComicLayout.names[current]}，切换到${ComicLayout.names[next]}',
      onPressed: () => onChanged(next),
      icon: Icon(ComicLayout.icon(current)),
    );
  }
}

/// 按显示模式渲染作品集合：卡片模式用网格，列表模式用单列行。
class ComicCollection extends StatelessWidget {
  final int mode;
  final int itemCount;
  final IndexedWidgetBuilder cardBuilder;
  final IndexedWidgetBuilder listBuilder;
  final EdgeInsets padding;
  final ScrollPhysics? physics;
  final ScrollController? controller;

  const ComicCollection({
    super.key,
    required this.mode,
    required this.itemCount,
    required this.cardBuilder,
    required this.listBuilder,
    this.padding = const EdgeInsets.all(12),
    this.physics,
    this.controller,
  });

  @override
  Widget build(BuildContext context) {
    final current = ComicLayout.normalize(mode);
    if (ComicLayout.isList(current)) {
      return ListView.separated(
        padding: padding,
        physics: physics,
        controller: controller,
        itemCount: itemCount,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: listBuilder,
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) => GridView.builder(
        padding: padding,
        physics: physics,
        controller: controller,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: ComicLayout.columns(current, constraints.maxWidth),
          childAspectRatio: ComicLayout.aspectRatio(current),
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
        ),
        itemCount: itemCount,
        itemBuilder: cardBuilder,
      ),
    );
  }
}

class ComicCard extends StatelessWidget {
  final JmClient client;
  final ComicItem item;
  final VoidCallback onTap;

  /// 显示模式（[ComicLayout.large]/medium/small），决定字号与封面填充方式。
  final int layoutMode;

  const ComicCard({
    super.key,
    required this.client,
    required this.item,
    required this.onTap,
    this.layoutMode = ComicLayout.large,
  });

  @override
  Widget build(BuildContext context) {
    final mode = ComicLayout.normalize(layoutMode);
    // 小卡片模式压缩内边距与字号，避免窄卡片文字溢出。
    final compact = mode == ComicLayout.small;
    // 大卡片优先完整显示封面，不裁切。
    final fullCover = mode == ComicLayout.large;
    final padding = compact ? 5.0 : 8.0;
    final titleSize = ComicLayout.titleFontSize(mode);
    final subtitleSize = ComicLayout.subtitleFontSize(mode);
    return Card(
      clipBehavior: Clip.antiAlias,
      elevation: 1,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ComicImage(
                client: client,
                url: item.coverUrl,
                fit: fullCover ? BoxFit.contain : BoxFit.cover,
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                padding,
                compact ? 5 : 7,
                padding,
                2,
              ),
              // 与已下载卡片同一套文字区高度：小卡片单行标题、其余两行。
              child: SizedBox(
                height: compact ? 15 : 34,
                child: Text(
                  item.name,
                  maxLines: compact ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: titleSize,
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: padding),
              // 作者行与已下载卡片的章节行同高，两种卡片封面比例才完全一致。
              child: SizedBox(
                height: compact ? 14 : 32,
                child: Text(
                  item.author,
                  maxLines: compact ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(fontSize: subtitleSize, height: 1.3),
                ),
              ),
            ),
            SizedBox(height: compact ? 4 : 6),
          ],
        ),
      ),
    );
  }
}

/// 可点击的作者链接，点击后搜索该作者的作品。
class AuthorLink extends StatelessWidget {
  final String author;
  final ValueChanged<String> onSearch;

  const AuthorLink({super.key, required this.author, required this.onSearch});

  static String normalize(String raw) {
    var value = raw.trim().replaceFirst(RegExp(r'^作者\s*[:：]\s*'), '');
    if (value.startsWith('[')) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is List) {
          value = decoded
              .map((item) => item.toString().trim())
              .where((item) => item.isNotEmpty)
              .join(', ');
        }
      } catch (_) {
        value = value.replaceAll(RegExp(r'[\[\]"]'), '').trim();
      }
    }
    return value;
  }

  @override
  Widget build(BuildContext context) {
    final normalized = normalize(author);
    return Semantics(
      button: true,
      label: '搜索作者 $normalized 的作品',
      child: InkWell(
        onTap: normalized.isEmpty ? null : () => onSearch(normalized),
        borderRadius: BorderRadius.circular(4),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text.rich(
            TextSpan(
              text: '作者: ',
              style: Theme.of(context).textTheme.bodyMedium,
              children: [
                TextSpan(
                  text: normalized,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String formatComicInfo({
  required String name,
  required String author,
  required String id,
}) {
  return '{\n漫画名：$name\n作者：${AuthorLink.normalize(author)}\nID：$id\n}';
}

Future<void> _copyComicInfo(
  BuildContext context, {
  required String name,
  required String author,
  required String id,
}) async {
  await Clipboard.setData(
    ClipboardData(
      text: formatComicInfo(name: name, author: author, id: id),
    ),
  );
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(const SnackBar(content: Text('已复制漫画信息')));
}

Future<void> showComicInfoDialog({
  required BuildContext context,
  required String name,
  required String author,
  required String id,
  String details = '',
  List<String> tags = const <String>[],
  String description = '',
  Widget? cover,
  ValueChanged<String>? onAuthorSearch,
  ValueChanged<String>? onTagSearch,
}) {
  final normalizedAuthor = AuthorLink.normalize(author);
  // 弹窗内容限高，长简介时内部滚动，避免整屏高度挤压按钮。
  final maxHeight = MediaQuery.sizeOf(context).height * 0.55;
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      final theme = Theme.of(dialogContext);
      final caption = theme.textTheme.bodySmall;
      return AlertDialog(
        titlePadding: EdgeInsets.zero,
        contentPadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
        content: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // 与原生信息卡一致：左侧封面，右侧书名/作者/ID/章节页数。
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (cover != null) ...[
                      SizedBox(
                        width: 96,
                        height: 128,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: cover,
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 6),
                          if (normalizedAuthor.isNotEmpty)
                            if (onAuthorSearch == null)
                              SelectableText(
                                '作者: $normalizedAuthor',
                                style: caption,
                              )
                            else
                              AuthorLink(
                                author: normalizedAuthor,
                                onSearch: (author) {
                                  Navigator.pop(dialogContext);
                                  onAuthorSearch(author);
                                },
                              ),
                          const SizedBox(height: 4),
                          SelectableText('ID: $id', style: caption),
                          if (details.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            SelectableText(details, style: caption),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                if (tags.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: tags
                        .map(
                          (tag) => ActionChip(
                            label: Text(
                              tag,
                              style: const TextStyle(fontSize: 11),
                            ),
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            labelPadding: const EdgeInsets.symmetric(
                              horizontal: 4,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            onPressed: onTagSearch == null
                                ? null
                                : () {
                                    Navigator.pop(dialogContext);
                                    onTagSearch(tag);
                                  },
                          ),
                        )
                        .toList(),
                  ),
                ],
                if (description.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text(
                    '简介',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  SelectableText(
                    description,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.5,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () => _copyComicInfo(
              dialogContext,
              name: name,
              author: author,
              id: id,
            ),
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('复制信息'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('关闭'),
          ),
        ],
      );
    },
  );
}

/// 列表模式下的单行样式：左侧封面缩略图，右侧编号、标题与作者。
class ComicListTile extends StatelessWidget {
  final JmClient client;
  final ComicItem item;
  final VoidCallback onTap;

  const ComicListTile({
    super.key,
    required this.client,
    required this.item,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              SizedBox(
                width: 72,
                height: 100,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: ComicImage(client: client, url: item.coverUrl),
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
                      'ID: ${item.albumId}${item.author.isEmpty ? '' : '\n${item.author}'}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}

class MessagePanel extends StatelessWidget {
  final IconData icon;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  const MessagePanel({
    super.key,
    required this.icon,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 12),
              FilledButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}

/// 长文本折叠展示：超过 [maxLines] 行时显示「展开 / 收起」。
class ExpandableText extends StatefulWidget {
  final String text;
  final int maxLines;
  final TextStyle? style;

  const ExpandableText(
    this.text, {
    super.key,
    this.maxLines = 5,
    this.style,
  });

  @override
  State<ExpandableText> createState() => _ExpandableTextState();
}

class _ExpandableTextState extends State<ExpandableText> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final style =
        widget.style ??
        Theme.of(context).textTheme.bodyMedium?.copyWith(
          fontSize: 14,
          height: 1.6,
        );
    final text = widget.text.trim();
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          maxLines: widget.maxLines,
          textDirection: Directionality.of(context),
        )..layout(maxWidth: constraints.maxWidth);
        if (!painter.didExceedMaxLines) {
          return Text(text, style: style);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              alignment: Alignment.topCenter,
              child: Text(
                text,
                maxLines: _expanded ? null : widget.maxLines,
                overflow: _expanded
                    ? TextOverflow.visible
                    : TextOverflow.ellipsis,
                style: style,
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: Size.zero,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => setState(() => _expanded = !_expanded),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_expanded ? '收起' : '展开'),
                    Icon(
                      _expanded ? Icons.expand_less : Icons.expand_more,
                      size: 18,
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 漫画评论区：分页拉取 JM 评论（`/ajax/forum_more`），支持「加载更多」。
class AlbumCommentSection extends StatefulWidget {
  final JmClient client;
  final String albumId;

  const AlbumCommentSection({
    super.key,
    required this.client,
    required this.albumId,
  });

  @override
  State<AlbumCommentSection> createState() => _AlbumCommentSectionState();
}

class _AlbumCommentSectionState extends State<AlbumCommentSection> {
  /// 接口每页固定返回 10 条评论。
  static const int _pageSize = 10;

  List<AlbumComment> _comments = const <AlbumComment>[];
  int _total = 0;
  int _page = 1;
  bool _loading = false;
  String _error = '';

  int get _pageCount => _total <= 0 ? 1 : (_total + _pageSize - 1) ~/ _pageSize;

  @override
  void initState() {
    super.initState();
    _load(1);
  }

  @override
  void didUpdateWidget(covariant AlbumCommentSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.albumId != widget.albumId) _load(1);
  }

  Future<void> _load(int page) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final result = await widget.client.getAlbumComments(
        widget.albumId,
        page: page,
        pageSize: _pageSize,
      );
      if (!mounted) return;
      setState(() {
        _page = page;
        _total = result.total;
        _comments = result.comments;
        _error = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _comments = const <AlbumComment>[];
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bodySmall = Theme.of(context).textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              '评论${_total > 0 ? '（$_total）' : ''}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_loading && _comments.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          )
        else if (_error.isNotEmpty)
          Row(
            children: [
              Expanded(
                child: Text(
                  _error,
                  style: bodySmall?.copyWith(color: scheme.error),
                ),
              ),
              TextButton(
                onPressed: () => _load(_page),
                child: const Text('重试'),
              ),
            ],
          )
        else if (_comments.isEmpty)
          Text('暂无评论', style: bodySmall?.copyWith(color: scheme.outline))
        else ...[
          ..._comments.map(_buildTile),
          // 翻页：接口每页 10 条，页内切换不累加。
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TextButton.icon(
                onPressed: _loading || _page <= 1
                    ? null
                    : () => _load(_page - 1),
                icon: const Icon(Icons.chevron_left, size: 18),
                label: const Text('上一页'),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  '$_page / $_pageCount',
                  style: bodySmall?.copyWith(color: scheme.outline),
                ),
              ),
              TextButton.icon(
                onPressed: _loading || _page >= _pageCount
                    ? null
                    : () => _load(_page + 1),
                icon: const Icon(Icons.chevron_right, size: 18),
                label: const Text('下一页'),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildTile(AlbumComment comment) {
    final scheme = Theme.of(context).colorScheme;
    final nickname = comment.nickname.trim().isEmpty
        ? '匿名'
        : comment.nickname.trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 17,
            backgroundColor: scheme.primaryContainer,
            child: Text(
              nickname.substring(0, 1),
              style: TextStyle(fontSize: 14, color: scheme.onPrimaryContainer),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        nickname,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (comment.isSpoiler) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.errorContainer,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          '剧透',
                          style: TextStyle(
                            fontSize: 10,
                            color: scheme.onErrorContainer,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (comment.time.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      comment.time,
                      style: TextStyle(fontSize: 11, color: scheme.outline),
                    ),
                  ),
                const SizedBox(height: 4),
                SelectableText(
                  comment.content,
                  style: const TextStyle(fontSize: 13.5, height: 1.5),
                ),
                if (comment.likes > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      children: [
                        Icon(
                          Icons.thumb_up_alt_outlined,
                          size: 13,
                          color: scheme.outline,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${comment.likes}',
                          style: TextStyle(fontSize: 11, color: scheme.outline),
                        ),
                      ],
                    ),
                  ),
                if (comment.replies.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  ...comment.replies.map(_buildReply),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReply(AlbumComment reply) {
    final scheme = Theme.of(context).colorScheme;
    final nickname = reply.nickname.trim().isEmpty
        ? '匿名'
        : reply.nickname.trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 11,
            backgroundColor: scheme.surfaceContainerHighest,
            child: Text(
              nickname.substring(0, 1),
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  nickname,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                SelectableText(
                  reply.content,
                  style: const TextStyle(fontSize: 12.5, height: 1.45),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 收藏夹选择面板的特殊返回值：新建收藏夹。
const String favoritePickCreate = '__create__';

/// 收藏夹选择面板的特殊返回值：移除收藏。
const String favoritePickRemove = '__remove__';

/// 弹出收藏夹选择面板。
///
/// 返回收藏夹 ID（'0' 表示默认收藏夹）、[favoritePickCreate]、[favoritePickRemove]，
/// 取消时返回 null。[currentFolderId] 为漫画当前所在分组，会从「移动」列表中排除。
Future<String?> showFavoriteFolderPicker(
  BuildContext context, {
  required String title,
  required List<FavoriteFolder> folders,
  String? currentFolderId,
  bool allowRemove = false,
  bool allowCreate = true,
  String createLabel = '新建收藏夹',
}) {
  final custom = folders
      .where(
        (folder) =>
            folder.folderId.isNotEmpty &&
            folder.folderId != '0' &&
            folder.name.isNotEmpty,
      )
      .toList();
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      return SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 8),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: Text(title, style: theme.textTheme.titleMedium),
            ),
            if (allowRemove)
              ListTile(
                leading: Icon(Icons.star_border, color: theme.colorScheme.error),
                title: const Text('移除收藏'),
                subtitle: const Text('从 JM 收藏夹中删除该漫画'),
                onTap: () => Navigator.pop(sheetContext, favoritePickRemove),
              ),
            if (currentFolderId != '0')
              ListTile(
                leading: const Icon(Icons.star),
                title: const Text('默认收藏夹'),
                onTap: () => Navigator.pop(sheetContext, '0'),
              ),
            for (final folder in custom)
              if (folder.folderId != currentFolderId)
                ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(
                    folder.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => Navigator.pop(sheetContext, folder.folderId),
                ),
            if (allowCreate)
              ListTile(
                leading: const Icon(Icons.create_new_folder_outlined),
                title: Text(createLabel),
                onTap: () => Navigator.pop(sheetContext, favoritePickCreate),
              ),
          ],
        ),
      );
    },
  );
}

/// 收藏夹名称输入框，返回去空格后的名称，取消返回 null。
Future<String?> showFavoriteFolderNameDialog(
  BuildContext context, {
  required String title,
  String initialValue = '',
  String confirmLabel = '确定',
}) async {
  final controller = TextEditingController(text: initialValue);
  try {
    return await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        void submit() {
          final name = controller.text.trim();
          if (name.isEmpty) return;
          Navigator.pop(dialogContext, name);
        }

        return AlertDialog(
          title: Text(title),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 30,
            decoration: const InputDecoration(labelText: '名称'),
            onSubmitted: (_) => submit(),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton(onPressed: submit, child: Text(confirmLabel)),
          ],
        );
      },
    );
  } finally {
    controller.dispose();
  }
}
