import Foundation

/// `claude auth status`가 알려주는 로그인 정보. 인증 파일은 직접 읽지 않는다.
struct Account: Decodable, Equatable {
    var loggedIn: Bool
    var authMethod: String?
    var email: String?
    var subscriptionType: String?
    var planTier: String?

    /// "max_20x" → "Max 20x". 모르는 값도 읽을 수 있게 그대로 보여준다.
    var plan: String? {
        guard loggedIn, let raw = [planTier, subscriptionType].compactMap({ $0 }).first(where: { !$0.isEmpty }) else { return nil }
        return raw.split(separator: "_").map { $0.first?.isLetter == true ? $0.prefix(1).uppercased() + $0.dropFirst() : String($0) }.joined(separator: " ")
    }

    var name: String { loggedIn ? email ?? authMethod ?? "로그인됨" : "로그인이 필요해요" }

    static func read(config: String) -> Account? {
        guard let claude = ShellEnvironment.claude else { return nil }
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: claude)
        process.arguments = ["auth", "status", "--json"]
        process.environment = ShellEnvironment.variables(config: config)
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let timeout = DispatchWorkItem { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: timeout)
        defer { timeout.cancel() }
        return try? JSONDecoder().decode(Account.self, from: output.fileHandleForReading.readDataToEndOfFile())
    }
}

/// 계정(설정 폴더)마다 하나씩 기억해 두고, 대화창을 앞으로 꺼낼 때 다시 읽는다.
final class Accounts: ObservableObject {
    static let shared = Accounts()
    @Published private(set) var known: [String: Account] = [:]
    @Published private(set) var usage: [String: Usage] = [:]
    private var reading: Set<String> = []
    private var usageAsked: [String: Date] = [:]

    private var probes: [String: ClaudeProcess] = [:]

    /// 한도는 같은 계정의 새들이 함께 쓰므로 1분에 한 번만 묻는다. 자세히 창을 열 때는 더 자주 물어도 된다.
    func shouldAskUsage(_ config: String, every seconds: Double = 60, now: Date = Date()) -> Bool {
        if let last = usageAsked[config], now.timeIntervalSince(last) < seconds { return false }
        usageAsked[config] = now
        return true
    }

    func setUsage(_ body: [String: Any], for config: String) {
        if let new = Usage(body) { usage[config] = new }
    }

    /// 이 계정으로 실행 중인 새가 없을 때, 대화 없이 잠깐 켜서 한도만 묻는다.
    func readUsage(_ config: String) {
        guard probes[config] == nil else { return }
        let new = ClaudeProcess()
        new.onEvent = { [weak self, weak new] event in
            guard let self, let new, self.probes[config] === new, case .status("get_usage", let body) = event else { return }
            self.setUsage(body, for: config)
            self.probes[config] = nil
            new.stop()
        }
        new.onExit = { [weak self, weak new] _ in if let self, self.probes[config] === new { self.probes[config] = nil } }
        guard (try? new.start(folder: NSHomeDirectory(), config: config, resume: nil, options: LaunchOptions(), probe: true)) != nil else { return }
        probes[config] = new
        new.askStatus(["get_usage"])
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self, weak new] in
            if let self, let new, self.probes[config] === new { self.probes[config] = nil; new.kill() }
        }
    }

    func shutDown() { probes.values.forEach { $0.kill() } }

    func refresh(_ config: String) {
        guard reading.insert(config).inserted else { return }
        DispatchQueue.global(qos: .utility).async {
            let account = Account.read(config: config)
            DispatchQueue.main.async {
                self.reading.remove(config)
                if self.known[config] != account { self.known[config] = account }
            }
        }
    }
}
