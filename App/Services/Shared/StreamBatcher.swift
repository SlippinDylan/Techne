import Foundation
import os

nonisolated final class StreamBatcher: Sendable {
    enum Stream { case stdout, stderr }

    private struct Batch {
        var tails: [Stream: Data] = [:]
        var text = ""
        var scheduled = false
    }

    private let state = OSAllocatedUnfairLock(initialState: Batch())
    private let onOutput: @Sendable (String) -> Void
    private let queue: DispatchQueue

    init(onOutput: @escaping @Sendable (String) -> Void, queue: DispatchQueue) {
        self.onOutput = onOutput
        self.queue = queue
    }

    func process(_ data: Data, stream: Stream) {
        let schedule = state.withLock { batch in
            var bytes = batch.tails.removeValue(forKey: stream) ?? Data()
            bytes.append(data)
            let end = Self.completePrefixEnd(in: bytes)
            batch.text += String(decoding: bytes[..<end], as: UTF8.self)
            if end < bytes.endIndex { batch.tails[stream] = Data(bytes[end...]) }
            guard !batch.scheduled, !batch.text.isEmpty else { return false }
            batch.scheduled = true
            return true
        }
        if schedule {
            queue.asyncAfter(deadline: .now() + .milliseconds(100)) { [self] in
                let output = state.withLock { batch in
                    defer { batch.text = ""; batch.scheduled = false }
                    return batch.text
                }
                if !output.isEmpty { onOutput(output) }
            }
        }
    }

    private static func completePrefixEnd(in data: Data) -> Data.Index {
        for index in data.indices.suffix(3).reversed() {
            let byte = data[index]
            if byte & 0xc0 == 0x80 { continue }
            let length: Int
            switch byte {
            case 0xc2...0xdf: length = 2
            case 0xe0...0xef: length = 3
            case 0xf0...0xf4: length = 4
            default: return data.endIndex
            }
            return data.endIndex - index < length ? index : data.endIndex
        }
        return data.endIndex
    }

    func flush() async -> String {
        // A delivery can be awaiting the main actor; never block that actor on the queue.
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                let final = state.withLock { batch in
                    defer { batch = Batch() }
                    return batch.text + [.stdout, .stderr].compactMap { batch.tails[$0] }
                        .map { String(decoding: $0, as: UTF8.self) }.joined()
                }
                continuation.resume(returning: final)
            }
        }
    }
}
