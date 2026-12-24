import "package:flow/theme/text_theme.dart";
import "package:flow/theme/theme.dart";
import "package:flutter/material.dart";

/// Italic serif used for running text in the ledger.
TextStyle ledgerItalic(BuildContext context, {required double fontSize}) =>
    context.textTheme.bodyLarge!.copyWith(
      fontFamily: flowSerifFamily,
      fontStyle: FontStyle.italic,
      fontWeight: FontWeight.w400,
      fontSize: fontSize,
      height: 1.25,
      color: context.colorScheme.onSurface.withAlpha(0xc4),
    );

/// Serif title of a section or table.
TextStyle ledgerHeading(BuildContext context) =>
    context.textTheme.displaySmall!.copyWith(
      fontFamily: flowSerifFamily,
      fontWeight: FontWeight.w400,
      fontSize: 30.0,
      height: 1.2,
    );

/// Small, letter-spaced caption above a figure or section.
class LedgerCaption extends StatelessWidget {
  final String text;

  const LedgerCaption(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Text(
    text.toUpperCase(),
    style: context.textTheme.labelMedium
        ?.semi(context)
        .copyWith(letterSpacing: 1.4, fontWeight: FontWeight.w700),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );
}

/// Replaces `{placeholders}` in [template] with [values].
///
/// Values are set upright so they stand out from the italic sentence.
List<InlineSpan> fillLedgerTemplate(
  BuildContext context,
  String template,
  Map<String, String> values,
) {
  final TextStyle upright = TextStyle(
    fontStyle: FontStyle.normal,
    color: context.colorScheme.onSurface,
  );
  final List<InlineSpan> spans = [];

  template.splitMapJoin(
    RegExp(r"{(\w+)}"),
    onMatch: (match) {
      spans.add(TextSpan(text: values[match[1]] ?? "", style: upright));
      return "";
    },
    onNonMatch: (text) {
      if (text.isNotEmpty) spans.add(TextSpan(text: text));
      return "";
    },
  );

  return spans;
}

/// Row of dots leading the eye from a description to its amount.
class LedgerLeader extends StatelessWidget {
  const LedgerLeader({super.key});

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size(0.0, 12.0),
    painter: _LeaderPainter(context.colorScheme.onSurface.withAlpha(0x59)),
  );
}

class _LeaderPainter extends CustomPainter {
  final Color color;

  const _LeaderPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()..color = color;

    for (double x = 0.5; x < size.width; x += 4.0) {
      canvas.drawCircle(Offset(x, size.height - 2.0), 0.7, paint);
    }
  }

  @override
  bool shouldRepaint(_LeaderPainter oldDelegate) => color != oldDelegate.color;
}
