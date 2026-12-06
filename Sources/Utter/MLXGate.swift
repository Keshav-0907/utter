import Foundation
import MLX

/// Runs MLX work one job at a time. Qwen3-ASR and the cleanup models share MLX's single
/// GPU queue, and evaluating two models from different threads at once is not safe.
///
/// Speech recognition is `.high` priority: it goes ahead of any cleanup work still waiting,
/// so loading or warming the cleanup model never holds up the transcript.
actor MLXGate {
    enum Priority { case normal, high }

    static let shared = MLXGate()

    /// MLX keeps freed GPU buffers in a pool for reuse, and by default that pool may grow to
    /// gigabytes. Utter runs one short job at a time, so a small pool costs nothing in speed
    /// and keeps the app's memory close to the size of the models themselves.
    static let cacheLimitBytes = 256 * 1024 * 1024

    private init() {
        Memory.cacheLimit = Self.cacheLimitBytes
    }

    /// Returns pooled GPU buffers to the system, e.g. after a model is unloaded.
    func releaseUnusedMemory() {
        Memory.clearCache()
    }

    private var busy = false
    private var urgent: [CheckedContinuation<Void, Never>] = []
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private func acquire(_ priority: Priority) async {
        if busy {
            await withCheckedContinuation { continuation in
                if priority == .high { urgent.append(continuation) } else { waiters.append(continuation) }
            }
        } else {
            busy = true
        }
    }

    private func release() {
        // Ownership passes straight to the next waiter; `busy` stays true.
        if !urgent.isEmpty {
            urgent.removeFirst().resume()
        } else if !waiters.isEmpty {
            waiters.removeFirst().resume()
        } else {
            busy = false
        }
    }

    nonisolated func run<T: Sendable>(priority: Priority = .normal, _ work: @Sendable () async throws -> T) async throws -> T {
        await acquire(priority)
        do {
            let result = try await work()
            await release()
            return result
        } catch {
            await release()
            throw error
        }
    }
}
