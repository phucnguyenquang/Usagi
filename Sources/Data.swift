import Foundation
import SQLite3

let home = FileManager.default.homeDirectoryForCurrentUser.path
enum Provider: String, CaseIterable {
    case codex = "Codex", ag = "Antigravity"
}
struct Limit: Equatable {
    let group: String
    let window: String
    let remaining: Int
    let reset: Date?
    var key: String { group.isEmpty ? window : group + " · " + window }
    var expired: Bool { reset.map { $0 <= Date() } ?? false }
    var countdown: String {
        guard let reset else { return "" }
        let mins = Int(ceil(reset.timeIntervalSinceNow/60))
        if mins <= 0 { return "Updating…" }
        let parts = [(mins/1440,"d"),(mins/60%24,"h"),(mins%60,"m")]
        return "Resets in " + parts.filter{$0.0 > 0}.map{"\($0.0)\($0.1)"}.joined(separator:" ")
    }
}
typealias Object = [String:Any]
func json(_ data: Data) -> Object? { try? JSONSerialization.jsonObject(with:data) as? Object }
func codexLimits(_ obj: Object) -> [Limit] {
    ["primary","secondary"].compactMap { key in
        guard let r = obj[key] as? Object,
              let used = (r["usedPercent"] ?? r["used_percent"]) as? Double,
              let minutes = (r["windowDurationMins"] ?? r["window_minutes"]) as? Int,
              (0...100).contains(used) else { return nil }
        let date = (r["resetsAt"] ?? r["resets_at"]) as? Double
        let name = minutes == 10080 ? "Weekly" : minutes % 60 == 0 ? "\(minutes/60)-hour" : "\(minutes) min"
        return Limit(group:"",window:name,remaining:Int((100-used).rounded()),reset:date.map(Date.init(timeIntervalSince1970:)))
    }.sorted { $0.window < $1.window }
}
func agLimits(_ text: String) -> [Limit] {
    let iso = ISO8601DateFormatter()
    return text.split(separator:"\n").compactMap { row in
        let fields = row.components(separatedBy:"\t")
        guard fields.count >= 3, fields[2].hasSuffix("%"), let n = Int(fields[2].dropLast()), (0...100).contains(n) else { return nil }
        let group = fields[0].replacingOccurrences(of:" Models",with:"").replacingOccurrences(of:" models",with:"").replacingOccurrences(of:" and ",with:" & ")
        let name = fields[1].replacingOccurrences(of:" Limit Remaining",with:"").replacingOccurrences(of:"Five Hour",with:"5-hour")
        return Limit(group:group,window:name,remaining:n,reset:fields.count>3 ? iso.date(from:fields[3]) : nil)
    }.sorted { a,b in a.group == b.group ? a.window < b.window : a.group.localizedStandardCompare(b.group) == .orderedDescending }
}

// Both CLIs use their own existing sign-in. Never read token files.
func fetch(_ provider: Provider) -> [Limit] {
    let p = Process(), out = Pipe(), input = Pipe()
    let tool = provider == .ag ? "agy" : "codex"
    let dirs = [home+"/.local/bin","/opt/homebrew/bin","/usr/local/bin","/usr/bin","/bin","/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS"]
    guard let path = dirs.map({$0+"/"+tool}).first(where: FileManager.default.isExecutableFile(atPath:)) else { return [] }
    p.executableURL = URL(fileURLWithPath:path)
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = dirs.joined(separator:":")
    p.environment = env
    p.currentDirectoryURL = URL(fileURLWithPath:home)
    p.arguments = provider == .ag ? ["usage","--json"] : ["app-server"]
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    p.standardInput = input
    do { try p.run() } catch { return [] }
    let timeout = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline:.now()+22,execute:timeout)
    defer {
        timeout.cancel()
        try? input.fileHandleForWriting.close()
        if p.isRunning { p.terminate() }
        p.waitUntilExit()
    }
    if provider == .ag {
        try? input.fileHandleForWriting.close()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        guard let result = json(data), result["status"] as? String == "SUCCESS", let text = result["response"] as? String else { return [] }
        return agLimits(text)
    }
    var pending = Data()
    func send(_ message: String) { try? input.fileHandleForWriting.write(contentsOf: Data((message+"\n").utf8)) }
    send(#"{"id":0,"method":"initialize","params":{"clientInfo":{"name":"usagi","version":"1.0"}}}"#)
    while pending.count < 2_000_000 {
        let chunk = out.fileHandleForReading.availableData
        if chunk.isEmpty { break }
        pending.append(chunk)
        while let end = pending.firstIndex(of:10) {
            let obj = json(pending.subdata(in:pending.startIndex..<end))
            pending.removeSubrange(...end)
            guard let id = obj?["id"] as? Int else { continue }
            if id == 0 {
                send(#"{"method":"initialized"}"#)
                send(#"{"id":1,"method":"account/rateLimits/read","params":{}}"#)
            } else if id == 1, let result = obj?["result"] as? Object, let limits = result["rateLimits"] as? Object {
                return codexLimits(limits)
            } else { return [] }
        }
    }
    return []
}

func query(_ path:String,_ sql:String) -> [String]? {
    var db: OpaquePointer?, stmt: OpaquePointer?
    defer { sqlite3_finalize(stmt); sqlite3_close(db) }
    guard sqlite3_open_v2(path,&db,SQLITE_OPEN_READONLY,nil) == SQLITE_OK else { return nil }
    sqlite3_busy_timeout(db,150)
    guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil) == SQLITE_OK else { return nil }
    var result = [String]()
    while true {
        switch sqlite3_step(stmt) {
        case SQLITE_ROW: if let s = sqlite3_column_text(stmt,0) { result.append(String(cString:s)) }
        case SQLITE_DONE: return result
        default: return nil
        }
    }
}

let agRoots = ["antigravity","antigravity-cli","antigravity-ide"].map { home+"/.gemini/"+$0 }
let codexRoot = home+"/.codex/sessions"
func agCount() -> Int? {
    var count: Int?
    for root in agRoots {
        let db = root+"/conversation_summaries.db"
        guard FileManager.default.fileExists(atPath:db) else { continue }
        if let row = query(db,"SELECT count(*) FROM conversation_summaries WHERE status='CASCADE_RUN_STATUS_RUNNING' AND killed=0")?.first,
           let n = Int(row) { count = (count ?? 0) + n }
    }
    return count
}

struct Activity {
    var count: Int?
    var completed = false
    var limits: [Limit] = []
    var timestamp = Date.distantPast
}
final class CodexLog {
    private var offsets = [String:UInt64]()
    private var running = [String:Date]()
    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        return f
    }()
    func recent() -> [String] {
        query(home+"/.codex/state_5.sqlite","SELECT rollout_path FROM threads WHERE archived=0 AND updated_at > strftime('%s','now')-86400 ORDER BY updated_at DESC LIMIT 24") ?? []
    }
    func read(_ paths:[String]) -> Activity {
        var result = Activity()
        let cutoff = Date().addingTimeInterval(-1800)
        running = running.filter{$0.value > cutoff}
        for path in Set(paths) where path.hasPrefix(codexRoot+"/") && path.hasSuffix(".jsonl") {
            guard let f = FileHandle(forReadingAtPath:path) else { running[path] = nil; offsets[path] = nil; continue }
            defer { try? f.close() }
            guard let size = try? f.seekToEnd() else { continue }
            let previous = offsets[path] ?? 0
            if previous == size { continue }
            let start = max(previous > size ? 0 : previous,size > 2_000_000 ? size-2_000_000 : 0)
            try? f.seek(toOffset:start)
            guard let data = try? f.read(upToCount:Int(size-start)), let last = data.lastIndex(of:10) else { continue }
            offsets[path] = start + UInt64(last+1)
            for row in data[..<last].split(separator:10) {
                guard row.prefix(120).contains(Data("event_msg".utf8)), let obj = json(Data(row)), obj["type"] as? String == "event_msg",
                      let p = obj["payload"] as? Object, let type = p["type"] as? String,
                      let stamp = obj["timestamp"] as? String, let date = iso.date(from:stamp) else { continue }
                switch type {
                case "task_started": if date > cutoff { running[path] = date }
                case "task_complete","turn_aborted":
                    if type == "task_complete", previous > 0, running[path] != nil { result.completed = true }
                    running[path] = nil
                default:
                    // A large ongoing turn can begin before the initial tail.
                    if running[path] != nil || (previous == 0 && start > 0 && type == "token_count" && date > cutoff) { running[path] = date }
                    if type == "token_count",date > result.timestamp,let limits = p["rate_limits"] as? Object,limits["limit_id"] as? String == "codex" {
                        let parsed = codexLimits(limits)
                        if !parsed.isEmpty { result.timestamp = date; result.limits = parsed }
                    }
                }
            }
        }
        result.count = running.count
        return result
    }
}
