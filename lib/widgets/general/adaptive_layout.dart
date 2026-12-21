import "package:flutter/widgets.dart";

/// Window width from which Flow switches to its desktop layout: a side
/// navigation bar, multi-pane pages and panel-style secondary pages.
const double kDesktopBreakpoint = 900.0;

/// Width from which a single pane has room for two columns of content.
const double kTwoPaneBreakpoint = 880.0;

/// Layout helpers for adapting between the phone and desktop layouts.
extension AdaptiveLayoutContext on BuildContext {
  /// Whether the window is wide enough for the desktop layout.
  bool get isDesktopLayout =>
      MediaQuery.sizeOf(this).width >= kDesktopBreakpoint;
}
