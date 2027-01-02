import Foundation

/// At most one delayed refresh can be pending. Repeated notifications in a burst
/// share it, and an explicit synchronous refresh cancels the pending work.
@MainActor final class RefreshCoalescer {
    private let delay: UInt64
    private var pending: Task<Void, Never>?

    init(delayNanoseconds: UInt64 = 150_000_000) {
        delay = delayNanoseconds
    }

    func schedule(_ work: @escaping @MainActor () -> Void) {
        guard pending == nil else { return }
        let delay = self.delay
        pending = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: delay) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.pending = nil
            work()
        }
    }

    func cancel() {
        pending?.cancel()
        pending = nil
    }

    deinit { pending?.cancel() }
}

enum DimmingPolicy {
    /// Do not retain fully bright or disconnected display IDs.
    static func retained<ID: Hashable>(_ values: [ID: Float], eligible: Set<ID>) -> [ID: Float] {
        values.filter { eligible.contains($0.key) && $0.value < 1 }
    }

    static func value(_ brightness: Float) -> Float? {
        brightness < 1 ? brightness : nil
    }
}
