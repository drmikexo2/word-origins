import Foundation

/// App Store–compliant background catalog check scheduler using `NSBackgroundActivityScheduler`.
public final class UpdateScheduler: @unchecked Sendable {
    private let scheduler: NSBackgroundActivityScheduler
    private let defaults: UserDefaults
    private let lastCheckKey = "WordOrigins.LastCatalogCheckDate"

    public init(
        identifier: String = "app.wordorigins.mac.catalog-update-check",
        interval: TimeInterval = 24 * 60 * 60,
        defaults: UserDefaults = .standard
    ) {
        self.scheduler = NSBackgroundActivityScheduler(identifier: identifier)
        self.scheduler.repeats = true
        self.scheduler.interval = interval
        self.scheduler.tolerance = 2 * 60 * 60
        self.scheduler.qualityOfService = .utility
        self.defaults = defaults
    }

    public var lastCheckDate: Date? {
        get { defaults.object(forKey: lastCheckKey) as? Date }
        set { defaults.set(newValue, forKey: lastCheckKey) }
    }

    public func shouldCheckOnLaunch(minimumInterval: TimeInterval = 12 * 60 * 60) -> Bool {
        guard let last = lastCheckDate else { return true }
        return Date().timeIntervalSince(last) >= minimumInterval
    }

    public func start(handler: @escaping @Sendable () async -> Void) {
        scheduler.schedule { completion in
            Task {
                await handler()
                completion(.finished)
            }
        }
    }

    public func stop() {
        scheduler.invalidate()
    }
}
