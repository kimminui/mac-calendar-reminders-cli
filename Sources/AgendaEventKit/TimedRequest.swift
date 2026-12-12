import AgendaCore
import Foundation

/// The native cancellation API prevents the normal completion from running.
/// Serialize all paths on the main actor and take the continuation exactly once.
@MainActor
final class TimedRequest<Value: Sendable> {
    typealias Finish = @Sendable (Result<Value, CLIError>) -> Void
    typealias Cancel = @MainActor () -> Void
    private var pending: CheckedContinuation<Value, Error>?
    private var timer: Task<Void, Never>?
    private var cancel: Cancel?

    static func run(
        timeout: Duration,
        start: @MainActor (@escaping Finish) -> Cancel?
    ) async throws -> Value {
        let request = TimedRequest()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                request.pending = continuation
                request.timer = Task {
                    do {
                        try await Task.sleep(for: timeout)
                        request.finish(.failure(CLIError(code: "TIMEOUT", message: "EventKit request timed out.")),
                                       stopNative: true)
                    } catch { /* Another path already finished. */ }
                }
                request.cancel = start { [weak request] result in
                    Task { @MainActor in request?.finish(result) }
                }
            }
        } onCancel: {
            Task { @MainActor in
                request.finish(.failure(CLIError(code: "CANCELLED", message: "EventKit request cancelled.")),
                               stopNative: true)
            }
        }
    }

    private func finish(_ result: Result<Value, CLIError>, stopNative: Bool = false) {
        guard let continuation = pending else { return }
        pending = nil
        timer?.cancel()
        timer = nil
        if stopNative { cancel?() }
        cancel = nil
        continuation.resume(with: result.mapError { $0 as Error })
    }
}
