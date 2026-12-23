import AppKit
import SwiftUI

struct ChatView: View {
    @ObservedObject var bird: Bird
    @ObservedObject private var accounts = Accounts.shared
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            UsageBar(bird: bird)
            Divider()
            conversation
            if let ask = bird.asks.first {
                Divider()
                AskCard(bird: bird, ask: ask).id(ask.id)
            }
            Divider()
            if !bird.queue.isEmpty { queue; Divider() }
            footer
            // 다른 창에서 이어가는 동안에는 그 창의 옵션을 알 수 없다.
            if bird.terminal == nil { OptionBar(bird: bird) }
        }
        .frame(minWidth: 320, minHeight: 320)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { focused = true }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button { bird.onDecorate() } label: { Portrait(species: Species.all[bird.record.species], pixel: 1.5, flipped: bird.record.look.flipped).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("꾸미기").accessibilityLabel("꾸미기")
            VStack(alignment: .leading, spacing: 1) {
                Text(bird.record.title).font(.headline).lineLimit(1)
                Text(bird.record.topic ?? "\(Species.all[bird.record.species].name) · ~/\(bird.record.config)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let account = accounts.known[bird.record.config] {
                    HStack(spacing: 4) {
                        Text(account.name).lineLimit(1).truncationMode(.middle)
                        if let plan = account.plan { Text("· \(plan)").fixedSize() }
                    }
                    .font(.caption).foregroundStyle(account.loggedIn ? Color.secondary : .orange)
                }
            }
            .help(([bird.record.folder, "~/\(bird.record.config)"] + (accounts.known[bird.record.config].map { [[$0.name, $0.plan].compactMap { $0 }.joined(separator: " · ")] } ?? [])).joined(separator: "\n"))
            Spacer()
            Button("크게 보기", systemImage: "arrow.up.left.and.arrow.down.right") { bird.openInTerminal() }
                .disabled(!bird.canLeave && bird.terminal == nil)
                .help("이 대화를 \(Viewer.current.name)의 Claude Code에서 이어서 열기")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var conversation: some View {
        VStack(alignment: .leading, spacing: 0) {
            ConversationView(messages: bird.messages)
                .overlay { if bird.messages.isEmpty { Text("무슨 일을 할까요?").foregroundStyle(.secondary) } }
            if bird.busy, bird.asks.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    if bird.working { HStack(spacing: 6) { ProgressView().controlSize(.small); Text("일하는 중…") } }
                    ForEach(Array(bird.agents.prefix(5).enumerated()), id: \.offset) { _, task in
                        Label("에이전트: \(task)", systemImage: "person.2.fill").lineLimit(1)
                    }
                    if bird.agents.count > 5 { Text("외 \(bird.agents.count - 5)개") }
                }
                .font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 14).padding(.vertical, 8)
            }
        }
    }

    /// 미리 시켜둔 일. 누르면 입력칸으로 되돌려 고칠 수 있다.
    private var queue: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("다음에 할 일 \(bird.queue.count)개").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if bird.canSend { Button("이어서 시키기") { bird.sendNext() }.controlSize(.small) }
            }
            ForEach(Array(bird.queue.prefix(5).enumerated()), id: \.offset) { index, text in
                HStack(spacing: 6) {
                    Text("\(index + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Button {
                        guard let taken = bird.unqueue(at: index) else { return }
                        bird.draft = bird.draft.isEmpty ? taken : bird.draft + "\n" + taken
                        focused = true
                    } label: { Text(text).font(.callout).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
                        .buttonStyle(.plain).help("눌러서 고치기")
                    Button("빼기", systemImage: "xmark") { bird.unqueue(at: index) }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help("빼기")
                }
            }
            if bird.queue.count > 5 { Text("외 \(bird.queue.count - 5)개").font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    @ViewBuilder private var footer: some View {
        if bird.terminal != nil {
            HStack {
                Text("다른 창에서 이어가는 중이에요").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("그 창으로 이동") { bird.openInTerminal() }
            }
            .padding(12)
        } else {
            HStack(alignment: .bottom, spacing: 8) {
                TextField(bird.openingTerminal ? "여는 중…" : bird.canQueue ? "다음에 할 일 미리 시키기" : "일 시키기", text: $bird.draft, axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(1...6).focused($focused)
                    .onSubmit(submit)
                if bird.working {
                    Button("멈추기", systemImage: "stop.fill") { bird.interrupt() }.labelStyle(.iconOnly).help("멈추기")
                }
                if !bird.working || !bird.draft.isEmpty {
                    Button("보내기", systemImage: "arrow.up", action: submit).labelStyle(.iconOnly).help(bird.canQueue ? "지금 일이 끝나면 시키기" : "보내기")
                        .disabled(!(bird.canSend || bird.canQueue) || bird.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(12)
        }
    }

    private func submit() {
        guard bird.canSend || bird.canQueue else { return }
        let text = bird.draft
        bird.draft = ""
        bird.submit(text)
        focused = true
    }
}

private struct AskCard: View {
    let bird: Bird
    let ask: Ask
    @State private var picked: [Int: Set<String>] = [:]
    @State private var typed: [Int: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if ask.questions.isEmpty { permission } else { questions }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.yellow.opacity(0.12))
    }

    @ViewBuilder private var permission: some View {
        Text(ask.tool == "ExitPlanMode" ? "이 계획대로 진행할까요?" : "\(ask.tool) 도구를 써도 될까요?").font(.headline)
        if ask.tool == "ExitPlanMode" {
            ConversationView(messages: [Message(kind: .bird, text: ask.detail)], followsEnd: false).frame(height: 200)
        } else {
            ScrollView {
                Text(ask.detail).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 150)
        }
        HStack {
            Button("거부") { bird.deny(ask) }
            Spacer()
            if !ask.suggestions.isEmpty {
                Button("이 대화에선 계속 허용") { bird.allow(ask, forSession: true) }
                    .help(ask.suggestions.contains { $0["type"] as? String == "setMode" } ? "이 대화에서는 파일 수정을 묻지 않아요" : "이 대화에서는 같은 요청을 묻지 않아요")
            }
            Button("허용") { bird.allow(ask) }.buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder private var questions: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(ask.questions.enumerated()), id: \.offset) { index, question in
                    Text(question.text).font(.headline)
                    ForEach(question.options, id: \.label) { option in
                        let on = picked[index, default: []].contains(option.label)
                        Button {
                            var set = question.multiple ? picked[index, default: []] : []
                            if on { set.remove(option.label) } else { set.insert(option.label) }
                            picked[index] = set
                        } label: {
                            HStack(alignment: .firstTextBaseline) {
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                VStack(alignment: .leading) {
                                    Text(option.label)
                                    if !option.detail.isEmpty { Text(option.detail).font(.caption).foregroundStyle(.secondary) }
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    TextField("직접 입력", text: Binding(get: { typed[index] ?? "" }, set: { typed[index] = $0 }), axis: .vertical).lineLimit(1...4)
                }
            }
        }
        .frame(maxHeight: 220)
        HStack {
            Button("건너뛰기") { bird.deny(ask) }
            Spacer()
            Button("대답하기") {
                var answers: [String: String] = [:]
                for (index, question) in ask.questions.enumerated() { answers[question.text] = answer(index) }
                bird.answer(ask, answers)
            }
            .buttonStyle(.borderedProminent)
            .disabled(ask.questions.indices.contains { answer($0).isEmpty })
        }
    }

    private func answer(_ index: Int) -> String {
        let own = (typed[index] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let labels = ask.questions[index].options.map(\.label).filter { picked[index, default: []].contains($0) }
        return ((own.isEmpty || ask.questions[index].multiple ? labels : []) + (own.isEmpty ? [] : [own])).joined(separator: ", ")
    }
}

/// 누르거나 드래그하면 맨 앞으로 오고, 다른 창을 누르면 그 뒤로 가는 평범한 창
final class ChatWindow: NSWindow {
    private let bird: Bird
    /// 앱이 크기를 맞추는 동안에는 사용자가 고른 크기로 기억하지 않는다.
    private var fitting = true

    init(bird: Bird) {
        self.bird = bird
        super.init(contentRect: NSRect(x: 0, y: 0, width: 380, height: 460),
                   styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        title = "Perch"
        isReleasedWhenClosed = false
        contentView = NSHostingView(rootView: ChatView(bird: bird))
        setContentSize(chosenSize)
        fitting = false
        // 끄는 동안에는 저장하지 않고 놓았을 때 한 번 저장한다. 확대나 화면 분할은 끌지 않고도 크기가 바뀐다.
        for name in [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(rememberSize), name: name, object: self)
        }
    }

    private var chosenSize: NSSize { NSSize(width: bird.record.chatWidth ?? 380, height: bird.record.chatHeight ?? 460) }

    @objc private func rememberSize(_ note: Notification) {
        guard !fitting, !inLiveResize || note.name == NSWindow.didEndLiveResizeNotification else { return }
        let size = contentRect(forFrameRect: frame).size
        guard size != chosenSize else { return }
        bird.edit { $0.chatWidth = size.width; $0.chatHeight = size.height }
    }

    /// ⌘`면 다음, ⇧⌘`면 이전 대화창. 옮겨 갈 창이 없거나 다른 키면 nil.
    /// 한글 입력 상태에서는 글자가 `₩`로 올 수 있어 키 위치로 알아본다.
    static func target(for event: NSEvent, from key: NSWindow?, among open: [ChatWindow]) -> ChatWindow? {
        let flags = event.modifierFlags.intersection([.shift, .command, .control, .option])
        guard event.type == .keyDown, event.keyCode == 50, flags == .command || flags == [.command, .shift] else { return nil }
        // 사용량 창처럼 대화창에 붙은 작은 창을 쓰고 있을 수도 있다.
        guard let now = open.firstIndex(where: { $0 === key || $0 === key?.parent }) else { return open.first }
        guard open.count > 1 else { return nil }
        return open[(now + (flags == .command ? 1 : open.count - 1)) % open.count]
    }

    override func becomeKey() { super.becomeKey(); bird.acknowledge(); Accounts.shared.refresh(bird.record.config); bird.refreshStatus() }
    override func cancelOperation(_ sender: Any?) { close() }

    /// SwiftUI 입력칸은 Shift+Enter로 줄을 바꾸지 못해서 여기서 먼저 처리한다.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, [36, 76].contains(event.keyCode),
           event.modifierFlags.intersection([.shift, .command, .control, .option]) == .shift,
           let editor = firstResponder as? NSTextView, editor.isEditable {
            // 조합 중인 한글은 확정한 뒤 줄을 바꾼다.
            if editor.hasMarkedText() { editor.unmarkText(); editor.inputContext?.discardMarkedText() }
            editor.insertNewlineIgnoringFieldEditor(nil)
            return
        }
        super.sendEvent(event)
    }

    func show(above bird: NSRect, on screen: NSScreen?) {
        if !isVisible, let area = (screen ?? NSScreen.screens.first)?.visibleFrame {
            // 작은 화면에서는 줄여서 보여주되, 고른 크기는 그대로 기억한다.
            fitting = true
            let wanted = frameRect(forContentRect: NSRect(origin: .zero, size: chosenSize)).size
            setFrame(NSRect(origin: frame.origin, size: NSSize(width: min(wanted.width, area.width), height: min(wanted.height, area.height))), display: false)
            fitting = false
            var y = bird.maxY - 20
            if y + frame.height > area.maxY { y = bird.minY - frame.height }
            setFrameOrigin(NSPoint(x: min(max(bird.midX - frame.width / 2, area.minX), area.maxX - frame.width),
                                   y: min(max(y, area.minY), area.maxY - frame.height)))
        }
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
    }
}
