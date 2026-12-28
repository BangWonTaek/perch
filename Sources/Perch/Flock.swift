import AppKit

final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, enabled: Bool = true, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: enabled ? #selector(fire) : nil, keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}

/// 새들을 화면에 띄우고 저장한다.
final class Flock {
    private final class Member {
        let bird: Bird
        var window: BirdWindow
        let chat: ChatWindow
        init(bird: Bird) {
            self.bird = bird
            window = BirdWindow(look: bird.record.look)
            chat = ChatWindow(bird: bird)
        }
    }

    private let key = "birds"
    private let reader = SessionReader()
    private var members: [Member] = []
    private var leaving: [BirdWindow] = []
    private var timers: [Timer] = []
    private var tick = 0
    private var keyMonitor: Any?
    private var clickMonitors: [Any] = []
    private var decorator: DecorateWindow?
    private lazy var picker = PickerPanel(choose: { [weak self] in self?.open($0) }, chooseFolder: { [weak self] in self?.chooseFolder() },
                                          startNew: { [weak self] in self?.start(in: $0.folder, config: $0.config) })

    /// 모든 새를 투명하게 하고 클릭을 통과시킨다. 새가 안 눌리는 채로 남지 않게, 저장하지 않고 앱을 켜면 늘 원래대로 시작한다.
    var seeThrough = false {
        didSet {
            guard seeThrough != oldValue else { return }
            for member in members { if seeThrough { member.window.becomeSeeThrough() } else { member.window = member.window.renewed() } }
            clickMonitors.forEach(NSEvent.removeMonitor)
            clickMonitors = []
            guard seeThrough else { return }
            // 클릭이 새 창에 오지 않으므로 따로 지켜본다. 다른 앱의 클릭과 Perch 대화창의 클릭은 따로 온다. 마우스는 권한 없이 볼 수 있다.
            clickMonitors = [
                NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in self?.remindShortcut() },
                NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in self?.remindShortcut(); return event },
            ].compactMap { $0 }
        }
    }

    private func remindShortcut() {
        let point = NSEvent.mouseLocation
        members.last { $0.window.covers(point) }?.window.remindShortcut()
    }

    var isEmpty: Bool { members.isEmpty }
    var isWorking: Bool { members.contains { $0.bird.busy } }

    func start() {
        let saved = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([BirdRecord].self, from: $0) } ?? []
        for record in saved where Species.all.indices.contains(record.species) {
            place(record, lastActivity: record.sessionId.flatMap { Transcript.lastActivity(session: $0, config: record.config) } ?? Date())
        }
        for (interval, action) in [(0.5, { [weak self] in self?.poll() }), (0.075, { [weak self] in self?.animate() })] as [(Double, () -> Void)] {
            let timer = Timer(timeInterval: interval, repeats: true) { _ in action() }
            RunLoop.main.add(timer, forMode: .common)
            timers.append(timer)
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, NSApp.modalWindow == nil,
                  let next = ChatWindow.target(for: event, from: NSApp.keyWindow, among: self.members.map(\.chat).filter(\.isVisible)) else { return event }
            next.makeKeyAndOrderFront(nil)
            return nil
        }
    }

    func shutDown() { members.forEach { $0.bird.shutDown() }; Accounts.shared.shutDown() }

    private func save() {
        if let data = try? JSONEncoder().encode(members.map(\.bird.record)) { UserDefaults.standard.set(data, forKey: key) }
    }

    private func animate() {
        for member in members { member.window.bird.mood = member.bird.mood() }
        // 일하는 새는 두 배로 빠르게 달린다. 시스템에서 동작 줄이기를 켰으면 천천히 움직인다.
        tick += 1
        let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for window in members.map(\.window) + leaving {
            if window.bird.mood == .working ? (!calm || tick % 6 == 0) : tick % 2 == 0 { window.bird.frameIndex += 1 }
        }
    }

    private func poll() {
        guard !members.isEmpty else { return }
        let sessions = reader.read()
        members.forEach { $0.bird.update(sessions: sessions) }
        refreshShown()
    }

    /// 대화창이 화면에 보이는 동안 사용량을 새로 고친다. 닫혔거나 완전히 가려진 창은 묻지 않는다.
    private func refreshShown() {
        let shown = members.filter { $0.chat.isVisible && $0.chat.occlusionState.contains(.visible) }.map(\.bird)
        let running = shown.filter { $0.keepStatusFresh() }
        for config in Set(shown.map(\.record.config)) where Accounts.shared.shouldAskUsage(config) {
            if let bird = running.first(where: { $0.record.config == config }) { bird.askUsage() } else { Accounts.shared.readUsage(config) }
        }
    }

    // MARK: 새 추가와 제거

    private var owned: Set<String> { Set(members.compactMap(\.bird.record.sessionId)) }

    func findConversation() { picker.toggle(owned: owned) }

    /// 이미 맡은 새가 있으면 그 새를, 없으면 새로 한 마리를 불러 대화를 맡긴다.
    private func open(_ conversation: Conversation) {
        if let member = members.first(where: { $0.bird.record.sessionId == conversation.id }) { return talk(to: member) }
        let id = UUID().uuidString
        let species = Species.pick(for: id, avoiding: Set(members.map(\.bird.record.species)))
        let member = place(BirdRecord(id: id, folder: conversation.folder, config: conversation.config, species: species,
                                      sessionId: conversation.id, topic: conversation.title))
        save()
        poll() // 다른 창에서 열려 있으면 입력을 바로 막는다.
        talk(to: member)
    }

    func chooseFolder() {
        let configs = ((try? FileManager.default.contentsOfDirectory(atPath: NSHomeDirectory())) ?? [])
            .filter { name in
                var isFolder: ObjCBool = false
                return (name == ".claude" || name.hasPrefix(".claude-"))
                    && FileManager.default.fileExists(atPath: NSHomeDirectory() + "/" + name, isDirectory: &isFolder) && isFolder.boolValue
            }.sorted()
        let popup = NSPopUpButton()
        popup.addItems(withTitles: ["터미널과 같은 계정"] + (configs.isEmpty ? [".claude"] : configs))
        let row = NSStackView(views: [NSTextField(labelWithString: "계정(설정 폴더):"), popup])
        row.edgeInsets = NSEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
        row.frame.size = row.fittingSize

        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "맡기기"
        panel.message = "새가 일할 폴더를 고르세요. 폴더 안의 Claude 설정과 훅도 실행되니 믿는 폴더만 고르세요."
        panel.accessoryView = row
        panel.isAccessoryViewDisclosed = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let picked = popup.indexOfSelectedItem > 0 ? popup.titleOfSelectedItem : nil
        DispatchQueue.global(qos: .userInitiated).async {
            let config = picked ?? ShellEnvironment.config(for: url.path)
            let found = config.map { ConversationReader().read(folder: url.path, config: $0) } ?? []
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if let config {
                    if found.isEmpty { return self.start(in: url.path, config: config) }
                    return self.picker.ask(.init(folder: url.path, config: config), found: found, owned: self.owned)
                }
                // 엉뚱한 계정으로 시작하지 않도록 직접 고르게 한다.
                let alert = NSAlert()
                alert.messageText = "이 폴더에서 쓸 계정을 알아내지 못했어요"
                alert.informativeText = "다시 폴더를 고르면서 계정(설정 폴더)을 직접 골라 주세요."
                alert.runModal()
            }
        }
    }

    private func start(in folder: String, config: String) {
        let id = UUID().uuidString
        let species = Species.pick(for: id, avoiding: Set(members.map(\.bird.record.species)))
        let member = place(BirdRecord(id: id, folder: folder, config: config, species: species))
        save()
        talk(to: member)
    }

    @discardableResult private func place(_ record: BirdRecord, lastActivity: Date = Date()) -> Member {
        let member = Member(bird: Bird(record: record, lastActivity: lastActivity))
        let window = member.window
        window.stand(at: origin(for: record))
        if seeThrough { window.becomeSeeThrough() }
        window.bird.onMoved = { [weak member] in
            guard let member else { return }
            member.bird.move(x: member.window.foot.x, y: member.window.foot.y)
        }
        window.bird.onClick = { [weak self, weak member] in if let member { self?.click(member) } }
        window.bird.makeMenu = { [weak self, weak member] in member.flatMap { self?.menu(for: $0) } }
        member.bird.onRecordChange = { [weak self, weak member] in
            if let member { member.window.apply(member.bird.record.look) }
            self?.save()
        }
        member.bird.onDecorate = { [weak self, weak member] in if let member { self?.decorate(member) } }
        member.bird.isBeingWatched = { [weak member] in member?.chat.isKeyWindow ?? false }
        members.append(member)
        window.orderFrontRegardless()
        return member
    }

    private func origin(for record: BirdRecord) -> NSPoint {
        let size = BirdView.size(pixel: 5, label: .always) // 크기를 바꿔도 겹치지 않는 간격
        if let x = record.x, let y = record.y,
           NSScreen.screens.contains(where: { $0.frame.contains(NSPoint(x: x + size.width / 2, y: y + size.height / 3)) }) {
            return NSPoint(x: x, y: y)
        }
        // 메인 화면 오른쪽 아래부터 왼쪽으로, 자리가 차면 한 줄 위로
        let taken = members.map(\.window.foot)
        let area = NSScreen.screens.first?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        for row in 0..<max(1, Int(area.height / (size.height + 10))) {
            for column in 0..<max(1, Int((area.width - size.width) / 130) + 1) {
                let p = NSPoint(x: area.maxX - size.width - CGFloat(column) * 130, y: area.minY + CGFloat(row) * (size.height + 10))
                if !taken.contains(where: { abs($0.x - p.x) < 80 && abs($0.y - p.y) < 80 }) { return p }
            }
        }
        return NSPoint(x: area.midX, y: area.midY)
    }

    private func click(_ member: Member) {
        // 다른 창에 가려져 있을 수 있으니, 쓰고 있던 대화창만 닫고 아니면 앞으로 꺼낸다.
        if member.chat.isKeyWindow { member.chat.close() } else { talk(to: member) }
    }

    private func talk(to member: Member) {
        member.bird.acknowledge()
        member.chat.show(above: member.window.frame, on: member.window.screen)
    }

    private func decorate(_ member: Member) {
        if decorator?.bird !== member.bird || decorator?.isVisible != true {
            decorator?.close()
            decorator = DecorateWindow(bird: member.bird, used: Set(members.filter { $0 !== member }.map(\.bird.record.species)))
        }
        NSApp.activate(ignoringOtherApps: true)
        decorator?.makeKeyAndOrderFront(nil)
        decorator?.orderFrontRegardless()
    }

    private func remove(_ member: Member) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "\(member.bird.record.title)의 새를 보내줄까요?"
        alert.informativeText = "하던 일은 멈춥니다. 폴더의 파일과 Claude Code에 저장된 대화는 지워지지 않아요."
        alert.addButton(withTitle: "보내주기")
        alert.addButton(withTitle: "취소")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if decorator?.bird === member.bird { decorator?.close(); decorator = nil }
        member.chat.close()
        member.bird.shutDown()
        members.removeAll { $0 === member }
        save()
        let window = member.window
        window.bird.mood = .bye
        window.bird.onClick = {}
        window.bird.onMoved = {}
        window.bird.makeMenu = { nil }
        leaving.append(window)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            window.close()
            self?.leaving.removeAll { $0 === window }
        }
    }

    // MARK: 메뉴

    private func menu(for member: Member) -> NSMenu {
        let menu = NSMenu(), bird = member.bird
        menu.addItem(ActionItem("대화하기") { [weak self] in self?.talk(to: member) })
        menu.addItem(ActionItem("\(Viewer.current.name)에서 크게 보기", enabled: bird.canLeave || bird.terminal != nil) { bird.openInTerminal() })
        menu.addItem(ActionItem("좌우 반전") { bird.edit { $0.flipped = !$0.look.flipped } })
        menu.addItem(ActionItem("꾸미기…") { [weak self] in self?.decorate(member) })
        menu.addItem(ActionItem("새 대화 시작", enabled: bird.canLeave) { bird.startOver() })
        menu.addItem(.separator())
        menu.addItem(ActionItem("보내주기…") { [weak self] in self?.remove(member) })
        return menu
    }

    func fill(_ menu: NSMenu) {
        menu.addItem(ActionItem("대화 찾기… (⌃⌥P)") { [weak self] in self?.findConversation() })
        let see = ActionItem("새 투명하게 (⌃⌥H)", enabled: !members.isEmpty) { [weak self] in self?.seeThrough.toggle() }
        see.state = seeThrough ? .on : .off
        see.toolTip = "새들이 옅어지고 클릭은 뒤의 창으로 넘어가요."
        menu.addItem(see)
        menu.addItem(.separator())
        for member in members {
            let item = NSMenuItem(title: "\(member.bird.record.title) · \(member.window.bird.mood.label)", action: nil, keyEquivalent: "")
            item.toolTip = member.bird.record.topic
            item.submenu = self.menu(for: member)
            menu.addItem(item)
        }
        if !members.isEmpty { menu.addItem(.separator()) }
        menu.addItem(ActionItem("폴더에서 시작…") { [weak self] in self?.chooseFolder() })
        let viewers = NSMenu()
        for viewer in Viewer.installed {
            let item = ActionItem(viewer.name) { Viewer.current = viewer }
            item.state = viewer == Viewer.current ? .on : .off
            viewers.addItem(item)
        }
        let choose = NSMenuItem(title: "크게 보기로 열 앱", action: nil, keyEquivalent: "")
        choose.submenu = viewers
        menu.addItem(choose)
        let bash = ActionItem("Bash 실행 묻지 않기") { Permission.bashWithoutAsking.toggle() }
        bash.state = Permission.bashWithoutAsking ? .on : .off
        bash.toolTip = "자동 모드인 계정에서는 Claude Code가 스스로 판단해요. 바꾸면 다음에 시키는 일부터 적용됩니다."
        menu.addItem(bash)
        menu.addItem(ActionItem("자리 초기화", enabled: !members.isEmpty) { [weak self] in self?.resetPlaces() })
    }

    private func resetPlaces() {
        let all = members
        members = []
        for member in all {
            var record = member.bird.record
            record.x = nil
            record.y = nil
            let point = origin(for: record)
            member.window.stand(at: point)
            members.append(member)
        }
        for member in all { member.bird.move(x: member.window.foot.x, y: member.window.foot.y) }
    }
}
