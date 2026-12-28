import SwiftUI
import XCTest
@testable import Perch

final class PerchTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    func testDoneOnlyAfterBusyAndUntilAcknowledged() {
        for finished in ["idle", "shell"] {
            var t = MoodTracker()
            XCTAssertEqual(t.update(status: finished, statusUpdatedAt: now, now: now), .idle)
            XCTAssertEqual(t.update(status: "busy", statusUpdatedAt: now, now: now), .working)
            XCTAssertEqual(t.update(status: finished, statusUpdatedAt: now, now: now), .done)
            XCTAssertEqual(t.update(status: finished, statusUpdatedAt: now, now: now.addingTimeInterval(7200)), .done)
            t.acknowledge()
            XCTAssertEqual(t.update(status: finished, statusUpdatedAt: now, now: now), .idle)
        }
    }

    func testNewWorkClearsDone() {
        var t = MoodTracker()
        _ = t.update(status: "busy", statusUpdatedAt: now, now: now)
        _ = t.update(status: "idle", statusUpdatedAt: now, now: now)
        XCTAssertEqual(t.update(status: "busy", statusUpdatedAt: now, now: now), .working)
    }

    func testSleepsAfterAnHourAndToleratesUnknownStatus() {
        var t = MoodTracker()
        XCTAssertEqual(t.update(status: "idle", statusUpdatedAt: now, now: now.addingTimeInterval(3599)), .idle)
        XCTAssertEqual(t.update(status: "idle", statusUpdatedAt: now, now: now.addingTimeInterval(3600)), .sleeping)
        XCTAssertEqual(t.update(status: "something-new", statusUpdatedAt: now, now: now), .idle)
    }

    func testSleepSurvivesRestart() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let project = home.appendingPathComponent(".claude/projects/-w")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        // 파일은 방금 바뀌었어도 마지막으로 말을 주고받은 때를 따른다.
        try Data(#"""
        {"type":"user","timestamp":"2026-01-01T00:00:00.000Z","message":{"content":"안녕"}}
        {"type":"assistant","timestamp":"2026-01-01T00:00:05.500Z","message":{"content":[]}}
        {"type":"ai-title","aiTitle":"인사"}
        """#.utf8).write(to: project.appendingPathComponent("s.jsonl"))
        let last = try XCTUnwrap(Transcript.lastActivity(session: "s", config: ".claude", home: home.path))
        XCTAssertEqual(last.timeIntervalSince1970, 1_767_225_605.5, accuracy: 0.01)
        XCTAssertNil(Transcript.lastActivity(session: "none", config: ".claude", home: home.path))

        let record = BirdRecord(folder: "/tmp", species: 0)
        XCTAssertEqual(Bird(record: record, lastActivity: last).mood(now: last.addingTimeInterval(3599)), .idle)
        XCTAssertEqual(Bird(record: record, lastActivity: last).mood(now: last.addingTimeInterval(3600)), .sleeping)
        XCTAssertEqual(Bird(record: record).mood(), .idle)
    }

    /// 일반 해상도(1배율) 화면에서도 말풍선의 테두리와 꼬리가 번지지 않아야 한다.
    func testBubbleIsSharpOnStandardDisplay() throws {
        for pixel in [2.0, 3, 4, 5] {
            for species in Species.all.indices {
                let view = BirdView(look: Look(species: species, pixel: pixel, label: .hover, title: ""))
                view.mood = .waiting
                let size = view.bounds.size
                let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
                                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                view.cacheDisplay(in: view.bounds, to: rep)
                // 글자 말고는 반투명한 점이 없어야 한다. 옅게 칠한 마우스 범위(0.01)는 뺀다.
                for y in 0..<rep.pixelsHigh {
                    for x in 0..<rep.pixelsWide {
                        let alpha = rep.colorAt(x: x, y: y)?.alphaComponent ?? 0
                        XCTAssertTrue(alpha < 0.05 || alpha > 0.95, "크기 \(pixel), 새 \(species): (\(x), \(y)) \(alpha)")
                    }
                }
            }
        }
    }

    /// 새는 눌리고, 새 옆의 투명한 여백은 뒤로 넘어가야 한다. 새들이 붙어 있으면 여백이 옆의 새를 덮는다.
    func testSeeThroughPassesClicksAndComesBack() throws {
        let area = try XCTUnwrap(NSScreen.screens.first).visibleFrame
        var window = BirdWindow(look: Look(species: 0, pixel: 3, label: .hover, title: "shop"))
        window.setFrameOrigin(NSPoint(x: area.midX, y: area.midY))
        window.orderFrontRegardless()
        defer { window.close() }
        func hits() -> [Bool] {
            window.displayIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
            return [window.frame.width / 2, 5].map {
                NSWindow.windowNumber(at: NSPoint(x: window.frame.minX + $0, y: window.frame.minY + 20), belowWindowWithWindowNumber: 0) == window.windowNumber
            }
        }
        XCTAssertEqual(hits(), [true, false])
        let frame = window.frame, bird = window.bird
        bird.hover(at: NSPoint(x: bird.bounds.midX, y: bird.bounds.maxY - 10))
        XCTAssertNotNil(bird.bubble)
        window.becomeSeeThrough()
        XCTAssertTrue(bird.faded)
        XCTAssertNil(bird.bubble)
        XCTAssertEqual(hits(), [false, false])
        // 누른 자리에 새가 있으면 단축키를 잠깐 알려준다. 그동안에도 클릭은 뒤로 넘어간다.
        XCTAssertTrue(window.covers(NSPoint(x: frame.midX, y: frame.minY + 20)))
        XCTAssertFalse(window.covers(NSPoint(x: frame.minX + 5, y: frame.minY + 20)))
        window.remindShortcut(for: 0.6)
        XCTAssertEqual(bird.bubble?.contains("⌃⌥H"), true)
        XCTAssertEqual(hits(), [false, false])
        if let path = ProcessInfo.processInfo.environment["PERCH_SHOT"], let rep = bird.bitmapImageRepForCachingDisplay(in: bird.bounds) {
            bird.cacheDisplay(in: bird.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
        XCTAssertNil(bird.bubble)
        window.remindShortcut()
        window = window.renewed()
        XCTAssertEqual(window.frame, frame)
        XCTAssertTrue(window.bird === bird && bird.window === window)
        XCTAssertFalse(bird.faded)
        XCTAssertNil(bird.bubble)
        XCTAssertEqual(hits(), [true, false])
    }

    func testSpeciesStayUniqueWhileAvailable() {
        var used = Set<Int>()
        for i in 0..<Species.all.count { used.insert(Species.pick(for: "session-\(i)", avoiding: used)) }
        XCTAssertEqual(used.count, Species.all.count)
        XCTAssertEqual(Species.pick(for: "a", avoiding: []), Species.pick(for: "a", avoiding: used))
    }

    func testReaderSkipsDeadSessionsAndKeepsLastGoodValue() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appendingPathComponent(".claude-test/sessions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func write(_ name: String, _ text: String) throws { try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        let pid = ProcessInfo.processInfo.processIdentifier
        try write("a.json", #"{"pid":\#(pid),"sessionId":"s","cwd":"/tmp/x","status":"busy","kind":"interactive"}"#)
        try write("b.json", #"{"pid":99999999,"sessionId":"d","cwd":"/tmp/y","status":"idle"}"#)
        let reader = SessionReader(home: home)
        XCTAssertEqual(reader.read().map(\.pid), [pid])
        try write("a.json", "{")
        XCTAssertEqual(reader.read().map(\.status), ["busy"])
    }

    func testParsesStreamEvents() {
        func parse(_ s: String) -> [StreamEvent] { StreamEvent.parse(Data(s.utf8)) }
        XCTAssertTrue(parse("not json").isEmpty)
        guard case .ask(let ask)? = parse(#"{"type":"control_request","request_id":"r","request":{"subtype":"can_use_tool","tool_name":"Bash","input":{"command":"ls"},"permission_suggestions":[{"type":"addRules","destination":"localSettings"}]}}"#).first else { return XCTFail() }
        XCTAssertEqual(ask.detail, "ls")
        XCTAssertEqual(ask.sessionRules.first?["destination"] as? String, "session")
        guard case .finished(let error)? = parse(#"{"type":"result","is_error":true,"terminal_reason":"aborted_tools"}"#).first else { return XCTFail() }
        XCTAssertEqual(error, "멈췄어요.")
        XCTAssertTrue(parse(#"{"type":"assistant","parent_tool_use_id":"t","message":{"content":[{"type":"text","text":"하위"}]}}"#).isEmpty)
    }

    func testTranscriptKeepsOnlyConversation() {
        let lines = [#"{"type":"user","message":{"role":"user","content":"안녕"}}"#,
                     #"{"type":"user","isMeta":true,"message":{"role":"user","content":"숨김"}}"#,
                     #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"x"}]}}"#,
                     #"{"type":"assistant","message":{"content":[{"type":"text","text":"네"}]}}"#]
        XCTAssertEqual(Transcript.parse(Data(lines.joined(separator: "\n").utf8)), [Message(kind: .user, text: "안녕"), Message(kind: .bird, text: "네")])
    }

    func testConversationListReadsTitleFolderAndLiveState() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        func write(_ path: String, _ lines: [String]) throws {
            let url = home.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        }
        let user = { (cwd: String, text: String) in #"{"type":"user","cwd":"\#(cwd)","message":{"role":"user","content":"\#(text)"}}"# }
        try write(".claude/projects/p/open.jsonl", [user(home.path, "결제 고쳐줘"), #"{"type":"ai-title","aiTitle":"옛 제목"}"#, #"{"type":"ai-title","aiTitle":"결제 오류"}"#])
        try write(".claude-b/projects/p/past.jsonl", [user(home.path, "안녕")])
        try write(".claude/projects/p/gone.jsonl", [user("/no/such/folder", "사라진 폴더")])
        try write(".claude/projects/p/empty.jsonl", [#"{"type":"mode"}"#])
        try write(".claude/sessions/1.json", [#"{"pid":\#(ProcessInfo.processInfo.processIdentifier),"sessionId":"open","cwd":"/x","status":"waiting"}"#])

        let list = ConversationReader(home: home).read()
        XCTAssertEqual(list.map(\.id), ["open", "past"])
        XCTAssertEqual(list.map(\.title), ["결제 오류", "안녕"])
        XCTAssertEqual(list.map(\.config), [".claude", ".claude-b"])
        XCTAssertEqual(list.map(\.liveStatus), ["waiting", nil])
        XCTAssertTrue(list[0].matches("오류 고쳐"))
        XCTAssertFalse(list[1].matches("결제"))

        // 폴더에서 시작하면 그 계정의 대화만 보여주고, 열려 있는지와 상관없이 가장 최근 것을 미리 고른다.
        try write(".claude/projects/p/newer.jsonl", [user(home.path, "더 최근")])
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: home.path + "/.claude/projects/p/newer.jsonl")
        let reader = ConversationReader(home: home)
        let found = reader.read(folder: home.path + "/", config: ".claude")
        XCTAssertEqual(found.map(\.id), ["open", "newer"])
        XCTAssertEqual(reader.read(folder: home.path, config: ".claude-b").map(\.id), ["past"])
        XCTAssertTrue(reader.read(folder: "/tmp", config: ".claude").isEmpty)
        let model = PickerModel()
        model.begin(scope: .init(folder: home.path, config: ".claude"), found: found)
        XCTAssertEqual(model.selected, "newer")
        model.show(found)
        XCTAssertEqual(model.selected, "newer")
        model.begin(scope: nil)
        XCTAssertTrue(model.shown.isEmpty)
    }

    func testDecorationKeepsOldSavesAndSurvivesRestart() throws {
        let old = Data(#"[{"id":"a","folder":"/w/shop","config":".claude","species":2}]"#.utf8)
        let record = try XCTUnwrap(JSONDecoder().decode([BirdRecord].self, from: old).first)
        XCTAssertEqual(record.look, Look(species: 2, pixel: 3, label: .hover, title: "shop"))

        let bird = Bird(record: record), window = BirdWindow(look: record.look)
        window.stand(at: NSPoint(x: 50, y: 300))
        bird.onRecordChange = { window.apply(bird.record.look) }
        bird.edit { $0.species = 4; $0.pixel = 5; $0.name = "펭이"; $0.label = .always; $0.flipped = true; $0.status = .never }
        XCTAssertEqual(window.foot, NSPoint(x: 50, y: 300))
        XCTAssertEqual(window.frame.minY, 276)
        XCTAssertEqual(window.bird.frame.size, BirdView.size(pixel: 5, label: .always))
        let saved = try JSONDecoder().decode(BirdRecord.self, from: JSONEncoder().encode(bird.record))
        XCTAssertEqual(saved.look, Look(species: 4, pixel: 5, label: .always, title: "펭이", flipped: true, status: .never))
    }

    /// 셸 설정의 함수가 폴더마다 고르는 계정을 그대로 따른다.
    func testAccountFollowsShellFunction() throws {
        let fm = FileManager.default, home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        for name in ["mine", "work", "odd"] { try fm.createDirectory(at: home.appendingPathComponent(name), withIntermediateDirectories: true) }
        try """
        claude() {
          case $PWD in
            */mine) CLAUDE_CONFIG_DIR="\(home.path)/.claude-mine" command claude "$@";;
            */odd) CLAUDE_CONFIG_DIR=/elsewhere/config command claude "$@";;
            *) command claude "$@";;
          esac
        }
        """.write(to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        func config(_ name: String) -> String? {
            ShellEnvironment.config(for: home.path + "/" + name, home: home.path, extra: ["SHELL": "/bin/zsh", "ZDOTDIR": home.path])
        }
        XCTAssertEqual(config("mine"), ".claude-mine")
        XCTAssertEqual(config("work"), ".claude")
        XCTAssertNil(config("odd"))
    }

    /// PERCH_ACCOUNT_FOLDERS=폴더:폴더 로 이 맥의 실제 셸 설정을 확인한다.
    func testAccountWithRealShell() throws {
        guard let folders = ProcessInfo.processInfo.environment["PERCH_ACCOUNT_FOLDERS"] else { throw XCTSkip("PERCH_ACCOUNT_FOLDERS 없음") }
        for folder in folders.split(separator: ":") { print("ACCOUNT", folder, ShellEnvironment.config(for: String(folder)) ?? "nil") }
    }

    func testAccountShowsEmailAndPlan() throws {
        func account(_ json: String) throws -> Account { try JSONDecoder().decode(Account.self, from: Data(json.utf8)) }
        let max = try account(#"{"loggedIn":true,"authMethod":"claude.ai","email":"a@b.c","subscriptionType":"max","planTier":"max_20x"}"#)
        XCTAssertEqual(max.name, "a@b.c")
        XCTAssertEqual(max.plan, "Max 20x")
        XCTAssertEqual(try account(#"{"loggedIn":true,"email":"a@b.c","subscriptionType":"pro"}"#).plan, "Pro")
        let out = try account(#"{"loggedIn":false,"authMethod":"none"}"#)
        XCTAssertEqual(out.name, "로그인이 필요해요")
        XCTAssertNil(out.plan)
    }

    func testAutoModeAccountDecidesBashItself() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), store = Permission.store
        defer { try? FileManager.default.removeItem(at: home); Permission.store = store }
        Permission.store = UserDefaults(suiteName: "perch-test-" + UUID().uuidString)!
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try #"{"permissions":{"defaultMode":"auto"}}"#.write(to: home.appendingPathComponent(".claude/settings.json"), atomically: true, encoding: .utf8)
        XCTAssertFalse(Permission.allowsBash(config: ".claude", home: home.path))
        XCTAssertTrue(Permission.allowsBash(config: ".claude-other", home: home.path))
        Permission.bashWithoutAsking = false
        XCTAssertFalse(Permission.allowsBash(config: ".claude-other", home: home.path))
    }

    func testCommandBacktickCyclesChatWindows() throws {
        let windows = (0..<3).map { _ in ChatWindow(bird: Bird(record: BirdRecord(folder: "/tmp", species: 0))) }
        func target(_ flags: NSEvent.ModifierFlags, from key: NSWindow?, among open: [ChatWindow], code: UInt16 = 50) throws -> ChatWindow? {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                                                       characters: "₩", charactersIgnoringModifiers: "₩", isARepeat: false, keyCode: code))
            return ChatWindow.target(for: event, from: key, among: open)
        }
        XCTAssertTrue(try target(.command, from: windows[0], among: windows) === windows[1])
        XCTAssertTrue(try target(.command, from: windows[2], among: windows) === windows[0])
        XCTAssertTrue(try target([.command, .shift], from: windows[0], among: windows) === windows[2])
        XCTAssertTrue(try target(.command, from: nil, among: windows) === windows[0])
        XCTAssertNil(try target(.command, from: windows[0], among: [windows[0]]))
        XCTAssertNil(try target([], from: windows[0], among: windows))
        XCTAssertNil(try target(.command, from: windows[0], among: windows, code: 0))
    }

    func testChatWindowRemembersSize() throws {
        let bird = Bird(record: BirdRecord(folder: "/tmp", species: 0))
        var saves = 0
        bird.onRecordChange = { saves += 1 }
        func size(_ window: NSWindow) -> NSSize { window.contentRect(forFrameRect: window.frame).size }
        let window = ChatWindow(bird: bird)
        XCTAssertEqual(size(window), NSSize(width: 380, height: 460))
        XCTAssertEqual(saves, 0)
        window.setContentSize(NSSize(width: 700, height: 620))
        XCTAssertEqual(saves, 1)
        let area = try XCTUnwrap(NSScreen.screens.first).visibleFrame.size
        for _ in 0..<2 {
            window.show(above: NSRect(x: 200, y: 200, width: 50, height: 50), on: nil)
            XCTAssertEqual(size(window).width, min(700, area.width))
            window.close()
        }
        // 화면보다 크게 기억된 창은 줄여 보여주지만 기억은 바꾸지 않는다.
        bird.edit { $0.chatWidth = 9000 }
        window.show(above: .zero, on: nil)
        XCTAssertEqual(window.frame.width, area.width)
        XCTAssertEqual(bird.record.chatWidth, 9000)
        window.close()
        bird.edit { $0.chatWidth = 700 }
        // 앱을 다시 켠 것처럼 저장된 기록에서 새로 만든다.
        let saved = try JSONDecoder().decode(BirdRecord.self, from: JSONEncoder().encode(bird.record))
        XCTAssertEqual(size(ChatWindow(bird: Bird(record: saved))), NSSize(width: 700, height: 620))
    }

    func testStatusReplies() throws {
        func events(_ json: String) -> [StreamEvent] { StreamEvent.parse(Data(json.utf8)) }
        var status = ClaudeStatus()
        for json in [
            #"{"type":"control_response","response":{"subtype":"success","request_id":"perch-status:initialize","response":{"current_permission_mode":"plan","models":[{"value":"default","resolvedModel":"claude-opus-5-6","displayName":"Default"},{"value":"opus","resolvedModel":"claude-opus-5-6","displayName":"Opus 5.6","supportedEffortLevels":["low","high"],"supportsAutoMode":true},{"value":"old","displayName":"Old","overflow":true}]}}}"#,
            #"{"type":"control_response","response":{"subtype":"success","request_id":"perch-status:get_settings","response":{"applied":{"model":"claude-opus-5-6","effort":"high"}}}}"#,
            #"{"type":"control_response","response":{"subtype":"error","request_id":"perch-status:get_settings","error":"Unsupported"}}"#,
        ] {
            guard case .status(let kind, let body)? = events(json).first else { return XCTFail(json) }
            status.apply(kind, body)
        }
        XCTAssertEqual(status.entry(nil)?.name, "Opus 5.6")
        XCTAssertEqual(status.entry("old")?.older, true)
        XCTAssertEqual(status.effort, "high")
        XCTAssertEqual(status.mode, "plan")
        XCTAssertTrue(events(#"{"type":"control_response","response":{"subtype":"success","request_id":"other"}}"#).isEmpty)
        guard case .mode("acceptEdits")? = events(#"{"type":"system","subtype":"status","status":null,"permissionMode":"acceptEdits"}"#).first else { return XCTFail() }

        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(#"{"rate_limits":{"limits":[{"kind":"session","percent":3,"severity":"normal","resets_at":"2026-12-23T09:30:00+00:00","scope":null},{"kind":"weekly_scoped","percent":80,"severity":"warning","resets_at":"2026-12-24T00:00:00.123+00:00","scope":{"model":{"display_name":"Fable"}}}]},"behaviors":{"day":{"request_count":226,"session_count":6,"recommendations":[{"pct":58,"title":"Start fresh","detail":"run /clear"}],"skills":[],"mcp_servers":[{"name":"chrome","pct":8},{"name":"Notion","pct":4}]}}}"#.utf8)) as? [String: Any])
        let usage = try XCTUnwrap(Usage(body))
        XCTAssertEqual(usage.limits.map(\.name), ["현재 세션 (5시간)", "이번 주 (Fable)"])
        XCTAssertEqual(usage.limits.map(\.warning), [false, true])
        XCTAssertFalse(usage.limits.contains { $0.resets == nil })
        XCTAssertEqual(usage.day, .init(requests: 226, sessions: 6, tips: [.init(percent: 58, title: "Start fresh", detail: "run /clear")], tops: ["많이 쓴 MCP 서버: chrome 8%, Notion 4%"]))
        XCTAssertNil(usage.week)
        let now = try XCTUnwrap(Usage.date("2026-12-23T06:59:00+00:00"))
        XCTAssertEqual(usage.limits.map { $0.elapsed(now: now) }, ["5시간 중 2시간 29분 지남", nil])
        XCTAssertEqual(Usage.Limit(kind: "weekly_all", percent: 1, warning: false, resets: now.addingTimeInterval(3600)).elapsed(now: now), "7일 중 7일째")
        XCTAssertNil(Usage([:]))
    }

    func testUsageIsAskedOncePerMinutePerAccount() {
        let accounts = Accounts(), now = Date()
        XCTAssertTrue(accounts.shouldAskUsage(".claude", now: now))
        XCTAssertFalse(accounts.shouldAskUsage(".claude", now: now.addingTimeInterval(59)))
        XCTAssertTrue(accounts.shouldAskUsage(".claude-b", now: now))
        XCTAssertTrue(accounts.shouldAskUsage(".claude", every: 10, now: now.addingTimeInterval(11)))
        XCTAssertFalse(accounts.shouldAskUsage(".claude", now: now.addingTimeInterval(60)))
        XCTAssertTrue(accounts.shouldAskUsage(".claude", now: now.addingTimeInterval(71)))
    }

    func testChromeFollowsAccountSetting() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude-b"), withIntermediateDirectories: true)
        try #"{"claudeInChromeDefaultEnabled":true}"#.write(to: home.appendingPathComponent(".claude.json"), atomically: true, encoding: .utf8)
        try #"{"claudeInChromeDefaultEnabled":false}"#.write(to: home.appendingPathComponent(".claude-b/.claude.json"), atomically: true, encoding: .utf8)
        XCTAssertTrue(LaunchOptions.usesChrome(config: ".claude", home: home.path))
        XCTAssertFalse(LaunchOptions.usesChrome(config: ".claude-b", home: home.path))
        XCTAssertFalse(LaunchOptions.usesChrome(config: ".claude-none", home: home.path))
        XCTAssertEqual(LaunchOptions(chrome: true).arguments, ["--chrome"])
    }

    func testOptionsArePassedOnlyWhenChosen() {
        XCTAssertEqual(LaunchOptions().arguments, [])
        XCTAssertEqual(LaunchOptions(allowsBash: true, model: "opus", effort: "high", mode: "acceptEdits").arguments,
                       ["--allowedTools", "Bash", "--model", "opus", "--effort", "high", "--permission-mode", "acceptEdits"])
        XCTAssertFalse(Permission.allowsBash(config: ".claude", mode: "plan"))
        XCTAssertFalse(Permission.allowsBash(config: ".claude", mode: "auto"))
    }

    func testStatusBubbleFollowsSetting() {
        func bubble(_ mood: Mood, _ label: Display, _ status: Display, hovering: Bool) -> String? {
            let view = BirdView(look: Look(species: 0, pixel: 3, label: label, title: "shop", status: status))
            view.mood = mood
            if hovering { view.hover(at: NSPoint(x: view.bounds.midX, y: view.bounds.maxY - 30)) }
            return view.bubble
        }
        XCTAssertEqual(bubble(.idle, .hover, .hover, hovering: true), "shop · 쉬는 중")
        XCTAssertEqual(bubble(.working, .always, .hover, hovering: true), "작업 중")
        XCTAssertNil(bubble(.working, .hover, .hover, hovering: false))
        XCTAssertEqual(bubble(.working, .hover, .always, hovering: false), "작업 중")
        XCTAssertNil(bubble(.idle, .hover, .always, hovering: false))
        XCTAssertEqual(bubble(.working, .hover, .never, hovering: true), "shop")
        XCTAssertNil(bubble(.working, .always, .never, hovering: true))
        XCTAssertEqual(bubble(.waiting, .always, .never, hovering: false), "대답이 필요해요!")
    }

    /// 말풍선이 뜨는 곳은 모두 클릭되고, 그 밖은 뒤로 통과해야 한다. macOS에 실제로 물어본다.
    @MainActor func testHoverAndClickAreasMatch() throws {
        guard let screen = NSScreen.screens.first else { throw XCTSkip("화면 없음") }
        for look in [Look(species: 7, pixel: 3, label: .hover, title: "shop"), Look(species: 0, pixel: 5, label: .always, title: "아주 긴 이름을 가진 폴더", flipped: true)] {
            let window = BirdWindow(look: look), view = window.bird
            window.level = .screenSaver
            window.setFrameOrigin(NSPoint(x: screen.frame.midX, y: screen.frame.midY))
            window.orderFrontRegardless()
            defer { window.close() }
            for hovering in [false, true] {
                view.hover(at: hovering ? NSPoint(x: view.bounds.midX, y: view.bounds.maxY - 40) : nil)
                view.display()
                // 창이 화면에 올라올 때까지 기다린다.
                let start = Date(), center = window.convertPoint(toScreen: view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.maxY - 40), to: nil))
                repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
                    while NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0) != window.windowNumber && Date().timeIntervalSince(start) < 5
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                var hits = 0
                for x in stride(from: 3.0, to: view.bounds.width, by: 11) {
                    for y in stride(from: 3.0, to: view.bounds.height, by: 9) {
                        let point = NSPoint(x: x, y: y), spot = window.convertPoint(toScreen: view.convert(point, to: nil))
                        // 경계에 걸친 점은 반올림 때문에 제외한다.
                        let near = view.touchAreas.contains { $0.insetBy(dx: -1.5, dy: -1.5).contains(point) }
                        let inside = view.touchAreas.contains { $0.insetBy(dx: 1.5, dy: 1.5).contains(point) }
                        guard near == inside else { continue }
                        let clicked = NSWindow.windowNumber(at: spot, belowWindowWithWindowNumber: 0) == window.windowNumber
                        XCTAssertEqual(clicked, inside, "\(look.title) hovering=\(hovering) \(point)")
                        if clicked { hits += 1 }
                    }
                }
                XCTAssertGreaterThan(hits, 10)
            }
        }
    }

    func testFlippedArtIsMirrorImage() {
        for species in Species.all {
            let right = BirdArt.draw(species, mood: .idle, frame: 1), left = BirdArt.draw(species, mood: .idle, frame: 1, flipped: true)
            for y in 0..<PixelGrid.height {
                for x in 0..<PixelGrid.width { XCTAssertEqual(left[x, y], right[PixelGrid.width - 1 - x, y]) }
            }
        }
    }

    @MainActor func testCopyAcrossBlocksAndMessages() {
        let view = ConversationTextView.make(), board = NSPasteboard(name: .init("perch-test-" + UUID().uuidString))
        defer { board.releaseGlobally() }
        let first = [Message(kind: .user, text: "질문"), Message(kind: .bird, text: "첫 줄\n**둘째**\n\n- 하나\n- 둘\n\n```\na\n\nb\n```\n\n| 앱 | 값 |\n|---|---|\n| x | 1 |")]
        view.show(first)
        view.selectAll(nil)
        XCTAssertTrue(view.writeSelection(to: board, types: [.string]))
        XCTAssertEqual(board.string(forType: .string), "질문\n첫 줄\n둘째\n•\t하나\n•\t둘\na\n\nb\n앱\t값\nx\t1\n\n")

        // 새 글이 붙거나 오래된 글이 빠져도 선택은 그대로다.
        let picked = (view.string as NSString).range(of: "하나")
        view.setSelectedRange(picked)
        view.show(first + [Message(kind: .bird, text: "추가")])
        XCTAssertEqual(view.selectedRange(), picked)
        view.show([first[1], Message(kind: .bird, text: "추가"), Message(kind: .tool, text: "Bash ls")])
        XCTAssertEqual((view.string as NSString).substring(with: view.selectedRange()), "하나")
        XCTAssertEqual(view.message(at: 0), first[1])
        XCTAssertEqual(view.message(at: (view.string as NSString).length - 2)?.kind, .tool)
        view.show([])
        XCTAssertEqual(view.string, "")
    }

    @MainActor func testConversationFollowsEndUnlessReadingAbove() throws {
        final class Model: ObservableObject { @Published var messages = (0..<40).map { Message(kind: $0 % 3 == 0 ? .user : .bird, text: "메시지 \($0)\n\n```\ncode\n```") } }
        struct Host: View { @ObservedObject var model: Model; var body: some View { ConversationView(messages: model.messages) } }
        let model = Model(), window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(model: model))
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        func find(_ view: NSView) -> NSClipView? { view as? NSClipView ?? view.subviews.lazy.compactMap(find).first }
        settle()
        let clip = try XCTUnwrap(find(window.contentView!)), text = try XCTUnwrap(clip.documentView)
        XCTAssertGreaterThan(text.frame.height, 1000)
        XCTAssertEqual(clip.bounds.maxY, text.frame.height, accuracy: 1)
        model.messages.append(Message(kind: .bird, text: "새 답변")); settle()
        XCTAssertEqual(clip.bounds.maxY, text.frame.height, accuracy: 1)
        clip.scroll(to: NSPoint(x: 0, y: 200)); settle()
        model.messages.append(Message(kind: .bird, text: "위를 읽는 중에 온 답변")); settle()
        XCTAssertEqual(clip.bounds.minY, 200, accuracy: 1)
        model.messages.append(Message(kind: .user, text: "내가 보낸 말")); settle()
        XCTAssertEqual(clip.bounds.maxY, text.frame.height, accuracy: 1)
        window.setContentSize(NSSize(width: 300, height: 240)); settle()
        XCTAssertEqual(clip.bounds.maxY, text.frame.height, accuracy: 1)
    }

    /// 끄는 동안에는 보이는 부분만, 놓으면 전체가 새 너비에 맞아야 한다.
    @MainActor func testLiveResizeKeepsPlaceAndRewraps() throws {
        let messages = (0..<60).map { Message(kind: $0 % 3 == 0 ? .user : .bird, text: "메시지 \($0) " + String(repeating: "줄이 바뀌는 긴 글 ", count: 12)) }
        let scroll = ConversationScrollView(followsEnd: true), text = scroll.text
        func resize(_ width: CGFloat, _ height: CGFloat) { scroll.setFrameSize(NSSize(width: width, height: height)); scroll.tile() }
        func live(_ sizes: [(CGFloat, CGFloat)]) {
            scroll.viewWillStartLiveResize()
            XCTAssertTrue(text.isHidden)
            sizes.forEach { resize($0.0, $0.1) }
            scroll.viewDidEndLiveResize()
            XCTAssertFalse(text.isHidden)
            XCTAssertEqual(scroll.subviews.filter(\.clipsToBounds).count, clipped)
            XCTAssertEqual(text.frame.width, scroll.contentView.bounds.width)
            XCTAssertEqual(text.textContainer!.size.width, scroll.contentView.bounds.width - 18)
        }
        resize(380, 300)
        scroll.show(messages, followsEnd: true)
        let clipped = scroll.subviews.filter(\.clipsToBounds).count, tall = text.frame.height
        live([(420, 300), (560, 340)])
        XCTAssertLessThan(text.frame.height, tall * 0.85)
        XCTAssertEqual(scroll.contentView.bounds.maxY, text.frame.height, accuracy: 1)

        // 위를 읽는 중이면 읽던 줄이 제자리에 있다.
        let spot = (text.string as NSString).range(of: "메시지 30").location
        scroll.contentView.scroll(to: NSPoint(x: 0, y: text.top(ofCharacter: spot) - 5))
        XCTAssertFalse(scroll.pinned)
        live([(500, 340), (400, 300)])
        XCTAssertEqual(text.top(ofCharacter: spot) - scroll.contentView.bounds.minY, 5, accuracy: 25)
        resize(330, 300)
        XCTAssertEqual(text.textContainer!.size.width, scroll.contentView.bounds.width - 18)
        XCTAssertEqual(text.top(ofCharacter: spot) - scroll.contentView.bounds.minY, 5, accuracy: 25)
    }

    /// Shift+Enter는 커서 자리에서 줄을 바꾸고, 조합 중이던 한글도 남긴다.
    @MainActor func testShiftReturnAddsLine() throws {
        let bird = Bird(record: BirdRecord(folder: "/tmp", config: ".claude-test", species: 0))
        let window = ChatWindow(bird: bird)
        window.orderFrontRegardless()
        defer { window.close() }
        func wait(_ done: () -> Bool) {
            let end = Date().addingTimeInterval(3)
            while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }
        func field(_ view: NSView) -> NSTextField? {
            if let found = view as? NSTextField, found.isEditable { return found }
            return view.subviews.lazy.compactMap(field).first
        }
        wait { window.contentView.flatMap(field) != nil }
        window.makeFirstResponder(try XCTUnwrap(window.contentView.flatMap(field)))
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        func press(_ flags: NSEvent.ModifierFlags) throws {
            window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                                                            context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)))
        }
        editor.insertText("첫 줄", replacementRange: NSRange(location: NSNotFound, length: 0))
        try press(.shift)
        editor.setMarkedText("둘", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        try press(.shift)
        editor.insertText("셋", replacementRange: NSRange(location: NSNotFound, length: 0))
        wait { bird.draft == "첫 줄\n둘\n셋" }
        XCTAssertEqual(bird.draft, "첫 줄\n둘\n셋")
    }

    func testMarkdownBlocks() {
        let blocks = MarkdownBlock.parse("# 제목\n첫 줄\n둘째 줄\n\n1. 하나\n   - 안쪽\n2. 둘\n\n- [x] 끝\n\n> 인용\n\n---\n\n```swift\nlet a = \"**b**\"\n\nc\n```")
        XCTAssertEqual(blocks.map(\.kind), [.heading(1), .paragraph, .paragraph, .paragraph, .paragraph, .paragraph, .paragraph, .rule, .code])
        XCTAssertEqual(String(blocks[1].text.characters), "첫 줄\n둘째 줄")
        XCTAssertEqual(blocks[2...5].map(\.marker), ["1.", "•", "2.", "☑"])
        XCTAssertEqual(blocks[2...5].map(\.depth), [1, 2, 1, 1])
        XCTAssertTrue(blocks[6].quoted)
        XCTAssertEqual(String(blocks[8].text.characters), "let a = \"**b**\"\n\nc")
    }

    func testMarkdownTableKeepsEmptyCells() {
        let blocks = MarkdownBlock.parse("| a | b |\n|---|---|\n|  | 1 |\n| 2 |  |\n\n끝")
        guard blocks.count == 2, case .table(let rows) = blocks[0].kind else { return XCTFail("\(blocks)") }
        XCTAssertEqual(rows.map { $0.map { String($0.characters) } }, [["a", "b"], ["", "1"], ["2", ""]])
    }

    func testMarkdownBoldBeforeKoreanParticle() {
        let text = MarkdownBlock.parse("**이것(예시)**은 `**코드**` 그대로")[0].text
        XCTAssertEqual(String(text.characters), "이것(예시)은 **코드** 그대로")
        XCTAssertEqual(text.runs.first?.inlinePresentationIntent, .stronglyEmphasized)
        XCTAssertEqual(String(MarkdownBlock.parse("**계정(`~/.claude`)**만")[0].text.characters), "계정(~/.claude)만")
    }

    func testVSCodeLinkCarriesSession() {
        XCTAssertEqual(Viewer.vscodeLink(session: "abc")?.absoluteString, "vscode://anthropic.claude-code/open?session=abc")
        XCTAssertEqual(Viewer.vscodeLink(session: nil)?.absoluteString, "vscode://anthropic.claude-code/open")
    }

    func testTerminalCommandQuotesFolder() {
        let bird = Bird(record: BirdRecord(folder: "/tmp/it's; rm x", config: ".claude-test", species: 0))
        let command = bird.terminalCommand(claude: "/bin/claude")
        XCTAssertTrue(command.hasPrefix(#"cd '/tmp/it'\''s; rm x' && env CLAUDE_CONFIG_DIR='"#), command)
        XCTAssertTrue(command.contains("--session-id '\(bird.record.sessionId!)'"))
    }
}

/// 실제 Claude Code를 실행한다. 사용량이 들기 때문에 `PERCH_LIVE=<설정 폴더 이름>`일 때만 돈다.
final class LiveTests: XCTestCase {
    /// 앱과 다른 테스트의 설정에 영향을 주지 않는다.
    override func setUp() { Permission.store = UserDefaults(suiteName: "perch-test-" + UUID().uuidString)! }

    func testQueuedWorkRunsInOrderAndWaitsAfterStop() throws {
        let bird = try makeBird()
        defer { bird.shutDown(); cleanUp(bird) }
        bird.submit("Reply with only the word: apple")
        bird.submit("Reply with only the word: banana")
        bird.submit("Reply with only the word: cherry")
        XCTAssertEqual(bird.queue.count, 2)
        waitFor("모두 완료") { bird.queue.isEmpty && !bird.working }
        XCTAssertEqual(bird.messages.filter { $0.kind == .bird }.map { $0.text.lowercased().filter(\.isLetter) }, ["apple", "banana", "cherry"])

        bird.submit("Run with Bash in the foreground: python3 -c 'import time; time.sleep(30)'")
        bird.submit("Reply with only the word: later")
        waitFor("도구 실행") { bird.messages.last?.kind == .tool }
        bird.interrupt()
        waitFor("멈춤", within: 15) { !bird.working }
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(bird.queue.count, 1)
        XCTAssertFalse(bird.working)
    }

    func testAgentsKeepBirdWorkingUntilAllReport() throws {
        let bird = try makeBird()
        defer { bird.shutDown(); cleanUp(bird) }
        bird.send("Launch two subagents in parallel in one message with the Agent tool (general-purpose): one computes 2+3, the other 4+5, each running `sleep 4` in Bash first. Set run_in_background to true for both. Report both results.")
        waitFor("에이전트 둘") { bird.agents.count == 2 }
        waitFor("완료") {
            if bird.busy { XCTAssertNotEqual(bird.mood(), .done) }
            return bird.mood() == .done
        }
        let last = bird.messages.last?.text ?? ""
        XCTAssertTrue(last.contains("5") && last.contains("9"), last)
    }

    private func waitFor(_ what: String, within seconds: Double = 50, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertTrue(done(), what)
    }

    private func makeBird(sessionId: String? = nil, folder: String? = nil) throws -> Bird {
        guard let config = ProcessInfo.processInfo.environment["PERCH_LIVE"] else { throw XCTSkip("PERCH_LIVE 없음") }
        let path = folder ?? FileManager.default.temporaryDirectory.appendingPathComponent("perch-" + UUID().uuidString).path
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return Bird(record: BirdRecord(folder: path, config: config, species: 0, sessionId: sessionId), model: "haiku")
    }

    /// 테스트가 만든 폴더와 대화 기록만 지운다.
    private func cleanUp(_ bird: Bird) {
        // 끝나는 중에 대화 파일을 마저 쓰므로 잠시 기다린다.
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        try? FileManager.default.removeItem(atPath: bird.record.folder)
        if let id = bird.record.sessionId, let log = Transcript.url(session: id, config: bird.record.config)?.deletingLastPathComponent(),
           log.lastPathComponent.contains("perch-") { try? FileManager.default.removeItem(at: log) }
    }

    func testApproveThenResumeAfterRestart() throws {
        let bird = try makeBird()
        defer { cleanUp(bird) }
        bird.send("Use the Write tool to create hello.txt containing kiwi. Then reply ok.")
        XCTAssertEqual(bird.mood(), .working)
        waitFor("승인 요청") { !bird.asks.isEmpty }
        XCTAssertEqual(bird.mood(), .waiting)
        XCTAssertFalse(FileManager.default.fileExists(atPath: bird.record.folder + "/hello.txt"))
        bird.allow(try XCTUnwrap(bird.asks.first))
        waitFor("완료") { bird.mood() == .done }
        XCTAssertTrue(FileManager.default.fileExists(atPath: bird.record.folder + "/hello.txt"))
        bird.shutDown()

        let again = try makeBird(sessionId: bird.record.sessionId, folder: bird.record.folder)
        waitFor("이전 대화 불러오기", within: 5) { !again.messages.isEmpty }
        again.send("Without using tools: what single word did you write in the file?")
        waitFor("이어진 답변") { !again.working }
        XCTAssertTrue(again.messages.last?.text.lowercased().contains("kiwi") ?? false, "\(again.messages)")
        XCTAssertEqual(again.record.sessionId, bird.record.sessionId)
        again.shutDown()
    }

    func testDenyKeepsFileAway() throws {
        let bird = try makeBird()
        defer { bird.shutDown(); cleanUp(bird) }
        bird.send("Use the Write tool once to create nope.txt containing x. If refused, stop and say refused.")
        waitFor("승인 요청") { !bird.asks.isEmpty }
        bird.deny(try XCTUnwrap(bird.asks.first))
        waitFor("완료") { !bird.working }
        XCTAssertFalse(FileManager.default.fileExists(atPath: bird.record.folder + "/nope.txt"))
    }

    /// 허용하면 묻지 않고, 설정을 끄면 같은 대화에서도 다음 일부터 다시 묻는다.
    func testBashWithoutAsking() throws {
        let bird = try makeBird()
        defer { bird.shutDown(); cleanUp(bird) }
        Permission.bashWithoutAsking = true
        bird.send("Run exactly this with Bash, once: python3 -c \"open('a.txt','w').write('x')\"")
        waitFor("묻지 않고 완료") { !bird.working || !bird.asks.isEmpty }
        XCTAssertTrue(bird.asks.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: bird.record.folder + "/a.txt"))
        let session = bird.record.sessionId

        Permission.bashWithoutAsking = false
        bird.send("Now run exactly this with Bash, once: python3 -c \"open('b.txt','w').write('x')\"")
        waitFor("승인 요청") { !bird.asks.isEmpty }
        XCTAssertFalse(FileManager.default.fileExists(atPath: bird.record.folder + "/b.txt"))
        XCTAssertEqual(bird.record.sessionId, session)
    }

    func testInterrupt() throws {
        let bird = try makeBird()
        Permission.bashWithoutAsking = false
        defer { bird.shutDown(); cleanUp(bird) }
        bird.send("Run with Bash in the foreground: python3 -c 'import time; time.sleep(30)'")
        waitFor("승인 요청") { !bird.asks.isEmpty }
        bird.interrupt()
        waitFor("멈춤", within: 15) { !bird.working }
        XCTAssertTrue(bird.asks.isEmpty)
        XCTAssertTrue(bird.canSend)
    }
}
