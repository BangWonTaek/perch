import AppKit
import Carbon.HIToolbox
import SwiftUI

final class PickerModel: ObservableObject {
    struct Scope: Equatable { var folder: String; var config: String }
    /// 폴더에서 시작할 때는 그 폴더의 대화만 보여준다.
    @Published private(set) var scope: Scope?
    @Published var query = "" { didSet { if query != oldValue { selected = shown.first?.id } } }
    @Published var selected: String?
    @Published private(set) var all: [Conversation] = []
    @Published private(set) var loaded = false
    /// 새가 맡고 있는 대화
    @Published var owned = Set<String>()

    private let reader = ConversationReader()
    private let queue = DispatchQueue(label: "perch.conversations")
    private var loading = false

    var shown: [Conversation] { all.filter { $0.matches(query) } }

    func reload() {
        guard !loading else { return }
        loading = true
        queue.async { [reader, scope] in
            let found = scope.map { reader.read(folder: $0.folder, config: $0.config) } ?? reader.read()
            DispatchQueue.main.async {
                // 읽는 사이에 보여줄 범위가 바뀌었으면 다시 읽는다.
                if scope == self.scope { self.show(found) } else { self.loading = false; self.reload() }
            }
        }
    }

    func begin(scope: Scope?, found: [Conversation]? = nil) {
        if scope != self.scope { all = []; loaded = false }
        self.scope = scope
        query = ""
        selected = nil
        if let found {
            all = found
            loaded = true
            // 터미널의 `claude --continue`가 고르는 대화. 바로 Return을 누르면 이어진다.
            selected = found.max { $0.updated < $1.updated }?.id
        }
    }

    func show(_ found: [Conversation]) {
        loading = false
        loaded = true
        if all != found { all = found }
        if !shown.contains(where: { $0.id == selected }) { selected = shown.first?.id }
    }

    func move(_ step: Int) {
        let list = shown
        guard !list.isEmpty else { return }
        let now = list.firstIndex { $0.id == selected } ?? 0
        selected = list[min(max(now + step, 0), list.count - 1)].id
    }
}

struct PickerView: View {
    @ObservedObject var model: PickerModel
    var choose: (Conversation) -> Void
    var chooseFolder: () -> Void
    var startNew: (PickerModel.Scope) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        let shown = model.shown
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(model.scope == nil ? "폴더나 대화 제목으로 찾기" : "이 폴더의 대화 찾기", text: $model.query)
                    .textFieldStyle(.plain).font(.title3).focused($focused)
                    .onSubmit { if let picked = model.shown.first(where: { $0.id == model.selected }) { choose(picked) } }
            }
            .padding(14)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if shown.isEmpty {
                            Text(model.loaded ? "찾는 대화가 없어요" : "불러오는 중…").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 60)
                        }
                        section("지금 열려 있음", shown.filter(\.isLive))
                        section("지난 대화", shown.filter { !$0.isLive })
                    }
                    .padding(8)
                }
                .onChange(of: model.selected) { if let id = model.selected { proxy.scrollTo(id) } }
            }
            Divider()
            HStack {
                if let scope = model.scope {
                    Button("새 대화로 시작 (⌘N)") { startNew(scope) }.keyboardShortcut("n")
                } else {
                    Button("폴더에서 시작…", action: chooseFolder)
                }
                Spacer()
                Text("↑↓ 고르기 · Return 열기 · Esc 닫기").font(.caption).foregroundStyle(.secondary)
            }
            .padding(10)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { focused = true }
    }

    @ViewBuilder private func section(_ name: String, _ list: [Conversation]) -> some View {
        if !list.isEmpty {
            Text(name).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.top, 6)
            ForEach(list) { row($0) }
        }
    }

    private func row(_ item: Conversation) -> some View {
        Button { choose(item) } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).lineLimit(1)
                    Text(item.config == ".claude" ? item.folderName : "\(item.folderName) · \(item.config)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                if model.owned.contains(item.id) {
                    Image(systemName: "bird.fill").foregroundStyle(.secondary).help("새가 맡고 있는 대화")
                }
                status(item).font(.caption)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(item.id == model.selected ? Color.accentColor.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item.folder)
    }

    @ViewBuilder private func status(_ item: Conversation) -> some View {
        if !item.isLive {
            Text(item.updated, format: .relative(presentation: .named)).foregroundStyle(.secondary)
        } else if item.liveStatus == "busy" {
            Label("작업 중", systemImage: "circle.fill").foregroundStyle(.blue)
        } else if item.liveStatus == "waiting" {
            Label("대답 필요", systemImage: "exclamationmark.circle.fill").foregroundStyle(.orange)
        } else {
            Label("쉬는 중", systemImage: "circle").foregroundStyle(.secondary)
        }
    }
}

/// 대화를 골라 새에게 맡기는 창. 다른 곳을 누르면 닫힌다.
final class PickerPanel: NSPanel {
    private let model = PickerModel()
    private var timer: Timer?

    init(choose: @escaping (Conversation) -> Void, chooseFolder: @escaping () -> Void, startNew: @escaping (PickerModel.Scope) -> Void) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 520, height: 460),
                   styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: true)
        title = "대화 찾기"
        level = .floating
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        contentView = NSHostingView(rootView: PickerView(model: model, choose: { [weak self] in self?.close(); choose($0) },
                                                         chooseFolder: { [weak self] in self?.close(); chooseFolder() },
                                                         startNew: { [weak self] in self?.close(); startNew($0) }))
        setContentSize(NSSize(width: 520, height: 460))
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
    override func resignKey() { super.resignKey(); close() }

    override func close() {
        timer?.invalidate()
        timer = nil
        if isVisible { super.close() }
    }

    override func sendEvent(_ event: NSEvent) {
        // 한글을 조합하는 중에는 입력기에 맡긴다.
        let composing = (firstResponder as? NSTextView)?.hasMarkedText() == true
        if event.type == .keyDown, !composing {
            switch Int(event.keyCode) {
            case kVK_DownArrow: return model.move(1)
            case kVK_UpArrow: return model.move(-1)
            case kVK_Escape: return close()
            default: break
            }
        }
        super.sendEvent(event)
    }

    func toggle(owned: Set<String>) {
        if isVisible { return close() }
        title = "대화 찾기"
        model.begin(scope: nil)
        appear(owned: owned)
    }

    /// 고른 폴더에서 어떤 대화를 이어갈지 묻는다.
    func ask(_ scope: PickerModel.Scope, found: [Conversation], owned: Set<String>) {
        close()
        title = "\((scope.folder as NSString).lastPathComponent) · 어떤 대화를 이어갈까요?"
        model.begin(scope: scope, found: found)
        appear(owned: owned)
    }

    private func appear(owned: Set<String>) {
        model.owned = owned
        model.reload()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.model.reload() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.screens.first
        if let area = screen?.visibleFrame {
            setFrameOrigin(NSPoint(x: area.midX - frame.width / 2, y: area.midY - frame.height / 2 + area.height * 0.08))
        }
        orderFrontRegardless()
        makeKey()
    }
}

/// 어느 앱을 쓰고 있든 ⌃⌥와 글자 하나로 부른다. 손쉬운 사용 권한이 필요 없다.
enum HotKey {
    private static var actions: [UInt32: () -> Void] = [:]
    private static var references: [EventHotKeyRef?] = []

    /// `key`는 `kVK_ANSI_P` 같은 자판 번호
    @discardableResult static func register(_ key: Int, _ run: @escaping () -> Void) -> Bool {
        if actions.isEmpty {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                let key = id.id
                DispatchQueue.main.async { HotKey.actions[key]?() }
                return noErr
            }, 1, &type, nil, nil)
        }
        actions[UInt32(key)] = run
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(key), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x50455243, id: UInt32(key)),
                                         GetApplicationEventTarget(), 0, &reference)
        references.append(reference)
        return status == noErr
    }
}
