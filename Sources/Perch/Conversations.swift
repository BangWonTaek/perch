import Foundation

/// 목록에 보여줄 Claude Code 대화 하나
struct Conversation: Identifiable, Equatable {
    var id: String
    var folder: String
    var config: String
    var title: String
    var firstPrompt: String
    var updated: Date
    /// 터미널이나 에디터에서 지금 열려 있으면 그 상태 값
    var liveStatus: String?
    var isLive = false

    var folderName: String { (folder as NSString).lastPathComponent }

    func matches(_ query: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy { word in
            [folder, title, firstPrompt].contains { $0.localizedCaseInsensitiveContains(word) }
        }
    }
}

/// 모든 계정의 대화 파일을 훑는다. 파일이 수백 MB일 수 있어 앞과 끝만 읽는다.
final class ConversationReader {
    private struct Info { var folder: String; var title: String; var firstPrompt: String }
    private let home: URL
    private let sessions: SessionReader
    private var cache: [String: (modified: Date, info: Info?)] = [:]

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
        sessions = SessionReader(home: home)
    }

    func read() -> [Conversation] {
        let fm = FileManager.default
        let live = Dictionary(sessions.read().filter(\.isElsewhere).map { ($0.sessionId, $0) }) { $1 }
        var found: [Conversation] = []
        var fresh: [String: (modified: Date, info: Info?)] = [:]
        for config in (try? fm.contentsOfDirectory(atPath: home.path)) ?? [] where config == ".claude" || config.hasPrefix(".claude-") {
            let projects = home.appendingPathComponent(config).appendingPathComponent("projects")
            for project in (try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? [] {
                for file in (try? fm.contentsOfDirectory(at: project, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where file.pathExtension == "jsonl" {
                    guard let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { continue }
                    let known = cache[file.path].flatMap { $0.modified == modified ? $0 : nil } ?? (modified: modified, info: Self.info(of: file))
                    fresh[file.path] = known
                    guard let info = known.info, fm.fileExists(atPath: info.folder) else { continue }
                    let id = file.deletingPathExtension().lastPathComponent
                    found.append(Conversation(id: id, folder: info.folder, config: config, title: info.title, firstPrompt: info.firstPrompt,
                                              updated: modified, liveStatus: live[id]?.status, isLive: live[id] != nil))
                }
            }
        }
        cache = fresh
        return found.sorted { ($0.isLive ? 1 : 0, $0.updated) > ($1.isLive ? 1 : 0, $1.updated) }
    }

    /// 이 폴더에서 이 계정으로 나눈 대화
    func read(folder: String, config: String) -> [Conversation] {
        let path = { (text: String) in URL(fileURLWithPath: text).resolvingSymlinksInPath().path }
        let wanted = path(folder)
        return read().filter { $0.config == config && path($0.folder) == wanted }
    }

    /// 폴더와 첫 메시지는 앞부분에, 제목은 끝부분에 있다.
    private static func info(of file: URL) -> Info? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 256 * 1024) else { return nil }
        var folder: String?, prompt: String?
        for line in head.split(separator: 10) {
            if folder == nil { folder = (try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any])?["cwd"] as? String }
            if prompt == nil { prompt = Transcript.parse(Data(line)).first { $0.kind == .user }?.text }
            if folder != nil, prompt != nil { break }
        }
        var title: String?
        for line in (Transcript.tail(of: file, bytes: 128 * 1024) ?? Data()).split(separator: 10).reversed() where line.range(of: Data("\"aiTitle\"".utf8)) != nil {
            title = (try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any])?["aiTitle"] as? String
            if title != nil { break }
        }
        guard let folder, let shown = title ?? prompt else { return nil }
        return Info(folder: folder, title: String(shown.prefix(200)).replacingOccurrences(of: "\n", with: " "), firstPrompt: String((prompt ?? "").prefix(500)))
    }
}
