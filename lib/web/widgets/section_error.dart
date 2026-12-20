import "package:flow/web/web_strings.dart";
import "package:flutter/foundation.dart";
import "package:flutter/material.dart";

/// Replaces Flutter's release error box: that one fills every pixel it is
/// offered (100 000 px in a scrolling column), pushing the rest of the page
/// out of sight. This is a small note instead, and the error still goes to
/// the browser console.
Widget sectionErrorWidget(FlutterErrorDetails details) {
  if (kDebugMode) return ErrorWidget(details.exception);
  return const _SectionError();
}

class _SectionError extends StatelessWidget {
  const _SectionError();

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 64.0),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 10.0),
          decoration: BoxDecoration(
            color: colors.errorContainer.withAlpha(80),
            borderRadius: BorderRadius.circular(10.0),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline_rounded,
                size: 18.0,
                color: colors.error,
              ),
              const SizedBox(width: 8.0),
              Flexible(
                child: Text(
                  S.get("sectionFailed"),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.onSurface, fontSize: 13.0),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
