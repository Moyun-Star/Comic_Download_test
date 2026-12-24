import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// 章节分组选择条：每 [groupSize] 个章节一组，横向滚动，不换行。
///
/// 打开时会自动把“正在阅读章节所在组”滚动到可见位置（尽量靠左）。
class ChapterGroupBar extends StatefulWidget {
  final int total;
  final int? currentIndex;
  final int selectedGroup;
  final int groupSize;
  final ValueChanged<int> onSelected;

  const ChapterGroupBar({
    super.key,
    required this.total,
    required this.selectedGroup,
    required this.onSelected,
    this.currentIndex,
    this.groupSize = 20,
  });

  @override
  State<ChapterGroupBar> createState() => _ChapterGroupBarState();
}

class _ChapterGroupBarState extends State<ChapterGroupBar> {
  final GlobalKey _currentKey = GlobalKey();
  late final ScrollController _controller = ScrollController(
    onAttach: (_) => _scheduleReveal(),
  );
  int? _lastRevealedGroup;

  int get _groupCount =>
      widget.total <= 0 ? 0 : (widget.total + widget.groupSize - 1) ~/ widget.groupSize;

  int? get _currentGroup {
    final index = widget.currentIndex;
    if (index == null || index < 0 || index >= widget.total) return null;
    return index ~/ widget.groupSize;
  }

  @override
  void didUpdateWidget(covariant ChapterGroupBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentIndex != widget.currentIndex ||
        oldWidget.total != widget.total) {
      _scheduleReveal();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 把当前章节所在组滚动到左边缘；仅在该组变化或首次布局时执行。
  void _scheduleReveal() {
    final targetGroup = _currentGroup;
    if (targetGroup == null || targetGroup == _lastRevealedGroup) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      final chipContext = _currentKey.currentContext;
      if (chipContext == null) return;
      final chipBox = chipContext.findRenderObject() as RenderBox?;
      if (chipBox == null || !chipBox.attached) return;
      _lastRevealedGroup = targetGroup;
      // 只滚动本组件的横向列表，不牵动外层章节列表。
      final viewport = RenderAbstractViewport.of(chipBox);
      final target = viewport
          .getOffsetToReveal(chipBox, 0.0)
          .offset
          .clamp(0.0, _controller.position.maxScrollExtent);
      if ((target - _controller.offset).abs() > 1) {
        _controller.jumpTo(target);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final count = _groupCount;
    if (count <= 1) return const SizedBox.shrink();
    final currentGroup = _currentGroup;
    return SingleChildScrollView(
      controller: _controller,
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var group = 0; group < count; group++) ...[
            if (group > 0) const SizedBox(width: 6),
            Builder(
              builder: (context) {
                final start = group * widget.groupSize + 1;
                final end = (group + 1) * widget.groupSize > widget.total
                    ? widget.total
                    : (group + 1) * widget.groupSize;
                final selected = group == widget.selectedGroup;
                final isCurrent = group == currentGroup;
                return ChoiceChip(
                  key: isCurrent ? _currentKey : null,
                  label: Text('$start-$end'),
                  selected: selected,
                  onSelected: (_) => widget.onSelected(group),
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  selectedColor: scheme.primary,
                  side: isCurrent && !selected
                      ? BorderSide(color: scheme.primary, width: 1.2)
                      : null,
                  labelStyle: TextStyle(
                    fontSize: 12,
                    fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal,
                    color: selected
                        ? scheme.onPrimary
                        : isCurrent
                        ? scheme.primary
                        : null,
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}
