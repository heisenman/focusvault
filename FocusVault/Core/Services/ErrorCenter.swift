import Foundation
import Observation
import os

/// Collects user-facing errors so any screen can surface them with an actionable message.
/// Logs locally with os.Logger (never leaves the device).
@MainActor
@Observable
final class ErrorCenter {
    static let shared = ErrorCenter()

    struct Item: Identifiable, Equatable {
        let id = UUID()
        let title: String
        let message: String
    }

    var current: Item?
    private let logger = Logger(subsystem: "FocusVault", category: "errors")

    func report(_ error: Error, context: String) {
        logger.error("\(context, privacy: .public): \(String(describing: error), privacy: .private)")
        current = Item(title: context, message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
    }

    func report(title: String, message: String) {
        current = Item(title: title, message: message)
    }
}
