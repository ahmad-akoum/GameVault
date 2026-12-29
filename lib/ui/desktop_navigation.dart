import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

/// Keep V2's destination IDs so returning from a profile retains its origin.
class DesktopNavigation extends StatelessWidget {
  const DesktopNavigation({
    super.key,
    required this.page,
    required this.width,
    required this.collapsed,
    this.actions,
    this.personalScores = false,
    this.standaloneCompletion = true,
    required this.onToggle,
    required this.onSelect,
    required this.onMenu,
  });
  final int page;
  final double width;
  final bool collapsed, personalScores, standaloneCompletion;
  final Widget? actions;
  final VoidCallback onMenu, onToggle;
  final ValueChanged<int> onSelect;

  static const mainLinks = [
    (0, Icons.home_outlined, 'Home'),
    (1, Icons.grid_view_outlined, 'My Library'),
    (2, Icons.favorite_border, 'Favorites'),
    (6, Icons.folder_outlined, 'Collections'),
    (5, Icons.bar_chart_rounded, 'Statistics'),
    (8, Icons.storage_outlined, 'Storage Overview'),
  ];
  Iterable<(int, IconData, String)> get destinations => [
    ...mainLinks,
    if (standaloneCompletion) (9, Icons.timer_outlined, 'HowLongToBeat'),
    if (personalScores) (10, Icons.star_half, 'Game Scores'),
  ];
  static const tools = [
    (4, Icons.manage_search, 'Find games'),
    (7, Icons.add_box_outlined, 'Add local game'),
    (3, Icons.tune, 'Settings'),
  ];
  Widget drawer(BuildContext context) => ListView(
    padding: const EdgeInsets.all(12),
    children: [
      for (final link in [...destinations, ...tools])
        ListTile(
          selected: page == link.$1,
          leading: Icon(link.$2),
          title: Text(link.$3),
          onTap: () => onSelect(link.$1),
        ),
    ],
  );
  Widget drag(Widget child) =>
      actions == null ? child : DragToMoveArea(child: child);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final labels = width >= 1050 && !collapsed;
    final wide = width >= 1800;
    final small = width < 700;
    final height = small ? 48.0 : (width * .0365).clamp(60.0, 82.0);
    Widget link((int, IconData, String) item, {bool tool = false}) {
      final (id, icon, title) = item;
      final selected = id == page;
      final showText = labels && (!tool || (id != 3 && width >= 1570));
      final ink = selected ? colors.primary : colors.onSurfaceVariant;
      return Semantics(
        key: ValueKey('destination-$id'),
        selected: selected,
        button: true,
        child: Tooltip(
          message: showText ? '' : title,
          child: InkWell(
            onTap: () => onSelect(id),
            child: Container(
              alignment: Alignment.center,
              padding: EdgeInsets.symmetric(
                horizontal: showText ? (width * .008).clamp(8.0, 22.0) : 10,
              ),
              decoration: selected
                  ? BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          colors.primary.withValues(alpha: 0),
                          colors.primary.withValues(alpha: .10),
                        ],
                      ),
                      border: Border(
                        bottom: BorderSide(width: 3, color: colors.primary),
                      ),
                    )
                  : null,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!showText || tool) Icon(icon, size: 20, color: ink),
                  if (showText && tool) const SizedBox(width: 8),
                  if (showText)
                    Text(
                      title,
                      style: TextStyle(
                        color: selected ? ink : colors.onSurface,
                        fontSize: tool
                            ? 15
                            : wide
                            ? (width >= 2200 ? 18 : 16)
                            : 14,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Material(
      color: colors.surfaceContainerLow,
      child: Container(
        height: height,
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.outlineVariant)),
        ),
        padding: EdgeInsets.only(
          left: small ? 6 : (width * .022).clamp(14.0, 56.0),
          right: 8,
        ),
        child: Row(
          children: [
            if (small)
              IconButton(
                tooltip: 'Open navigation',
                onPressed: onMenu,
                icon: const Icon(Icons.menu),
              ),
            drag(
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CustomPaint(
                    size: Size.square(wide ? 34 : 28),
                    painter: _VaultMark(colors.primary),
                  ),
                  if (width > 400 && (width < 700 || width >= 800)) ...[
                    const SizedBox(width: 8),
                    Text(
                      'GameVault',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        letterSpacing: -.85,
                        fontSize: wide ? 24 : 20,
                      ),
                    ),
                  ],
                  SizedBox(width: wide ? 24 : 8),
                ],
              ),
            ),
            if (width >= 1050)
              IconButton(
                key: const ValueKey('sidebarToggle'),
                tooltip: collapsed
                    ? 'Expand navigation'
                    : 'Collapse navigation',
                onPressed: onToggle,
                icon: Icon(
                  collapsed
                      ? Icons.unfold_more_rounded
                      : Icons.unfold_less_rounded,
                  size: 18,
                ),
              ),
            if (!small) ...[SizedBox(width: wide ? 22 : 4)],
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  drag(const ColoredBox(color: Colors.transparent)),
                  if (!small)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: SizedBox(
                          height: height - 1,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final item in destinations) link(item),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (!small)
              for (final item in tools) link(item, tool: true),
            if (actions != null) ...[
              const VerticalDivider(indent: 18, endIndent: 18, width: 20),
              actions!,
            ],
          ],
        ),
      ),
    );
  }
}

class _VaultMark extends CustomPainter {
  const _VaultMark(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 32);
    final paint = Paint()
      ..color = color
      ..strokeJoin = StrokeJoin.round;
    final outline = Path()
      ..moveTo(2, 6)
      ..lineTo(9, 3)
      ..lineTo(23, 3)
      ..lineTo(30, 6)
      ..lineTo(16, 29)
      ..close();
    canvas.drawPath(
      outline,
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6,
    );
    final inset = Path()
      ..moveTo(9, 9)
      ..lineTo(13, 9)
      ..lineTo(16, 14)
      ..lineTo(19, 9)
      ..lineTo(23, 9)
      ..lineTo(16, 21)
      ..close();
    canvas.drawPath(inset, paint..style = PaintingStyle.fill);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_VaultMark oldDelegate) => oldDelegate.color != color;
}
