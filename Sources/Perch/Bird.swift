import AppKit

/// 이름표나 상태를 언제 보여줄지
enum Display: String, Codable { case hover, always, never }

/// 화면에 보이는 모습
struct Look: Equatable {
    var species: Int
    var pixel: Double
    var label: Display
    var title: String
    /// 왼쪽을 보는지
    var flipped = false
    /// "작업 중", "쉬는 중" 표시. `always`면 일하는 동안 계속 띄운다.
    var status = Display.hover
}

/// 앱을 껐다 켜도 남는 정보
struct BirdRecord: Codable, Identifiable {
    var id = UUID().uuidString
    var folder: String
    var config = ".claude"
    var species: Int
    var sessionId: String?
    /// 목록에서 고른 대화의 제목
    var topic: String?
    var x: Double?
    var y: Double?

    /// 미리 시켜둔 일. 앞의 일이 끝나면 순서대로 시작한다.
    var queue: [String]?
    /// 꾸미기에서 바꾼 값. 없으면 기본값을 쓴다.
    var name: String?
    var pixel: Double?
    var label: Display?
    var flipped: Bool?
    var status: Display?
    /// 대화창에서 고른 Claude Code 옵션. 없으면 계정 설정을 따른다.
    var model: String?
    var effort: String?
    var mode: String?
    /// 사용자가 바꾼 대화창 크기
    var chatWidth: Double?
    var chatHeight: Double?

    var folderName: String { (folder as NSString).lastPathComponent }
    var title: String { name ?? folderName }
    var look: Look { Look(species: species, pixel: pixel ?? 3, label: label ?? .hover, title: title, flipped: flipped ?? false, status: status ?? .hover) }
}

struct Message: Identifiable, Equatable {
    enum Kind { case user, bird, tool, notice }
    let id = UUID()
    var kind: Kind
    var text: String

    static func == (a: Message, b: Message) -> Bool { a.kind == b.kind && a.text == b.text }
}

/// Claude Code가 저장한 대화 기록. 터미널에서 이어간 내용도 여기 들어 있다.
enum Transcript {
    static func url(session: String, config: String, home: String = NSHomeDirectory()) -> URL? {
        let projects = URL(fileURLWithPath: home).appendingPathComponent(config).appendingPathComponent("projects")
        return ((try? FileManager.default.contentsOfDirectory(atPath: projects.path)) ?? [])
            .map { projects.appendingPathComponent($0).appendingPathComponent(session + ".jsonl") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// 파일 끝부분만 읽는다. 중간에서 잘린 첫 줄은 해석할 때 버려진다.
    static func tail(of url: URL, bytes: UInt64) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), (try? handle.seek(toOffset: size > bytes ? size - bytes : 0)) != nil else { return nil }
        return try? handle.readToEnd()
    }

    /// 마지막으로 말을 주고받은 시각. 파일의 수정 시각은 실행이 끝날 때 붙는 기록으로도 바뀔 수 있어 쓰지 않는다.
    static func lastActivity(session: String, config: String, home: String = NSHomeDirectory()) -> Date? {
        guard let url = url(session: session, config: config, home: home), let data = tail(of: url, bytes: 1 << 20) else { return nil }
        let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        for line in data.split(separator: 10).reversed() {
            guard let m = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  ["user", "assistant"].contains(m["type"] as? String), let time = m["timestamp"] as? String else { continue }
            if let date = try? format.parse(time) { return date }
        }
        return nil
    }

    static func parse(_ data: Data, limit: Int = 200) -> [Message] {
        var messages: [Message] = []
        for line in data.split(separator: 10) {
            guard let m = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  m["isSidechain"] as? Bool != true, m["isMeta"] as? Bool != true,
                  let content = (m["message"] as? [String: Any])?["content"] else { continue }
            if m["type"] as? String == "assistant" {
                for event in StreamEvent.parse(Data(line)) {
                    if case .text(let text) = event { messages.append(Message(kind: .bird, text: text)) }
                    if case .tool(let name, let summary) = event { messages.append(Message(kind: .tool, text: "\(name) \(summary)")) }
                }
            } else if m["type"] as? String == "user" {
                let texts = (content as? String).map { [$0] }
                    ?? (content as? [[String: Any]] ?? []).compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
                // `<`로 시작하면 Claude Code가 넣은 내부 표시다.
                for text in texts where !text.hasPrefix("<") && !text.hasPrefix("[Request interrupted") {
                    messages.append(Message(kind: .user, text: text))
                }
            }
        }
        return messages.suffix(limit)
    }
}

/// 폴더 하나를 맡아 Claude Code로 일하는 새
final class Bird: ObservableObject {
    @Published private(set) var record: BirdRecord
    @Published private(set) var messages: [Message] = []
    @Published private(set) var asks: [Ask] = []
    @Published private(set) var working = false
    /// 뒤에서 일하는 에이전트들. 답변이 끝난 뒤에도 남아 있을 수 있다.
    @Published private(set) var agents: [String] = []
    /// 같은 대화를 터미널에서 열어두었을 때의 세션
    @Published private(set) var terminal: Session?
    @Published private(set) var openingTerminal = false
    @Published private(set) var status = ClaudeStatus()
    @Published var draft = ""

    var onRecordChange: () -> Void = {}
    var onDecorate: () -> Void = {}
    /// 대화창을 쓰고 있으면 완료 말풍선이 필요 없다.
    var isBeingWatched: () -> Bool = { false }

    private let model: String?
    private var process: ClaudeProcess?
    private var stopping: ClaudeProcess?
    /// 일하는 중이 아닐 때 상태만 물어보고 끝내는 실행
    private var probe: ClaudeProcess?
    private var lastStatus = Date.distantPast
    private var afterStop: (() -> Void)?
    private var unseenDone = false
    private var lastActivity: Date
    private var tracker = MoodTracker()
    /// 다른 창에서 진행 중인 대화를 따라 보여주기 위한 정보
    private var transcript: (session: String, url: URL)?
    private var shownVersion: Date?
    private var lastCheck = Date.distantPast

    /// 앱을 다시 켤 때는 마지막으로 대화한 시각을 넘겨, 자던 새가 계속 자게 한다.
    init(record: BirdRecord, model: String? = nil, lastActivity: Date = Date()) {
        self.record = record
        self.lastActivity = lastActivity
        self.model = model
        loadHistory()
    }

    var canSend: Bool { !working && asks.isEmpty && terminal == nil && !openingTerminal && stopping == nil }

    /// 다른 앱에서 열거나 새 대화를 시작해도 되는지. 에이전트가 일하는 중에 실행을 끝내면 하던 일이 사라진다.
    var canLeave: Bool { canSend && agents.isEmpty }
    /// 지금은 바로 못 하지만 미리 시켜둘 수 있는지
    var canQueue: Bool { !canSend && terminal == nil && !openingTerminal }
    var busy: Bool { working || !agents.isEmpty }
    var queue: [String] { record.queue ?? [] }

    func mood(now: Date = Date()) -> Mood {
        if let terminal {
            return tracker.update(status: terminal.status, statusUpdatedAt: terminal.statusUpdatedAt.map { Date(timeIntervalSince1970: $0 / 1000) }, now: now)
        }
        if !asks.isEmpty { return .waiting }
        if busy { return .working }
        // 에이전트의 보고로 바로 이어서 일할 수 있어 잠깐 기다렸다가 알린다.
        if unseenDone { return now.timeIntervalSince(lastActivity) < 0.7 ? .working : .done }
        return now.timeIntervalSince(lastActivity) >= MoodTracker.sleepAfter ? .sleeping : .idle
    }

    func edit(_ change: (inout BirdRecord) -> Void) { change(&record); onRecordChange() }

    func move(x: Double, y: Double) { record.x = x; record.y = y; onRecordChange() }

    func acknowledge() { unseenDone = false; tracker.acknowledge() }

    // MARK: 대화

    /// 쉬고 있으면 바로 시키고, 일하는 중이면 순서를 기다리게 한다.
    func submit(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if canSend { send(text) } else if canQueue { edit { $0.queue = ($0.queue ?? []) + [text] } }
    }

    @discardableResult func unqueue(at index: Int) -> String? {
        guard queue.indices.contains(index) else { return nil }
        let text = queue[index]
        edit { $0.queue?.remove(at: index) }
        return text
    }

    func sendNext() {
        guard canSend, let next = unqueue(at: 0) else { return }
        send(next)
    }

    func send(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSend, !text.isEmpty else { return }
        messages.append(Message(kind: .user, text: text))
        acknowledge()
        working = true
        lastActivity = Date()
        if let process, agents.isEmpty, process.options != options {
            stopProcess { [weak self] in self?.deliver(text) }
        } else {
            deliver(text)
        }
    }

    private func deliver(_ text: String) {
        do {
            let running = try process ?? launch()
            running.send(text)
        } catch {
            finish(error: error.localizedDescription)
        }
    }

    private var savedSession: String? {
        record.sessionId.flatMap { Transcript.url(session: $0, config: record.config) == nil ? nil : $0 }
    }

    private var options: LaunchOptions {
        LaunchOptions(allowsBash: Permission.allowsBash(config: record.config, mode: record.mode),
                      chrome: LaunchOptions.usesChrome(config: record.config),
                      model: record.model ?? model, effort: record.effort, mode: record.mode)
    }

    /// 실행할 때 정해지는 값이라, 켜져 있던 실행은 끝내고 다음 말부터 새 옵션으로 이어간다.
    func changeOptions(_ change: (inout BirdRecord) -> Void) {
        guard canLeave else { return }
        edit(change)
        stopProcess { [weak self] in self?.refreshStatus(force: true) }
    }

    /// 모델과 한도를 다시 묻는다. 실행 중인 것이 없으면 잠깐 켜서 물어보고 끝낸다.
    func refreshStatus(force: Bool = false) {
        guard force || Date().timeIntervalSince(lastStatus) >= 60 else { return }
        if let process {
            lastStatus = Date()
            process.askStatus(["get_settings"] + (Accounts.shared.shouldAskUsage(record.config) ? ["get_usage"] : []))
            return
        }
        guard stopping == nil, !openingTerminal else { return }
        lastStatus = Date()
        if let old = probe { probe = nil; old.kill() }
        let new = ClaudeProcess()
        var left = Set(ClaudeStatus.requests)
        if !Accounts.shared.shouldAskUsage(record.config) { left.remove("get_usage") }
        new.onEvent = { [weak self, weak new] event in
            guard let self, let new, self.probe === new, case .status(let kind, let body) = event else { return }
            self.apply(kind, body)
            left.remove(kind)
            if left.isEmpty { self.probe = nil; new.stop() }
        }
        new.onExit = { [weak self, weak new] _ in if let self, self.probe === new { self.probe = nil } }
        guard (try? new.start(folder: record.folder, config: record.config, resume: savedSession, options: options, probe: true)) != nil else { return }
        probe = new
        new.askStatus(ClaudeStatus.requests.filter(left.contains))
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self, weak new] in
            if let self, let new, self.probe === new { self.probe = nil; new.kill() }
        }
    }

    /// 대화창이 보이는 동안 계속 불린다. 답변이 끝나면 바로 다시 묻는다. 한도를 대신 물어볼 실행이 있는지 돌려준다.
    func keepStatusFresh() -> Bool {
        guard process != nil else { return false }
        if lastStatus == .distantPast { refreshStatus() }
        return true
    }

    func askUsage() { process?.askStatus(["get_usage"]) }

    private func apply(_ kind: String, _ body: [String: Any]) {
        if kind == "get_usage" { Accounts.shared.setUsage(body, for: record.config) } else { status.apply(kind, body) }
    }

    private func launch() throws -> ClaudeProcess {
        let new = ClaudeProcess()
        new.onEvent = { [weak self, weak new] event in
            guard let self, let new, self.process === new else { return }
            self.handle(event)
        }
        new.onExit = { [weak self, weak new] errorOutput in
            guard let self, let new else { return }
            if self.stopping === new {
                self.stopping = nil
                let next = self.afterStop
                self.afterStop = nil
                next?()
            } else if self.process === new {
                self.process = nil
                self.asks = []
                self.agents = []
                if self.working { self.finish(error: errorOutput.isEmpty ? "Claude Code가 갑자기 종료됐어요." : errorOutput) }
            }
        }
        try new.start(folder: record.folder, config: record.config, resume: savedSession, options: options)
        process = new
        return new
    }

    private func handle(_ event: StreamEvent) {
        switch event {
        case .status(let kind, let body): return apply(kind, body)
        case .mode(let mode):
            status.mode = mode
            // 계획을 승인해 계획 모드가 끝났으면 다음에 켤 때도 그대로 둔다.
            if record.mode != nil, record.mode != mode { edit { $0.mode = mode } }
            return
        default: break
        }
        lastActivity = Date()
        switch event {
        case .session(let id):
            // 차례가 시작될 때마다 온다. 에이전트의 보고를 받고 스스로 다시 시작할 때도 온다.
            working = true
            if record.sessionId != id { record.sessionId = id; onRecordChange() }
        case .text(let text):
            working = true
            messages.append(Message(kind: .bird, text: text))
        case .tool(let name, let summary):
            working = true
            messages.append(Message(kind: .tool, text: "\(name) \(summary)"))
        case .ask(let ask): asks.append(ask)
        case .agents(let running): agents = running
        case .askCancelled(let id): asks.removeAll { $0.id == id }
        case .finished(let error): finish(error: error)
        case .status, .mode: break
        }
    }

    private func finish(error: String?) {
        if let error { messages.append(Message(kind: .notice, text: error)) }
        working = false
        asks = []
        lastActivity = Date()
        lastStatus = .distantPast
        if error == nil, !queue.isEmpty {
            // 에이전트의 보고가 바로 이어지면 그 차례가 끝난 뒤에 시킨다. 멈췄거나 실패했으면 사용자가 이어서 시킬 때까지 기다린다.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.sendNext() }
        } else if !isBeingWatched() {
            unseenDone = true
        }
    }

    func allow(_ ask: Ask, forSession: Bool = false) {
        var response: [String: Any] = ["behavior": "allow", "updatedInput": ask.input]
        if forSession { response["updatedPermissions"] = ask.sessionRules }
        reply(ask, response)
    }

    func deny(_ ask: Ask) { reply(ask, ["behavior": "deny", "message": "사용자가 거부했습니다."]) }

    func answer(_ ask: Ask, _ answers: [String: String]) {
        reply(ask, ["behavior": "allow", "updatedInput": ask.input.merging(["answers": answers]) { $1 }])
    }

    private func reply(_ ask: Ask, _ response: [String: Any]) {
        guard asks.contains(where: { $0.id == ask.id }) else { return }
        process?.respond(to: ask.id, response)
        asks.removeAll { $0.id == ask.id }
    }

    func interrupt() { process?.interrupt() }

    func startOver() {
        guard canLeave else { return }
        // 대화를 비운 다음에 물어봐야 새 대화의 상태가 나온다.
        stopProcess { [weak self] in
            DispatchQueue.main.async { if let self, self.isBeingWatched() { self.refreshStatus(force: true) } }
        }
        record.sessionId = nil
        record.topic = nil
        messages = []
        lastStatus = .distantPast
        acknowledge()
        onRecordChange()
    }

    private func stopProcess(then next: @escaping () -> Void) {
        guard let running = process else { return next() }
        process = nil
        agents = []
        stopping = running
        afterStop = next
        running.stop()
    }

    func shutDown() { process?.kill(); stopping?.kill(); probe?.kill() }

    // MARK: 터미널에서 크게 보기

    /// 두 곳에서 같은 대화를 동시에 쓰지 않도록, 이쪽 실행을 끝낸 뒤 터미널에서 연다.
    func openInTerminal() {
        if let terminal {
            if terminal.entrypoint?.contains("vscode") == true {
                Viewer.openInVSCode(folder: record.folder, session: terminal.sessionId)
                acknowledge()
            } else {
                show(Terminal.reveal(pid: terminal.pid))
            }
            return
        }
        guard canLeave else { return }
        var viewer = Viewer.current
        if viewer == .vscode {
            // VS Code 확장은 자기 계정의 대화만 찾고, 못 찾으면 빈 대화를 연다.
            if record.config != ".claude" {
                messages.append(Message(kind: .notice, text: "VS Code에서는 기본 계정(~/.claude)의 대화만 이어 열 수 있어서 터미널로 열어요."))
                viewer = Viewer.iterm.isInstalled ? .iterm : .terminal
            } else if savedSession == nil {
                messages.append(Message(kind: .notice, text: "아직 나눈 대화가 없어요. 먼저 말을 건 다음 VS Code에서 열어주세요."))
                return
            }
        }
        openingTerminal = true
        stopProcess { [weak self] in
            guard let self else { return }
            // 여는 동안에는 입력을 막고, 열린 세션이 보이면 update(sessions:)가 이어받는다.
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                guard let self, self.openingTerminal else { return }
                self.openingTerminal = false
                self.loadHistory()
            }
            if viewer == .vscode {
                Viewer.openInVSCode(folder: self.record.folder, session: self.savedSession)
                self.acknowledge()
                return
            }
            guard let claude = ShellEnvironment.claude else {
                self.openingTerminal = false
                self.messages.append(Message(kind: .notice, text: "claude 명령을 찾지 못했어요."))
                return
            }
            if viewer == .intellij {
                // 밖에서 대화를 바로 여는 공식 방법이 없어, 명령을 복사해 IDE 터미널에 붙여넣게 한다.
                self.openingTerminal = false
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(self.terminalCommand(claude: claude), forType: .string)
                viewer.open(folder: self.record.folder)
                self.messages.append(Message(kind: .notice, text: "이어가는 명령을 복사했어요. IntelliJ 터미널에 붙여넣고 Return을 누르세요."))
                self.acknowledge()
                return
            }
            let result = Terminal.open(command: self.terminalCommand(claude: claude), in: viewer)
            self.show(result)
            if result != .found { self.openingTerminal = false }
        }
    }

    func terminalCommand(claude: String) -> String {
        let q = Terminal.shellQuote
        let account = record.config == ".claude" ? "env -u CLAUDE_CONFIG_DIR" : "env CLAUDE_CONFIG_DIR=" + q(NSHomeDirectory() + "/" + record.config)
        let session: String
        if let savedSession {
            session = "--resume " + q(savedSession)
        } else {
            let id = UUID().uuidString.lowercased()
            record.sessionId = id
            onRecordChange()
            session = "--session-id " + q(id)
        }
        return "cd \(q(record.folder)) && \(account) \(q(claude)) \(session)" + options.chosen.map { " " + q($0) }.joined()
    }

    private func show(_ result: Terminal.Result) {
        switch result {
        case .found: acknowledge()
        case .notFound: messages.append(Message(kind: .notice, text: "열려 있는 창을 찾지 못했어요."))
        case .notPermitted: messages.append(Message(kind: .notice, text: "시스템 설정 → 개인정보 보호 및 보안 → 자동화에서 Perch의 터미널 앱 제어를 허용해주세요."))
        case .failed(let reason): messages.append(Message(kind: .notice, text: "창을 열지 못했어요: \(reason)"))
        }
    }

    func update(sessions: [Session]) {
        // 터미널에서 /clear 등으로 대화가 바뀌면 바뀐 대화를 따라간다.
        let same = terminal.flatMap { t in sessions.first { $0.pid == t.pid && $0.startedAt == t.startedAt } }
        let found = same ?? sessions.first { $0.isElsewhere && $0.sessionId == record.sessionId }
        if let found {
            if found.sessionId != record.sessionId { record.sessionId = found.sessionId; record.topic = nil; onRecordChange() }
            openingTerminal = false
            if process != nil, !working { stopProcess {} }
        } else if terminal != nil {
            tracker = MoodTracker()
            lastActivity = Date()
            loadHistory()
        }
        if terminal != found { terminal = found }
        if found != nil { followTranscript() }
    }

    /// 다른 창에서 나눈 내용이 대화 파일에 쌓이면 다시 읽는다.
    private func followTranscript() {
        guard let id = record.sessionId, Date().timeIntervalSince(lastCheck) >= 2 else { return }
        lastCheck = Date()
        if transcript?.session != id { transcript = Transcript.url(session: id, config: record.config).map { (id, $0) } }
        guard let path = transcript?.url.path,
              let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
              modified != shownVersion else { return }
        shownVersion = modified
        loadHistory()
    }

    private func loadHistory() {
        guard let id = record.sessionId else { return }
        let config = record.config
        DispatchQueue.global().async { [weak self] in
            guard let url = Transcript.url(session: id, config: config), let data = Transcript.tail(of: url, bytes: 8 << 20) else { return }
            let loaded = Transcript.parse(data)
            DispatchQueue.main.async {
                guard let self, self.record.sessionId == id, !self.working else { return }
                if loaded == self.messages { return }
                if !self.messages.isEmpty, loaded.starts(with: self.messages) {
                    self.messages += loaded.dropFirst(self.messages.count)
                } else {
                    self.messages = loaded
                }
            }
        }
    }
}
