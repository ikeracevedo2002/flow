import "dart:async";
import "dart:typed_data";

import "package:flow/services/cloud/receipt_scanner.dart";
import "package:flutter/material.dart";
import "package:image_picker/image_picker.dart";

/// Translates a key of the `receipt.*` group, e.g. `"title"`.
typedef ReceiptStrings = String Function(String key);

/// Asks for a photo (camera or gallery), then shows it in a dialog where the
/// user can add a note and send it to be read by AI.
///
/// Shared by the app and the web companion, which pass their own
/// translations through [strings].
Future<void> scanReceipt(
  BuildContext context, {
  required ReceiptScanner scanner,
  required ReceiptStrings strings,
}) async {
  final ImageSource? source = await showModalBottomSheet<ImageSource>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_rounded),
            title: Text(strings("takePhoto")),
            onTap: () => Navigator.pop(context, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_rounded),
            title: Text(strings("pickPhoto")),
            onTap: () => Navigator.pop(context, ImageSource.gallery),
          ),
        ],
      ),
    ),
  );
  if (source == null) return;

  final XFile? file = await ReceiptScanner.pickPhoto(source);
  if (file == null || !context.mounted) return;
  final Uint8List bytes = await file.readAsBytes();
  if (!context.mounted) return;

  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => ScanReceiptDialog(
      scanner: scanner,
      strings: strings,
      bytes: bytes,
      mimeType: ReceiptScanner.mimeTypeOf(file),
    ),
  );
}

/// Preview of the photo, an optional note, and the result once it's read.
class ScanReceiptDialog extends StatefulWidget {
  final ReceiptScanner scanner;
  final ReceiptStrings strings;
  final Uint8List bytes;
  final String mimeType;

  const ScanReceiptDialog({
    super.key,
    required this.scanner,
    required this.strings,
    required this.bytes,
    required this.mimeType,
  });

  @override
  State<ScanReceiptDialog> createState() => _ScanReceiptDialogState();
}

class _ScanReceiptDialogState extends State<ScanReceiptDialog> {
  final TextEditingController _note = TextEditingController();
  bool _reading = false;
  ReceiptScanResult? _result;

  String _t(String key) => widget.strings(key);

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    setState(() => _reading = true);
    ReceiptScanResult result;
    try {
      result = await widget.scanner.scan(
        widget.bytes,
        mimeType: widget.mimeType,
        note: _note.text,
      );
    } catch (e) {
      result = ReceiptScanResult(
        status: ReceiptScanStatus.error,
        summary: "$e",
      );
    }
    if (mounted) {
      setState(() {
        _reading = false;
        _result = result;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ReceiptScanResult? result = _result;
    final bool done =
        result != null &&
        result.status != ReceiptScanStatus.error &&
        result.status != ReceiptScanStatus.noApiKey &&
        result.status != ReceiptScanStatus.disabled;

    return AlertDialog(
      title: Text(_t("title")),
      content: SizedBox(
        width: 420.0,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16.0,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12.0),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280.0),
                  child: Image.memory(widget.bytes, fit: BoxFit.contain),
                ),
              ),
              if (result == null)
                TextField(
                  controller: _note,
                  enabled: !_reading,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    labelText: _t("note"),
                    hintText: _t("notePlaceholder"),
                    border: const OutlineInputBorder(),
                  ),
                )
              else
                _ResultView(result: result, strings: widget.strings),
              if (_reading)
                Column(
                  spacing: 8.0,
                  children: [
                    const LinearProgressIndicator(),
                    Text(_t("reading")),
                  ],
                ),
            ],
          ),
        ),
      ),
      actions: [
        if (!done)
          TextButton(
            onPressed: _reading ? null : () => Navigator.pop(context),
            child: Text(_t("cancel")),
          ),
        if (result == null || !done)
          FilledButton.icon(
            onPressed: _reading ? null : () => unawaited(_read()),
            icon: const Icon(Icons.document_scanner_rounded),
            label: Text(result == null ? _t("read") : _t("retry")),
          )
        else
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_t("done")),
          ),
      ],
    );
  }
}

class _ResultView extends StatelessWidget {
  final ReceiptScanResult result;
  final ReceiptStrings strings;

  const _ResultView({required this.result, required this.strings});

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final (
      IconData icon,
      Color color,
      String message,
    ) = switch (result.status) {
      ReceiptScanStatus.imported => (
        Icons.check_circle_rounded,
        colors.primary,
        strings("imported"),
      ),
      ReceiptScanStatus.duplicate => (
        Icons.link_rounded,
        colors.primary,
        strings("duplicate"),
      ),
      ReceiptScanStatus.ignored => (
        Icons.help_rounded,
        colors.tertiary,
        strings("ignored"),
      ),
      ReceiptScanStatus.noApiKey => (
        Icons.key_off_rounded,
        colors.error,
        strings("noKey"),
      ),
      ReceiptScanStatus.disabled => (
        Icons.block_rounded,
        colors.error,
        strings("disabled"),
      ),
      ReceiptScanStatus.error => (
        Icons.error_rounded,
        colors.error,
        "${strings("error")}${result.summary == null ? "" : ": ${result.summary}"}",
      ),
    };

    final String details = [
      ?result.merchant,
      if (result.total case final double total)
        "${total.toStringAsFixed(2)} ${result.currency ?? ""}".trim(),
      ?result.date,
    ].join(" · ");

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12.0,
      children: [
        Icon(icon, color: color),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4.0,
            children: [
              Text(message),
              if (details.isNotEmpty &&
                  result.status != ReceiptScanStatus.noApiKey)
                Text(details, style: Theme.of(context).textTheme.titleSmall),
              if (result.createdCategory case final String name)
                Text(
                  strings("createdCategory").replaceAll("{name}", name),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ),
      ],
    );
  }
}
