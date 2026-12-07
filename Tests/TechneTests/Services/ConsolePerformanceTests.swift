import AppKit
import Foundation
import Observation
import Testing
import os
@testable import Techne

@MainActor
struct ConsolePerformanceTests {
    @Test
    func customAttributedContentTriggersReplaceWhenLogsChangeWithoutDuplicating() {
        var cache = ConsoleTextViewport.RenderCache()
        #expect(cache.update(text: "first", placeholder: false, padding: 8, width: 400, hasCustomAttributes: true) == .replace)
        #expect(cache.update(text: "first", placeholder: false, padding: 8, width: 400, hasCustomAttributes: true) == .unchanged)
        #expect(cache.update(text: "first\nsecond", placeholder: false, padding: 8, width: 400, hasCustomAttributes: true) == .replace)
    }

    @Test
    func partialProgressLinesAreDeliveredWhileSplitControlSignalsRemainHidden() {
        let interpreter = StartupOutputInterpreter()
        #expect(interpreter.consume("progress: 50%").visibleOutput == "progress: 50%")
        #expect(interpreter.consume("\rprogress: 100%__TECHNE_").visibleOutput == "\rprogress: 100%")
        let control = interpreter.consume("STARTUP_PHASE__:start\r\nready\n")
        #expect(control.events == [.phaseStarted(.start)])
        #expect(control.visibleOutput == "ready\n")
        #expect(interpreter.flush().visibleOutput.isEmpty)
    }

    @Test
    func splitErrorKeywordsAreLoggedOncePerLineIncludingUnterminatedTail() {
        let interpreter = StartupOutputInterpreter()
        let first = interpreter.consume("ordinary output\ner")
        #expect(first.visibleOutput == "ordinary output\ner")
        #expect(first.logMessages.isEmpty)
        let second = interpreter.consume("ror: EADDRINUSE")
        #expect(second.visibleOutput == "ror: EADDRINUSE")
        #expect(second.logMessages.isEmpty)
        #expect(interpreter.consume("\nwa").logMessages == ["error: EADDRINUSE"])
        #expect(interpreter.consume("rn: stopped").logMessages.isEmpty)
        #expect(interpreter.flush().logMessages == ["warn: stopped"])
        #expect(interpreter.flush().logMessages.isEmpty)
    }

    @Test
    func continuousProgressKeepsBoundedStateAndMatchesBeyondThePreview() {
        let interpreter = StartupOutputInterpreter()
        let progress = String(repeating: "\rprogress 80% 🙂", count: 300)
        let preview = String(progress.prefix(500))
        for _ in 0..<256 {
            let batch = interpreter.consume(progress)
            #expect(batch.visibleOutput == progress)
            #expect(batch.logMessages.isEmpty)
            #expect(interpreter.bufferedByteCount < 4096)
        }
        #expect(interpreter.consume("er").logMessages.isEmpty)
        #expect(interpreter.consume("ror: EADDRINUSE").logMessages.isEmpty)
        #expect(interpreter.flush().logMessages == [preview])
        #expect(interpreter.bufferedByteCount == 0)

        let combining = String(repeating: "\u{301}", count: 10_000)
        for _ in 0..<8 {
            _ = interpreter.consume(combining)
            #expect(interpreter.bufferedByteCount < 8400)
        }
        #expect(interpreter.flush().logMessages.isEmpty)

        let marker = ProjectStartupCoordinator.controlSignalPrefix
        #expect(interpreter.consume(marker).visibleOutput.isEmpty)
        #expect(interpreter.consume(progress).visibleOutput == marker + progress)
        #expect(interpreter.bufferedByteCount < 4096)
        #expect(interpreter.flush().events.isEmpty)
    }

    @Test
    func unchangedContentAndResizesDoNotReplaceConsoleText() {
        var cache = ConsoleTextViewport.RenderCache()
        let text = String(repeating: "line\n", count: 5000)
        #expect(cache.update(text: text, placeholder: false, padding: 8, width: 1) == .unchanged)
        #expect(cache.lastWidth == nil)
        #expect(cache.update(text: text, placeholder: false, padding: 8, width: 400) == .replace)
        #expect(cache.update(text: text, placeholder: false, padding: 8, width: 400) == .unchanged)
        #expect(cache.update(text: text, placeholder: false, padding: 8, width: 320) == .layout)
        #expect(cache.update(text: text, placeholder: false, padding: 12, width: 320) == .layout)
        #expect(cache.update(text: text + "增量🙂", placeholder: false, padding: 12, width: 320) == .append("增量🙂"))
        #expect(cache.update(text: "…", placeholder: true, padding: 12, width: 320) == .replace)
        #expect(cache.update(text: "…", placeholder: false, padding: 12, width: 320) == .replace)
    }

    @Test
    func rollingFullTerminalPreservesSelectedUTF16TextAcrossSkippedFrames() throws {
        let buffer = ProjectTerminalBufferStore()
        buffer.append("🙂🙂selected" + String(repeating: "x", count: 49_990))
        var cache = ConsoleTextViewport.RenderCache()
        var selected = (buffer.text as NSString).range(of: "selected")
        func update() -> ConsoleTextViewport.RenderCache.Change {
            cache.update(text: buffer.text, placeholder: false, padding: 8, width: 400, position: buffer.position)
        }
        #expect(update() == .replace)
        buffer.append("a")
        buffer.append("b")
        #expect(update() == .roll(removedUTF16: 4, suffix: "ab"))
        selected = ConsoleTextViewport.selection(selected, afterTrimming: 4)
        #expect((buffer.text as NSString).substring(with: selected) == "selected")
        buffer.append("c")
        #expect(update() == .roll(removedUTF16: 1, suffix: "c"))
        selected = ConsoleTextViewport.selection(selected, afterTrimming: 1)
        #expect((buffer.text as NSString).substring(with: selected) == "elected")
    }

    @Test
    func terminalBufferKeepsGraphemesAndIsolatesObservers() {
        let first = ProjectTerminalBufferStore(limit: 3)
        let other = ProjectTerminalBufferStore(limit: 3)
        let invalidated = OSAllocatedUnfairLock(initialState: false)
        first.append("ab")
        withObservationTracking {
            _ = first.hasOutput
            _ = other.text
        } onChange: { invalidated.withLock { $0 = true } }
        first.append("\u{301}中🙂")
        #expect(first.text == "b\u{301}中🙂")
        #expect(!invalidated.withLock { $0 })
        first.append("   ")
        #expect(!first.hasOutput)
        #expect(invalidated.withLock { $0 })
    }

    @Test
    func splitUTF8RemainsIndependentAcrossPipes() async {
        let received = OSAllocatedUnfairLock(initialState: "")
        let batcher = StreamBatcher(onOutput: { value in received.withLock { $0 += value } },
                                    queue: DispatchQueue(label: "test.utf8"))
        let emoji = Data("🙂".utf8)
        batcher.process(emoji.prefix(2), stream: .stdout)
        for byte in "中".utf8 { batcher.process(Data([byte]), stream: .stderr) }
        batcher.process(emoji.suffix(2), stream: .stdout)
        let final = await batcher.flush()
        #expect(received.withLock { $0 } + final == "中🙂")
    }

    @Test
    func sustainedStreamDeliversBeforeTheProducerFinishes() async throws {
        let emitted = OSAllocatedUnfairLock(initialState: [String]())
        let batcher = StreamBatcher(onOutput: { value in emitted.withLock { $0.append(value) } },
                                    queue: DispatchQueue(label: "test.throttle"))
        var sent = 0
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while emitted.withLock({ $0.count }) < 2 && .now < deadline {
            batcher.process(Data("x".utf8), stream: .stdout)
            sent += 1
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(emitted.withLock { $0.count } >= 2)
        let final = await batcher.flush()
        #expect(emitted.withLock { $0.joined() } + final == String(repeating: "x", count: sent))
    }

    @Test
    func renderCacheSupportsNewestFirstPrependAndTailTrim() {
        var cache = ConsoleTextViewport.RenderCache()
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        func update(_ ids: [(UUID, Int)], width: CGFloat = 500) -> ConsoleTextViewport.RenderCache.Change {
            cache.update(
                text: "",
                placeholder: false,
                padding: 18,
                width: width,
                hasCustomAttributes: true,
                lineIDs: ids.map(\.0),
                lineUTF16Lengths: ids.map(\.1)
            )
        }

        #expect(update([(c, 4), (b, 6), (a, 5)]) == .replace)
        #expect(update([(c, 4), (b, 6), (a, 5)]) == .unchanged)
        // New entry prepended at top and oldest evicted at bottom: removes "\nAAAAA" (1 + 5 = 6 UTF-16).
        #expect(update([(d, 3), (c, 4), (b, 6)]) == .prepend(addedCount: 1, removedTailUTF16: 6))
        // Different subset (e.g. filter cleared) falls back cleanly to full replace.
        #expect(update([(d, 3), (c, 4), (b, 6), (a, 5)]) == .replace)
    }

    @Test
    func prependingLogLinesPreservesFullDocumentHeightAndShiftsSelectionOnce() {
        let initialLines = (0..<60).map { index in
            ConsoleTextViewport.AttributedLine(
                id: UUID(),
                content: NSAttributedString(string: "line-\(index) sample log entry")
            )
        }
        let prepended = ConsoleTextViewport.AttributedLine(
            id: UUID(),
            content: NSAttributedString(string: "newest")
        )
        var viewport = ConsoleTextViewport(
            text: "",
            attributedLines: initialLines,
            isPlaceholder: false,
            padding: 12,
            autoScroll: false,
            useDarkAppearance: true
        )
        let scrollView = viewport.makeScrollView()
        let textView = viewport.makeTextView(padding: 12)
        scrollView.documentView = textView
        scrollView.frame = NSRect(x: 0, y: 0, width: 480, height: 220)
        scrollView.layoutSubtreeIfNeeded()

        let coordinator = viewport.makeCoordinator()
        viewport.render(in: scrollView, coordinator: coordinator)
        let initialHeight = textView.frame.height
        #expect(initialHeight > 500)

        let anchorRange = NSRange(location: 10, length: 6)
        textView.setSelectedRange(anchorRange)

        viewport.attributedLines = [prepended] + initialLines
        viewport.render(in: scrollView, coordinator: coordinator)

        #expect(textView.frame.height > initialHeight)
        let prefixDelta = prepended.utf16Length + 1 // Includes inserted newline separator.
        #expect(textView.selectedRange() == NSRange(location: anchorRange.location + prefixDelta, length: anchorRange.length))
    }
}
