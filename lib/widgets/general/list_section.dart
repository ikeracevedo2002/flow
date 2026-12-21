import "package:flow/theme/theme.dart";
import "package:flow/widgets/general/surface.dart";
import "package:flutter/material.dart";

/// Groups related rows, usually [ListTile]s, into a single lifted card.
///
/// Rows are separated by hairline dividers that start after the leading icon,
/// and an optional [title] is shown above the card as a small eyebrow label.
///
/// ```dart
/// ListSection(
///   title: "Other",
///   children: [
///     ListTile(title: Text("Backup"), onTap: openBackup),
///     ListTile(title: Text("Import"), onTap: openImport),
///   ],
/// )
/// ```
class ListSection extends StatelessWidget {
  /// Optional label shown above the card.
  final String? title;

  final List<Widget> children;

  /// Outer padding around the label and card.
  final EdgeInsets padding;

  const ListSection({
    super.key,
    this.title,
    required this.children,
    this.padding = const EdgeInsets.symmetric(horizontal: 16.0),
  });

  @override
  Widget build(BuildContext context) {
    final FlowSurfaces surfaces = Theme.of(context).extension<FlowSurfaces>()!;

    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: .start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title case String title)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(4.0, 0, 4.0, 8.0),
              child: Text(
                title.toUpperCase(),
                style: context.textTheme.labelMedium
                    ?.semi(context)
                    .copyWith(letterSpacing: 1.2),
              ),
            ),
          Surface(
            clipBehavior: Clip.antiAlias,
            builder: (context) => ListTileTheme.merge(
              shape: const RoundedRectangleBorder(),
              minTileHeight: 52.0,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (int i = 0; i < children.length; i++) ...[
                    if (i > 0) Divider(indent: 56.0, color: surfaces.border),
                    children[i],
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
