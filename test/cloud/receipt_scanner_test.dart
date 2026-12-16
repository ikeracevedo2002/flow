import "dart:typed_data";

import "package:flow/services/cloud/receipt_scanner.dart";
import "package:flow/widgets/cloud/scan_receipt_dialog.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:image_picker/image_picker.dart";
import "package:supabase_flutter/supabase_flutter.dart";

// 1×1 transparent PNG
final Uint8List _png = Uint8List.fromList([
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

class _FakeScanner extends ReceiptScanner {
  final ReceiptScanResult result;
  final List<String?> notes = [];

  _FakeScanner(this.result)
    : super(
        SupabaseClient(
          "http://localhost",
          "anon",
          authOptions: const AuthClientOptions(autoRefreshToken: false),
        ),
      );

  @override
  Future<ReceiptScanResult> scan(
    Uint8List bytes, {
    required String mimeType,
    String? note,
  }) async {
    notes.add(note);
    return result;
  }
}

Future<void> _openDialog(WidgetTester tester, ReceiptScanner scanner) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ScanReceiptDialog(
          scanner: scanner,
          strings: (key) => key,
          bytes: _png,
          mimeType: "image/png",
        ),
      ),
    ),
  );
}

void main() {
  test("parses the server's answers", () {
    final ReceiptScanResult imported = ReceiptScanResult.fromJson({
      "status": "imported",
      "summary": "Receipt photo: Bar Pepe -23.4 EUR",
      "receipt": {
        "total": 23.4,
        "currency": "EUR",
        "merchant": "Bar Pepe",
        "date": "",
      },
    });
    expect(imported.status, ReceiptScanStatus.imported);
    expect(imported.total, 23.4);
    expect(imported.merchant, "Bar Pepe");
    expect(imported.date, isNull);

    expect(
      ReceiptScanResult.fromJson({
        "status": "error",
        "error": "no_api_key",
      }).status,
      ReceiptScanStatus.noApiKey,
    );
    expect(
      ReceiptScanResult.fromJson({"status": "duplicate"}).status,
      ReceiptScanStatus.duplicate,
    );
    expect(
      ReceiptScanResult.fromJson(const {}).status,
      ReceiptScanStatus.error,
    );
  });

  test("guesses the photo type", () {
    expect(ReceiptScanner.mimeTypeOf(XFile("a/ticket.PNG")), "image/png");
    expect(ReceiptScanner.mimeTypeOf(XFile("a/IMG_1.jpg")), "image/jpeg");
    expect(
      ReceiptScanner.mimeTypeOf(XFile("a/x", mimeType: "image/webp")),
      "image/webp",
    );
  });

  testWidgets("sends the note and shows what was read", (tester) async {
    final _FakeScanner scanner = _FakeScanner(
      const ReceiptScanResult(
        status: ReceiptScanStatus.imported,
        total: 23.4,
        currency: "EUR",
        merchant: "Bar Pepe",
        date: "2026-12-15",
      ),
    );
    await _openDialog(tester, scanner);

    await tester.enterText(find.byType(TextField), "cena");
    await tester.tap(find.text("read"));
    await tester.pumpAndSettle();

    expect(scanner.notes, ["cena"]);
    expect(find.text("imported"), findsOneWidget);
    expect(find.text("Bar Pepe · 23.40 EUR · 2026-12-15"), findsOneWidget);
    expect(find.text("done"), findsOneWidget);
  });

  testWidgets("without an API key it explains and lets you retry", (
    tester,
  ) async {
    await _openDialog(
      tester,
      _FakeScanner(const ReceiptScanResult(status: ReceiptScanStatus.noApiKey)),
    );
    await tester.tap(find.text("read"));
    await tester.pumpAndSettle();

    expect(find.text("noKey"), findsOneWidget);
    expect(find.text("retry"), findsOneWidget);
    expect(find.text("cancel"), findsOneWidget);
  });
}
