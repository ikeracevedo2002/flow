import AppIntents
import Foundation

struct RecordTransactionIntent: AppIntent {
    static var title: LocalizedStringResource = "Record a Transaction"
    static var description: IntentDescription = "Log a transaction to your account"

    @Parameter(title: "Account", description: "Exact name or UUID of the source account")
    var account: String?

    @Parameter(title: "Amount", description: "Transaction amount. Sign doesn't matter")
    var amount: String

    @Parameter(title: "Type", description: "Transaction type: expense or income")
    var type: SelectableTransactionType?

    @Parameter(title: "Category", description: "Exact name or UUID of the category")
    var category: String?

    @Parameter(title: "Notes", description: "Transaction notes. Markdown supported")
    var notes: String?

    @Parameter(title: "Title", description: "Transaction title")
    var title: String?

    @Parameter(title: "Date of Transaction", description: "Date and time of the transaction")
    var transactionDate: Date?

    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let formatter = NumberFormatter()
        formatter.locale = Locale.current
        formatter.numberStyle = .decimal

        let resolvedType = (type ?? .expense).transactionType

        let parsedAmount: Double
        if let number = formatter.number(from: amount) {
            parsedAmount = number.doubleValue
        } else {
            let digitsOnly = amount.replacingOccurrences(
                of: "[^0-9]", with: "", options: .regularExpression)
            let hadDecimalSeparator = amount.contains(formatter.decimalSeparator)
            guard let fallbackNumber = Double(digitsOnly) else {
                throw NSError(domain: "InvalidAmount", code: 1)
            }
            parsedAmount = fallbackNumber / (hadDecimalSeparator ? 100 : 1)
        }
        let tx = RecordedTransaction(
            transactionDate: transactionDate ?? Date(), type: resolvedType, amount: parsedAmount,
            title: title?.trimmingCharacters(in: .whitespacesAndNewlines), fromAccount: account?.trimmingCharacters(in: .whitespacesAndNewlines), category: category?.trimmingCharacters(in: .whitespacesAndNewlines),
            notes: notes)
        try RecordedTransactionService.append(tx)
        return .result(dialog: "Transaction recorded ✅")
    }
}

// MARK: - Apple Pay / Wallet

/// Designed for the Shortcuts personal automation "Transaction" (Wallet):
/// "When I tap any of my cards" → "Log Card Payment in Flow" with
/// Amount = Shortcut Input › Amount, Merchant = Shortcut Input › Merchant and
/// Card = Shortcut Input › Card or Pass.
///
/// When Flow Cloud is connected the payment is sent straight to the cloud,
/// where it is de-duplicated against bank e-mails and synced to every device
/// and the web app. Otherwise (or when offline) it is queued locally and
/// imported the next time Flow opens, like Siri transactions.
@available(iOS 16.0, *)
struct LogCardPaymentIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Card Payment"
    static var description: IntentDescription = IntentDescription(
        "Record an Apple Pay / Wallet payment in Flow. Use it from a Wallet “Transaction” automation.")

    @Parameter(title: "Amount", description: "Payment amount (Shortcut Input › Amount)")
    var amount: IntentCurrencyAmount

    @Parameter(title: "Merchant", description: "Shortcut Input › Merchant")
    var merchant: String?

    @Parameter(title: "Card", description: "Card or pass used (Shortcut Input › Card or Pass)")
    var card: String?

    @Parameter(title: "Account", description: "Exact name or UUID of the Flow account. Leave empty to map by card")
    var account: String?

    @Parameter(title: "Category", description: "Exact name or UUID of the category")
    var category: String?

    @Parameter(title: "Refund", description: "Record as income instead of expense", default: false)
    var isRefund: Bool

    static var openAppWhenRun = false
    // Wallet automations may run while the device is locked; this intent only
    // appends a payment, it never reveals data.
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let value = abs(NSDecimalNumber(decimal: amount.amount).doubleValue)
        let currency = amount.currencyCode
        let cleanMerchant = merchant?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCard = card?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAccount = account?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCategory = category?.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = String(format: "%.2f %@", value, currency)

        if let client = FlowCloudIngestClient.fromSharedDefaults() {
            let sent = await client.send([
                "source": "apple_pay",
                "amount": value,
                "currency": currency,
                "type": isRefund ? "income" : "expense",
                "merchant": cleanMerchant ?? "",
                "card": cleanCard ?? "",
                "account": cleanAccount ?? "",
                "category": cleanCategory ?? "",
                "date": ISO8601DateFormatter().string(from: Date()),
            ])
            if sent {
                return .result(dialog: "\(label) synced to Flow ☁️")
            }
        }

        let tx = RecordedTransaction(
            transactionDate: Date(),
            type: isRefund ? .income : .expense,
            amount: value,
            title: cleanMerchant?.isEmpty == false ? cleanMerchant : "Apple Pay",
            fromAccount: (cleanAccount?.isEmpty == false ? cleanAccount : cleanCard),
            category: cleanCategory,
            notes: "_Apple Pay_" + (cleanCard.map { " · \($0)" } ?? "") + " · \(label)")
        try RecordedTransactionService.append(tx)
        return .result(dialog: "\(label) saved in Flow ✅")
    }
}

/// Minimal HTTPS client for the Flow Cloud `ingest` Edge Function. The URL and
/// personal token are written to the shared App Group defaults by the Flutter
/// side (CloudIngestBridge) when the user connects Flow Cloud.
struct FlowCloudIngestClient {
    static let urlKey = "flowCloudIngestUrl"
    static let tokenKey = "flowCloudIngestToken"

    let url: URL
    let token: String

    static func fromSharedDefaults() -> FlowCloudIngestClient? {
        guard let defaults = UserDefaults(suiteName: RecordedTransactionService.groupId),
              let rawUrl = defaults.string(forKey: urlKey),
              let url = URL(string: rawUrl),
              let token = defaults.string(forKey: tokenKey),
              token.hasPrefix("flw_")
        else { return nil }
        return FlowCloudIngestClient(url: url, token: token)
    }

    /// Returns true when the cloud accepted the payment
    func send(_ payload: [String: Any]) async -> Bool {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return false }
        request.httpBody = body

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            return (200..<300).contains(http.statusCode)
        } catch {
            return false
        }
    }
}
