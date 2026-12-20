import "dart:convert";
import "dart:typed_data";

import "package:image_picker/image_picker.dart";
import "package:supabase_flutter/supabase_flutter.dart";

/// How the server handled a receipt photo.
enum ReceiptScanStatus {
  /// A new transaction was created.
  imported,

  /// The purchase was already there (e.g. from Apple Pay) and was matched.
  duplicate,

  /// The photo isn't a readable receipt.
  ignored,

  /// The user has no OpenCode Go API key saved.
  noApiKey,

  /// The user turned off "Create transactions" in the AI settings.
  disabled,

  error,
}

/// What the AI read from the receipt, and what happened with it.
class ReceiptScanResult {
  final ReceiptScanStatus status;
  final double? total;
  final String? currency;
  final String? merchant;

  /// Purchase date as printed (YYYY-MM-DD), if readable.
  final String? date;

  /// Server message, in English; shown for errors.
  final String? summary;

  /// Category the AI created for this purchase, if any.
  final String? createdCategory;

  const ReceiptScanResult({
    this.createdCategory,
    required this.status,
    this.total,
    this.currency,
    this.merchant,
    this.date,
    this.summary,
  });

  factory ReceiptScanResult.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic>? receipt =
        json["receipt"] as Map<String, dynamic>?;
    String? text(String key) {
      final Object? value = receipt?[key];
      return value is String && value.isNotEmpty ? value : null;
    }

    return ReceiptScanResult(
      status: switch (json) {
        {"error": "no_api_key"} => ReceiptScanStatus.noApiKey,
        {"error": "capability_disabled"} => ReceiptScanStatus.disabled,
        {"status": "imported"} => ReceiptScanStatus.imported,
        {"status": "duplicate"} => ReceiptScanStatus.duplicate,
        {"status": "ignored"} => ReceiptScanStatus.ignored,
        _ => ReceiptScanStatus.error,
      },
      total: (receipt?["total"] as num?)?.toDouble(),
      currency: text("currency"),
      merchant: text("merchant"),
      date: text("date"),
      summary: json["summary"] as String? ?? json["error"] as String?,
      createdCategory: json["createdCategory"] as String?,
    );
  }
}

/// Sends receipt photos to the `ingest-receipt` Edge Function, which reads
/// them with the user's AI models and adds them as transactions.
class ReceiptScanner {
  /// Photos are scaled down to this size before uploading: enough to read a
  /// receipt, and well under the server's 5 MB limit.
  static const double maxDimension = 2000.0;
  static const int jpegQuality = 85;

  final SupabaseClient client;

  const ReceiptScanner(this.client);

  /// Lets the user take or pick a photo, already resized. Null if cancelled.
  static Future<XFile?> pickPhoto(ImageSource source) =>
      ImagePicker().pickImage(
        source: source,
        maxWidth: maxDimension,
        maxHeight: maxDimension,
        imageQuality: jpegQuality,
      );

  /// The photo's type for the server; image_picker re-encodes resized photos
  /// as JPEG on mobile, and keeps PNG/WebP/GIF as they are.
  static String mimeTypeOf(XFile file) {
    final String? declared = file.mimeType;
    if (declared != null && declared.startsWith("image/")) return declared;
    final String name = file.name.toLowerCase();
    if (name.endsWith(".png")) return "image/png";
    if (name.endsWith(".webp")) return "image/webp";
    if (name.endsWith(".gif")) return "image/gif";
    return "image/jpeg";
  }

  Future<ReceiptScanResult> scan(
    Uint8List bytes, {
    required String mimeType,
    String? note,
  }) async {
    try {
      final FunctionResponse response = await client.functions.invoke(
        "ingest-receipt",
        body: {
          "image": {"mimeType": mimeType, "data": base64Encode(bytes)},
          "utcOffsetMinutes": DateTime.now().timeZoneOffset.inMinutes,
          if (note != null && note.trim().isNotEmpty) "note": note.trim(),
        },
      );
      return ReceiptScanResult.fromJson(_asMap(response.data));
    } on FunctionException catch (e) {
      final Map<String, dynamic> details = _asMap(e.details);
      return details.isEmpty
          ? ReceiptScanResult(
              status: ReceiptScanStatus.error,
              summary: "HTTP ${e.status}: ${e.reasonPhrase ?? ""}",
            )
          : ReceiptScanResult.fromJson(details);
    }
  }

  static Map<String, dynamic> _asMap(Object? data) => switch (data) {
    final Map<String, dynamic> map => map,
    final String text when text.trim().startsWith("{") =>
      jsonDecode(text) as Map<String, dynamic>,
    _ => const {},
  };
}
