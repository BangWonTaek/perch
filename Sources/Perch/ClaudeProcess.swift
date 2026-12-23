import Foundation

/// 사용자의 대답이 필요한 요청 (권한 승인 또는 선택형 질문)
struct Ask: Identifiable {
    struct Question { var text: String; var options: [(label: String, detail: String)]; var multiple: Bool }

    var id: String
    var tool: String
    var input: [String: Any]
    var suggestions: [[String: Any]]

    var questions: [Question] {
        guard tool == "AskUserQuestion", let list = input["questions"] as? [[String: Any]] else { return [] }
        return list.map { q in
            Question(text: q["question"] as? String ?? "",
                     options: (q["options"] as? [[String: Any]] ?? []).map { ($0["label"] as? String ?? "", $0["description"] as? String ?? "") },
                     multiple: q["multiSelect"] as? Bool ?? false)
        }
    }

    /// 무엇을 허용하는지 빠짐없이 보여준다.
    var detail: String {
        if let command = input["command"] as? String { return command }
        if let plan = input["plan"] as? String { return plan }
        if let path = input["file_path"] as? String {
            if let content = input["content"] as? String { return path + "\n\n" + content }
            if let old = input["old_string"] as? String, let new = input["new_string"] as? String {
                let mark = { (sign: String, text: String) in text.components(separatedBy: "\n").map { sign + " " + $0 }.joined(separator: "\n") }
                return path + "\n\n" + mark("-", old) + "\n" + mark("+", new)
            }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: input, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { return "\(input)" }
        return String(decoding: data, as: UTF8.self)
    }

    /// 제안된 규칙을 이 대화에만 적용한다. 설정 파일에는 쓰지 않는다.
    var sessionRules: [[String: Any]] {
        suggestions.map { $0.merging(["destination": "session"]) { $1 } }
    }
}

enum StreamEvent {
    case session(String)
    case text(String)
    case tool(name: String, summary: String)
    case ask(Ask)
    case askCancelled(String)
    /// 지금 뒤에서 일하는 에이전트들이 맡은 일
    case agents([String])
    case finished(error: String?)

    static func parse(_ line: Data) -> [StreamEvent] {
        guard let m = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let type = m["type"] as? String else { return [] }
        switch type {
        case "system":
            if m["subtype"] as? String == "background_tasks_changed", let tasks = m["tasks"] as? [[String: Any]] {
                return [.agents(tasks.filter { $0["task_type"] as? String != "local_bash" }.map { $0["description"] as? String ?? "작업" })]
            }
            guard m["subtype"] as? String == "init", let id = m["session_id"] as? String else { return [] }
            return [.session(id)]
        case "assistant":
            guard m["parent_tool_use_id"] is String == false,
                  let content = (m["message"] as? [String: Any])?["content"] as? [[String: Any]] else { return [] }
            return content.compactMap { block in
                switch block["type"] as? String {
                case "text": return .text(block["text"] as? String ?? "")
                case "tool_use":
                    let name = block["name"] as? String ?? "도구"
                    return .tool(name: name, summary: summary(of: block["input"] as? [String: Any] ?? [:]))
                default: return nil
                }
            }
        case "control_request":
            guard let id = m["request_id"] as? String, let r = m["request"] as? [String: Any], r["subtype"] as? String == "can_use_tool" else { return [] }
            return [.ask(Ask(id: id, tool: r["tool_name"] as? String ?? "도구", input: r["input"] as? [String: Any] ?? [:],
                             suggestions: r["permission_suggestions"] as? [[String: Any]] ?? []))]
        case "control_cancel_request":
            return (m["request_id"] as? String).map { [.askCancelled($0)] } ?? []
        case "result":
            guard m["is_error"] as? Bool == true else { return [.finished(error: nil)] }
            if (m["terminal_reason"] as? String)?.hasPrefix("aborted") == true { return [.finished(error: "멈췄어요.")] }
            let errors = (m["errors"] as? [String])?.joined(separator: "\n")
            return [.finished(error: m["result"] as? String ?? errors ?? "실행하지 못했어요.")]
        default: return []
        }
    }

    static func summary(of input: [String: Any]) -> String {
        for key in ["description", "file_path", "command", "pattern", "query", "url", "skill"] {
            if let value = input[key] as? String { return key == "file_path" ? (value as NSString).lastPathComponent : value }
        }
        return ""
    }
}

/// Finder에서 켠 앱에는 셸의 PATH가 없으므로 로그인 셸에서 한 번 읽어온다.
enum ShellEnvironment {
    static let path: String = {
        let home = NSHomeDirectory()
        let fallback = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
        process.arguments = ["-lic", "printf '\\n__PERCH__%s\\n' \"$PATH\""]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return fallback }
        let timeout = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: timeout)
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        timeout.cancel()
        let found = text.components(separatedBy: "\n").last { $0.hasPrefix("__PERCH__") }?.dropFirst(9)
        return found.map { "\($0):\(fallback)" } ?? fallback
    }()

    static var claude: String? {
        path.split(separator: ":").map { "\($0)/claude" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// `~/.claude`는 변수를 지정하지 않아야 기본 계정으로 동작한다.
    static func variables(config: String) -> [String: String] {
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("CLAUDE") }
        env["PATH"] = path
        if config != ".claude" { env["CLAUDE_CONFIG_DIR"] = NSHomeDirectory() + "/" + config }
        return env
    }
}

/// 새가 묻지 않고 해도 되는 일. 실행할 때만 넘기고 Claude Code 설정 파일은 고치지 않는다.
enum Permission {
    /// 사용자가 Claude Code 설정에서 막거나 물어보게 한 명령에는 그 설정이 우선한다.
    static var bashWithoutAsking: Bool {
        get { store.object(forKey: "bashWithoutAsking") as? Bool ?? true }
        set { store.set(newValue, forKey: "bashWithoutAsking") }
    }
    static var store = UserDefaults.standard

    /// 자동 모드인 계정에서는 Claude Code가 스스로 판단하므로 Bash를 따로 허용하지 않는다.
    static func allowsBash(config: String, home: String = NSHomeDirectory()) -> Bool {
        let settings = (try? Data(contentsOf: URL(fileURLWithPath: "\(home)/\(config)/settings.json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        return bashWithoutAsking && (settings?["permissions"] as? [String: Any])?["defaultMode"] as? String != "auto"
    }
}

/// 화면 없이 실행한 Claude Code 하나. 콜백은 모두 메인 스레드에서 온다.
final class ClaudeProcess {
    var onEvent: (StreamEvent) -> Void = { _ in }
    var onExit: (_ errorOutput: String) -> Void = { _ in }

    /// 켤 때 정해지므로, 설정이 바뀌면 다시 켜야 한다.
    private(set) var allowsBash = false

    private let process = Process()
    private let input = Pipe(), output = Pipe(), errors = Pipe()

    func start(folder: String, config: String, resume: String?, model: String?) throws {
        guard let claude = ShellEnvironment.claude else {
            throw NSError(domain: "Perch", code: 1, userInfo: [NSLocalizedDescriptionKey: "claude 명령을 찾지 못했어요."])
        }
        allowsBash = Permission.allowsBash(config: config)
        process.executableURL = URL(fileURLWithPath: claude)
        process.arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--permission-prompt-tool", "stdio"]
            + (allowsBash ? ["--allowedTools", "Bash"] : [])
            + (resume.map { ["--resume", $0] } ?? []) + (model.map { ["--model", $0] } ?? [])
        process.currentDirectoryURL = URL(fileURLWithPath: folder)
        process.environment = ShellEnvironment.variables(config: config)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        try process.run()

        var errorText = Data()
        let errorsDone = DispatchSemaphore(value: 0)
        Thread.detachNewThread { [errors] in
            errorText = errors.fileHandleForReading.readDataToEndOfFile()
            errorsDone.signal()
        }
        Thread.detachNewThread { [self] in
            var buffer = Data()
            while case let chunk = output.fileHandleForReading.availableData, !chunk.isEmpty {
                buffer.append(chunk)
                while let end = buffer.firstIndex(of: 10) {
                    let events = StreamEvent.parse(Data(buffer[buffer.startIndex..<end]))
                    buffer = Data(buffer[(end + 1)...])
                    if !events.isEmpty { DispatchQueue.main.async { events.forEach { self.onEvent($0) } } }
                }
            }
            process.waitUntilExit()
            _ = errorsDone.wait(timeout: .now() + 1)
            let text = String(decoding: errorText.suffix(2000), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async { self.onExit(text) }
        }
    }

    private func write(_ object: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: object) else { return }
        data.append(10)
        try? input.fileHandleForWriting.write(contentsOf: data)
    }

    func send(_ text: String) { write(["type": "user", "message": ["role": "user", "content": text]]) }

    func respond(to id: String, _ response: [String: Any]) {
        write(["type": "control_response", "response": ["subtype": "success", "request_id": id, "response": response]])
    }

    func interrupt() {
        write(["type": "control_request", "request_id": UUID().uuidString, "request": ["subtype": "interrupt"]])
    }

    /// 입력을 닫아 스스로 끝나게 하고, 5초 안에 끝나지 않으면 종료한다.
    func stop() {
        try? input.fileHandleForWriting.close()
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) { [process] in if process.isRunning { process.terminate() } }
    }

    func kill() { if process.isRunning { process.terminate() } }
}
