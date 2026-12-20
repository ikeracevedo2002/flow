import "dart:async";
import "dart:js_interop";
import "dart:typed_data";

import "package:web/web.dart" as web;

/// The registered listener, wrapped so no JS type check is needed later.
class _Listener {
  final JSFunction function;

  const _Listener(this.function);
}

/// Calls [onImage] with images pasted into the page (Ctrl+V); returns a
/// handle for [stopPasteListener].
Object? startPasteListener(
  void Function(Uint8List bytes, String mimeType) onImage,
) {
  void handle(web.ClipboardEvent event) {
    final web.DataTransferItemList? items = event.clipboardData?.items;
    if (items == null) return;
    for (int i = 0; i < items.length; i++) {
      final web.DataTransferItem item = items[i];
      if (item.kind != "file" || !item.type.startsWith("image/")) continue;
      final web.File? file = item.getAsFile();
      if (file == null) continue;
      event.preventDefault();
      final String type = item.type;
      unawaited(
        file.arrayBuffer().toDart.then(
          (buffer) => onImage(buffer.toDart.asUint8List(), type),
        ),
      );
      return;
    }
  }

  final JSFunction listener = handle.toJS;
  web.document.addEventListener("paste", listener);
  return _Listener(listener);
}

/// Stops what [startPasteListener] started.
void stopPasteListener(Object? handle) {
  if (handle is _Listener) {
    web.document.removeEventListener("paste", handle.function);
  }
}
