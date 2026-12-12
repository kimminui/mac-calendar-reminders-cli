import AgendaCore
import Foundation
import Testing
@testable import AgendaEventKit

@MainActor
struct TimedRequestTests {
    @Test func duplicateCompletionIsConsumedOnce() async throws {
        let value = try await TimedRequest<Int>.run(timeout: .seconds(2)) { finish in
            finish(.success(42))
            finish(.success(42))
            return { Issue.record("Successful fetch was cancelled.") }
        }
        #expect(value == 42)
    }

    @Test func timeoutCancelsEvenWithoutCallback() async throws {
        var cancellations = 0
        do {
            _ = try await TimedRequest<Int>.run(timeout: .milliseconds(10)) { finish in
                return {
                    cancellations += 1
                    finish(.success(1)) // Delayed callback must not double resume.
                }
            }
            Issue.record("Expected timeout")
        } catch let error as CLIError {
            #expect(error.code == "TIMEOUT")
        }
        #expect(cancellations == 1)
    }

    @Test func taskCancellationStopsFetch() async throws {
        let (stream, started) = AsyncStream<Void>.makeStream()
        var cancellations = 0
        let operation = Task {
            try await TimedRequest<Int>.run(timeout: .seconds(2)) { _ in
                started.yield()
                started.finish()
                return { cancellations += 1 }
            }
        }
        for await _ in stream { operation.cancel() }
        do {
            _ = try await operation.value
            Issue.record("Expected cancellation")
        } catch let error as CLIError {
            #expect(error.code == "CANCELLED")
        }
        #expect(cancellations == 1)
    }

    @Test func nativeErrorsPropagate() async throws {
        let expected = CLIError(code: "FETCH_FAILED", message: "Synthetic failure.")
        do {
            _ = try await TimedRequest<Int>.run(timeout: .seconds(2)) { finish in
                finish(.failure(expected))
                return nil
            }
            Issue.record("Expected fetch failure")
        } catch let error as CLIError {
            #expect(error == expected)
        }
    }
}
