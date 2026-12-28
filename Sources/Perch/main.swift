import AppKit
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let flock = Flock()
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 두 개가 함께 켜지면 서로의 새 목록을 덮어쓴다.
        if let id = Bundle.main.bundleIdentifier,
           let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0 != .current }) {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Perch가 이미 켜져 있어요"
            alert.informativeText = "먼저 켜진 Perch를 써 주세요. 이 앱으로 바꾸려면 메뉴 막대에서 먼저 종료하세요.\n\(other.bundleURL?.path ?? "")"
            alert.runModal()
            return NSApp.terminate(nil)
        }
        signal(SIGPIPE, SIG_IGN)
        DispatchQueue.global().async { _ = ShellEnvironment.path }
        NSApp.mainMenu = editMenu()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "bird.fill", accessibilityDescription: "Perch")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        flock.start()
        HotKey.register(kVK_ANSI_P) { [weak self] in self?.flock.findConversation() }
        HotKey.register(kVK_ANSI_H) { [weak self] in self?.flock.seeThrough.toggle() }
        if flock.isEmpty { DispatchQueue.main.async { self.flock.findConversation() } }
    }

    /// 메뉴가 보이지 않는 앱이라도 있어야 대화창에서 복사, 붙여넣기 단축키가 동작한다.
    private func editMenu() -> NSMenu {
        let main = NSMenu(), edit = NSMenu(title: "편집"), item = NSMenuItem()
        edit.addItem(withTitle: "실행 취소", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "오려두기", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "복사", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "붙여넣기", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "전체 선택", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        edit.addItem(withTitle: "창 닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        item.submenu = edit
        main.addItem(NSMenuItem())
        main.addItem(item)
        return main
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        flock.fill(menu)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Perch 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard flock.isWorking else { return .terminateNow }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "일하는 중인 새가 있어요. 종료할까요?"
        alert.informativeText = "하던 일은 멈춥니다. 대화는 다음에 이어갈 수 있어요."
        alert.addButton(withTitle: "종료")
        alert.addButton(withTitle: "취소")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) { flock.shutDown() }
}

/// 모든 종류와 상태를 한 장의 PNG로 그린다 (개발용).
func writeSnapshot(to path: String) throws {
    let cell = BirdView.size(), moods = Mood.allCases
    let sheet = NSView(frame: NSRect(x: 0, y: 0, width: cell.width * CGFloat(moods.count), height: cell.height * CGFloat(Species.all.count)))
    for row in Species.all.indices {
        for (column, mood) in moods.enumerated() {
            let view = BirdView(look: Look(species: row, pixel: 3, label: .hover, title: ""))
            view.mood = mood
            view.frameIndex = 1
            view.setFrameOrigin(NSPoint(x: cell.width * CGFloat(column), y: sheet.frame.height - cell.height * CGFloat(row + 1)))
            sheet.addSubview(view)
        }
    }
    guard let rep = sheet.bitmapImageRepForCachingDisplay(in: sheet.bounds) else { throw CocoaError(.fileWriteUnknown) }
    sheet.cacheDisplay(in: sheet.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
}

let arguments = CommandLine.arguments
let app = NSApplication.shared
if let flag = arguments.firstIndex(of: "--snapshot"), arguments.count > flag + 1 {
    try writeSnapshot(to: arguments[flag + 1])
} else {
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
