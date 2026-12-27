import AppKit
import SQLite3
import QuartzCore

var sqlCount=0,tools=0,recoveries=0
var sqlTime=0.0,toolTime=0.0
var timebase=mach_timebase_info_data_t()
mach_timebase_info(&timebase)
let nanosPerTick=Double(timebase.numer)/Double(timebase.denom)
let app=NSApplication.shared
let ui=App()
ui.selected = .codex
ui.style = .flow
ui.barLayout = BarLayout(rawValue:"Dual Ring") ?? .numeric
ui.pop.contentViewController=NSViewController()
ui.pop.contentViewController?.view=ui.glass
ui.pop.appearance=NSAppearance(named:.darkAqua)
ui.pop.animates=false
let fm=FileManager.default
for dir in agRoots+[codexRoot] { try! fm.createDirectory(atPath:dir,withIntermediateDirectories:true) }
let paths=(0..<16).map { codexRoot+"/rollout-\($0).jsonl" }
let writers=paths.map { path -> FileHandle in
    fm.createFile(atPath:path,contents:nil)
    return FileHandle(forWritingAtPath:path)!
}
func database(_ path:String,_ sql:String)->OpaquePointer {
    var db:OpaquePointer?
    precondition(sqlite3_open(path,&db)==0)
    precondition(sqlite3_exec(db,"PRAGMA journal_mode=WAL;"+sql,nil,nil,nil)==0)
    return db!
}
let state=database(home+"/.codex/state_5.sqlite","CREATE TABLE threads(rollout_path,archived,updated_at);"+paths.map{"INSERT INTO threads VALUES('\($0)',0,unixepoch());"}.joined())
let dbs=agRoots.map { database($0+"/conversation_summaries.db","CREATE TABLE conversation_summaries(status,killed);INSERT INTO conversation_summaries VALUES('CASCADE_RUN_STATUS_RUNNING',1);") }
func sample()->rusage_info_v4 {
    var r=rusage_info_v4()
    withUnsafeMutablePointer(to:&r) { ptr in
        precondition(proc_pid_rusage(getpid(),RUSAGE_INFO_V4,UnsafeMutableRawPointer(ptr).assumingMemoryBound(to:rusage_info_t?.self))==0)
    }
    return r
}
func run(_ until:Double) {
    while CACurrentMediaTime()<until { RunLoop.main.run(until:Date(timeIntervalSinceNow:min(0.05,until-CACurrentMediaTime()))) }
}
func writeEvent(_ i:Int,_ kind:String) {
    try! writers[i].write(contentsOf:Data("{\"type\":\"event_msg\",\"payload\":{\"type\":\"\(kind)\",\"turn_id\":\"x\"}}\n".utf8))
}
let holder=Process(),pipe=Pipe()
holder.executableURL=URL(fileURLWithPath:home+"/codex")
holder.standardInput=pipe
holder.arguments=paths
print("scenario,second,elapsed,cpu,footprint,interruptWakeups,idleWakeups,diskReadBytes,fdCapacity,sql,sqlMS,lsof,lsofMS,recovery,latencyMS,count,writerThreadCPUms")
for (index,length) in [90,90,90,60,45,45,60].enumerated() {
    if let only=ProcessInfo.processInfo.environment["ONLY"], !only.contains(String(index)) { continue }
    if index>=1 && !holder.isRunning {
        // A standalone popover run can race the fixture's first open().
        let ready=Pipe()
        holder.standardOutput=ready
        holder.environment=["USAGI_SIGNAL_READY":"1"]
        try! holder.run()
        var fd=pollfd(fd:ready.fileHandleForReading.fileDescriptor,events:Int16(POLLIN),revents:0)
        precondition(poll(&fd,1,3000)>0 && ready.fileHandleForReading.availableData==Data([1]))
    }
    let provider:Provider=index==3 ? .ag:.codex
    ui.selected=provider
    ui.both=index==4 && ProcessInfo.processInfo.environment["TANDEM"]=="1"
    ui.cache[provider]=QuotaCache(rows:[Limit(group:"",window:"5-hour",remaining:82,reset:nil),Limit(group:"",window:"Weekly",remaining:64,reset:nil)],updated:Date())
    if index==4 {
        let now=Date()
        var cache=QuotaCache()
        for (offset,value) in [(-3600,90),(-1800,86),(0,82)] {
            cache.receive([Limit(group:"",window:"5-hour",remaining:value,reset:now.addingTimeInterval(9000)),
                           Limit(group:"",window:"Weekly",remaining:64,reset:now.addingTimeInterval(280800))],
                          started:now.addingTimeInterval(Double(offset)))
        }
        ui.cache[provider]=cache
        if ui.both {
            precondition(sqlite3_exec(dbs[0],"UPDATE conversation_summaries SET killed=0",nil,nil,nil)==0)
            ui.cache[.ag]=QuotaCache(rows:[
                Limit(group:"Gemini",window:"5-hour",remaining:48,reset:now.addingTimeInterval(2700)),
                Limit(group:"Gemini",window:"Weekly",remaining:91,reset:now.addingTimeInterval(439200))
            ],updated:now)
            ui.activity(.ag).monitor=ActivityMonitor(.ag) { ui.update($0,for:.ag) }
        }
    }
    if index==2 || index==4 { writeEvent(0,"task_started") }
    var sent=0.0,latency = -1.0,expected = -1
    ui.session.monitor=ActivityMonitor(provider) { a in
        ui.update(a,for:provider)
        if a.count==expected && sent>0 { latency=(CACurrentMediaTime()-sent)*1000;sent=0 }
    }
    // Opt-in, read-only Desktop probe. Never request permission from a benchmark.
    let assist=ProcessInfo.processInfo.environment["ASSIST"]=="1"
    if assist {
        precondition(provider == .codex && DesktopAssist.trusted())
        ui.session.monitor?.setDesktop { ui.desktopChanged($0) }
    }
    run(CACurrentMediaTime()+2)
    if assist { fputs("Desktop hint after warm-up: \(ui.session.desktop)\n",stderr) }
    if index==4 { ui.clicked(ui.item.button!);precondition(ui.pop.isShown && ui.active) }
    if ui.both {
        precondition(ui.activity(.ag).active && ui.glass.contentView is Tandem)
        ui.toggleTimeline()
    }
    sqlCount=0;tools=0;recoveries=0;sqlTime=0;toolTime=0
    var last=sample()
    let start=CACurrentMediaTime()
    var previous=start
    for second in 1...length {
        latency = -1
        let writerStart=clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        if index==2 { writeEvent(0,"token_count") }
        if index==3 {
            expected=second%2;sent=CACurrentMediaTime()
            precondition(sqlite3_exec(dbs[0],"UPDATE conversation_summaries SET killed=\(1-expected)",nil,nil,nil)==0)
        }
        if index>=5 {
            expected=second%2==1 ? 16:0;sent=CACurrentMediaTime()
            for i in writers.indices {
                for _ in 0..<(index==6 ? 100:10) { writeEvent(i,"token_count") }
                writeEvent(i,expected==0 ? "turn_aborted":"task_started")
            }
        }
        let writerMS=Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)-writerStart)/1e6
        run(start+Double(second))
        if index==4 { precondition(ui.pop.isShown && ui.active) }
        if ui.both {
            precondition(ui.activity(.ag).active && (ui.glass.contentView as? Tandem)?.expanded==true)
        }
        let now=CACurrentMediaTime(),r=sample()
        let cpu=Double(r.ri_user_time+r.ri_system_time-last.ri_user_time-last.ri_system_time)*nanosPerTick/1e7/(now-previous)
        let fd=proc_pidinfo(getpid(),PROC_PIDLISTFDS,0,nil,0)/Int32(MemoryLayout<proc_fdinfo>.stride)
        print("\(index),\(second),\(now-start),\(cpu),\(r.ri_phys_footprint),\(r.ri_interrupt_wkups-last.ri_interrupt_wkups),\(r.ri_pkg_idle_wkups-last.ri_pkg_idle_wkups),\(r.ri_diskio_bytesread-last.ri_diskio_bytesread),\(fd),\(sqlCount),\(sqlTime*1000),\(tools),\(toolTime*1000),\(recoveries),\(latency),\(ui.count ?? -1),\(writerMS)")
        fflush(stdout)
        last=r;previous=now
    }
    if assist { fputs("Desktop hint at end: \(ui.session.desktop)\n",stderr) }
    ui.pop.close()
    for p in ui.providers { ui.activity(p).stop() }
}
try! pipe.fileHandleForWriting.close()
if holder.isRunning { holder.waitUntilExit() }
