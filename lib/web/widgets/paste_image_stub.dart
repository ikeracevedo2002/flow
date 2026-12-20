import "dart:typed_data";

/// Calls [onImage] with images pasted into the page; returns a handle for
/// [stopPasteListener]. Does nothing outside the browser.
Object? startPasteListener(
  void Function(Uint8List bytes, String mimeType) onImage,
) => null;

/// Stops what [startPasteListener] started.
void stopPasteListener(Object? handle) {}
