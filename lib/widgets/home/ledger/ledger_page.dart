import "package:flow/theme/theme.dart";
import "package:flow/widgets/home/ledger/ledger_masthead.dart";
import "package:flutter/material.dart";

/// A journal page: a wide [story] with a ruled [margin] column beside it.
///
/// The margin scrolls on its own. The story owns its scrolling, so it has to
/// apply [storyPadding] itself.
class LedgerPage extends StatelessWidget {
  final Widget story;
  final Widget margin;

  const LedgerPage({super.key, required this.story, required this.margin});

  static const double _marginWidth = 300.0;

  /// Horizontal padding of the story for a given [ledgerInset].
  static EdgeInsetsGeometry storyPadding(double inset) =>
      EdgeInsetsDirectional.only(start: inset, end: 40.0);

  @override
  Widget build(BuildContext context) {
    final FlowSurfaces surfaces = Theme.of(context).extension<FlowSurfaces>()!;

    return LayoutBuilder(
      builder: (context, constraints) {
        final double inset = ledgerInset(constraints.maxWidth);

        return Row(
          crossAxisAlignment: .stretch,
          children: [
            Expanded(child: story),
            Container(
              width: _marginWidth + inset,
              margin: const EdgeInsets.only(top: 24.0),
              decoration: BoxDecoration(
                border: BorderDirectional(
                  start: BorderSide(color: surfaces.border),
                ),
              ),
              child: SingleChildScrollView(
                primary: false,
                padding: EdgeInsetsDirectional.fromSTEB(28.0, 0.0, inset, 24.0),
                child: margin,
              ),
            ),
          ],
        );
      },
    );
  }
}
