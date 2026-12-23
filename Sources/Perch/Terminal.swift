import AppKit
import Darwin

/// "크게 보기"로 대화를 열 앱
enum Viewer: String, CaseIterable {
    case iterm, terminal, vscode, intellij

    private var bundleIds: [String] {
        switch self {
        case .iterm: ["com.googlecode.iterm2"]
        case .terminal: ["com.apple.Terminal"]
        case .vscode: ["com.microsoft.VSCode"]
        case .intellij: ["com.jetbrains.intellij", "com.jetbrains.intellij.ce"]
        }
    }

    var name: String {
        switch self {
        case .iterm: "iTerm2"
        case .terminal: "터미널"
        case .vscode: "VS Code"
        case .intellij: "IntelliJ IDEA"
        }
    }

    var app: URL? { bundleIds.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first }
    var isInstalled: Bool { app != nil }
    var isRunning: Bool { bundleIds.contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty } }

    func open(folder: String) {
        guard let app else { return }
        NSWorkspace.shared.open([URL(fileURLWithPath: folder)], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    static var installed: [Viewer] { allCases.filter(\.isInstalled) }

    static var current: Viewer {
        get {
            let saved = UserDefaults.standard.string(forKey: "viewer").flatMap(Viewer.init)
            return saved.flatMap { $0.isInstalled ? $0 : nil } ?? installed.first ?? .terminal
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "viewer") }
    }

    static func vscodeLink(session: String?) -> URL? {
        var link = URLComponents(string: "vscode://anthropic.claude-code/open")
        if let session { link?.queryItems = [URLQueryItem(name: "session", value: session)] }
        return link?.url
    }

    /// 링크는 앞에 있는 VS Code 창에서 열리므로, 폴더 창을 먼저 띄우고 잠시 기다린다.
    static func openInVSCode(folder: String, session: String?) {
        let wait = Viewer.vscode.isRunning ? 2.5 : 6.0
        guard let app = Viewer.vscode.app else { return }
        Viewer.vscode.open(folder: folder)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            if let link = vscodeLink(session: session) { NSWorkspace.shared.open([link], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) }
        }
    }
}

enum Terminal {
    enum Result: Equatable { case found, notFound, notPermitted, failed(String) }

    private static func processInfo(_ pid: Int32) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        return sysctl(&mib, 4, &info, &size, nil, 0) == 0 && size > 0 ? info : nil
    }

    static func tty(of pid: Int32) -> String? {
        guard let device = processInfo(pid)?.kp_eproc.e_tdev, device != -1, let name = devname(device, mode_t(S_IFCHR)) else { return nil }
        return "/dev/" + String(cString: name)
    }

    /// 새 창에서 명령을 실행한다.
    static func open(command: String, in viewer: Viewer) -> Result {
        let text = "\"" + command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        return run(viewer == .terminal ? """
            tell application "Terminal"
                activate
                do script \(text)
            end tell
            return "found"
            """ : """
            tell application "iTerm2"
                activate
                set w to (create window with default profile)
                tell current session of w to write text \(text)
            end tell
            return "found"
            """)
    }

    static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// 이미 열려 있는 세션의 창을 앞으로 가져온다.
    static func reveal(pid: Int32) -> Result {
        guard let tty = tty(of: pid) else { return .notFound }
        var last = Result.notFound
        let order: [Viewer] = Viewer.current == .terminal ? [.terminal, .iterm] : [.iterm, .terminal]
        for viewer in order where viewer.isRunning {
            last = run(viewer == .terminal ? """
                tell application "Terminal"
                    repeat with w in windows
                        repeat with t in tabs of w
                            if (tty of t) is "\(tty)" then
                                set selected tab of w to t
                                set index of w to 1
                                activate
                                return "found"
                            end if
                        end repeat
                    end repeat
                end tell
                return "missing"
                """ : """
                tell application "iTerm2"
                    repeat with w in windows
                        repeat with t in tabs of w
                            repeat with s in sessions of t
                                if (tty of s) is "\(tty)" then
                                    select w
                                    tell t to select
                                    tell s to select
                                    activate
                                    return "found"
                                end if
                            end repeat
                        end repeat
                    end repeat
                end tell
                return "missing"
                """)
            if last == .found { return last }
        }
        // IDE 안의 터미널이면 그 IDE를 앞으로 가져온다.
        var ancestor = pid
        while ancestor > 1 {
            if let app = NSRunningApplication(processIdentifier: ancestor), app.activationPolicy == .regular {
                app.activate()
                return .found
            }
            ancestor = processInfo(ancestor)?.kp_eproc.e_ppid ?? 0
        }
        return last
    }

    private static func run(_ source: String) -> Result {
        var error: NSDictionary?
        let output = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            if error[NSAppleScript.errorNumber] as? Int == -1743 { return .notPermitted }
            return .failed(error[NSAppleScript.errorMessage] as? String ?? "\(error)")
        }
        return output?.stringValue == "found" ? .found : .notFound
    }
}
