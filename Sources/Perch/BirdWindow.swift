import AppKit

final class BirdView: NSView {
    /// 발아래 이름표가 차지하는 높이. 이름표 18에 캐릭터와의 간격 6을 더한 값
    static func tagHeight(_ label: Display) -> CGFloat { label == .always ? 24 : 0 }

    static func size(pixel: Double = 3, label: Display = .hover) -> NSSize {
        NSSize(width: 190, height: Double(PixelGrid.height) * pixel + 34 + tagHeight(label))
    }

    var look: Look { didSet { if look != oldValue { needsDisplay = true } } }
    var mood: Mood = .idle { didSet { if mood != oldValue { needsDisplay = true } } }
    var notice: String? { didSet { needsDisplay = true } }
    /// 옅게 그린다. 안내 말풍선(`notice`)만은 읽을 수 있게 또렷이 둔다.
    var faded = false { didSet { needsDisplay = true } }
    var frameIndex = 0 { didSet { needsDisplay = true } }
    var onClick: () -> Void = {}
    var onMoved: () -> Void = {}
    var makeMenu: () -> NSMenu? = { nil }

    private var hovering = false
    private var dragStart: (mouse: NSPoint, origin: NSPoint)?
    private var dragged = false

    init(look: Look) {
        self.look = look
        super.init(frame: NSRect(origin: .zero, size: Self.size(pixel: look.pixel, label: look.label)))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var bubble: String? {
        if let notice { return notice }
        if hovering {
            let parts = (look.label == .hover ? [look.title] : []) + (look.status != .never ? [mood.label] : [])
            if !parts.isEmpty { return parts.joined(separator: " · ") }
        }
        switch mood {
        case .done: return "다 됐어요! 확인해주세요"
        case .waiting: return "대답이 필요해요!"
        case .bye: return "안녕!"
        case .working: return look.status == .always ? mood.label : nil
        case .idle, .sleeping: return nil
        }
    }

    /// 마우스에 반응하는 범위. 말풍선이 뜨는 범위와 클릭되는 범위가 같다.
    var touchAreas: [NSRect] {
        let p = CGFloat(look.pixel), top = headTop
        var areas = [NSRect(x: bounds.midX - 12 * p, y: top, width: 24 * p, height: bounds.height - top)]
        if look.label == .always { areas.append(tagBox(tagText)) }
        // 새에서 말풍선으로 옮겨갈 때 끊기지 않게 사이의 빈틈도 넣는다.
        if let bubble {
            let box = bubbleBox(bubbleText(bubble))
            areas.append(NSRect(x: box.minX, y: box.minY, width: box.width, height: top - box.minY))
        }
        return areas
    }

    /// 지금 동작에서 머리가 가장 높이 올라가는 자리
    private var headTop: CGFloat {
        let jump = switch mood { case .done: 2; case .working, .waiting: 1; case .idle, .sleeping, .bye: 0 }
        let p = CGFloat(look.pixel), art = bounds.height - Self.tagHeight(look.label) - CGFloat(PixelGrid.height) * p
        return art + CGFloat(BirdArt.headTops[look.species] - jump) * p
    }

    override func draw(_ dirtyRect: NSRect) {
        if faded, let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            context.setAlpha(0.25)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            drawBird()
            if notice == nil, let bubble { drawBubble(bubble) }
            context.endTransparencyLayer()
            context.restoreGState()
            if let notice { drawBubble(notice) }
        } else {
            drawBird()
            if let bubble { drawBubble(bubble) }
        }
    }

    private func drawBird() {
        // 완전히 투명한 곳은 macOS가 클릭을 뒤로 넘기므로, 눈에 띄지 않을 만큼만 칠한다.
        let touch = NSBezierPath()
        touch.windingRule = .nonZero
        touchAreas.forEach { touch.appendRect($0) }
        NSColor(white: 0.5, alpha: 0.01).setFill()
        touch.fill()

        let grid = BirdArt.draw(Species.all[look.species], mood: mood, frame: frameIndex, flipped: look.flipped)
        let p = CGFloat(look.pixel)
        let left = (bounds.midX - CGFloat(BirdArt.centerX(flipped: look.flipped)) * p).rounded()
        let top = bounds.height - Self.tagHeight(look.label) - CGFloat(PixelGrid.height) * p
        for y in 0..<PixelGrid.height {
            for x in 0..<PixelGrid.width {
                guard let c = grid[x, y] else { continue }
                NSColor(srgbRed: CGFloat(c >> 16 & 255) / 255, green: CGFloat(c >> 8 & 255) / 255, blue: CGFloat(c & 255) / 255, alpha: 1).setFill()
                NSRect(x: left + CGFloat(x) * p, y: top + CGFloat(y) * p, width: p, height: p).fill()
            }
        }
        if look.label == .always { drawTag() }
    }

    private var tagText: NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = .center
        return NSAttributedString(string: look.title, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white, .paragraphStyle: style,
        ])
    }

    private func tagBox(_ string: NSAttributedString) -> NSRect {
        let width = min(ceil(string.size().width) + 14, bounds.width)
        return NSRect(x: ((bounds.width - width) / 2).rounded(), y: bounds.height - 18, width: width, height: 18)
    }

    private func drawTag() {
        let string = tagText, box = tagBox(string)
        NSColor(white: 0.12, alpha: 0.82).setFill()
        NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
        string.draw(in: NSRect(x: box.minX + 5, y: box.minY + 2, width: box.width - 10, height: 15))
    }

    private func bubbleText(_ text: String) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = .center
        return NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor(white: 0.13, alpha: 1), .paragraphStyle: style,
        ])
    }

    private func bubbleBox(_ string: NSAttributedString) -> NSRect {
        let width = min(ceil(string.size().width) + 20, bounds.width)
        return NSRect(x: ((bounds.width - width) / 2).rounded(), y: max(0, headTop - 33), width: width, height: 24) // 꼬리 6, 머리와의 간격 3
    }

    private func drawBubble(_ text: String) {
        let p: CGFloat = 3, string = bubbleText(text), box = bubbleBox(string)
        // 모서리를 한 칸씩 깎은 픽셀 말풍선
        func shape(_ r: NSRect) { r.insetBy(dx: p, dy: 0).fill(); r.insetBy(dx: 0, dy: p).fill() }
        NSColor(white: 0.17, alpha: 1).setFill()
        shape(box)
        // 테두리와 같은 두께로 그린 꼬리. 속을 채우면 테두리와 붙어 두꺼운 얼룩처럼 보인다.
        // 반 칸에 걸치면 일반 해상도 화면에서 번지므로 자리를 맞춘다.
        let line: CGFloat = 3, tail = bounds.midX.rounded() - line * 2
        NSRect(x: tail, y: box.maxY, width: line * 4, height: line).fill()
        NSRect(x: tail + line, y: box.maxY + line, width: line * 2, height: line).fill()
        NSColor.white.setFill()
        shape(box.insetBy(dx: line, dy: line))
        NSRect(x: tail + line, y: box.maxY - line, width: line * 2, height: line * 2).fill()
        string.draw(in: NSRect(x: box.minX + 8, y: box.minY + 5, width: box.width - 16, height: 15))
    }

    override func menu(for event: NSEvent) -> NSMenu? { makeMenu() }

    override func mouseEntered(with event: NSEvent) { hover(at: convert(event.locationInWindow, from: nil)) }
    override func mouseMoved(with event: NSEvent) { hover(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hover(at: nil) }

    func hover(at point: NSPoint?) {
        let inside = point.map { p in touchAreas.contains { $0.contains(p) } } ?? false
        if inside != hovering { hovering = inside; needsDisplay = true }
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        dragStart = (NSEvent.mouseLocation, window.frame.origin)
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let start = dragStart else { return }
        let dx = NSEvent.mouseLocation.x - start.mouse.x, dy = NSEvent.mouseLocation.y - start.mouse.y
        if !dragged, hypot(dx, dy) < 4 { return }
        dragged = true
        window.setFrameOrigin(NSPoint(x: start.origin.x + dx, y: start.origin.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        guard dragStart != nil else { return }
        dragStart = nil
        dragged ? onMoved() : onClick()
    }
}

final class BirdWindow: NSPanel {
    let bird: BirdView
    private var reminder: DispatchWorkItem?

    convenience init(look: Look) { self.init(bird: BirdView(look: look)) }

    private init(bird: BirdView) {
        self.bird = bird
        super.init(contentRect: NSRect(origin: .zero, size: BirdView.size(pixel: bird.look.pixel, label: bird.look.label)),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        contentView = bird
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.ignoresCycle]
    }

    /// 새에 가린 버튼을 누를 수 있게 옅어지고, 클릭은 뒤의 창으로 넘긴다.
    func becomeSeeThrough() {
        bird.faded = true
        ignoresMouseEvents = true
        bird.hover(at: nil)
    }

    /// 화면의 이 자리에 새나 말풍선이 있는지
    func covers(_ point: NSPoint) -> Bool {
        let inside = bird.convert(convertPoint(fromScreen: point), from: nil)
        return bird.touchAreas.contains { $0.contains(inside) }
    }

    /// 투명할 때 새를 누르면 돌아오는 방법을 잠깐 알려준다.
    func remindShortcut(for seconds: Double = 2.5) {
        bird.notice = "⌃⌥H를 누르면 돌아와요"
        reminder?.cancel()
        let work = DispatchWorkItem { [weak bird] in bird?.notice = nil }
        reminder = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// 투명하게 한 창을 대신할 원래 상태의 창. `ignoresMouseEvents`를 한 번이라도 지정하면(false라도) 투명한 여백까지
    /// 클릭을 가로채 옆의 새나 뒤의 앱을 누를 수 없고 되돌릴 방법도 없어서, 창을 새로 만든다.
    func renewed() -> BirdWindow {
        reminder?.cancel()
        contentView = nil
        bird.notice = nil
        bird.faded = false
        let new = BirdWindow(bird: bird)
        new.setFrame(frame, display: false)
        new.orderFrontRegardless()
        close()
        return new
    }

    /// 발이 있는 자리는 그대로 두고 모습과 크기를 바꾼다.
    func apply(_ look: Look) {
        guard look != bird.look else { return }
        let foot = self.foot
        bird.look = look
        setFrame(NSRect(origin: frame.origin, size: BirdView.size(pixel: look.pixel, label: look.label)), display: false)
        stand(at: foot)
    }

    /// 이름표를 뺀 캐릭터의 자리. 저장하는 위치도 이 값이다.
    var foot: NSPoint { NSPoint(x: frame.minX, y: frame.minY + BirdView.tagHeight(bird.look.label)) }

    /// 캐릭터를 세운다. 화면 바닥에 있으면 이름표가 Dock에 가리지 않게 그만큼 올린다.
    func stand(at foot: NSPoint) {
        var y = foot.y - BirdView.tagHeight(bird.look.label)
        let middle = NSPoint(x: foot.x + frame.width / 2, y: foot.y + 10)
        if let floor = NSScreen.screens.first(where: { $0.frame.contains(middle) })?.visibleFrame.minY, foot.y >= floor { y = max(y, floor) }
        setFrameOrigin(NSPoint(x: foot.x, y: y))
    }

    override var canBecomeKey: Bool { false }
}
