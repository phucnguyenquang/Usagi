import Foundation

// Enumerate on every reconciliation so a surviving process cannot hide a new
// sibling. Never retain a PID across scans. A partial snapshot is not idle.
func nativeRollouts(root:String=codexRoot) -> Set<String>? {
    // One same-user snapshot avoids a proc_pidinfo call per unrelated process.
    var mib=[CTL_KERN,KERN_PROC,KERN_PROC_UID,Int32(getuid())]
    var bytes=0
    guard sysctl(&mib,4,nil,&bytes,nil,0)==0,bytes>0 else { return nil }
    let recordSize=MemoryLayout<kinfo_proc>.stride
    var processes=[kinfo_proc](repeating:kinfo_proc(),count:bytes/recordSize+32)
    bytes=processes.count*recordSize
    guard sysctl(&mib,4,&processes,&bytes,nil,0)==0,bytes>0,bytes%recordSize==0 else { return nil }
    var paths=Set<String>()
    let prefix=root+"/"
    func identity(_ pid:pid_t)->proc_bsdinfo? {
        var info=proc_bsdinfo()
        let size=Int32(MemoryLayout.size(ofValue:info))
        guard proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&info,size)==size else { return nil }
        return info
    }
    for index in 0..<bytes/recordSize {
        let candidate=processes[index].kp_proc
        guard withUnsafeBytes(of:candidate.p_comm, { $0.prefix(6).elementsEqual("codex\0".utf8) }) else { continue }
        let pid=candidate.p_pid
        guard var before=identity(pid) else {
            if errno==ESRCH { continue }
            return nil
        }
        let codex=withUnsafeBytes(of:&before.pbi_comm) { $0.prefix(6).elementsEqual("codex\0".utf8) }
        guard codex else { continue }
        let size=proc_pidinfo(pid,PROC_PIDLISTFDS,0,nil,0)
        guard size>0 else { return nil }
        let stride=MemoryLayout<proc_fdinfo>.stride
        var descriptors=[proc_fdinfo](repeating:proc_fdinfo(),count:Int(size)/stride+32)
        let length=Int32(descriptors.count*stride)
        let n=proc_pidinfo(pid,PROC_PIDLISTFDS,0,&descriptors,length)
        guard n>0,n<length else { return nil }
        for fd in descriptors.prefix(Int(n)/stride) where fd.proc_fdtype==PROX_FDTYPE_VNODE {
            var vnode=vnode_fdinfowithpath()
            let width=Int32(MemoryLayout.size(ofValue:vnode))
            guard proc_pidfdinfo(pid,fd.proc_fd,PROC_PIDFDVNODEPATHINFO,&vnode,width)==width else { return nil }
            withUnsafeBytes(of:&vnode.pvip.vip_path) { bytes in
                guard bytes.starts(with:prefix.utf8) else { return }
                let name=bytes.prefix(while:{$0 != 0})
                guard name.suffix(6).elementsEqual(".jsonl".utf8) else { return }
                paths.insert(String(decoding:name,as:UTF8.self))
            }
        }
        guard let after=identity(pid),before.pbi_start_tvsec==after.pbi_start_tvsec,
              before.pbi_start_tvusec==after.pbi_start_tvusec,withUnsafeBytes(of:after.pbi_comm, { $0.prefix(6).elementsEqual("codex\0".utf8) }) else { return nil }
    }
    return paths
}

func openRollouts() -> Set<String>? {
    let p=Process(), out=Pipe()
    p.executableURL=URL(fileURLWithPath:"/usr/sbin/lsof")
    p.arguments=["-nP","-Fn","-c","/^codex$/"]
    p.standardOutput=out
    p.standardError=FileHandle.nullDevice
    let exit:DispatchGroup
    do { exit=try launch(p) } catch { return nil }
    defer { stopProcess(p,exit) }
    guard let data=collect(out,until:ProcessInfo.processInfo.systemUptime+2),
          exitedSuccessfully(p,exit) else { return nil }
    let lines=String(decoding:data,as:UTF8.self).split(separator:"\n")
    return Set(lines.compactMap { line in
        guard line.hasPrefix("n"+codexRoot+"/"),line.hasSuffix(".jsonl") else { return nil }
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
    private let tokenMarker=Data(#""payload":{"type":"token_count""#.utf8)
    private let limitsMarker=Data("rate_limits".utf8)
    private let eventMarker=Data("event_msg".utf8)
    private var sessions = [String:Session]()
    private let initialized = Date()
    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        return f
    }()
    private struct Stamp:Equatable {
        let inode:UInt64, size:Int64, seconds:Int, nanos:Int
        init?(_ path:String) {
            var s=stat()
            guard stat(path,&s)==0 else { return nil }
            inode=s.st_ino;size=s.st_size
            seconds=s.st_mtimespec.tv_sec;nanos=s.st_mtimespec.tv_nsec
        }
    }
    private var stamps=[Stamp?]()
    private var recentPaths=Set<String>()
    private var scanned=Date.distantPast, expires=Date.distantPast
    func recent(at now:Date=Date(),db:String=home+"/.codex/state_5.sqlite",root:String=codexRoot)->Set<String> {
        let current=[Stamp(db),Stamp(db+"-wal")]
        if current==stamps && now>=scanned && now<expires { return recentPaths }
        let cutoff=Int(now.timeIntervalSince1970)-86400
        let sql="SELECT updated_at || ':' || rollout_path FROM threads WHERE archived=0 AND updated_at > \(cutoff)"
        guard let rows=query(db,sql) else { stamps=[];return recentPaths }
        scanned=now
        expires=now.addingTimeInterval(300)
        recentPaths=Set(rows.compactMap { row in
            guard let i=row.firstIndex(of:":"),let t=Double(row[..<i]) else { return nil }
            let path=canonical(String(row[row.index(after:i)...]))
            guard path.hasPrefix(root+"/"),path.hasSuffix(".jsonl") else { return nil }
            expires=min(expires,Date(timeIntervalSince1970:t+86400))
            return path
        })
        stamps=current
        return recentPaths
    }
    func reconcile(open: Set<String>?) -> Activity {
        guard let open else {
            var activity=read(Set(sessions.keys))
            if activity.count==0 && activity.end==nil { activity.count=nil }
            return activity
        }
        for path in sessions.keys where !open.contains(path) { sessions[path]=nil }
        return read(open)
    }
    func read(_ paths:Set<String>) -> Activity {
        var result = Activity()
        var unreadable = false
        for path in paths {
            guard let file = FileHandle(forReadingAtPath:path) else {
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
                if session.offset == end {
                    sessions[path]=session
                    continue
                }
                if session.offset>0 || end>262144 { try file.seek(toOffset:session.offset) }
                while session.offset < end {
                    guard let data = try file.read(upToCount:Int(min(65536,end-session.offset))), !data.isEmpty else { break }
                    session.offset += UInt64(data.count)
                    var start = data.startIndex
                    while start < data.endIndex {
                        let stop = data[start...].firstIndex(of:10) ?? data.endIndex
                        // A complete record within this chunk needs no fragment buffer.
                        if stop<data.endIndex && session.fragment.isEmpty && !session.skipping {
                            consume(data[start..<min(stop,start+16384)],&session,&result)
                            start=stop+1
                            continue
                        }
                        if !session.skipping {
                            // Only lifecycle metadata is needed, even for multi-MB final messages.
                            session.fragment.append(data[start..<min(stop,start+max(0,16384-session.fragment.count))])
                            if session.fragment.count >= 120 && !session.fragment.prefix(120).contains(eventMarker) {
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
                if prefix.contains(eventMarker) && prefix.contains(Data("\"task_started\"".utf8)) {
                    return cursor+UInt64(line.startIndex)
                }
            }
            overlap=chunk.prefix(256)
        }
        return 0
    }

    private func consume(_ row:Data,_ session:inout Session,_ result:inout Activity) {
        guard row.prefix(120).range(of:eventMarker) != nil else { return }
        // Most progress records carry no quota. Skip decoding only when the
        // payload itself is a token counter and no limits are present.
        if row.prefix(128).range(of:tokenMarker) != nil,row.range(of:limitsMarker)==nil { return }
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
            if session.turns.remove(id) != nil,
               let stamp=obj?["timestamp"] as? String, let date=iso.date(from:stamp),
               date >= initialized && date.timeIntervalSinceNow > -5 {
                // A mixed batch must not signal that every task succeeded.
                if type=="turn_aborted" { result.end = .interrupted }
                else if result.end==nil { result.end = .finished }
            }
        default:break
        }
    }
}
