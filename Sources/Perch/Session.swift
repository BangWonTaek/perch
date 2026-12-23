import Darwin
import Foundation

/// `<설정 폴더>/sessions/<pid>.json`에서 필요한 필드만 읽는다.
struct Session: Decodable, Equatable {
    var pid: Int32
    var sessionId: String
    var cwd: String
    var name: String?
    var kind: String?
    var entrypoint: String?
    var status: String?
    var statusUpdatedAt: Double?
    var startedAt: Double?

    /// Perch가 직접 실행한 것이 아니라 터미널이나 에디터에서 열려 있는 세션인지
    var isElsewhere: Bool { entrypoint != "sdk-cli" }
}

enum Mood: CaseIterable {
    case idle, working, waiting, done, sleeping, bye

    var label: String {
        switch self {
        case .idle: "쉬는 중"
        case .working: "작업 중"
        case .waiting: "입력 대기"
        case .done: "완료"
        case .sleeping: "자는 중"
        case .bye: "종료"
        }
    }
}

/// 터미널에서 열어둔 대화의 상태 값 변화를 보고 캐릭터의 기분을 정한다.
struct MoodTracker {
    static let sleepAfter: TimeInterval = 60 * 60

    private var lastStatus: String?
    private(set) var unseenDone = false

    /// `shell`은 답변이 끝났고 백그라운드 명령만 돌고 있는 상태다.
    private static func isFinished(_ status: String?) -> Bool {
        status == "idle" || status == "shell"
    }

    mutating func update(status: String?, statusUpdatedAt: Date?, now: Date) -> Mood {
        if status == "busy" {
            unseenDone = false
        } else if lastStatus == "busy", Self.isFinished(status) {
            unseenDone = true
        }
        lastStatus = status

        if status == "busy" { return .working }
        // 관찰한 값은 `waiting`이다.
        if let status, status.contains("wait") || status.contains("permission") { return .waiting }
        if unseenDone { return .done }
        if let statusUpdatedAt, now.timeIntervalSince(statusUpdatedAt) >= Self.sleepAfter { return .sleeping }
        return .idle
    }

    mutating func acknowledge() { unseenDone = false }
}

/// 홈의 `.claude*` 설정 폴더를 모두 살펴 살아 있는 대화형 세션을 돌려준다.
final class SessionReader {
    private let home: URL
    private var cache: [String: Session] = [:]

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    func read() -> [Session] {
        let fm = FileManager.default
        var fresh: [String: Session] = [:]
        let dirs = ((try? fm.contentsOfDirectory(atPath: home.path)) ?? [])
            .filter { $0 == ".claude" || $0.hasPrefix(".claude-") }
        for dir in dirs {
            let folder = home.appendingPathComponent(dir).appendingPathComponent("sessions")
            for file in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where file.hasSuffix(".json") {
                let url = folder.appendingPathComponent(file)
                // 쓰는 도중에 읽어 해석에 실패하면 직전 값을 유지한다.
                let decoded = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Session.self, from: $0) }
                guard let session = decoded ?? cache[url.path],
                      session.kind == nil || session.kind == "interactive",
                      Self.isAlive(session.pid) else { continue }
                fresh[url.path] = session
            }
        }
        cache = fresh
        return fresh.values.sorted { ($0.startedAt ?? 0, $0.pid) < ($1.startedAt ?? 0, $1.pid) }
    }

    static func isAlive(_ pid: Int32) -> Bool {
        pid > 0 && (kill(pid, 0) == 0 || errno == EPERM)
    }
}
