import "dart:async";
import "dart:typed_data";

import "package:desktop_drop/desktop_drop.dart";
import "package:flow/services/cloud/receipt_scanner.dart";
import "package:flow/web/web_strings.dart";
import "package:flow/web/widgets/panel.dart";
import "package:flow/widgets/cloud/scan_receipt_dialog.dart";
import "package:flutter/material.dart";
import "package:flow/web/widgets/paste_image_stub.dart"
    if (dart.library.js_interop) "package:flow/web/widgets/paste_image_web.dart";
import "package:image_picker/image_picker.dart";

/// The desktop way to read a receipt: drop an image, paste it (Ctrl+V) or
/// pick a file, then the shared [ScanReceiptDialog] reads it.
Future<void> scanReceiptOnDesktop(
  BuildContext context, {
  required ReceiptScanner scanner,
}) async {
  final ({Uint8List bytes, String mimeType})? image =
      await showDialog<({Uint8List bytes, String mimeType})>(
        context: context,
        builder: (context) => const _DropDialog(),
      );
  if (image == null || !context.mounted) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => ScanReceiptDialog(
      scanner: scanner,
      strings: (key) => S.get("receipt.$key"),
      bytes: image.bytes,
      mimeType: image.mimeType,
    ),
  );
}

class _DropDialog extends StatefulWidget {
  const _DropDialog();

  @override
  State<_DropDialog> createState() => _DropDialogState();
}

class _DropDialogState extends State<_DropDialog> {
  bool _hovering = false;
  String? _error;
  Object? _pasteListener;

  @override
  void initState() {
    super.initState();
    _pasteListener = startPasteListener(_finish);
  }

  @override
  void dispose() {
    stopPasteListener(_pasteListener);
    super.dispose();
  }

  Future<void> _useFile(XFile file) async {
    final String type = ReceiptScanner.mimeTypeOf(file);
    if (!(file.mimeType ?? type).startsWith("image/")) {
      setState(() => _error = S.get("receipt.notImage"));
      return;
    }
    _finish(await file.readAsBytes(), type);
  }

  Future<void> _pick() async {
    final XFile? file = await ReceiptScanner.pickPhoto(ImageSource.gallery);
    if (file != null) await _useFile(file);
  }

  void _finish(Uint8List bytes, String mimeType) {
    if (!mounted) return;
    Navigator.pop(context, (bytes: bytes, mimeType: mimeType));
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return AlertDialog(
      title: Text(S.get("receipt.scan")),
      content: SizedBox(
        width: 480.0,
        child: DropTarget(
          onDragEntered: (_) => setState(() => _hovering = true),
          onDragExited: (_) => setState(() => _hovering = false),
          onDragDone: (details) {
            setState(() => _hovering = false);
            if (details.files.isNotEmpty) {
              unawaited(_useFile(details.files.first));
            }
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            height: 240.0,
            decoration: BoxDecoration(
              color: colors.primary.withValues(alpha: _hovering ? 0.12 : 0.04),
              borderRadius: BorderRadius.circular(16.0),
              border: Border.all(
                color: _hovering ? colors.primary : hairlineColor(context),
                width: 2.0,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 12.0,
              children: [
                Icon(
                  Icons.receipt_long_rounded,
                  size: 48.0,
                  color: colors.primary,
                ),
                Text(
                  S.get("receipt.dropHere"),
                  style: theme.textTheme.titleMedium,
                ),
                Text(
                  S.get("receipt.pasteHint"),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: mutedColor(context),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _pick,
                  icon: const Icon(Icons.folder_open_rounded),
                  label: Text(S.get("receipt.chooseFile")),
                ),
                if (_error != null)
                  Text(_error!, style: TextStyle(color: colors.error)),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(S.get("cancel")),
        ),
      ],
    );
  }
}
