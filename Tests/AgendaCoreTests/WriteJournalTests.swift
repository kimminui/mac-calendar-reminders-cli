import Darwin
import Foundation
import Testing
@testable import AgendaCore

@MainActor
struct WriteJournalTests {
    private let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let key = "fictional-account/../weekly-request"
    private let request = Data("Fictional confidential meeting title".utf8)

    private func expectError(
        _ code: String, _ operation: () async throws -> Void
    ) async throws {
        do {
            try await operation()
            Issue.record("Expected \(code)")
        } catch let error as CLIError {
            #expect(error.code == code)
        }
    }

    @Test func replaySurvivesReopeningAndStoresOnlyHashesAndIdentifier() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = WriteJournal(directory: directory)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        try await first.withLock {
            #expect(try first.lookup(key: key, request: request) == nil)
            try first.begin(key: key, request: request)
            try first.finish(key: key, request: request, id: "verified-id")
        }
        let next = WriteJournal(directory: directory)
        try await next.withLock {
            #expect(try next.lookup(key: key, request: request) == "verified-id")
            try await expectError("IDEMPOTENCY_CONFLICT") {
                _ = try next.lookup(key: key, request: Data("other input".utf8))
            }
            try await expectError("IDEMPOTENCY_CONFLICT") {
                try next.begin(key: key, request: request)
            }
        }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        #expect(files.count == 1)
        let receipt = try #require(files.first)
        #expect(receipt.lastPathComponent.count == 64 + ".json".count)
        let contents = try String(contentsOf: receipt, encoding: .utf8)
        #expect(!contents.contains("fictional-account"))
        #expect(!contents.contains("confidential"))
        #expect(contents.contains("verified-id"))
        for (url, expected) in [(directory, 0o700), (receipt, 0o600)] {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            #expect(attributes[.posixPermissions] as? Int == expected)
        }
    }

    @Test func interruptedWriteAndCorruptReceiptBothBlockRetry() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = WriteJournal(directory: directory)
        try await expectError("INTERRUPTED") {
            try await first.withLock {
                try first.begin(key: key, request: request)
                throw CLIError(code: "INTERRUPTED", message: "Simulated interruption after saving.")
            }
        }
        let next = WriteJournal(directory: directory)
        try await next.withLock {
            try await expectError("OUTCOME_UNKNOWN") { try next.begin(key: key, request: request) }
            try await expectError("IDEMPOTENCY_CONFLICT") {
                _ = try next.lookup(key: key, request: Data())
            }
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            let file = try #require(files.first)
            let handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: 3)
            try handle.close()
            try await expectError("OUTCOME_UNKNOWN") { try next.begin(key: key, request: request) }
        }
    }

    private func createOnce() async throws -> String {
        let journal = WriteJournal(directory: directory)
        return try await journal.withLock {
            if let id = try journal.lookup(key: key, request: request) { return id }
            try journal.begin(key: key, request: request)
            let id = UUID().uuidString
            // Let the other MainActor task attempt to take the journal lock.
            try await Task.sleep(for: .milliseconds(40))
            try journal.finish(key: key, request: request, id: id)
            return id
        }
    }

    @Test func concurrentCreatesShareOneResult() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        async let first = createOnce()
        async let second = createOnce()
        let results = try await [first, second]
        #expect(Set(results).count == 1)
    }

    @Test func lockTimeoutAndCancellationDoNotBreakTheOwner() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let owner = WriteJournal(directory: directory)
        let waiter = WriteJournal(directory: directory, wait: .milliseconds(30))
        try await owner.withLock {
            try await expectError("WRITE_BUSY") {
                try await waiter.withLock { _ = Issue.record("Concurrent access") }
            }
            let task = Task {
                try await waiter.withLock { _ = Issue.record("Canceled operation ran") }
            }
            task.cancel()
            do {
                try await task.value
                Issue.record("Expected CancellationError")
            } catch is CancellationError {}
            try owner.begin(key: key, request: request)
            try owner.finish(key: key, request: request, id: "saved")
        }
        try await waiter.withLock {
            let recovered = try waiter.lookup(key: key, request: request)
            #expect(recovered == "saved")
        }
    }

    @Test func refusesUnsafePermissionsBlankKeysAndSymlinks() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = WriteJournal(directory: directory)
        try await journal.withLock {
            try await expectError("INVALID_ARGUMENT") { try journal.begin(key: " \n", request: request) }
        }
        let symlink = directory.appending(path: "link")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: directory)
        try await expectError("STATE_UNAVAILABLE") {
            try await WriteJournal(directory: symlink).withLock { _ = Issue.record("Followed a symlink") }
        }
        #expect(chmod(directory.path, 0o755) == 0)
        try await expectError("STATE_UNAVAILABLE") {
            try await journal.withLock { _ = Issue.record("Insecure directory") }
        }
    }
}
