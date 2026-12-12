import CryptoKit
import Darwin
import Foundation

/// Serializes cooperating macagenda writers and records verified creates.
/// Call lookup, begin and finish within one withLock scope. A missing receipt is
/// the only state that permits a new attempt. Pending receipts never expire.
@MainActor
public final class WriteJournal {
    private struct Receipt: Codable {
        let version: Int
        let fingerprint: String
        let id: String?
    }

    private let directory: URL
    private let wait: Duration
    private var lockedDirectory: Int32?
    private let unavailable = CLIError(
        code: "STATE_UNAVAILABLE",
        message: "Cannot securely access the local macagenda write journal."
    )
    private let uncertain = CLIError(
        code: "OUTCOME_UNKNOWN",
        message: "The previous create cannot be confirmed. Reconcile with the destination before retrying."
    )

    public convenience init(directory: URL? = nil) {
        self.init(directory: directory ?? URL.applicationSupportDirectory.appending(path: "macagenda"),
                  wait: .seconds(5))
    }

    init(directory: URL, wait: Duration) {
        self.directory = directory
        self.wait = wait
    }

    public func withLock<T: Sendable>(_ operation: @MainActor () async throws -> T) async throws -> T {
        try Task.checkCancellation()
        // The directory itself is stable across atomic receipt replacements.
        let fd = try openDirectory()
        defer { close(fd) }
        let deadline = ContinuousClock.now.advanced(by: wait)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR else { throw unavailable }
            guard ContinuousClock.now < deadline else {
                throw CLIError(code: "WRITE_BUSY", message: "Another macagenda write is in progress.")
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        lockedDirectory = fd
        defer { lockedDirectory = nil }
        try Task.checkCancellation()
        return try await operation()
    }

    /// Returns a previously verified ID. A failed read, mismatched input or
    /// uncertain outcome must not be interpreted as permission to create.
    public func lookup(key: String, request: Data) throws -> String? {
        guard let receipt = try read(key: key, request: request) else { return nil }
        guard let id = receipt.id, !id.isEmpty else { throw uncertain }
        return id
    }

    public func begin(key: String, request: Data) throws {
        guard try lookup(key: key, request: request) == nil else {
            throw CLIError(code: "IDEMPOTENCY_CONFLICT", message: "This key already has a verified result.")
        }
        // Persist before calling EventKit. A partial write is treated as unknown.
        try save(Receipt(version: 1, fingerprint: digest(request), id: nil), key: key)
    }

    public func finish(key: String, request: Data, id: String) throws {
        do {
            guard !id.isEmpty, let receipt = try read(key: key, request: request),
                  receipt.id == nil else { throw uncertain }
            try save(Receipt(version: 1, fingerprint: receipt.fingerprint, id: id), key: key)
        } catch {
            // The remote operation may already have succeeded.
            throw uncertain
        }
    }

    private func openDirectory() throws -> Int32 {
        guard directory.isFileURL else { throw unavailable }
        let path = directory.path
        if mkdir(path, 0o700) != 0 && errno != EEXIST { throw unavailable }
        let fd = open(path, O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW | O_RDONLY)
        guard fd >= 0 else { throw unavailable }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o077 == 0 else {
            close(fd)
            throw unavailable
        }
        return fd
    }

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func filename(_ key: String) throws -> String {
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CLIError(code: "INVALID_ARGUMENT", message: "The idempotency key cannot be blank.")
        }
        return digest(Data(key.utf8)) + ".json"
    }

    private func read(key: String, request: Data) throws -> Receipt? {
        guard let directoryFD = lockedDirectory else { throw unavailable }
        let fd = openat(directoryFD, try filename(key), O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
        if fd == -1 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw unavailable }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o077 == 0,
              info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { throw unavailable }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard (1...65_536).contains(info.st_size),
              let data = try? file.read(upToCount: Int(info.st_size)), data.count == info.st_size,
              let receipt = try? JSONDecoder().decode(Receipt.self, from: data),
              receipt.version == 1 else { throw uncertain }
        guard receipt.fingerprint == digest(request) else {
            throw CLIError(code: "IDEMPOTENCY_CONFLICT", message: "This key was used for another request.")
        }
        return receipt
    }

    private func save(_ receipt: Receipt, key: String) throws {
        guard let directoryFD = lockedDirectory else { throw unavailable }
        let name = try filename(key)
        let replacement = receipt.id != nil
        let path = replacement ? ".\(UUID().uuidString).tmp" : name
        let fd = openat(directoryFD, path, O_WRONLY | O_CLOEXEC | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw unavailable }
        defer {
            close(fd)
            if replacement { unlinkat(directoryFD, path, 0) }
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        do {
            let data = try JSONEncoder().encode(receipt)
            guard data.count <= 65_536 else { throw unavailable }
            try file.write(contentsOf: data)
            try file.synchronize()
        } catch {
            throw unavailable
        }
        if replacement && renameat(directoryFD, path, directoryFD, name) != 0 { throw unavailable }
        guard fsync(directoryFD) == 0 else { throw unavailable }
    }
}
