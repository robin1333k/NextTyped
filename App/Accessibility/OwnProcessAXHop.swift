import Foundation

/// Runs an Accessibility read on the right thread. An AX call into our own process is answered
/// in-process on the calling thread, and our windows are SwiftUI, whose accessibility getters trap off
/// the main thread. So a read that may target one of our own windows runs on the main actor; a read of
/// another app stays on the caller's executor, where a slow answer cannot block typing.
enum OwnProcessAXHop {
    static func run<T: Sendable>(ownProcess: Bool, _ body: @escaping @Sendable () -> T) async -> T {
        if ownProcess { return await MainActor.run { body() } }
        return body()
    }
}
