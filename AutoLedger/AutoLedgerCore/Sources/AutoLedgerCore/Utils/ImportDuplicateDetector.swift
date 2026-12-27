import Foundation

public enum ImportDuplicateDetector {
    /// Only compare entries in the destination ledger and in the original receipt currency.
    public static func candidates(
        _ transactions: [Transaction], ledgerID: String, currencyCode: String, ledgerCurrency: String
    ) -> [Transaction] {
        transactions.filter {
            $0.resolvedLedgerID() == ledgerID &&
            ($0.originalCurrencyCode ?? $0.ledgerCurrencyCode ?? ledgerCurrency) == currencyCode
        }
    }

    public static func hasOCRTextDuplicate(
        rawText: String,
        debugRecords: [ImportDebugRecord],
        activeTransactionIDs: Set<UUID>,
        imageSource: ImageSource? = nil,
        parsedAmount: Double? = nil,
        amountTolerance: Double = 0.005,
        threshold: Double = 0.8,
        limit: Int = 30
    ) -> Bool {
        guard !rawText.isEmpty else { return false }

        let recent = debugRecords
            .filter { record in
                guard record.stage == .persisted,
                      let transactionID = record.transactionID,
                      activeTransactionIDs.contains(transactionID) else {
                    return false
                }
                if let imageSource {
                    return record.imageSource == imageSource
                }
                return true
            }
            .prefix(limit)
            .filter { record in
                amountsAreCompatible(
                    current: parsedAmount,
                    previous: record.parsedAmount,
                    tolerance: amountTolerance
                )
            }

        return recent.contains { record in
            let previous = record.rawText
            guard !previous.isEmpty, TextSimilarity.jaccard(rawText, previous) > threshold else { return false }
            // Repeated purchases often differ only by a digit in the payment time.
            // The debug event's creation date is the import date, not the payment date.
            guard previous != rawText, record.imageSource != .voiceIntent,
                  let currentTime = AppFormatters.singlePaymentTime(in: rawText),
                  let previousTime = AppFormatters.singlePaymentTime(in: previous) else { return true }
            return abs(currentTime.timeIntervalSince(previousTime)) < 60
        }
    }

    private static func amountsAreCompatible(current: Double?, previous: Double?, tolerance: Double) -> Bool {
        guard let current, let previous else { return true }
        return abs(current - previous) < tolerance
    }
}
