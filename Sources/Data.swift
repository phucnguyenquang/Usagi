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
    var countdown:String {
        guard reset != nil else { return "" }
        return expired ? "Updating…" : "Resets in "+remainingTime
    }
    var remainingTime:String {
        guard let reset else { return "" }
        let mins = Int(ceil(reset.timeIntervalSinceNow/60))
        if mins <= 0 { return "Updating…" }
        let parts = [(mins/1440,"d"),(mins/60%24,"h"),(mins%60,"m")]
        return parts.filter{$0.0 > 0}.map{"\($0.0)\($0.1)"}.joined(separator:" ")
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

// Poll with an absolute deadline even if a descendant inherited stdout.
func chunk(_ pipe:Pipe,until deadline:Double)->Data? {
    var fd=pollfd(fd:pipe.fileHandleForReading.fileDescriptor,events:Int16(POLLIN),revents:0)
    while true {
        let left=deadline-ProcessInfo.processInfo.systemUptime
        guard left>0 else { return nil }
        let n=poll(&fd,1,Int32(ceil(left*1000)))
        if n<0 && errno==EINTR { continue }
        guard n>0 else { return nil }
        var data=Data(count:65536)
        let bytes=data.withUnsafeMutableBytes { read(fd.fd,$0.baseAddress,65536) }
        if bytes<0 && errno==EINTR { continue }
        guard bytes>=0 else { return nil }
        data.count=bytes
        return data
    }
}
func collect(_ pipe:Pipe,until deadline:Double)->Data? {
    var result=Data()
    while result.count<8_000_000,let bytes=chunk(pipe,until:deadline) {
        if bytes.isEmpty { return result }
        result.append(bytes)
    }
    return nil
}
// Install before launch so a fast exit cannot race registration.
func launch(_ p:Process) throws -> DispatchGroup {
    let exit=DispatchGroup()
    exit.enter()
    p.terminationHandler={ _ in exit.leave() }
    try p.run()
    return exit
}
func exitedSuccessfully(_ p:Process,_ exit:DispatchGroup)->Bool {
    exit.wait(timeout:.now()+0.1) == .success && p.terminationStatus==0
}
func stopProcess(_ p:Process,_ exit:DispatchGroup) {
    if p.isRunning {
        p.terminate()
        if exit.wait(timeout:.now()+0.1) == .timedOut && p.isRunning {
            kill(p.processIdentifier,SIGKILL)
        }
    }
    p.waitUntilExit()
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
    let exit:DispatchGroup
    do { exit=try launch(p) } catch { return [] }
    let deadline=ProcessInfo.processInfo.systemUptime+22
    defer {
        try? input.fileHandleForWriting.close()
        stopProcess(p,exit)
    }
    if provider == .ag {
        try? input.fileHandleForWriting.close()
        guard let data=collect(out,until:deadline),exitedSuccessfully(p,exit) else { return [] }
        guard let result = json(data), result["status"] as? String == "SUCCESS", let text = result["response"] as? String else { return [] }
        return agLimits(text)
    }
    var pending = Data()
    var initialized=false
    func send(_ message: String) { try? input.fileHandleForWriting.write(contentsOf: Data((message+"\n").utf8)) }
    send(#"{"id":0,"method":"initialize","params":{"clientInfo":{"name":"usagi","version":"1.0"}}}"#)
    while pending.count < 2_000_000 {
        guard let chunk=chunk(out,until:deadline) else { return [] }
        if chunk.isEmpty { break }
        pending.append(chunk)
        while let end = pending.firstIndex(of:10) {
            let obj = json(pending.subdata(in:pending.startIndex..<end))
            pending.removeSubrange(...end)
            guard let id = obj?["id"] as? Int else { continue }
            if id == 0 && !initialized {
                initialized=true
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
func canonical(_ path:String)->String {
    guard let name=realpath(path,nil) else { return path }
    defer { free(name) }
    return String(cString:name)
}
let codexRoot = canonical(home+"/.codex/sessions")
final class Summaries {
    private var counts=[String:Int]()
    private var unknown=Set<String>()
    func count(_ paths:Set<String>?,roots:[String]=agRoots)->Int? {
        for root in roots {
            let db=root+"/conversation_summaries.db"
            if let paths,!paths.contains(root),!paths.contains(db),!paths.contains(db+"-wal") { continue }
            unknown.remove(db)
            var info=stat()
            if stat(db,&info) != 0 {
                if errno==ENOENT { counts[db]=nil } else { unknown.insert(db) }
                continue
            }
            let sql="SELECT count(*) FROM conversation_summaries WHERE status='CASCADE_RUN_STATUS_RUNNING' AND killed=0"
            if let n=query(db,sql)?.first.flatMap(Int.init) { counts[db]=n }
            else { unknown.insert(db) }
        }
        let total=counts.values.reduce(0,+)
        return counts.isEmpty || (!unknown.isEmpty && total==0) ? nil:total
    }
}

enum ActivityEnd:String {
    case finished="Finished", interrupted="Interrupted", stopped="Stopped"
}

struct Activity {
    var count: Int?
    var end:ActivityEnd?
    var limits: [Limit] = []
    var timestamp = Date.distantPast
}
struct QuotaCache {
    var rows: [Limit] = []
    var updated = Date.distantPast
    var retry = Date.distantPast
    var failures = 0
    var trends=[String:QuotaTrend]()
    var stale: Bool { failures > 0 }

    func deadline(interval:TimeInterval)->Date {
        if stale { return retry }
        let reset=rows.compactMap(\.reset).min() ?? .distantFuture
        return min(updated.addingTimeInterval(interval),max(updated.addingTimeInterval(45),reset))
    }
    func due(at now:Date, interval:TimeInterval) -> Bool {
        now>=deadline(interval:interval)
    }
    func nextWake(at now:Date,interval:TimeInterval,visible:Bool,busy:Bool)->Date? {
        var next:Date?=busy ? nil:deadline(interval:interval)
        for reset in rows.compactMap(\.reset) where reset>now {
            let minutes=ceil(reset.timeIntervalSince(now)/60)
            let change=visible ? reset.addingTimeInterval(-60*(minutes-1)):reset
            next=min(next ?? change,change)
        }
        return next
    }
    mutating func receive(_ values:[Limit], started:Date, now:Date = Date()) {
        guard started >= updated else { return }
        if values.isEmpty {
            failures = min(failures+1,5)
            retry = now.addingTimeInterval(min(300,Double(30 << (failures-1))))
        } else {
            rows = values
            updated = started
            sampleTrends()
            failures = 0
        }
    }
}
