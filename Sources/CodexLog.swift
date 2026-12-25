import Foundation

// Read only names of files held by Codex. This distinguishes a quiet turn from
// an abandoned rollout without imposing a time limit on legitimate work.
func openRollouts() -> Set<String>? {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath:"/usr/sbin/lsof")
    p.arguments = ["-nP","-Fn","-c","/^codex$/"]
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    let output = String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
    p.waitUntilExit()
    guard p.terminationStatus == 0 || (p.terminationStatus == 1 && output.isEmpty) else { return nil }
    return Set(output.split(separator:"\n").compactMap { line in
        guard line.hasPrefix("n"+codexRoot+"/"), line.hasSuffix(".jsonl") else { return nil }
        return String(line.dropFirst())
    })
}

final class CodexLog {
    private struct Session {
        var inode: UInt64
        var offset: UInt64 = 0
        var turns = Set<String>()
        var fragment = Data()
        var skipping = false
    }
    private var sessions = [String:Session]()
    private let initialized = Date()
    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        return f
    }()
    func recent() -> Set<String> {
        Set(query(home+"/.codex/state_5.sqlite","SELECT rollout_path FROM threads WHERE archived=0 AND updated_at > strftime('%s','now')-86400") ?? [])
            .filter { $0.hasPrefix(codexRoot+"/") && $0.hasSuffix(".jsonl") }
    }
    func reconcile(open: Set<String>?) -> Activity {
        guard let open else { return Activity(count:nil) }
        sessions = sessions.filter { open.contains($0.key) }
        return read(open)
    }
    func read(_ paths:Set<String>) -> Activity {
        var result = Activity()
        var unreadable = false
        for path in paths {
            guard let file = FileHandle(forReadingAtPath:path) else {
                sessions[path]=nil
                unreadable = true
                continue
            }
            defer { try? file.close() }
            do {
                var info = stat()
                guard fstat(file.fileDescriptor,&info)==0 else { unreadable=true;continue }
                let end = UInt64(info.st_size)
                var session = sessions[path] ?? Session(inode:info.st_ino)
                if session.inode != info.st_ino || end < session.offset {
                    session = Session(inode:info.st_ino)
                }
                if session.offset == 0 && end > 262144 {
                    session.offset = try initialOffset(file,end:end)
                }
                try file.seek(toOffset:session.offset)
                while session.offset < end {
                    guard let data = try file.read(upToCount:Int(min(65536,end-session.offset))), !data.isEmpty else { break }
                    session.offset += UInt64(data.count)
                    var start = data.startIndex
                    while start < data.endIndex {
                        let stop = data[start...].firstIndex(of:10) ?? data.endIndex
                        if !session.skipping {
                            // Only lifecycle metadata is needed, even for multi-MB final messages.
                            session.fragment.append(data[start..<min(stop,start+max(0,16384-session.fragment.count))])
                            if session.fragment.count >= 120 && !session.fragment.prefix(120).contains(Data("event_msg".utf8)) {
                                session.skipping = true
                            }
                        }
                        if stop < data.endIndex {
                            if !session.skipping { consume(session.fragment,&session,&result) }
                            session.fragment.removeAll(keepingCapacity:true)
                            session.skipping = false
                        }
                        start = stop+1
                    }
                }
                sessions[path] = session
            } catch { unreadable = true }
        }
        let total = sessions.values.reduce(0) { $0+$1.turns.count }
        result.count = unreadable && total==0 ? nil : total
        return result
    }

    // Seek backwards to the latest start at cold launch. Read subsequent bytes
    // forward in bounded chunks, including partial lines split across writes.
    private func initialOffset(_ file:FileHandle,end:UInt64) throws -> UInt64 {
        var cursor=end
        var overlap=Data()
        while cursor>0 {
            let size=min(cursor,262144)
            cursor -= size
            try file.seek(toOffset:cursor)
            var chunk=try file.read(upToCount:Int(size)) ?? Data()
            chunk.append(overlap)
            for line in chunk.split(separator:10).reversed() where line.startIndex > 0 || cursor==0 {
                let prefix=line.prefix(256)
                if prefix.contains(Data("event_msg".utf8)) && prefix.contains(Data("\"task_started\"".utf8)) {
                    return cursor+UInt64(line.startIndex)
                }
            }
            overlap=chunk.prefix(256)
        }
        return 0
    }

    private func consume(_ row:Data,_ session:inout Session,_ result:inout Activity) {
        guard row.prefix(120).contains(Data("event_msg".utf8)) else { return }
        var obj=json(row)
        if obj == nil, row.count == 16384 {
            // Codex writes the ID before the optional long final message.
            for field in ["last_agent_message","reason"] {
                if let r=row.range(of:Data(",\"\(field)\":".utf8)) {
                    obj=json(row[..<r.lowerBound]+Data("}}".utf8))
                    break
                }
            }
        }
        guard obj?["type"] as? String == "event_msg",let p=obj?["payload"] as? Object,
              let type=p["type"] as? String else { return }
        if type=="token_count" {
            guard let limits=p["rate_limits"] as? Object, limits["limit_id"] as? String=="codex",
                  let stamp=obj?["timestamp"] as? String, let date=iso.date(from:stamp), date>result.timestamp else { return }
            let parsed=codexLimits(limits)
            if !parsed.isEmpty { result.timestamp=date;result.limits=parsed }
            return
        }
        guard let id=p["turn_id"] as? String, !id.isEmpty else { return }
        switch type {
        case "task_started": session.turns.insert(id)
        case "task_complete","turn_aborted":
            if session.turns.remove(id) != nil, type=="task_complete",
               let stamp=obj?["timestamp"] as? String, let date=iso.date(from:stamp),
               date >= initialized && date.timeIntervalSinceNow > -5 { result.completed=true }
        default:break
        }
    }
}
