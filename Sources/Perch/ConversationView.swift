import AppKit
import SwiftUI

/// 메시지를 하나로 이어진 글로 바꾼다. 여러 문단과 메시지를 한 번에 선택해 복사할 수 있다.
enum ConversationText {
    /// 창 너비를 다 쓰는 상자. 보통의 NSTextBlock은 너비가 글자 하나로 줄어들어, 칸이 하나인 표로 만든다.
    final class Box: NSTextTableBlock {
        /// 값이 있으면 글 너비만큼만 차지하고 오른쪽에 붙는다.
        var textWidth: CGFloat?

        func fit(in available: CGFloat) {
            guard let textWidth else { return }
            let sides = width(for: .padding, edge: .minX) + width(for: .padding, edge: .maxX)
            setWidth(max(40, available - textWidth - sides), type: .absoluteValueType, for: .margin, edge: .minX)
        }

        convenience init() {
            let table = NSTextTable()
            table.numberOfColumns = 1
            table.setContentWidth(100, type: .percentageValueType)
            self.init(table: table, startingRow: 0, rowSpan: 1, startingColumn: 0, columnSpan: 1)
        }

        /// 배경은 바깥 여백을 빼고 둥글게 칠한다.
        override func drawBackground(withFrame frame: NSRect, in view: NSView?, characterRange: NSRange, layoutManager: NSLayoutManager) {
            guard let backgroundColor else { return super.drawBackground(withFrame: frame, in: view, characterRange: characterRange, layoutManager: layoutManager) }
            let left = width(for: .margin, edge: .minX), top = width(for: .margin, edge: .minY)
            backgroundColor.setFill()
            NSBezierPath(roundedRect: NSRect(x: frame.minX + left, y: frame.minY + top,
                                             width: frame.width - left - width(for: .margin, edge: .maxX),
                                             height: frame.height - top - width(for: .margin, edge: .maxY)), xRadius: 7, yRadius: 7).fill()
        }
    }

    private static let size: CGFloat = 13
    private static let indent: CGFloat = 22

    static func render(_ message: Message) -> NSAttributedString {
        switch message.kind {
        case .bird:
            let result = NSMutableAttributedString()
            for block in MarkdownBlock.parse(message.text) { result.append(render(block)) }
            return result
        case .user:
            let block = Box()
            block.backgroundColor = .controlAccentColor.withAlphaComponent(0.18)
            block.setWidth(8, type: .absoluteValueType, for: .padding)
            block.textWidth = ceil(NSAttributedString(string: message.text, attributes: [.font: NSFont.systemFont(ofSize: size)]).size().width) + 2
            block.setWidth(6, type: .absoluteValueType, for: .margin, edge: .minY)
            block.setWidth(10, type: .absoluteValueType, for: .margin, edge: .maxY)
            return paragraph(message.text, font: .systemFont(ofSize: size), color: .labelColor) { $0.textBlocks = [block]; $0.paragraphSpacing = 0 }
        case .tool:
            return paragraph(message.text.replacingOccurrences(of: "\n", with: " "), font: .monospacedSystemFont(ofSize: 10, weight: .regular), color: .secondaryLabelColor) {
                $0.lineBreakMode = .byTruncatingMiddle
            }
        case .notice:
            return paragraph(message.text, font: .systemFont(ofSize: 12), color: .systemOrange)
        }
    }

    private static func paragraph(_ text: String, font: NSFont, color: NSColor, _ adjust: (NSMutableParagraphStyle) -> Void = { _ in }) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 8
        adjust(style)
        return NSAttributedString(string: text + "\n", attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }

    private static func render(_ block: MarkdownBlock) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 8
        let left = CGFloat(block.depth) * indent
        let color: NSColor = block.quoted ? .secondaryLabelColor : .labelColor
        var outer: [NSTextBlock] = []
        if block.quoted {
            let quote = Box()
            quote.setWidth(3, type: .absoluteValueType, for: .border, edge: .minX)
            quote.setBorderColor(.tertiaryLabelColor)
            quote.setWidth(8, type: .absoluteValueType, for: .padding, edge: .minX)
            quote.setWidth(8, type: .absoluteValueType, for: .margin, edge: .maxY)
            outer = [quote]
            style.paragraphSpacing = 0
        }

        switch block.kind {
        case .paragraph, .heading:
            var font = NSFont.systemFont(ofSize: size)
            if case .heading(let level) = block.kind {
                font = .boldSystemFont(ofSize: level == 1 ? 17 : level == 2 ? 15 : size)
                style.paragraphSpacingBefore = 6
            }
            style.headIndent = left
            style.firstLineHeadIndent = block.marker == nil ? left : max(0, left - indent)
            style.tabStops = [NSTextTab(textAlignment: .left, location: left)]
            style.defaultTabInterval = indent
            if block.depth > 0 { style.paragraphSpacing = 5 }
            style.textBlocks = outer
            let result = NSMutableAttributedString()
            if let marker = block.marker {
                result.append(NSAttributedString(string: marker + "\t", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor]))
            }
            result.append(inline(block.text, font: font, color: color))
            return finish(result, style, font)

        case .code:
            let box = Box()
            box.backgroundColor = .labelColor.withAlphaComponent(0.06)
            box.setWidth(8, type: .absoluteValueType, for: .padding)
            box.setWidth(left, type: .absoluteValueType, for: .margin, edge: .minX)
            box.setWidth(8, type: .absoluteValueType, for: .margin, edge: .maxY)
            style.paragraphSpacing = 0
            style.textBlocks = outer + [box]
            let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            return finish(NSMutableAttributedString(string: String(block.text.characters), attributes: [.foregroundColor: color, .font: font]), style, font)

        case .rule:
            let line = Box()
            line.setWidth(1, type: .absoluteValueType, for: .border, edge: .minY)
            line.setBorderColor(.separatorColor)
            line.setWidth(6, type: .absoluteValueType, for: .margin, edge: .minY)
            style.textBlocks = outer + [line]
            style.paragraphSpacing = 0
            return finish(NSMutableAttributedString(), style, .systemFont(ofSize: 4))

        case .table(let rows):
            let table = NSTextTable()
            table.numberOfColumns = rows.first?.count ?? 1
            table.collapsesBorders = true
            table.setContentWidth(100, type: .percentageValueType)
            // 칸 너비는 가장 긴 내용에 맞춰 나누되, 한쪽이 너무 좁아지지 않게 한다.
            let weights = (0..<table.numberOfColumns).map { column in
                CGFloat(min(max(rows.map { $0[column].characters.count }.max() ?? 0, 6), 24))
            }
            let result = NSMutableAttributedString()
            for (row, cells) in rows.enumerated() {
                for (column, text) in cells.enumerated() {
                    let cell = NSTextTableBlock(table: table, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
                    cell.setContentWidth(weights[column] / weights.reduce(0, +) * 100, type: .percentageValueType)
                    cell.setWidth(4, type: .absoluteValueType, for: .padding)
                    cell.setWidth(row < rows.count - 1 ? 1 : 0, type: .absoluteValueType, for: .border, edge: .maxY)
                    cell.setBorderColor(.separatorColor)
                    let cellStyle = NSMutableParagraphStyle()
                    cellStyle.textBlocks = outer + [cell]
                    let font = NSFont.systemFont(ofSize: 12, weight: row == 0 ? .semibold : .regular)
                    result.append(finish(NSMutableAttributedString(attributedString: inline(text, font: font, color: color)), cellStyle, font))
                }
            }
            // 표 바로 뒤의 글이 붙지 않게 한다.
            let gap = NSMutableParagraphStyle()
            gap.maximumLineHeight = 6
            result.append(finish(NSMutableAttributedString(), gap, .systemFont(ofSize: 4)))
            return result
        }
    }

    private static func finish(_ text: NSMutableAttributedString, _ style: NSParagraphStyle, _ font: NSFont) -> NSAttributedString {
        text.append(NSAttributedString(string: "\n", attributes: [.font: font]))
        text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
        return text
    }

    private static func inline(_ source: AttributedString, font: NSFont, color: NSColor) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for run in source.runs {
            // 문단 안의 줄바꿈은 새 문단으로 세지 않게 한다. 복사할 때 되돌린다.
            let text = String(source[run.range].characters).replacingOccurrences(of: "\n", with: "\u{2028}")
            let intent = run.inlinePresentationIntent ?? []
            var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: color]
            let bold = intent.contains(.stronglyEmphasized)
            if intent.contains(.code) {
                attributes[.font] = NSFont.monospacedSystemFont(ofSize: font.pointSize - 0.5, weight: bold ? .bold : .regular)
                attributes[.backgroundColor] = NSColor.labelColor.withAlphaComponent(0.08)
            } else {
                attributes[.font] = bold ? NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) : font
            }
            if intent.contains(.emphasized) { attributes[.obliqueness] = 0.15 }
            if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link { attributes[.link] = link }
            result.append(NSAttributedString(string: text, attributes: attributes))
        }
        return result
    }

    /// 복사할 글. 표는 칸을 탭으로 나눠 스프레드시트에도 붙여넣을 수 있게 한다.
    static func plain(_ text: NSAttributedString) -> String {
        let whole = text.string as NSString
        var result = "", position = 0
        func cell(at index: Int) -> NSTextTableBlock? {
            guard index < text.length else { return nil }
            return (text.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks.last { !($0 is Box) } as? NSTextTableBlock
        }
        while position < whole.length {
            let range = whole.paragraphRange(for: NSRange(location: position, length: 0))
            var line = whole.substring(with: range)
            if line.hasSuffix("\n"), let here = cell(at: range.location), let next = cell(at: NSMaxRange(range)),
               here.table === next.table, here.startingRow == next.startingRow {
                line = line.dropLast() + "\t"
            }
            result += line
            position = NSMaxRange(range)
        }
        return result.replacingOccurrences(of: "\u{2028}", with: "\n")
    }
}

final class ConversationTextView: NSTextView {
    private(set) var shown: [Message] = []
    private var lengths: [Int] = []
    private(set) var laidWidth: CGFloat = 0

    static func make() -> ConversationTextView {
        // 표와 덩어리 배경은 TextKit 1에서만 그려진다.
        let storage = NSTextStorage(), layout = NSLayoutManager(), container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        container.widthTracksTextView = false
        let view = ConversationTextView(frame: .zero, textContainer: container)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 9, height: 12)
        // 크기를 스스로 맞추게 두면 너비가 바뀔 때마다 전체를 여러 번 계산한다. setWidth에서 한 번만 한다.
        view.isVerticallyResizable = false
        view.autoresizingMask = []
        return view
    }

    /// 바뀐 부분만 고쳐서 선택해둔 글이 풀리지 않게 한다.
    func show(_ messages: [Message]) {
        guard messages != shown, let storage = textStorage else { return }
        // 긴 대화는 오래된 메시지가 앞에서부터 빠진다.
        let dropped = shown.indices.first { messages.starts(with: shown[$0...]) } ?? shown.count
        let removed = lengths.prefix(dropped).reduce(0, +), picked = selectedRange()
        storage.beginEditing()
        if removed > 0 { storage.deleteCharacters(in: NSRange(location: 0, length: removed)) }
        lengths.removeFirst(dropped)
        for message in messages.dropFirst(shown.count - dropped) {
            let text = ConversationText.render(message)
            fitBoxes(in: text)
            storage.append(text)
            lengths.append(text.length)
        }
        storage.endEditing()
        shown = Array(shown[dropped...]) + messages.dropFirst(shown.count - dropped)
        let start = max(0, picked.location - removed), end = max(start, NSMaxRange(picked) - removed)
        fitHeight()
        setSelectedRange(picked.length > 0 && end <= storage.length ? NSRange(location: start, length: end - start) : NSRange(location: storage.length, length: 0))
    }

    private func fitBoxes(in text: NSAttributedString) {
        let available = laidWidth - 2 * (textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0))
        text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length)) { style, _, _ in
            for case let box as ConversationText.Box in (style as? NSParagraphStyle)?.textBlocks ?? [] { box.fit(in: available) }
        }
    }

    /// 줄바꿈을 새 너비로 다시 계산한다. 긴 대화에서는 0.1초쯤 걸린다.
    func setWidth(_ width: CGFloat) {
        // 글 창의 너비는 스크롤 창이 먼저 바꿔놓기도 하므로, 마지막으로 계산한 너비와 비교한다.
        guard width != laidWidth, let storage = textStorage, let textContainer else { return }
        laidWidth = width
        fitBoxes(in: storage)
        textContainer.size = NSSize(width: max(1, width - 2 * textContainerInset.width), height: CGFloat.greatestFiniteMagnitude)
        layoutManager?.invalidateLayout(forCharacterRange: NSRange(location: 0, length: storage.length), actualCharacterRange: nil)
        fitHeight()
    }

    private func fitHeight() {
        guard let layoutManager, let textContainer else { return }
        layoutManager.ensureLayout(for: textContainer)
        setFrameSize(NSSize(width: laidWidth, height: ceil(layoutManager.usedRect(for: textContainer).height) + 2 * textContainerInset.height))
    }

    /// 글자가 있는 줄의 위쪽 자리
    func top(ofCharacter index: Int) -> CGFloat {
        guard let layoutManager, let length = textStorage?.length, length > 0 else { return 0 }
        let glyph = layoutManager.glyphIndexForCharacter(at: min(index, length - 1))
        return layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + textContainerInset.height
    }

    /// `characters`에 걸친 메시지에 앞뒤로 `extra` 글자만큼 더한 묶음과, 그 묶음이 시작하는 글자 위치
    func slice(around characters: NSRange, extra: Int) -> (messages: [Message], start: Int) {
        var picked: [Message] = [], first: Int?, position = 0
        for (message, length) in zip(shown, lengths) {
            if position + length > characters.location - extra, position < NSMaxRange(characters) + extra {
                first = first ?? position
                picked.append(message)
            }
            position += length
        }
        return (picked, first ?? 0)
    }

    /// 오래된 메시지가 앞에서 빠져도 같은 글자를 다시 찾기 위한, 메시지와 그 안의 위치
    func location(of character: Int) -> (id: UUID, offset: Int)? {
        var start = 0
        for (message, length) in zip(shown, lengths) {
            if character < start + length { return (message.id, character - start) }
            start += length
        }
        return nil
    }

    func character(at place: (id: UUID, offset: Int)) -> Int? {
        var start = 0
        for (message, length) in zip(shown, lengths) {
            if message.id == place.id { return start + min(place.offset, length - 1) }
            start += length
        }
        return nil
    }

    func message(at index: Int) -> Message? {
        var end = 0
        for (message, length) in zip(shown, lengths) {
            end += length
            if index < end { return message }
        }
        return nil
    }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func writeSelection(to board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string, let storage = textStorage else { return false }
        let picked = selectedRanges.map { ConversationText.plain(storage.attributedSubstring(from: $0.rangeValue)) }.joined(separator: "\n")
        return board.setString(picked, forType: .string)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        if selectedRange().length > 0 { menu.addItem(ActionItem("선택한 부분 복사") { [weak self] in self?.copy(nil) }) }
        let point = convert(event.locationInWindow, from: nil)
        if let message = message(at: characterIndexForInsertion(at: point)) {
            menu.addItem(ActionItem(message.kind == .bird ? "이 답변 전체 복사 (마크다운)" : "이 메시지 복사") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(message.text, forType: .string)
            })
        }
        menu.addItem(ActionItem("모두 선택") { [weak self] in self?.window?.makeFirstResponder(self); self?.selectAll(nil) })
        return menu
    }
}

/// 맨 아래를 보고 있으면 계속 따라가고, 위를 읽고 있으면 읽던 줄을 붙잡아 둔다.
final class ConversationScrollView: NSScrollView {
    let text = ConversationTextView.make()
    private(set) var pinned = true
    private var adjusting = false
    private var lastSize = NSSize.zero

    /// 창을 끄는 동안 대신 보여주는, 보이는 부분만 담은 글
    private var preview: (holder: NSView, text: ConversationTextView, start: Int, anchor: Int)?

    private final class Holder: NSView { override var isFlipped: Bool { true } }

    convenience init(followsEnd: Bool) {
        self.init(frame: .zero)
        pinned = followsEnd
        drawsBackground = false
        hasVerticalScroller = true
        documentView = text
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: contentView)
    }

    @objc private func scrolled() {
        guard !adjusting, preview == nil, contentView.bounds.size == lastSize else { return }
        pinned = contentView.bounds.maxY >= text.frame.height - 30
    }

    func show(_ messages: [Message], followsEnd: Bool) {
        let follow = followsEnd && (pinned || messages.last?.kind == .user)
        keepingPlace { text.show(messages) }
        if follow { pinned = true; adjust { scrollToEnd() } }
    }

    override func tile() {
        super.tile()
        let size = contentView.bounds.size
        guard size != lastSize, size.width > 1 else { return }
        lastSize = size
        if preview != nil { layoutPreview() } else { keepingPlace { text.setWidth(size.width) } }
    }

    override func viewWillStartLiveResize() {
        super.viewWillStartLiveResize()
        guard preview == nil, let layout = text.layoutManager, let container = text.textContainer, !text.shown.isEmpty else { return }
        let glyphs = layout.glyphRange(forBoundingRect: contentView.bounds.offsetBy(dx: 0, dy: -text.textContainerInset.height), in: container)
        let visible = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let slice = text.slice(around: visible, extra: 1500)
        let holder = Holder(), copy = ConversationTextView.make()
        copy.setWidth(contentView.bounds.width)
        copy.show(slice.messages)
        holder.clipsToBounds = true
        holder.addSubview(copy)
        addSubview(holder, positioned: .above, relativeTo: contentView)
        preview = (holder, copy, slice.start, visible.location)
        layoutPreview()
        text.isHidden = true
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        guard let preview else { return }
        self.preview = nil
        let gap = place(of: preview.anchor)
        adjust {
            text.setWidth(contentView.bounds.width)
            if pinned { scrollToEnd() } else { scroll(toY: text.top(ofCharacter: preview.anchor) - gap) }
        }
        text.isHidden = false
        preview.holder.removeFromSuperview()
    }

    private func layoutPreview() {
        guard let preview else { return }
        let area = contentView.frame
        preview.holder.frame = area
        preview.text.setWidth(area.width)
        let y: CGFloat
        if pinned {
            // 대화가 창보다 짧으면 위에서부터 보인다.
            y = preview.start == 0 ? min(0, area.height - preview.text.frame.height) : area.height - preview.text.frame.height
        } else {
            y = place(of: preview.anchor) - preview.text.top(ofCharacter: preview.anchor - preview.start)
        }
        preview.text.setFrameOrigin(NSPoint(x: 0, y: y))
    }

    /// 읽던 줄이 화면 위쪽에서 얼마나 떨어져 있었는지. 끄는 동안 원래 글은 그대로라 바뀌지 않는다.
    private func place(of character: Int) -> CGFloat { text.top(ofCharacter: character) - contentView.bounds.minY }

    private func keepingPlace(_ change: () -> Void) {
        let old = contentView.bounds.minY, length = text.textStorage?.length ?? 0
        let anchor = length > 0 && !pinned ? text.characterIndexForInsertion(at: NSPoint(x: text.textContainerInset.width, y: old + 1)) : nil
        let gap = anchor.map { text.top(ofCharacter: $0) - old } ?? 0
        let message = anchor.flatMap { text.location(of: $0) }
        adjust {
            change()
            if pinned { scrollToEnd() } else if let message, let now = text.character(at: message) { scroll(toY: text.top(ofCharacter: now) - gap) }
        }
    }

    private func adjust(_ change: () -> Void) {
        let before = adjusting
        adjusting = true
        change()
        adjusting = before
    }

    private func scrollToEnd() { scroll(toY: text.frame.height) }

    private func scroll(toY y: CGFloat) {
        contentView.scroll(to: NSPoint(x: 0, y: max(0, min(y, text.frame.height - contentView.bounds.height))))
        reflectScrolledClipView(contentView)
    }
}

struct ConversationView: NSViewRepresentable {
    let messages: [Message]
    /// 처음에 맨 아래를 보여주고, 맨 아래를 보고 있으면 새 글을 따라 내려간다.
    var followsEnd = true

    func makeNSView(context: Context) -> ConversationScrollView { ConversationScrollView(followsEnd: followsEnd) }

    func updateNSView(_ scroll: ConversationScrollView, context: Context) {
        if scroll.text.shown != messages { scroll.show(messages, followsEnd: followsEnd) }
    }
}
