import AppKit
import CaptureKit

/// One immutable edit. Serializing renders bounds memory use during rapid edits.
/// The queue skips superseded work without keeping the overlay alive.
final class PreparedPNG {
    private static let queue = DispatchQueue(label: "app.catpture.png", qos: .userInitiated)
    private let finished = DispatchGroup()
    // Written once by the worker, read only after the group completes.
    private var result: Result<Data, Error>!

    init(render: @escaping () throws -> Data) {
        Self.queue.async(group: finished) { [weak self] in
            guard self != nil else { return }
            let result = Result { try autoreleasepool(invoking: render) }
            self?.result = result
        }
    }

    func data() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            finished.notify(queue: Self.queue) { continuation.resume(with: self.result) }
        }
    }

    var completedData: Data? {
        guard finished.wait(timeout: .now()) == .success else { return nil }
        return try? result.get()
    }

    /// Publish immediately, even when Return follows mouse-up before encoding ends.
    /// Complete the promise eagerly so the PNG survives quitting Catpture.
    @MainActor func copy(to board: NSPasteboard, completion: @escaping (Result<Bool, Error>) -> Void) {
        if finished.wait(timeout: .now()) == .success {
            completion(result.flatMap { data in
                board.clearContents()
                return Self.write(data, to: board)
            })
            return
        }
        let promise = Promise(self)
        promise.change = board.declareTypes([.png], owner: promise)
        finished.notify(queue: .main) {
            completion(promise.provide(to: board))
        }
    }

    private static func write(_ data: Data, to board: NSPasteboard) -> Result<Bool, Error> {
        board.setData(data, forType: .png) ? .success(true) : .failure(CaptureError("Clipboard unavailable."))
    }

    private final class Promise: NSObject, NSPasteboardTypeOwner {
        var change = 0
        private var png: PreparedPNG?
        private var delivery: Result<Bool, Error>?

        init(_ png: PreparedPNG) { self.png = png }

        func provide(to board: NSPasteboard) -> Result<Bool, Error> {
            guard let png else { return delivery ?? .success(false) }
            // Only a paste that beats the encoder can wait here. The worker
            // never needs the main thread or the pasteboard.
            png.finished.wait()
            defer { self.png = nil }
            guard board.changeCount == change else { return .success(false) }
            let result = png.result.flatMap { PreparedPNG.write($0, to: board) }
            delivery = result
            return result
        }

        func pasteboard(_ sender: NSPasteboard, provideDataForType type: NSPasteboard.PasteboardType) {
            if type == .png { _ = provide(to: sender) }
        }
    }
}
