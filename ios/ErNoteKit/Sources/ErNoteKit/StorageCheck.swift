import Foundation

/// Recording doesn't start on a nearly full phone, and the clinician is told why,
/// rather than the recorder failing mid-chunk (Phase 5 G5).
///
/// This is the observable behavior behind the privacy manifest's disk-space reason
/// E174.1. That category is declared because the bundled SQLite calls `fstatfs` and
/// `statfs` (to read the file system type), and because of this check itself.
public struct StorageCheck: Sendable {
    /// About 30 MB is recorded per hour, so this leaves over 15 hours of audio plus
    /// room for the store and its write-ahead log.
    public static let defaultMinimumFreeBytes: Int64 = 500_000_000

    public let minimumFreeBytes: Int64
    private let available: @Sendable (URL) -> Int64?

    /// - Parameter available: free bytes on the volume holding the URL, or `nil` if
    ///   the system can't say (tests supply their own).
    public init(
        minimumFreeBytes: Int64 = StorageCheck.defaultMinimumFreeBytes,
        available: @escaping @Sendable (URL) -> Int64? = StorageCheck.importantUsageCapacity
    ) {
        self.minimumFreeBytes = minimumFreeBytes
        self.available = available
    }

    /// Space for work the person asked for, including what the system can purge.
    /// It can take a moment to compute, so don't call it on the main thread.
    @Sendable public static func importantUsageCapacity(_ url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }

    /// Whether there's room to record into `url`'s volume. Unknown free space allows
    /// it: a full volume still fails safely, as a write failure that pauses the patient.
    public func hasRoom(at url: URL) -> Bool {
        guard let free = available(url) else { return true }
        return free >= minimumFreeBytes
    }
}
