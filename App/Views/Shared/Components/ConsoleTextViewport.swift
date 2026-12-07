import AppKit
import Combine
import SwiftUI

struct ConsoleTextViewport: NSViewRepresentable {
    struct AttributedLine {
        let id: UUID
        let content: NSAttributedString
        var utf16Length: Int { content.length }
    }

    private static let autoFollowTolerance: CGFloat = 24

    let text: String
    var attributedContent: NSAttributedString? = nil
    var attributedLines: [AttributedLine]? = nil
    let isPlaceholder: Bool
    let padding: CGFloat
    var position: ProjectTerminalBufferStore.Position? = nil

    // Embedded consoles follow only at the bottom. The workspace has an explicit toggle.
    var autoScroll: Bool? = nil
    var useDarkAppearance: Bool = false

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = makeScrollView()
        let textView = makeTextView(padding: padding)
        applyAppearance(to: scrollView, textView: textView)
        scrollView.documentView = textView
        let coordinator = context.coordinator
        coordinator.viewport = self
        scrollView.contentView.postsFrameChangedNotifications = true
        coordinator.resize = NotificationCenter.default.publisher(for: NSView.frameDidChangeNotification, object: scrollView.contentView)
            .sink { [weak coordinator, weak scrollView] _ in
                guard let coordinator, let scrollView else { return }
                coordinator.viewport?.render(in: scrollView, coordinator: coordinator)
            }
        render(in: scrollView, coordinator: coordinator)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        if let textView = scrollView.documentView as? NSTextView {
            applyAppearance(to: scrollView, textView: textView)
        }
        context.coordinator.viewport = self
        render(in: scrollView, coordinator: context.coordinator)
    }

    private func applyAppearance(to scrollView: NSScrollView, textView: NSTextView) {
        let appearance = useDarkAppearance ? NSAppearance(named: .darkAqua) : nil
        scrollView.appearance = appearance
        textView.appearance = appearance
        // Disable AppKit color inversion on explicit dark terminal surfaces so bright text stays high-contrast.
        textView.usesAdaptiveColorMappingForDarkAppearance = !useDarkAppearance
    }

    private func render(in scrollView: NSScrollView, coordinator: Coordinator) {
        guard let textView = scrollView.documentView as? NSTextView, let storage = textView.textStorage,
              scrollView.contentSize.height > 0, scrollView.contentSize.width > 1 else { return }
        let width = scrollView.contentSize.width
        let firstLayout = coordinator.cache.lastWidth == nil
        let geometryChanged = width != coordinator.cache.lastWidth || padding != coordinator.cache.lastPadding
        let change = coordinator.cache.update(
            text: text,
            placeholder: isPlaceholder,
            padding: padding,
            width: width,
            position: position,
            hasCustomAttributes: attributedContent != nil || attributedLines != nil,
            lineIDs: attributedLines?.map(\.id),
            lineUTF16Lengths: attributedLines?.map(\.utf16Length)
        )
        let previousHeight = coordinator.lastHeight
        coordinator.lastHeight = scrollView.contentSize.height
        let enabledFollow = autoScroll == true && coordinator.lastAutoScroll != true
        coordinator.lastAutoScroll = autoScroll
        guard change != .unchanged || previousHeight != coordinator.lastHeight || enabledFollow else { return }

        let previous = viewportState(for: scrollView, height: previousHeight)
        var appendedRange: NSRange?
        switch change {
        case .replace:
            if let attributedLines {
                storage.setAttributedString(Self.joinedLines(attributedLines))
            } else {
                storage.setAttributedString(attributedContent ?? attributed(text))
            }
        case .append(let suffix):
            let start = storage.length
            storage.append(attributed(suffix))
            if !geometryChanged { appendedRange = NSRange(location: start, length: storage.length - start) }
        case .prepend(let addedCount, let removedTailUTF16):
            if let attributedLines {
                let prefix = Self.joinedLines(attributedLines.prefix(addedCount))
                if storage.length > removedTailUTF16 {
                    prefix.append(NSAttributedString(string: "\n"))
                }
                storage.beginEditing()
                if removedTailUTF16 > 0, removedTailUTF16 <= storage.length {
                    storage.deleteCharacters(in: NSRange(location: storage.length - removedTailUTF16, length: removedTailUTF16))
                }
                storage.insert(prefix, at: 0)
                storage.endEditing()
                let totalLength = storage.length
                textView.selectedRanges = textView.selectedRanges.compactMap { value in
                    let range = value.rangeValue
                    let start = min(range.location + prefix.length, totalLength)
                    let end = min(NSMaxRange(range) + prefix.length, totalLength)
                    return end >= start ? NSValue(range: NSRange(location: start, length: end - start)) : nil
                }
                if !geometryChanged { appendedRange = NSRange(location: 0, length: prefix.length) }
            } else {
                storage.setAttributedString(attributedContent ?? attributed(text))
            }
        case .roll(let removed, let suffix):
            let selections = textView.selectedRanges.map { NSValue(range: Self.selection($0.rangeValue, afterTrimming: removed)) }
            storage.beginEditing()
            storage.deleteCharacters(in: NSRange(location: 0, length: removed))
            let start = storage.length
            storage.append(attributed(suffix))
            storage.endEditing()
            textView.selectedRanges = selections
            if !geometryChanged { appendedRange = NSRange(location: start, length: storage.length - start) }
        case .layout, .unchanged: break
        }
        if geometryChanged {
            textView.textContainerInset = NSSize(width: padding, height: padding)
            textView.textContainer?.containerSize = NSSize(width: max(width - 2 * padding, 1), height: .greatestFiniteMagnitude)
        }
        if change != .unchanged {
            updateDocumentFrame(for: textView, proposedWidth: width, padding: padding, appendedRange: appendedRange)
        }
        let updated = viewportState(for: scrollView)
        if autoScroll ?? (firstLayout || previous.shouldFollowOutput) {
            scrollToBottom(in: scrollView, viewportState: updated)
        } else {
            restoreViewport(to: previous.originY, in: scrollView, viewportState: updated)
        }
    }

    private static func joinedLines<C: Collection>(_ lines: C) -> NSMutableAttributedString where C.Element == AttributedLine {
        let joined = NSMutableAttributedString()
        for (index, line) in lines.enumerated() {
            if index > 0 { joined.append(NSAttributedString(string: "\n")) }
            joined.append(line.content)
        }
        return joined
    }

    static func selection(_ range: NSRange, afterTrimming count: Int) -> NSRange {
        let start = max(0, range.location - count)
        return NSRange(location: start, length: max(0, NSMaxRange(range) - count) - start)
    }

    private func makeScrollView() -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.backgroundColor = .clear
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.verticalScroller?.controlSize = .small
        scrollView.verticalScrollElasticity = .automatic
        scrollView.horizontalScrollElasticity = .none
        scrollView.automaticallyAdjustsContentInsets = false
        return scrollView
    }

    private func makeTextView(padding: CGFloat) -> NSTextView {
        let textContainer = NSTextContainer(
            size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        )
        textContainer.widthTracksTextView = false
        textContainer.heightTracksTextView = false
        textContainer.lineFragmentPadding = 0

        let layoutManager = NSLayoutManager()
        layoutManager.addTextContainer(textContainer)

        let textStorage = NSTextStorage()
        textStorage.addLayoutManager(layoutManager)

        let textView = NSTextView(frame: .zero, textContainer: textContainer)
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [NSView.AutoresizingMask.width]
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.minSize = NSSize(width: 0, height: 0)
        textView.textContainerInset = NSSize(width: padding, height: padding)
        textView.allowsUndo = false
        textView.usesAdaptiveColorMappingForDarkAppearance = true
        textView.insertionPointColor = .clear
        return textView
    }

    private func attributed(_ text: String) -> NSAttributedString {
        let textColor: NSColor = if useDarkAppearance {
            isPlaceholder
                ? NSColor(calibratedWhite: 0.62, alpha: 1)
                : NSColor(calibratedRed: 0.93, green: 0.95, blue: 0.97, alpha: 1)
        } else {
            isPlaceholder ? NSColor.secondaryLabelColor : NSColor.labelColor
        }
        let paragraph = NSMutableParagraphStyle()
        if useDarkAppearance {
            paragraph.lineSpacing = 3
        }
        let fontSize = useDarkAppearance ? 12.5 : AppConfig.UI.smallFontSize
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
            .foregroundColor: textColor,
            .paragraphStyle: paragraph
        ]
        return NSAttributedString(string: text, attributes: attributes)
    }

    private func scrollToBottom(in scrollView: NSScrollView, viewportState: ViewportState) {
        let bottomPoint = NSPoint(x: 0, y: viewportState.maxLegalOriginY)
        scrollView.contentView.scroll(to: bottomPoint)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func restoreViewport(
        to previousOriginY: CGFloat,
        in scrollView: NSScrollView,
        viewportState: ViewportState
    ) {
        let clampedOriginY = min(max(previousOriginY, 0), viewportState.maxLegalOriginY)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: clampedOriginY))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func updateDocumentFrame(for textView: NSTextView, proposedWidth: CGFloat, padding: CGFloat, appendedRange: NSRange?) {
        let width = max(proposedWidth, 1)
        guard let textContainer = textView.textContainer,
              let layoutManager = textView.layoutManager else {
            textView.frame = NSRect(x: 0, y: 0, width: width, height: 1)
            return
        }

        if let appendedRange {
            layoutManager.ensureLayout(forCharacterRange: appendedRange)
        } else {
            layoutManager.ensureLayout(for: textContainer)
        }

        let textHeight = layoutManager.usedRect(for: textContainer).height
        let totalHeight = ceil(textHeight + (padding * 2))
        textView.frame = NSRect(x: 0, y: 0, width: width, height: max(totalHeight, 1))
    }

    private func viewportState(for scrollView: NSScrollView, height: CGFloat? = nil) -> ViewportState {
        let viewportHeight = max(height ?? scrollView.contentSize.height, 0)
        let documentHeight = max(scrollView.documentView?.frame.height ?? 0, 0)
        let maxLegalOriginY = max(documentHeight - viewportHeight, 0)
        let originY = min(max(scrollView.contentView.bounds.origin.y, 0), maxLegalOriginY)

        return ViewportState(
            originY: originY,
            maxLegalOriginY: maxLegalOriginY,
            shouldFollowOutput: (maxLegalOriginY - originY) <= Self.autoFollowTolerance
        )
    }

    private struct ViewportState {
        let originY: CGFloat
        let maxLegalOriginY: CGFloat
        let shouldFollowOutput: Bool
    }

    final class Coordinator {
        fileprivate var viewport: ConsoleTextViewport?
        fileprivate var resize: AnyCancellable?
        fileprivate var lastAutoScroll: Bool?
        fileprivate var lastHeight: CGFloat?
        fileprivate var cache = RenderCache()
    }

    struct RenderCache {
        enum Change: Equatable {
            case unchanged, replace, append(String), prepend(addedCount: Int, removedTailUTF16: Int), roll(removedUTF16: Int, suffix: String), layout
        }
        private var lastPosition: ProjectTerminalBufferStore.Position?
        private var lastRenderedText: String?
        private var lastLineIDs: [UUID]?
        private var lastLineUTF16Lengths: [Int]?
        private var lastIsPlaceholder: Bool?
        private var lastHasCustomAttributes: Bool?
        private(set) var lastPadding: CGFloat?
        private(set) var lastWidth: CGFloat?

        mutating func update(text: String, placeholder: Bool, padding: CGFloat, width: CGFloat,
                             position: ProjectTerminalBufferStore.Position? = nil,
                             hasCustomAttributes: Bool = false,
                             lineIDs: [UUID]? = nil,
                             lineUTF16Lengths: [Int]? = nil) -> Change {
            guard width > 1 else { return .unchanged }
            defer {
                lastPosition = position
                lastRenderedText = text
                lastLineIDs = lineIDs
                lastLineUTF16Lengths = lineUTF16Lengths
                lastIsPlaceholder = placeholder
                lastHasCustomAttributes = hasCustomAttributes
                lastPadding = padding
                lastWidth = width
            }
            guard lastIsPlaceholder == placeholder, lastHasCustomAttributes == hasCustomAttributes else {
                return .replace
            }
            if let lineIDs, let lineUTF16Lengths, let previousIDs = lastLineIDs, let previousLengths = lastLineUTF16Lengths {
                if lineIDs == previousIDs {
                    return width == lastWidth && padding == lastPadding ? .unchanged : .layout
                }
                if !previousIDs.isEmpty, let firstPreviousID = previousIDs.first,
                   let addedCount = lineIDs.firstIndex(of: firstPreviousID),
                   addedCount > 0, addedCount < lineIDs.count {
                    let remainingCount = lineIDs.count - addedCount
                    if remainingCount <= previousIDs.count,
                       lineIDs.dropFirst(addedCount).elementsEqual(previousIDs.prefix(remainingCount)) {
                        let trimmedCount = previousIDs.count - remainingCount
                        let removedUTF16 = trimmedCount == 0
                            ? 0
                            : trimmedCount + previousLengths.suffix(trimmedCount).reduce(0, +)
                        return .prepend(addedCount: addedCount, removedTailUTF16: removedUTF16)
                    }
                }
                return .replace
            }
            guard let previous = lastRenderedText else { return .replace }
            if let position {
                guard let lastPosition, lastPosition.generation == position.generation else { return .replace }
                let trimmed = position.trimmedUTF16 - lastPosition.trimmedUTF16
                if trimmed > 0 {
                    let length = previous.utf16.count
                    let removed = min(length, trimmed)
                    let suffix = text.utf16.dropFirst(length - removed)
                    return .roll(removedUTF16: removed, suffix: String(decoding: suffix, as: UTF16.self))
                }
            }
            if text == previous {
                return width == lastWidth && padding == lastPadding ? .unchanged : .layout
            }
            if !hasCustomAttributes, text.utf8.starts(with: previous.utf8) {
                return .append(String(decoding: text.utf8.dropFirst(previous.utf8.count), as: UTF8.self))
            }
            return .replace
        }
    }
}
