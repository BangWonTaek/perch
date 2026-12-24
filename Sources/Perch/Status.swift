import SwiftUI

/// 새마다 고른 Claude Code 옵션. 고르지 않은 것은 넘기지 않아 그 계정의 설정을 따른다.
struct LaunchOptions: Equatable {
    var allowsBash = false
    var chrome = false
    var model: String?
    var effort: String?
    var mode: String?

    var chosen: [String] {
        (model.map { ["--model", $0] } ?? []) + (effort.map { ["--effort", $0] } ?? []) + (mode.map { ["--permission-mode", $0] } ?? [])
    }
    var arguments: [String] { (allowsBash ? ["--allowedTools", "Bash"] : []) + (chrome ? ["--chrome"] : []) + chosen }

    /// 이 계정이 `/chrome`에서 "기본으로 사용"을 켰는지. 터미널과 달리 `claude -p`는 이 설정을 따르지 않아서 직접 넘겨야 한다.
    static func usesChrome(config: String, home: String = NSHomeDirectory()) -> Bool {
        let file = config == ".claude" ? "\(home)/.claude.json" : "\(home)/\(config)/.claude.json"
        let settings = (try? Data(contentsOf: URL(fileURLWithPath: file))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        return settings?["claudeInChromeDefaultEnabled"] as? Bool ?? false
    }
}

/// Claude Code가 알려준 지금 상태. `/model`, `/context`에 나오는 것과 같은 값이다.
struct ClaudeStatus: Equatable {
    struct Model: Equatable { var value: String; var id: String; var name: String; var detail: String; var older: Bool; var efforts: [String]; var auto: Bool }
    struct Context: Equatable {
        struct Part: Equatable { var name: String; var tokens: Int }
        var used: Int, limit: Int, percent: Int
        var parts: [Part]
    }

    /// 물어볼 제어 요청들
    static let requests = ["initialize", "get_settings", "get_context_usage", "get_usage"]

    var models: [Model] = []
    var model: String?
    var effort: String?
    var mode: String?
    var context: Context?

    mutating func apply(_ kind: String, _ body: [String: Any]) {
        switch kind {
        case "initialize":
            models = (body["models"] as? [[String: Any]] ?? []).compactMap { m in
                guard let value = m["value"] as? String else { return nil }
                return Model(value: value, id: m["resolvedModel"] as? String ?? value, name: m["displayName"] as? String ?? value,
                             detail: m["description"] as? String ?? "", older: m["overflow"] as? Bool ?? false,
                             efforts: m["supportedEffortLevels"] as? [String] ?? [], auto: m["supportsAutoMode"] as? Bool ?? false)
            }
            if let now = body["current_permission_mode"] as? String { mode = now }
        case "get_settings":
            guard let applied = body["applied"] as? [String: Any] else { return }
            model = applied["model"] as? String
            effort = applied["effort"] as? String
        case "get_context_usage":
            guard let used = body["totalTokens"] as? Int, let limit = body["maxTokens"] as? Int else { return }
            let parts = (body["categories"] as? [[String: Any]] ?? []).filter { $0["kind"] as? String == "used" }
            context = Context(used: used, limit: limit, percent: body["percentage"] as? Int ?? 0,
                              parts: parts.map { .init(name: $0["name"] as? String ?? "", tokens: $0["tokens"] as? Int ?? 0) })
        default: break
        }
    }

    /// 지금 모델의 목록 항목. "Default"보다 실제 모델 이름을 먼저 고른다.
    func entry(_ chosen: String?) -> Model? {
        if let chosen, let found = models.first(where: { $0.value == chosen }) { return found }
        let id = chosen ?? model
        return models.first { $0.id == id && $0.value != "default" } ?? models.first { $0.id == id }
    }
}

/// `/usage`에 나오는 계정의 한도
struct Usage: Equatable {
    struct Limit: Equatable { var kind: String; var scope: String?; var percent: Int; var warning: Bool; var resets: Date? }
    /// 무엇이 사용량을 차지하는지. 이 맥의 대화만으로 어림한 값이다.
    struct Share: Equatable {
        struct Tip: Equatable { var percent: Int; var title: String; var detail: String }
        var requests: Int, sessions: Int
        var tips: [Tip]
        var tops: [String]
    }
    var limits: [Limit]
    var day: Share?
    var week: Share?
    var read = Date()

    init?(_ body: [String: Any]) {
        guard let list = (body["rate_limits"] as? [String: Any])?["limits"] as? [[String: Any]] else { return nil }
        limits = list.compactMap { l in
            guard let kind = l["kind"] as? String, let percent = l["percent"] as? NSNumber else { return nil }
            let model = (l["scope"] as? [String: Any])?["model"] as? [String: Any]
            return Limit(kind: kind, scope: model?["display_name"] as? String, percent: percent.intValue,
                         warning: l["severity"] as? String ?? "normal" != "normal", resets: (l["resets_at"] as? String).flatMap(Self.date))
        }
        let behaviors = body["behaviors"] as? [String: Any]
        day = Self.share(behaviors?["day"])
        week = Self.share(behaviors?["week"])
    }

    private static func share(_ value: Any?) -> Share? {
        guard let b = value as? [String: Any] else { return nil }
        func percent(_ item: [String: Any]) -> Int { (item["pct"] as? NSNumber)?.intValue ?? 0 }
        let tips = (b["recommendations"] as? [[String: Any]] ?? []).compactMap { r in
            (r["title"] as? String).map { Share.Tip(percent: percent(r), title: $0, detail: r["detail"] as? String ?? "") }
        }
        let tops = [("skills", "스킬"), ("agents", "에이전트"), ("plugins", "플러그인"), ("mcp_servers", "MCP 서버")].compactMap { key, name -> String? in
            let items = (b[key] as? [[String: Any]] ?? []).prefix(3).compactMap { item in (item["name"] as? String).map { "\($0) \(percent(item))%" } }
            return items.isEmpty ? nil : "많이 쓴 \(name): " + items.joined(separator: ", ")
        }
        return Share(requests: b["request_count"] as? Int ?? 0, sessions: b["session_count"] as? Int ?? 0, tips: tips, tops: tops)
    }

    static func date(_ text: String) -> Date? {
        let format = ISO8601DateFormatter()
        if let date = format.date(from: text) { return date }
        format.formatOptions.insert(.withFractionalSeconds)
        return format.date(from: text)
    }

    func percent(_ kind: String) -> Limit? { limits.first { $0.kind == kind } }
}

extension Usage.Limit {
    var name: String {
        switch kind {
        case "session": "현재 세션 (5시간)"
        case "weekly_all": "이번 주 (모든 모델)"
        case "weekly_scoped": "이번 주 (\(scope ?? "일부 모델"))"
        default: scope.map { "\(kind) (\($0))" } ?? kind
        }
    }

    /// 한도 기간이 얼마나 지났는지
    func elapsed(now: Date = Date()) -> String? {
        guard let left = resets?.timeIntervalSince(now), left > 0 else { return nil }
        switch kind {
        case "session":
            let minutes = Int((5 * 3600 - left) / 60)
            return minutes < 0 ? nil : "5시간 중 " + (minutes >= 60 ? "\(minutes / 60)시간 " : "") + "\(minutes % 60)분 지남"
        case "weekly_all":
            let day = Int((7 * 86400 - left) / 86400) + 1
            return (1...7).contains(day) ? "7일 중 \(day)일째" : nil
        default: return nil
        }
    }
}

enum PermissionMode {
    /// Claude Code에서 Shift+Tab으로 고르는 것들
    static let choices = ["default", "acceptEdits", "plan", "auto"]
    static func name(_ mode: String) -> String {
        switch mode {
        case "default", "manual": "기본"
        case "acceptEdits": "파일 수정 허용"
        case "plan": "계획 모드"
        case "auto": "자동 모드"
        case "dontAsk": "묻지 않고 거부"
        case "bypassPermissions": "모두 허용"
        default: mode
        }
    }
}

/// 대화창 위쪽의 컨텍스트와 한도. 누르면 자세히 보여준다.
struct UsageBar: View {
    @ObservedObject var bird: Bird
    @ObservedObject private var accounts = Accounts.shared
    @State private var open = false

    private var usage: Usage? { accounts.usage[bird.record.config] }

    var body: some View {
        if bird.status.context != nil || usage != nil {
            Button {
                open = true
                if Accounts.shared.shouldAskUsage(bird.record.config, every: 10) { Accounts.shared.readUsage(bird.record.config) }
            } label: {
                HStack(spacing: 10) {
                    if let c = bird.status.context { meter("컨텍스트", c.percent, c.percent >= 80) }
                    if let l = usage?.percent("session") { meter("5시간", l.percent, l.warning) }
                    if let l = usage?.percent("weekly_all") { meter("주간", l.percent, l.warning) }
                    ForEach(Array((usage?.limits ?? []).filter { $0.kind == "weekly_scoped" }.enumerated()), id: \.offset) { _, l in
                        meter(l.scope ?? "일부 모델", l.percent, l.warning)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("사용량 자세히 보기")
            .padding(.horizontal, 14).padding(.bottom, 8)
            .popover(isPresented: $open, arrowEdge: .bottom) { UsageDetail(usage: usage, context: bird.status.context) }
        }
    }

    private func meter(_ name: String, _ percent: Int, _ warning: Bool) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 3) {
                Text(name).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text("\(percent)%").monospacedDigit().foregroundStyle(warning ? Color.orange : .primary)
            }
            .font(.caption).lineLimit(1).minimumScaleFactor(0.7)
            Bar(percent: percent, warning: warning)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct Bar: View {
    var percent: Int
    var warning: Bool

    var body: some View {
        GeometryReader { area in
            Capsule().fill(.quaternary)
            Capsule().fill(warning ? Color.orange : .accentColor).frame(width: area.size.width * CGFloat(min(max(percent, 0), 100)) / 100)
        }
        .frame(height: 4)
    }
}

struct UsageDetail: View {
    var usage: Usage?
    var context: ClaudeStatus.Context?
    @State var weekly = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let usage {
                ForEach(Array(usage.limits.enumerated()), id: \.offset) { _, limit in
                    VStack(alignment: .leading, spacing: 4) {
                        row(limit.name, "\(limit.percent)% 사용").fontWeight(.medium)
                        Bar(percent: limit.percent, warning: limit.warning)
                        if let date = limit.resets {
                            Text((limit.elapsed().map { $0 + " · " } ?? "") + "\(date.formatted(.dateTime.locale(Locale(identifier: "ko_KR")).month().day().weekday().hour().minute()))에 초기화")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if usage?.day != nil || usage?.week != nil { Divider(); shares }
            if usage != nil, context != nil { Divider() }
            if let context {
                VStack(alignment: .leading, spacing: 4) {
                    row("컨텍스트", "\(count(context.used)) / \(count(context.limit)) (\(context.percent)%)").fontWeight(.medium)
                    Bar(percent: context.percent, warning: context.percent >= 80)
                    ForEach(Array(context.parts.enumerated()), id: \.offset) { _, part in
                        row(part.name, count(part.tokens)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let usage {
                Text("한도 확인 \(usage.read.formatted(date: .omitted, time: .standard)) · 1분마다").font(.caption2).foregroundStyle(.tertiary).offset(y: 12)
            }
        }
        .padding(14).padding(.bottom, 6).frame(width: 330)
    }

    /// 제안 문구는 Claude Code가 준 그대로 보여준다.
    private var shares: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("무엇에 많이 썼나").fontWeight(.medium)
                Spacer()
                Picker("기간", selection: $weekly) { Text("24시간").tag(false); Text("7일").tag(true) }
                    .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
            }
            if let share = weekly ? usage?.week : usage?.day {
                Text("요청 \(share.requests)개 · 대화 \(share.sessions)개 · 이 맥의 대화만 어림, 서로 겹칠 수 있음").font(.caption).foregroundStyle(.secondary)
                ForEach(Array(share.tips.enumerated()), id: \.offset) { _, tip in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(tip.percent)%").monospacedDigit().frame(width: 34, alignment: .trailing)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(tip.title)
                            if !tip.detail.isEmpty { Text(tip.detail).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    .font(.callout)
                }
                ForEach(share.tops, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
            } else {
                Text("이 기간의 기록이 없어요").font(.caption).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ name: String, _ value: String) -> some View {
        HStack { Text(name); Spacer(); Text(value).monospacedDigit() }
    }

    private func count(_ tokens: Int) -> String {
        tokens >= 1_000_000 ? String(format: "%.1fM", Double(tokens) / 1_000_000) : tokens >= 1000 ? String(format: "%.1fk", Double(tokens) / 1000) : "\(tokens)"
    }
}

/// 입력칸 아래의 모델, effort, 권한 방식. 이 새에만 적용하고 설정 파일은 고치지 않는다.
struct OptionBar: View {
    @ObservedObject var bird: Bird

    var body: some View {
        let status = bird.status, record = bird.record, model = status.entry(record.model)
        if !status.models.isEmpty {
            HStack(spacing: 10) {
                menu(model?.name ?? record.model ?? status.model ?? "모델", "모델", record.model, clear: { $0.model = nil }) {
                    ForEach(status.models.filter { !$0.older && $0.value != "default" }, id: \.value) { modelButton($0) }
                    let older = status.models.filter(\.older)
                    if !older.isEmpty { Menu("다른 버전") { ForEach(older, id: \.value) { modelButton($0) } } }
                }
                if let efforts = model?.efforts, !efforts.isEmpty {
                    menu((record.effort ?? status.effort ?? "effort").capitalized, "생각하는 정도 (effort)", record.effort, clear: { $0.effort = nil }) {
                        ForEach(efforts, id: \.self) { level in choice(level.capitalized, record.effort == level) { $0.effort = level } }
                    }
                }
                menu(PermissionMode.name(record.mode ?? status.mode ?? "default"), "권한 방식", record.mode, clear: { $0.mode = nil }) {
                    ForEach(PermissionMode.choices.filter { $0 != "auto" || model?.auto == true }, id: \.self) { mode in
                        choice(PermissionMode.name(mode), record.mode == mode) { $0.mode = mode }
                    }
                }
                Spacer(minLength: 0)
            }
            .font(.caption).foregroundStyle(.secondary)
            .disabled(!bird.canLeave)
            .padding(.horizontal, 12).padding(.bottom, 8)
        }
    }

    private func modelButton(_ model: ClaudeStatus.Model) -> some View {
        choice(model.detail.isEmpty ? model.name : "\(model.name) · \(model.detail)", bird.record.model == model.value) {
            $0.model = model.value
            if let effort = $0.effort, !model.efforts.contains(effort) { $0.effort = nil }
            if $0.mode == "auto", !model.auto { $0.mode = nil }
        }
    }

    private func choice(_ name: String, _ on: Bool, _ change: @escaping (inout BirdRecord) -> Void) -> some View {
        Toggle(name, isOn: Binding(get: { on }, set: { _ in bird.changeOptions(change) }))
    }

    private func menu(_ title: String, _ help: String, _ chosen: String?, clear: @escaping (inout BirdRecord) -> Void,
                      @ViewBuilder items: () -> some View) -> some View {
        Menu(title) {
            choice("계정 설정대로", chosen == nil, clear)
            Divider()
            items()
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help(bird.canLeave ? "\(help) · 이 새에만 적용돼요" : "\(help) · 하던 일이 끝나면 바꿀 수 있어요")
    }
}
