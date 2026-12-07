//
//  ProcessUtils.swift
//  Techne
//
//  Created by SlippinDylan on 2026/3/12.
//

import Foundation
import os

enum ProcessUtils {
    nonisolated struct CaptureResult: Sendable {
        let terminationStatus: Int32
        let standardOutput: Data
        let standardError: Data
        let outputByteCount: Int
    }

    nonisolated static func runAndCapture(_ process: Process, outputLimit: Int? = nil) async throws -> CaptureResult {
        let output = LockedDataBuffer(limit: outputLimit)
        let errors = LockedDataBuffer()
        let status = try await runStreaming(process, onOutput: output.append, onError: errors.append)
        return CaptureResult(terminationStatus: status, standardOutput: output.data, standardError: errors.data, outputByteCount: output.byteCount)
    }

    private enum ProcessEvent: Sendable {
        case exit(Int32)
        case endOfFile
    }

    nonisolated static func runStreaming(
        _ process: Process, terminateOnError: Bool = true, onStart: @Sendable (Process) throws -> Void = { _ in },
        onOutput: @escaping @Sendable (Data) -> Void, onError: @escaping @Sendable (Data) -> Void
    ) async throws -> Int32 {
        try Task.checkCancellation()
        let events = AsyncStream<ProcessEvent>.makeStream()
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        func read(_ pipe: Pipe, consume: @escaping @Sendable (Data) -> Void) {
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    events.continuation.yield(.endOfFile)
                } else {
                    consume(data)
                }
            }
        }
        read(output, consume: onOutput)
        read(errors, consume: onError)
        process.terminationHandler = { events.continuation.yield(.exit($0.terminationStatus)) }
        defer {
            output.fileHandleForReading.readabilityHandler = nil
            errors.fileHandleForReading.readabilityHandler = nil
            events.continuation.finish()
        }
        try process.run()
        do {
            try onStart(process)
            var openPipes = 2
            var status: Int32?
            // Cancellation ends iteration even if a descendant still owns a writer.
            for await event in events.stream {
                try Task.checkCancellation()
                switch event {
                case .exit(let code): status = code
                case .endOfFile: openPipes -= 1
                }
                if let status, openPipes == 0 { return status }
            }
            throw CancellationError()
        } catch {
            if terminateOnError && process.isRunning { kill(process.processIdentifier, SIGKILL) }
            throw error
        }
    }

    nonisolated static func runAndWaitForTermination(_ process: Process) async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { terminatedProcess in
                continuation.resume(returning: terminatedProcess.terminationStatus)
            }

            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }
}

private final class LockedDataBuffer: Sendable {
    private struct Storage: Sendable {
        var bytes = Data()
        var count = 0
    }

    private let storage = OSAllocatedUnfairLock(initialState: Storage())
    private let limit: Int?

    nonisolated init(limit: Int? = nil) { self.limit = limit }

    nonisolated func append(_ data: Data) {
        storage.withLock { buffer in
            buffer.count += data.count
            if let limit {
                buffer.bytes.append(data.prefix(max(0, limit - buffer.bytes.count)))
            } else {
                buffer.bytes.append(data)
            }
        }
    }

    nonisolated var data: Data { storage.withLock { $0.bytes } }
    nonisolated var byteCount: Int { storage.withLock { $0.count } }
}
