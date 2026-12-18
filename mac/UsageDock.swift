// Usage Dock for macOS: Claude Code와 Codex의 남은 한도를 메뉴 막대와 떠 있는 위젯에 표시한다.
// Windows판(UsageDock.cs)과 같은 동작을 AppKit으로 옮긴 단일 파일 앱이다. 빌드: mac/build.sh
import AppKit
import Carbon.HIToolbox

// MARK: - 저장소

enum Store {
    static let home = FileManager.default.homeDirectoryForCurrentUser.path
    static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("UsageDock", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
    static func url(_ name: String) -> URL { root.appendingPathComponent(name) }
    static func read(_ name: String) -> String? {
        (try? String(contentsOf: url(name), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func write(_ name: String, _ text: String) {
        try? text.write(to: url(name), atomically: true, encoding: .utf8)
    }
    static func remove(_ name: String) { try? FileManager.default.removeItem(at: url(name)) }
    static func log(_ name: String, _ message: String) {
        let line = ISO8601DateFormatter().string(from: Date()) + " " + message + "\n"
        let target = url(name)
        if let handle = try? FileHandle(forWritingTo: target) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
            try? handle.close()
        } else {
            try? line.write(to: target, atomically: true, encoding: .utf8)
        }
    }
}

/// 여러 스레드가 함께 쓰는 값을 담는 상자. 접근은 항상 lock으로 감싼다.
final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

// MARK: - 모델

struct Meter {
    var left: Double
    var reset: Int64
    init(used: Double, reset: Int64) {
        left = max(0, min(100, 100 - used))
        self.reset = reset
    }
    var remaining: String {
        let rounded = (left * 10).rounded() / 10
        let text = rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
        return text + "%"
    }
    func countdown(now: Date = Date()) -> String {
        if reset <= 0 { return "" }
        let seconds = Double(reset) - now.timeIntervalSince1970
        if seconds <= 0 { return "갱신 대기" }
        let total = Int(seconds)
        let days = total / 86400, hours = (total % 86400) / 3600, minutes = (total % 3600) / 60
        if days >= 1 { return "\(days)일 \(hours)시간 후 초기화" }
        if total >= 3600 { return "\(hours)시간 \(minutes)분 후 초기화" }
        return "\(max(1, minutes))분 후 초기화"
    }
}

struct Snapshot {
    var short: Meter?
    var week: Meter?
    var fable: Meter?
    var plan = ""
    var updated = Date()
    var hasData: Bool { short != nil || week != nil }
}

func dict(_ value: Any?) -> [String: Any]? { value as? [String: Any] }
func number(_ value: Any?) -> Double? {
    if let n = value as? NSNumber { return n.doubleValue }
    if let s = value as? String { return Double(s) }
    return nil
}
func idText(_ value: Any?) -> String {
    if let n = value as? NSNumber { return n.stringValue }
    return value as? String ?? ""
}
func jsonObject(_ data: Data?) -> [String: Any]? {
    guard let data else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

enum Parse {
    static func codex(_ result: [String: Any]?) -> Snapshot? {
        let limits = dict(dict(result?["rateLimitsByLimitId"])?["codex"]) ?? dict(result?["rateLimits"])
        var snapshot = Snapshot()
        snapshot.plan = limits?["planType"] as? String ?? ""
        for key in ["primary", "secondary"] {
            guard let entry = dict(limits?[key]), let used = number(entry["usedPercent"]) else { continue }
            let meter = Meter(used: used, reset: Int64(number(entry["resetsAt"]) ?? 0))
            switch Int(number(entry["windowDurationMins"]) ?? 0) {
            case 300: snapshot.short = meter
            case 10080: snapshot.week = meter
            default: break
            }
        }
        return snapshot.hasData ? snapshot : nil
    }
    static func claude(_ data: [String: Any]?) -> Snapshot? {
        var snapshot = Snapshot()
        snapshot.short = claudeWindow(dict(data?["five_hour"]))
        snapshot.week = claudeWindow(dict(data?["seven_day"]))
        snapshot.fable = claudeFable(data?["limits"] as? [Any])
        return snapshot.hasData ? snapshot : nil
    }
    /// Fable 주간 한도는 limits 배열에 scope_key가 "fable"인 항목으로 들어온다.
    static func claudeFable(_ limits: [Any]?) -> Meter? {
        for item in limits ?? [] {
            guard let limit = dict(item) else { continue }
            let key = (limit["scope_key"] as? String ?? "").lowercased()
            let model = (dict(dict(limit["scope"])?["model"])?["display_name"] as? String ?? "").lowercased()
            guard key == "fable" || model == "fable" else { continue }
            guard let used = number(limit["percent_precise"]) ?? number(limit["percent"]) else { return nil }
            return Meter(used: used, reset: (limit["resets_at"] as? String).flatMap(epochSeconds) ?? 0)
        }
        return nil
    }
    static func claudeWindow(_ window: [String: Any]?) -> Meter? {
        guard let used = number(window?["utilization"]) else { return nil }
        return Meter(used: used, reset: (window?["resets_at"] as? String).flatMap(epochSeconds) ?? 0)
    }
    static func epochSeconds(_ text: String) -> Int64? {
        // 소수점 이하 초는 자릿수가 제각각이라 떼고 해석한다.
        let trimmed = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: trimmed).map { Int64($0.timeIntervalSince1970) }
    }
}

// MARK: - CLI 실행

enum CLI {
    // Finder나 launchd로 실행된 앱은 PATH가 짧다. 로그인 셸의 PATH에 흔한 설치 위치를 더해 쓴다.
    static let path: String = {
        var dirs: [String] = []
        let environment = ProcessInfo.processInfo.environment
        let shell = environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        let marker = "__USAGEDOCK_PATH__"
        if let result = runProcess(shell, ["-ilc", "printf '\(marker)%s\(marker)' \"$PATH\""],
                                   timeout: 8, environment: environment),
           let start = result.output.range(of: marker),
           let end = result.output.range(of: marker, range: start.upperBound..<result.output.endIndex) {
            dirs += result.output[start.upperBound..<end.lowerBound].split(separator: ":").map(String.init)
        }
        let home = Store.home
        dirs += ["\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin",
                 "\(home)/.npm-global/bin", "\(home)/.bun/bin", "\(home)/.volta/bin",
                 "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        var seen = Set<String>()
        return dirs.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ":")
    }()
    static var environment: [String: String] {
        var values = ProcessInfo.processInfo.environment
        values["PATH"] = path
        return values
    }
    static func find(_ name: String) -> String? {
        for dir in path.split(separator: ":") {
            let candidate = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }
}

struct RunResult {
    let status: Int32
    let output: String
    let error: String
}

func runProcess(_ executable: String, _ arguments: [String], input: String? = nil, timeout: TimeInterval,
                environment: [String: String]? = nil) -> RunResult? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.currentDirectoryURL = Store.root
    process.environment = environment ?? CLI.environment
    let output = Pipe(), error = Pipe()
    process.standardOutput = output
    process.standardError = error
    let inputPipe = input == nil ? nil : Pipe()
    process.standardInput = inputPipe ?? FileHandle.nullDevice
    let finished = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in finished.signal() }
    do { try process.run() } catch { return nil }
    let readers = DispatchGroup()
    let lock = NSLock()
    let outData = Box(Data()), errData = Box(Data())
    DispatchQueue.global().async(group: readers) {
        let data = output.fileHandleForReading.readDataToEndOfFile()
        lock.lock(); outData.value = data; lock.unlock()
    }
    DispatchQueue.global().async(group: readers) {
        let data = error.fileHandleForReading.readDataToEndOfFile()
        lock.lock(); errData.value = data; lock.unlock()
    }
    if let inputPipe, let input {
        try? inputPipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try? inputPipe.fileHandleForWriting.close()
    }
    if finished.wait(timeout: .now() + timeout) == .timedOut {
        process.terminate()
        if finished.wait(timeout: .now() + 2) == .timedOut { kill(process.processIdentifier, SIGKILL) }
        return nil
    }
    _ = readers.wait(timeout: .now() + 2)
    lock.lock(); defer { lock.unlock() }
    return RunResult(status: process.terminationStatus,
                     output: String(decoding: outData.value, as: UTF8.self),
                     error: String(decoding: errData.value, as: UTF8.self))
}

struct Probe {
    var signedIn: Bool?
    var missing = false
    var result: Result<Snapshot, Error>?
}

enum Usage {
    static func signedIn(codex: Bool) -> Bool? {
        guard let exe = CLI.find(codex ? "codex" : "claude"),
              let run = runProcess(exe, codex ? ["login", "status"] : ["auth", "status", "--json"], timeout: 10)
        else { return nil }
        if !codex { return jsonObject(run.output.data(using: .utf8))?["loggedIn"] as? Bool }
        if run.status == 0 { return true }
        return (run.output + run.error).lowercased().contains("not logged in") ? false : nil
    }

    static func probe(codex: Bool, previous: Bool?) -> Probe {
        var probe = Probe()
        probe.missing = CLI.find(codex ? "codex" : "claude") == nil
        if probe.missing { return probe }
        probe.signedIn = signedIn(codex: codex)
        let effective = probe.signedIn ?? previous
        if codex ? effective != false : effective == true {
            probe.result = Result { try codex ? fetchCodex() : fetchClaude() }
        }
        return probe
    }

    static func fetchCodex() throws -> Snapshot {
        guard let exe = CLI.find("codex") else { throw Failure("Codex CLI 없음") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = ["app-server"]
        process.currentDirectoryURL = Store.root
        process.environment = CLI.environment
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let lock = NSLock()
        let buffer = Box(Data())
        let reply = Box<[String: Any]?>(nil)
        let finished = Box(false)
        let answered = DispatchSemaphore(value: 0)
        output.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            lock.lock(); defer { lock.unlock() }
            if finished.value { return }
            if chunk.isEmpty { finished.value = true; answered.signal(); return }
            buffer.value.append(chunk)
            while let newline = buffer.value.firstIndex(of: 0x0A) {
                let line = buffer.value.subdata(in: buffer.value.startIndex..<newline)
                buffer.value = buffer.value.subdata(in: (newline + 1)..<buffer.value.endIndex)
                if let message = jsonObject(line), idText(message["id"]) == "2" {
                    reply.value = message
                    finished.value = true
                    answered.signal()
                    return
                }
            }
        }
        try process.run()
        defer {
            output.fileHandleForReading.readabilityHandler = nil
            try? input.fileHandleForWriting.close()
            let deadline = Date().addingTimeInterval(0.7)
            while process.isRunning && Date() < deadline { usleep(50_000) }
            if process.isRunning { process.terminate() }
        }
        let requests = [
            #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"usage_dock","version":"1.0"}}}"#,
            #"{"method":"initialized"}"#,
            #"{"id":2,"method":"account/rateLimits/read"}"#,
        ].joined(separator: "\n") + "\n"
        try input.fileHandleForWriting.write(contentsOf: Data(requests.utf8))
        _ = answered.wait(timeout: .now() + 20)
        lock.lock(); let message = reply.value; lock.unlock()
        guard let message else { throw Failure("Codex 조회 응답 대기 시간 초과") }
        guard let snapshot = Parse.codex(dict(message["result"])) else { throw Failure("Codex 한도를 받을 수 없습니다.") }
        return snapshot
    }

    // macOS의 Claude Code는 로그인 정보를 키체인에 둔다. 설정 폴더에 파일이 있으면 그것을 먼저 쓴다.
    static func claudeToken() -> String? {
        let environment = ProcessInfo.processInfo.environment
        let config = environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "\(Store.home)/.claude"
        var blob = try? Data(contentsOf: URL(fileURLWithPath: config).appendingPathComponent(".credentials.json"))
        if blob == nil,
           let run = runProcess("/usr/bin/security", ["find-generic-password", "-s", "Claude Code-credentials", "-w"], timeout: 60),
           run.status == 0 {
            blob = run.output.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8)
        }
        guard let token = dict(jsonObject(blob)?["claudeAiOauth"])?["accessToken"] as? String, !token.isEmpty else { return nil }
        return token
    }

    static func fetchClaude() throws -> Snapshot {
        guard let token = claudeToken() else { throw Failure("Claude 로그인 정보를 읽을 수 없습니다.") }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!, timeoutInterval: 9)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        let done = DispatchSemaphore(value: 0)
        let lock = NSLock()
        let body = Box<Data?>(nil)
        let status = Box(0)
        URLSession.shared.dataTask(with: request) { data, response, _ in
            lock.lock()
            body.value = data
            status.value = (response as? HTTPURLResponse)?.statusCode ?? 0
            lock.unlock()
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 12)
        lock.lock(); let data = body.value, code = status.value; lock.unlock()
        guard code == 200, let snapshot = Parse.claude(jsonObject(data)) else { throw Failure("Claude 사용량 조회 실패 (\(code))") }
        return snapshot
    }
}

// MARK: - 5시간 초기화 자동 메시지

final class ResetPing {
    let file: String
    let isCodex: Bool
    var scheduled: Int64 = 0, handled: Int64 = 0
    var retryAfter = Date.distantPast

    init(codex: Bool) {
        isCodex = codex
        file = codex ? "codex-reset.state" : "claude-reset.state"
        let fields = (Store.read(file) ?? "").split(separator: " ")
        if fields.count == 2 {
            scheduled = Int64(fields[0]) ?? 0
            handled = Int64(fields[1]) ?? 0
        }
    }

    private func save(_ next: Int64, _ last: Int64) throws {
        try "\(next) \(last)".write(to: Store.url(file), atomically: true, encoding: .utf8)
        scheduled = next
        handled = last
    }

    func tick(signedIn: Bool?, meter: Meter?, now: Int64) {
        guard let signedIn, Date() >= retryAfter else { return }
        do {
            if !signedIn {
                if scheduled != 0 { try save(0, handled) }
                return
            }
            if scheduled > 0 && now >= scheduled {
                let due = scheduled, previous = handled
                try save(0, due)
                do { try dispatch() } catch { try? save(due, previous); throw error }
            }
            if let meter, meter.reset > now, meter.reset > handled, meter.reset != scheduled {
                try save(meter.reset, handled)
            }
        } catch {
            retryAfter = Date().addingTimeInterval(60)
            Store.log(file + ".log", "\(error)")
        }
    }

    private func dispatch() throws {
        guard let exe = CLI.find(isCodex ? "codex" : "claude") else { throw Failure("CLI 없음") }
        let arguments = isCodex
            ? ["exec", "--ephemeral", "--ignore-rules", "--ignore-user-config", "--skip-git-repo-check", "--sandbox", "read-only", "-"]
            : ["-p", "--no-session-persistence", "--strict-mcp-config", "--tools", ""]
        let logName = file + ".log"
        DispatchQueue.global(qos: .utility).async {
            let run = runProcess(exe, arguments, input: "연결 확인입니다. 확인이라고만 답해 주세요.", timeout: 120)
            Store.log(logName, run.map { "exit \($0.status)" } ?? "timeout")
        }
    }
}

// MARK: - 그리기

extension NSColor {
    convenience init(_ r: Int, _ g: Int, _ b: Int) {
        self.init(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
    }
}

enum Palette {
    static let ink = NSColor(30, 43, 48), muted = NSColor(87, 108, 114)
    static let teal = NSColor(24, 123, 107), clay = NSColor(186, 84, 59), salmon = NSColor(250, 128, 114)
    static let back = NSColor(235, 242, 240), border = NSColor(196, 211, 206), rule = NSColor(220, 231, 228)
    static let button = NSColor(224, 235, 232), buttonDown = NSColor(205, 221, 216), track = NSColor(230, 238, 237)
    static let on = NSColor(39, 135, 101), off = NSColor(115, 127, 124)
}

enum Fonts {
    static let heading = NSFont.systemFont(ofSize: 14, weight: .semibold)
    static let name = NSFont.systemFont(ofSize: 12, weight: .semibold)
    static let body = NSFont.systemFont(ofSize: 12)
    static let value = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    static let small = NSFont.systemFont(ofSize: 11)
}

enum Draw {
    static func text(_ text: String, _ font: NSFont, _ color: NSColor, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat,
                     align: NSTextAlignment = .left) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = align
        (text as NSString).draw(with: NSRect(x: x, y: y, width: width, height: ceil(font.pointSize * 1.5)),
                                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }
    static func fill(_ rect: NSRect, _ color: NSColor, radius: CGFloat = 0) {
        color.setFill()
        if radius > 0 { NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill() } else { rect.fill() }
    }
}

final class FlatButton: NSButton {
    var handler: () -> Void = {}
    var label: String { didSet { title = label; needsDisplay = true } }
    var tint = Palette.ink { didSet { needsDisplay = true } }

    init(_ label: String, frame: NSRect, tip: String, action: @escaping () -> Void) {
        self.label = label
        super.init(frame: frame)
        title = label
        isBordered = false
        handler = action
        target = self
        self.action = #selector(fire)
        setTip(tip)
    }
    required init?(coder: NSCoder) { fatalError("코드로만 만든다") }
    func setTip(_ tip: String) { toolTip = tip; setAccessibilityLabel(tip) }
    @objc func fire() { handler() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        Draw.fill(bounds, isHighlighted ? Palette.buttonDown : Palette.button, radius: 4)
        let attributes: [NSAttributedString.Key: Any] = [.font: Fonts.small, .foregroundColor: tint]
        let size = (label as NSString).size(withAttributes: attributes)
        (label as NSString).draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2),
                                 withAttributes: attributes)
    }
}

final class SwitchView: NSView {
    var isOn = true { didSet { needsDisplay = true } }
    var changed: (Bool) -> Void = { _ in }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { isOn.toggle(); changed(isOn) }
    override func draw(_ dirtyRect: NSRect) {
        Draw.fill(NSRect(x: 1, y: 3, width: 26, height: 14), isOn ? Palette.on : Palette.off, radius: 7)
        NSColor.white.setFill()
        NSBezierPath(ovalIn: NSRect(x: isOn ? 15 : 3, y: 5, width: 10, height: 10)).fill()
    }
}

final class DockView: NSView {
    weak var app: App?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if app?.moveMode == true { window?.performDrag(with: event) } else { super.mouseDown(with: event) }
    }
    override func resetCursorRects() {
        if app?.moveMode == true { addCursorRect(bounds, cursor: .openHand) }
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let app else { return }
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        Palette.back.setFill(); shape.fill()
        Palette.border.setStroke(); shape.lineWidth = 1; shape.stroke()
        Draw.text("Usage Dock", Fonts.small, Palette.muted, 12, 8, 120)
        if !app.useClaude && !app.useCodex { Draw.text("우클릭하여 서비스 추가", Fonts.body, Palette.ink, 14, 32, 280) }
        if app.useClaude {
            card(29, "Claude", app.claude, Palette.clay, app.waitingText(codex: false), app.claudeFailed, fable: app.showFable)
        }
        if app.useCodex {
            card(app.useClaude ? 117 : 29, "Codex", app.codex, Palette.teal, app.waitingText(codex: true), app.codexFailed)
        }
    }
    private func card(_ y: CGFloat, _ name: String, _ data: Snapshot?, _ accent: NSColor, _ waiting: String, _ failed: Bool,
                      fable: Bool = false) {
        Draw.fill(NSRect(x: 8, y: y, width: 304, height: 82), .white, radius: 5)
        Draw.fill(NSRect(x: 8, y: y + 6, width: 3, height: 18), accent)
        let plan = data.map { $0.plan.isEmpty ? "" : " · " + $0.plan } ?? ""
        Draw.text(name + plan, Fonts.heading, Palette.ink, 18, y + 4, fable ? 96 : 218)
        meter(y + 26, "5시간", data?.short, accent)
        meter(y + 45, "주간", data?.week, accent)
        let status = data.map { "갱신 " + App.stamp.string(from: $0.updated) + (failed ? " · 최근 저장값" : "") } ?? waiting
        guard fable else { Draw.text(status, Fonts.small, Palette.muted, 18, y + 63, 280); return }
        // 카드 높이를 늘리지 않도록 갱신 시각은 제목 줄 오른쪽으로 올리고, 아래 줄에 Fable 한도를 그린다.
        meter(y + 64, "Fable", data?.fable, accent)
        let right: CGFloat = app?.claudeLogin.isHidden == false ? 238 : 304
        Draw.text(status, Fonts.small, Palette.muted, 116, y + 7, right - 116, align: .right)
    }
    private func meter(_ y: CGFloat, _ label: String, _ meter: Meter?, _ accent: NSColor) {
        Draw.text(label, Fonts.small, Palette.ink, 18, y, 50)
        Draw.fill(NSRect(x: 67, y: y + 6, width: 67, height: 5), Palette.track, radius: 2.5)
        if let meter {
            Draw.fill(NSRect(x: 67, y: y + 6, width: (67 * meter.left / 100).rounded(), height: 5), accent, radius: 2.5)
        }
        Draw.text(meter?.remaining ?? "—", Fonts.value, Palette.ink, 142, y - 1, 55)
        if let meter { Draw.text(meter.countdown(), Fonts.small, Palette.muted, 195, y, 112) }
    }
}

final class HoverView: NSView {
    weak var app: App?
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard let app else { return }
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        NSColor.white.setFill(); shape.fill()
        Palette.border.setStroke(); shape.stroke()
        Draw.fill(NSRect(x: 12, y: 31, width: bounds.width - 24, height: 1), Palette.rule)
        Draw.text("남은 한도", Fonts.small, Palette.muted, 12, 10, 83)
        Draw.text("5시간", Fonts.small, Palette.muted, 97, 10, 47, align: .right)
        Draw.text("주간", Fonts.small, Palette.muted, 156, 10, 53, align: .right)
        if app.showFable { Draw.text("Fable", Fonts.small, Palette.muted, 213, 10, 46, align: .right) }
        var y: CGFloat = 40
        let rows: [(String, Snapshot?, NSColor, Bool)] = [("Claude", app.claude, Palette.clay, app.useClaude),
                                                           ("Codex", app.codex, Palette.teal, app.useCodex)]
        for (name, data, color, shown) in rows where shown {
            Draw.text(name, Fonts.name, color, 12, y, 83)
            Draw.text(data?.short?.remaining ?? "—", Fonts.value, Palette.ink, 97, y, 47, align: .right)
            Draw.text(data?.week?.remaining ?? "—", Fonts.value, Palette.ink, 156, y, 53, align: .right)
            if name == "Claude" && app.showFable {
                Draw.text(data?.fable?.remaining ?? "—", Fonts.value, Palette.ink, 213, y, 46, align: .right)
            }
            y += 24
        }
    }
}

final class DockPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class TipPanel: NSPanel {
    override var canBecomeKey: Bool { false }
}

final class HoverTracker: NSResponder {
    var entered: () -> Void = {}
    override func mouseEntered(with event: NSEvent) { entered() }
}

final class ClosureItem: NSMenuItem {
    var handler: () -> Void = {}
    convenience init(_ title: String, _ handler: @escaping () -> Void) {
        self.init(title: title, action: #selector(fire), keyEquivalent: "")
        self.handler = handler
        target = self
    }
    @objc func fire() { handler() }
}

// MARK: - 앱

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d HH:mm"
        return formatter
    }()

    var panel: DockPanel!
    var dockView: DockView!
    var tipPanel: TipPanel!
    var hoverView: HoverView!
    var statusItem: NSStatusItem?
    let hoverTracker = HoverTracker()
    var hoverDue: Date?
    var hotKeyRef: EventHotKeyRef?

    var claude: Snapshot?, codex: Snapshot?
    var claudeSignedIn: Bool?, codexSignedIn: Bool?
    var claudeFailed = false, codexFailed = false
    var claudeMissing = false, codexMissing = false
    var refreshing = false, exiting = false
    var nextRefresh = Date()
    var loginWatchUntil = Date.distantPast
    var useClaude = true, useCodex = true, useFable = true
    var showFable: Bool { useClaude && useFable }
    var autoMessage = true, showSummary = true, pinned = true, moveMode = false
    var savedTopLeft: NSPoint?
    var placing = false
    var demo = false
    lazy var codexPing = ResetPing(codex: true)
    lazy var claudePing = ResetPing(codex: false)

    var autoSwitch: SwitchView!
    var pinButton: FlatButton!, summaryButton: FlatButton!, moveButton: FlatButton!
    var claudeLogin: FlatButton!, codexLogin: FlatButton!
    var serviceItems: [(NSMenuItem, String)] = []
    var summaryItem: NSMenuItem!, pinItem: NSMenuItem!, visibilityItem: NSMenuItem!
    var claudeLoginItem: NSMenuItem!, codexLoginItem: NSMenuItem!
    var statusMenu: NSMenu!
    var lastSummary = ""

    var serviceCount: Int { (useClaude ? 1 : 0) + (useCodex ? 1 : 0) }
    var dockSize: NSSize { NSSize(width: 320, height: CGFloat(max(62, 34 + 88 * serviceCount))) }

    // MARK: 시작

    func applicationDidFinishLaunching(_ notification: Notification) {
        loadSettings()
        buildWidget()
        buildStatusItem()
        registerHotKey()
        DispatchQueue.global(qos: .utility).async { _ = CLI.path }
        let tick = Timer(timeInterval: 1, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(tick, forMode: .common)
        let hover = Timer(timeInterval: 0.08, target: self, selector: #selector(trackHover), userInfo: nil, repeats: true)
        RunLoop.main.add(hover, forMode: .common)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(panelMoved),
                                               name: NSWindow.didMoveNotification, object: panel)
        if demo { loadSample() }
        layoutChoices()
        applySummary()
        showDock()
        if !demo { refresh() }
        if demo && CommandLine.arguments.contains("--hover") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                self.panel.orderOut(nil)
                self.showTip()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showDock()
        return false
    }

    func loadSettings() {
        if let prefs = jsonObject(try? Data(contentsOf: Store.url("provider-settings.json"))) {
            useClaude = prefs["Claude"] as? Bool ?? true
            useCodex = prefs["Codex"] as? Bool ?? true
            useFable = prefs["Fable"] as? Bool ?? true
        }
        autoMessage = Store.read("auto-message.txt") != "off"
        showSummary = Store.read("menubar-summary.txt") != "off"
        let fields = (Store.read("window-position.txt") ?? "").split(separator: " ").compactMap { Double($0) }
        if fields.count == 2 { savedTopLeft = NSPoint(x: fields[0], y: fields[1]) }
    }

    func configure(_ window: NSPanel) {
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.appearance = NSAppearance(named: .aqua)
    }

    func buildWidget() {
        panel = DockPanel(contentRect: NSRect(origin: .zero, size: dockSize),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        configure(panel)
        panel.level = .floating
        dockView = DockView(frame: NSRect(origin: .zero, size: dockSize))
        dockView.app = self
        dockView.autoresizingMask = [.width, .height]
        panel.contentView = dockView

        autoSwitch = SwitchView(frame: NSRect(x: 160, y: 6, width: 29, height: 20))
        autoSwitch.isOn = autoMessage
        autoSwitch.changed = { [weak self] on in self?.setAutoMessage(on) }
        describeAutoSwitch()
        dockView.addSubview(autoSwitch)
        _ = addButton("↻", 192, "새로고침 (⌃⌥⇧Q)") { [weak self] in self?.refresh() }
        pinButton = addButton("◆", 216, "항상 위 켜짐") { [weak self] in self?.togglePin() }
        summaryButton = addButton("▬", 240, "메뉴 막대 요약 전환") { [weak self] in self?.toggleSummary() }
        moveButton = addButton("✥", 264, "창 위치 고정됨 · 누르면 마우스로 이동") { [weak self] in self?.toggleMove() }
        _ = addButton("×", 288, "메뉴 막대로 숨기기") { [weak self] in self?.panel.orderOut(nil) }
        claudeLogin = FlatButton("로그인", frame: NSRect(x: 244, y: 35, width: 57, height: 19), tip: "Claude 브라우저 로그인") {
            [weak self] in self?.login(codex: false)
        }
        codexLogin = FlatButton("로그인", frame: NSRect(x: 244, y: 123, width: 57, height: 19), tip: "Codex 브라우저 로그인") {
            [weak self] in self?.login(codex: true)
        }
        dockView.addSubview(claudeLogin)
        dockView.addSubview(codexLogin)
        dockView.menu = makeMainMenu()

        tipPanel = TipPanel(contentRect: NSRect(x: 0, y: 0, width: 221, height: 91),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        configure(tipPanel)
        tipPanel.level = .popUpMenu
        tipPanel.ignoresMouseEvents = true
        hoverView = HoverView(frame: NSRect(x: 0, y: 0, width: 221, height: 91))
        hoverView.app = self
        hoverView.autoresizingMask = [.width, .height]
        tipPanel.contentView = hoverView
    }

    func addButton(_ title: String, _ x: CGFloat, _ tip: String, _ action: @escaping () -> Void) -> FlatButton {
        let button = FlatButton(title, frame: NSRect(x: x, y: 6, width: 22, height: 20), tip: tip, action: action)
        dockView.addSubview(button)
        return button
    }

    func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        guard let button = item.button else { return }
        button.image = App.makeIcon()
        button.imagePosition = .imageLeading
        button.target = self
        button.action = #selector(statusClicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.setAccessibilityLabel("Usage Dock")
        hoverTracker.entered = { [weak self] in self?.hoverEntered() }
        button.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                              owner: hoverTracker, userInfo: nil))
        statusMenu = NSMenu()
        statusMenu.autoenablesItems = false
        statusMenu.delegate = self
        addServiceItems(to: statusMenu)
        statusMenu.addItem(.separator())
        visibilityItem = ClosureItem("위젯 열기") { [weak self] in self?.toggleVisible() }
        statusMenu.addItem(visibilityItem)
        statusMenu.addItem(ClosureItem("새로고침") { [weak self] in self?.refresh() })
        statusMenu.addItem(ClosureItem("종료") { [weak self] in self?.quit() })
    }

    static func makeIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: true) { _ in
            Draw.fill(NSRect(x: 2.5, y: 2, width: 5, height: 12), Palette.teal, radius: 1)
            Draw.fill(NSRect(x: 9, y: 6, width: 5, height: 8), Palette.salmon, radius: 1)
            return true
        }
        image.isTemplate = false
        return image
    }

    func addServiceItems(to menu: NSMenu) {
        for (key, title) in [("Codex", "Codex"), ("Claude", "Claude"), ("Fable", "Claude Fable 사용량")] {
            let item = ClosureItem(title) { [weak self] in self?.toggleService(key) }
            serviceItems.append((item, key))
            menu.addItem(item)
        }
    }

    func makeMainMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        addServiceItems(to: menu)
        menu.addItem(.separator())
        menu.addItem(ClosureItem("새로고침") { [weak self] in self?.refresh() })
        pinItem = ClosureItem("항상 위 전환") { [weak self] in self?.togglePin() }
        menu.addItem(pinItem)
        summaryItem = ClosureItem("메뉴 막대 요약") { [weak self] in self?.toggleSummary() }
        menu.addItem(summaryItem)
        menu.addItem(ClosureItem("창 위치 초기화") { [weak self] in self?.resetSpot() })
        codexLoginItem = ClosureItem("Codex 로그인") { [weak self] in self?.login(codex: true) }
        claudeLoginItem = ClosureItem("Claude 로그인") { [weak self] in self?.login(codex: false) }
        menu.addItem(codexLoginItem)
        menu.addItem(claudeLoginItem)
        menu.addItem(ClosureItem("종료") { [weak self] in self?.quit() })
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        for (item, key) in serviceItems {
            item.state = (key == "Codex" ? useCodex : key == "Claude" ? useClaude : useFable) ? .on : .off
            if key == "Fable" { item.isEnabled = useClaude }
        }
        summaryItem?.state = showSummary ? .on : .off
        pinItem?.state = pinned ? .on : .off
        claudeLoginItem?.isHidden = !(useClaude && claudeSignedIn != true)
        codexLoginItem?.isHidden = !(useCodex && codexSignedIn != true)
        visibilityItem?.title = panel.isVisible ? "위젯 숨기기" : "위젯 열기"
        hideHover()
    }

    func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, data in
            guard let data else { return OSStatus(eventNotHandledErr) }
            let app = Unmanaged<App>.fromOpaque(data).takeUnretainedValue()
            DispatchQueue.main.async { app.refresh() }
            return OSStatus(noErr)
        }, 1, &spec, me, nil)
        let id = EventHotKeyID(signature: OSType(0x5544_4B31), id: 1)
        RegisterEventHotKey(UInt32(kVK_ANSI_Q), UInt32(controlKey | optionKey | shiftKey), id,
                            GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    // MARK: 배치

    func layoutChoices() {
        codexLogin.frame.origin.y = useClaude ? 123 : 35
        tipPanel.setContentSize(NSSize(width: showFable ? 271 : 221, height: CGFloat(max(54, 43 + 24 * serviceCount))))
        place()
        updateLoginButtons()
        updateStatus()
        redraw()
    }

    func place() {
        let size = dockSize
        guard let main = NSScreen.screens.first else { panel.setContentSize(size); return }
        let area = main.visibleFrame
        var top = NSPoint(x: area.maxX - size.width - 12, y: area.maxY - 9)
        if let saved = savedTopLeft {
            // 저장된 위치의 모니터가 지금도 연결돼 있을 때만 복원하고, 없으면 초기 위치를 쓴다.
            let center = NSPoint(x: saved.x + size.width / 2, y: saved.y - size.height / 2)
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
                let work = screen.visibleFrame
                top = NSPoint(x: max(work.minX, min(saved.x, work.maxX - size.width)),
                              y: min(work.maxY, max(saved.y, work.minY + size.height)))
            }
        }
        placing = true
        panel.setFrame(NSRect(x: top.x, y: top.y - size.height, width: size.width, height: size.height), display: true)
        placing = false
        panel.invalidateShadow()
    }

    @objc func screensChanged() { if !exiting { place() } }

    @objc func panelMoved() { if moveMode && !placing { saveSpot() } }

    func saveSpot() {
        let frame = panel.frame
        savedTopLeft = NSPoint(x: frame.minX, y: frame.maxY)
        Store.write("window-position.txt", "\(Int(frame.minX)) \(Int(frame.maxY))")
    }

    func resetSpot() {
        savedTopLeft = nil
        Store.remove("window-position.txt")
        place()
    }

    func showDock() {
        place()
        panel.orderFrontRegardless()
    }

    func toggleVisible() {
        if panel.isVisible { panel.orderOut(nil) } else { showDock() }
    }

    // MARK: 조작

    func togglePin() {
        pinned.toggle()
        panel.level = pinned ? .floating : .normal
        pinButton.label = pinned ? "◆" : "◇"
        pinButton.setTip(pinned ? "항상 위 켜짐" : "항상 위 꺼짐")
    }

    func toggleSummary() {
        showSummary.toggle()
        Store.write("menubar-summary.txt", showSummary ? "on" : "off")
        applySummary()
    }

    func applySummary() {
        summaryButton.tint = showSummary ? Palette.teal : Palette.muted
        updateStatus()
    }

    func toggleMove() {
        moveMode.toggle()
        moveButton.tint = moveMode ? Palette.teal : Palette.ink
        moveButton.setTip(moveMode ? "창 이동 중 · 드래그해서 옮긴 뒤 누르면 위치 고정" : "창 위치 고정됨 · 누르면 마우스로 이동")
        panel.invalidateCursorRects(for: dockView)
        if !moveMode { saveSpot() }
    }

    func setAutoMessage(_ on: Bool) {
        autoMessage = on
        Store.write("auto-message.txt", on ? "on" : "off")
        if !on {
            let now = Int64(Date().timeIntervalSince1970)
            codexPing.tick(signedIn: false, meter: nil, now: now)
            claudePing.tick(signedIn: false, meter: nil, now: now)
        }
        describeAutoSwitch()
    }

    func describeAutoSwitch() {
        let text = "5시간 초기화 자동 메시지 " + (autoMessage ? "켜짐" : "꺼짐")
        autoSwitch.toolTip = text
        autoSwitch.setAccessibilityLabel(text)
        autoSwitch.setAccessibilityRole(.checkBox)
    }

    func toggleService(_ key: String) {
        switch key {
        case "Codex": useCodex.toggle()
        case "Claude": useClaude.toggle()
        default: useFable.toggle()
        }
        if let data = try? JSONSerialization.data(withJSONObject: ["Claude": useClaude, "Codex": useCodex, "Fable": useFable]) {
            try? data.write(to: Store.url("provider-settings.json"), options: .atomic)
        }
        nextRefresh = Date()
        layoutChoices()
    }

    func quit() {
        exiting = true
        NSApp.terminate(nil)
    }

    func login(codex isCodex: Bool) {
        let name = isCodex ? "codex" : "claude"
        guard let exe = CLI.find(name) else {
            notice("\(isCodex ? "Codex CLI" : "Claude Code")를 찾을 수 없습니다. 설치한 뒤 다시 시도해 주세요.")
            return
        }
        func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let script = [
            "#!/bin/zsh",
            "export PATH=\(quote(CLI.path))",
            "\(quote(exe)) \(isCodex ? "login" : "auth login")",
            "echo",
            "echo '로그인이 끝나면 이 창을 닫아도 됩니다. Usage Dock이 곧 사용량을 불러옵니다.'",
        ].joined(separator: "\n") + "\n"
        let url = Store.url("login-\(name).command")
        do {
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        } catch {
            notice("로그인 명령을 준비할 수 없습니다.")
            return
        }
        NSWorkspace.shared.open(url)
        loginWatchUntil = Date().addingTimeInterval(300)
        nextRefresh = Date().addingTimeInterval(12)
    }

    func notice(_ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Usage Dock"
        alert.informativeText = text
        alert.runModal()
    }

    func updateLoginButtons() {
        claudeLogin.isHidden = !(useClaude && claudeSignedIn != true)
        codexLogin.isHidden = !(useCodex && codexSignedIn != true)
    }

    func waitingText(codex isCodex: Bool) -> String {
        let missing = isCodex ? codexMissing : claudeMissing
        let signedIn = isCodex ? codexSignedIn : claudeSignedIn
        let failed = isCodex ? codexFailed : claudeFailed
        if missing { return isCodex ? "Codex CLI 설치 필요" : "Claude Code 설치 필요" }
        if signedIn == false { return "로그인 필요" }
        if refreshing { return "조회 중" }
        if failed { return "최신 사용량 조회 실패" }
        return "사용량 조회 대기"
    }

    // MARK: 조회

    @objc func tick() {
        if demo { updateStatus(); return }
        let now = Int64(Date().timeIntervalSince1970)
        codexPing.tick(signedIn: autoMessage && useCodex ? codexSignedIn : false, meter: codex?.short, now: now)
        claudePing.tick(signedIn: autoMessage && useClaude ? claudeSignedIn : false, meter: claude?.short, now: now)
        if Date() >= nextRefresh { refresh() }
        updateStatus()
        if panel.isVisible { redraw() }
    }

    func refresh() {
        if refreshing || exiting { return }
        refreshing = true
        nextRefresh = Date().addingTimeInterval(180)
        redraw()
        let wantClaude = useClaude, wantCodex = useCodex
        let previousClaude = claudeSignedIn, previousCodex = codexSignedIn
        DispatchQueue.global(qos: .utility).async {
            let group = DispatchGroup()
            let lock = NSLock()
            let claudeProbe = Box<Probe?>(nil), codexProbe = Box<Probe?>(nil)
            if wantClaude {
                DispatchQueue.global(qos: .utility).async(group: group) {
                    let probe = Usage.probe(codex: false, previous: previousClaude)
                    lock.lock(); claudeProbe.value = probe; lock.unlock()
                }
            }
            if wantCodex {
                DispatchQueue.global(qos: .utility).async(group: group) {
                    let probe = Usage.probe(codex: true, previous: previousCodex)
                    lock.lock(); codexProbe.value = probe; lock.unlock()
                }
            }
            group.wait()
            lock.lock(); let claudeResult = claudeProbe.value, codexResult = codexProbe.value; lock.unlock()
            DispatchQueue.main.async { self.finishRefresh(claude: claudeResult, codex: codexResult) }
        }
    }

    func finishRefresh(claude claudeProbe: Probe?, codex codexProbe: Probe?) {
        refreshing = false
        if let probe = claudeProbe {
            claudeMissing = probe.missing
            claudeSignedIn = probe.missing ? nil : probe.signedIn ?? claudeSignedIn
            if claudeSignedIn == false || probe.missing { claude = nil; claudeFailed = false }
            switch probe.result {
            case .success(let snapshot)?: claude = snapshot; claudeFailed = false
            case .failure(let error)?: claudeFailed = true; Store.log("claude-usage.log", "\(error)")
            case nil: break
            }
        } else {
            claudeSignedIn = false; claude = nil; claudeFailed = false
        }
        if let probe = codexProbe {
            codexMissing = probe.missing
            codexSignedIn = probe.missing ? nil : probe.signedIn ?? codexSignedIn
            if codexSignedIn == false || probe.missing { codex = nil }
            codexFailed = false
            switch probe.result {
            case .success(let snapshot)?: codex = snapshot; codexSignedIn = true
            case .failure(let error)?: codexFailed = true; Store.log("codex-usage.log", "\(error)")
            case nil: break
            }
        } else {
            codexSignedIn = false; codex = nil; codexFailed = false
        }
        let waitingForLogin = (useClaude && claudeSignedIn != true) || (useCodex && codexSignedIn != true)
        let delay: TimeInterval = Date() < loginWatchUntil && waitingForLogin ? 10 : 180
        nextRefresh = min(nextRefresh, Date().addingTimeInterval(delay))
        if exiting { return }
        updateLoginButtons()
        updateStatus()
        redraw()
    }

    // MARK: 표시

    func redraw() {
        dockView?.needsDisplay = true
        hoverView?.needsDisplay = true
    }

    func summaryText() -> String {
        func pair(_ snapshot: Snapshot?) -> String {
            (snapshot?.short?.remaining ?? "—") + "/" + (snapshot?.week?.remaining ?? "—")
        }
        var parts: [String] = []
        if useClaude { parts.append("Claude " + pair(claude) + (showFable ? " Fable " + (claude?.fable?.remaining ?? "—") : "")) }
        if useCodex { parts.append("Codex " + pair(codex)) }
        return parts.joined(separator: "  ")
    }

    func updateStatus() {
        hoverView?.needsDisplay = true
        guard let button = statusItem?.button else { return }
        let text = showSummary ? summaryText() : ""
        if text == lastSummary { return }
        lastSummary = text
        button.attributedTitle = NSAttributedString(string: text.isEmpty ? "" : " " + text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular),
            .baselineOffset: 0.5,
        ])
    }

    @objc func statusClicked() {
        hideHover()
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            guard let item = statusItem else { return }
            item.menu = statusMenu
            item.button?.performClick(nil)
            item.menu = nil
        } else {
            toggleVisible()
        }
    }

    var statusFrame: NSRect? {
        guard let button = statusItem?.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    func hoverEntered() {
        if tipPanel.isVisible || hoverDue != nil { return }
        hoverDue = Date().addingTimeInterval(0.25)
    }

    func hideHover() {
        hoverDue = nil
        tipPanel?.orderOut(nil)
    }

    @objc func trackHover() {
        guard let due = hoverDue, let anchor = statusFrame?.insetBy(dx: -2, dy: -2) else { return }
        let mouse = NSEvent.mouseLocation
        if tipPanel.isVisible {
            if !anchor.union(tipPanel.frame).contains(mouse) { hideHover() }
            return
        }
        if !anchor.contains(mouse) { hideHover(); return }
        if Date() < due { return }
        showTip()
    }

    func showTip() {
        guard let anchor = statusFrame?.insetBy(dx: -2, dy: -2) else { return }
        let size = tipPanel.frame.size
        let area = (statusItem?.button?.window?.screen ?? NSScreen.main)?.visibleFrame ?? anchor
        let x = max(area.minX + 4, min(anchor.midX - size.width / 2, area.maxX - size.width - 4))
        tipPanel.setFrameOrigin(NSPoint(x: x, y: anchor.minY - 4 - size.height))
        hoverView.needsDisplay = true
        tipPanel.orderFrontRegardless()
    }

    // MARK: CI용 그림

    func loadSample() {
        nextRefresh = .distantFuture
        let now = Int64(Date().timeIntervalSince1970)
        claudeSignedIn = true
        codexSignedIn = true
        claude = Snapshot(short: Meter(used: 37, reset: now + 2 * 3600 + 14 * 60 + 30),
                          week: Meter(used: 19, reset: now + 3 * 86400 + 5 * 3600 + 30),
                          fable: Meter(used: 41, reset: now + 3 * 86400 + 5 * 3600 + 30))
        codex = Snapshot(short: Meter(used: 8, reset: now + 4 * 3600 + 7 * 60 + 30),
                         week: Meter(used: 52.5, reset: now + 5 * 86400 + 2 * 3600 + 30), plan: "plus")
    }

    func renderSample(to directory: String) -> Bool {
        buildWidget()
        loadSample()
        layoutChoices()
        dockView.setFrameSize(dockSize)
        hoverView.setFrameSize(tipPanel.frame.size)
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        var ok = true
        for (view, name) in [(dockView as NSView, "mac-widget.png"), (hoverView as NSView, "mac-hover.png")] {
            guard let data = App.png(of: view) else { ok = false; continue }
            do { try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name)) } catch { ok = false }
        }
        return ok
    }

    static func png(of view: NSView, scale: CGFloat = 2) -> Data? {
        let size = view.bounds.size
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
                                         pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }
}

// MARK: - 자체 점검

func selfTest() -> Bool {
    var ok = true
    func check(_ condition: Bool, _ what: String) {
        print((condition ? "ok   " : "FAIL ") + what)
        if !condition { ok = false }
    }
    let codexJSON = #"{"rateLimits":{"planType":"team","primary":{"usedPercent":99,"windowDurationMins":300,"resetsAt":1}},"rateLimitsByLimitId":{"codex":{"planType":"plus","primary":{"usedPercent":37.5,"windowDurationMins":300,"resetsAt":1700000000},"secondary":{"usedPercent":12,"windowDurationMins":10080,"resetsAt":1700500000}}}}"#
    let codex = Parse.codex(jsonObject(Data(codexJSON.utf8)))
    check(codex?.short?.remaining == "62.5%", "Codex 5시간 잔여")
    check(codex?.week?.remaining == "88%", "Codex 주간 잔여")
    check(codex?.short?.reset == 1_700_000_000, "Codex 초기화 시각")
    check(codex?.plan == "plus", "Codex 요금제는 codex 한도에서 읽음")
    let claudeJSON = #"{"five_hour":{"utilization":20.0,"resets_at":"2025-09-01T12:00:00.123456+00:00"},"seven_day":{"utilization":55,"resets_at":"2025-09-05T00:00:00Z"},"seven_day_opus":null}"#
    let claude = Parse.claude(jsonObject(Data(claudeJSON.utf8)))
    check(claude?.short?.remaining == "80%", "Claude 5시간 잔여")
    check(claude?.short?.reset == 1_756_728_000, "Claude 초기화 시각(마이크로초)")
    check(claude?.week?.reset == 1_757_030_400, "Claude 초기화 시각(Z)")
    check(claude?.fable == nil, "Fable 한도가 없으면 비움")
    let fableJSON = #"{"five_hour":{"utilization":10,"resets_at":"2025-09-01T12:00:00Z"},"limits":[{"kind":"weekly_all","percent":55,"scope":null},{"kind":"weekly_scoped","percent":86,"percent_precise":85.8,"resets_at":"2025-09-05T00:00:00+00:00","scope":{"model":{"id":null,"display_name":"Fable"}},"scope_key":"fable"}]}"#
    let fable = Parse.claude(jsonObject(Data(fableJSON.utf8)))
    check(fable?.fable?.remaining == "14.2%", "Claude Fable 잔여")
    check(fable?.fable?.reset == 1_757_030_400, "Claude Fable 초기화 시각")
    check(Parse.claude(jsonObject(Data("{}".utf8))) == nil, "빈 응답은 실패")
    let now = Date(timeIntervalSince1970: 1_000_000)
    check(Meter(used: 0, reset: 1_000_000 + 2 * 3600 + 14 * 60 + 30).countdown(now: now) == "2시간 14분 후 초기화", "시간 표시")
    check(Meter(used: 0, reset: 1_000_000 + 3 * 86400 + 5 * 3600 + 10).countdown(now: now) == "3일 5시간 후 초기화", "일 표시")
    check(Meter(used: 0, reset: 1_000_000 + 20).countdown(now: now) == "1분 후 초기화", "1분 미만")
    check(Meter(used: 0, reset: 999_000).countdown(now: now) == "갱신 대기", "지난 초기화")
    check(Meter(used: 130, reset: 0).remaining == "0%", "잔여 하한")
    return ok
}

// MARK: - 진입점

signal(SIGPIPE, SIG_IGN)
let arguments = CommandLine.arguments
if arguments.contains("--self-test") { exit(selfTest() ? 0 : 1) }
let application = NSApplication.shared
let controller = App()
if let index = arguments.firstIndex(of: "--render-sample"), index + 1 < arguments.count {
    exit(controller.renderSample(to: arguments[index + 1]) ? 0 : 1)
}
controller.demo = arguments.contains("--demo")
application.setActivationPolicy(.accessory)
application.delegate = controller
application.run()
