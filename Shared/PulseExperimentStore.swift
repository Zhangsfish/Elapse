import Foundation
import Darwin

enum PulseExperimentStoreError: Error {
    case groupUnavailable
    case lockUnavailable
}

/// A small app-group JSON file, serialized with a cross-process file lock.
/// Reads fail closed if the file is corrupt; an extension never guesses that
/// an unreadable current experiment is safe to notify.
final class PulseExperimentStore {
    static let groupID = "group.com.zhangsfish.elapse"

    private let fileManager = FileManager.default
    private let stateURL: URL
    private let lockURL: URL

    static func live() throws -> PulseExperimentStore {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: groupID
        ) else {
            throw PulseExperimentStoreError.groupUnavailable
        }
        return try PulseExperimentStore(directory: container.appendingPathComponent("PulseDiagnostics", isDirectory: true))
    }

    init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        stateURL = directory.appendingPathComponent("experiment.json")
        lockURL = directory.appendingPathComponent("experiment.lock")
    }

    func read() throws -> PulseExperimentSnapshot {
        try withLock { try loadUnlocked() }
    }

    @discardableResult
    func update<T>(_ change: (inout PulseExperimentSnapshot) -> T) throws -> T {
        try withLock {
            var snapshot = try loadUnlocked()
            let result = change(&snapshot)
            try saveUnlocked(snapshot)
            return result
        }
    }

    /// Only an explicit user stop may replace undecodable state. A normal read,
    /// callback, or transient I/O failure must never silently reset the store.
    func stopByUser() throws {
        try withLock {
            var snapshot: PulseExperimentSnapshot
            do {
                snapshot = try loadUnlocked()
            } catch is DecodingError {
                snapshot = PulseExperimentSnapshot()
            }
            if let id = snapshot.experimentID {
                snapshot.markStopped(id: id)
            } else {
                snapshot = PulseExperimentSnapshot()
                snapshot.phase = .stopped
            }
            try saveUnlocked(snapshot)
        }
    }

    private func saveUnlocked(_ snapshot: PulseExperimentSnapshot) throws {
        let bytes = try JSONEncoder().encode(snapshot)
        // Apply protection as part of the write. Reporting a failure after the
        // rename could otherwise leave a committed start that the UI disowned.
        #if os(iOS)
        try bytes.write(to: stateURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try bytes.write(to: stateURL, options: .atomic)
        #endif
    }

    private func loadUnlocked() throws -> PulseExperimentSnapshot {
        do {
            return try JSONDecoder().decode(PulseExperimentSnapshot.self, from: Data(contentsOf: stateURL))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return PulseExperimentSnapshot()
        }
    }

    private func withLock<T>(_ body: () throws -> T) throws -> T {
        let descriptor = open(lockURL.path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw PulseExperimentStoreError.lockUnavailable }
        defer { close(descriptor) }
        #if os(iOS)
        try fileManager.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: lockURL.path
        )
        #endif
        guard flock(descriptor, LOCK_EX) == 0 else {
            throw PulseExperimentStoreError.lockUnavailable
        }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }
}
