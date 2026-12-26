import Foundation
import SQLite3

let root = URL(fileURLWithPath:CommandLine.arguments[1]).resolvingSymlinksInPath()
let path = root.appendingPathComponent("test.jsonl").path
let log = CodexLog()
let iso = ISO8601DateFormatter()
iso.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
func event(_ type:String,_ id:String,age:Double=0,body:String="") -> String {
    let stamp=iso.string(from:Date().addingTimeInterval(-age))
    return """
    {"timestamp":"\(stamp)","type":"event_msg","payload":{"type":"\(type)","turn_id":"\(id)","last_agent_message":"\(body)"}}

    """
}
FileManager.default.createFile(atPath:path,contents:nil)
let writer=FileHandle(forWritingAtPath:path)!
func append(_ line:String) {
    try! writer.write(contentsOf:Data(line.utf8))
}
func read()->Activity { log.read([path]) }
append(event("task_started","long",age:4000))
precondition(read().count==1)
precondition(log.reconcile(open:[path]).count==1)
append(event("task_started","second"))
precondition(read().count==2)
append(event("task_complete","long"))
precondition(read().count==1)
append(event("task_complete","long"))
precondition(read().count==1)
append(event("turn_aborted","second"))
let interrupted=read()
precondition(interrupted.count==0 && !interrupted.completed)
append(event("task_started","fast")+event("task_complete","fast"))
let short=read()
precondition(short.count==0 && short.completed)
precondition(!read().completed)
let line=event("task_started","burst")
append(String(line.dropLast(4)))
precondition(read().count==0)
append(String(line.suffix(4))+String(repeating:"x",count:2_100_000)+"\n"+event("token_count","burst"))
precondition(read().count==1)
precondition(CodexLog().read([path]).count==1)
append(event("task_complete","burst",body:String(repeating:"x",count:90000))+event("token_count","burst"))
precondition(read().count==0)
precondition(CodexLog().read([path]).count==0)
append(event("task_started","abandoned"))
precondition(read().count==1)
precondition(log.reconcile(open:[]).count==0)
precondition(log.reconcile(open:nil).count==nil)
print("PASS lifecycle, concurrency, partial and large writes, cold start, reconciliation")

// Keep the descriptor open throughout. A close-only watcher fails this test.
let monitor=Watch(.codex){ paths in
    if paths?.contains(path)==true { received += 1 }
}
var received=0
monitor.sync([path])
for i in 1...3 {
    append(event("token_count","unused"))
    let deadline=Date().addingTimeInterval(2)
    while received<i && Date()<deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.03)) }
    precondition(received>=i)
}
monitor.sync([])
try! writer.close()
print("PASS direct write notifications before close")

var cache=QuotaCache()
let now=Date()
let fresh=Limit(group:"",window:"Weekly",remaining:70,reset:nil)
cache.receive([fresh],started:now)
cache.receive([Limit(group:"",window:"Weekly",remaining:99,reset:nil)],started:now.addingTimeInterval(-1))
precondition(cache.rows==[fresh])
cache.receive([],started:now.addingTimeInterval(-1))
precondition(!cache.stale)
cache.receive([],started:now,now:now)
precondition(cache.stale && cache.rows==[fresh])
precondition(!cache.due(at:now.addingTimeInterval(29),interval:900))
precondition(cache.due(at:now.addingTimeInterval(30),interval:900))
cache.receive([fresh],started:now.addingTimeInterval(31))
precondition(!cache.stale)
precondition(agLimits("Gemini Models\tFive Hour Limit Remaining\t92%\t").first?.remaining==92)
let fixture=Data(#"{"primary":{"usedPercent":12.0,"windowDurationMins":10080}}"#.utf8)
precondition(codexLimits(json(fixture)!).first?.remaining==88)
print("PASS cached quota, retries, stale responses, provider parsing")

// Exercise the database watcher with an actual WAL kept open across transitions.
let dbPath=root.appendingPathComponent("conversation_summaries.db").path
var db:OpaquePointer?
precondition(sqlite3_open(dbPath,&db)==SQLITE_OK)
func execute(_ sql:String) {
    precondition(sqlite3_exec(db,sql,nil,nil,nil)==SQLITE_OK)
}
execute("PRAGMA journal_mode=WAL; CREATE TABLE conversation_summaries(status TEXT,killed INTEGER);")
var states=[Int]()
let dbWatch=Watch(.codex) { paths in
    guard paths?.contains(dbPath+"-wal")==true else { return }
    let rows=query(dbPath,"SELECT count(*) FROM conversation_summaries WHERE status='CASCADE_RUN_STATUS_RUNNING' AND killed=0")
    if let n=rows?.first.flatMap(Int.init) { states.append(n) }
}
dbWatch.sync([dbPath+"-wal"])
for sql in ["INSERT INTO conversation_summaries VALUES('CASCADE_RUN_STATUS_RUNNING',0)","UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_IDLE'"] {
    execute(sql)
    RunLoop.main.run(until:Date().addingTimeInterval(0.35))
}
precondition(states.first==1 && states.last==0)
dbWatch.sync([])
sqlite3_close(db)
print("PASS SQLite WAL start and stop")

import AppKit
let application=NSApplication.shared
let ui=App()
let view=MotionView(frame:NSRect(x:0,y:0,width:39,height:22))
precondition(BarLayout.numeric.width(82)==39 && BarLayout.micro.width(nil)==16)
for style in ActivityStyle.allCases {
    for layout in BarLayout.allCases {
        for dark in [true,false] {
            for provider in Provider.allCases {
                for n:Int? in [nil,0,1,19,82,100] {
                    let icon=statusImage(provider,n,true,false,dark,layout,style)
                    precondition(icon.size==NSSize(width:layout.width(n),height:22))
                }
            }
            view.frame.size.width=layout.width(82)
            view.update(active:true,moving:true,style:style,layout:layout,dark:dark)
            let layers=view.layer!.sublayers!
            precondition(layers.allSatisfy { $0.animation(forKey:"activity") != nil })
            if style == .flow {
                precondition(layers.count==1 && layers[0].contents != nil)
                let spin=layers[0].animation(forKey:"activity") as! CABasicAnimation
                precondition(spin.duration==2.64 && spin.toValue as? Double == -2*Double.pi)
                view.update(active:true,moving:true,style:style,layout:layout,dark:dark)
                precondition(view.layer?.sublayers?.first === layers.first)
            }
            view.update(active:true,moving:false,style:style,layout:layout,dark:dark)
            precondition(view.layer!.sublayers!.allSatisfy { $0.animationKeys()==nil })
            view.update(active:false,moving:false,style:style,layout:layout,dark:dark)
            precondition(view.layer?.sublayers?.isEmpty != false)
        }
    }
}
print("PASS menu layouts, providers, quota boundaries, Aurora continuity and Reduce Motion")

ui.style = .flow
ui.pop.contentViewController=NSViewController()
ui.pop.contentViewController?.view=ui.glass
for provider in Provider.allCases {
    ui.selected=provider
    let groups=provider == .ag ? ["Gemini","Claude & GPT"] : [""]
    let rows=groups.flatMap { group in
        [Limit(group:group,window:"5-hour",remaining:100,reset:nil),
         Limit(group:group,window:"Weekly",remaining:0,reset:nil)]
    }
    ui.cache[provider]=QuotaCache(rows:rows,updated:Date())
    ui.count=1
    ui.layout()
    let canvas=ui.glass.contentView!
    precondition(canvas.frame.width==310)
    let choices=canvas.subviews.compactMap { $0 as? NSButton }.filter { $0.identifier != nil }
    precondition(choices.count==rows.count-1)
    let choice=choices.last!
    choice.performClick(nil)
    precondition(ui.chosen?.key==choice.identifier!.rawValue)
    ui.layout()
    let first=ui.glass.contentView!.subviews.compactMap { ($0 as? NSButton)?.identifier }.first
    precondition(first?.rawValue==rows[rows.count-2].key)
    ui.cache[provider]=QuotaCache(rows:[Limit(group:"",window:"Weekly",remaining:50,reset:.distantPast)])
    ui.layout()
    precondition(ui.remaining==nil)
    ui.cache[provider]=QuotaCache(failures:1)
    ui.count=nil
    ui.layout()
    let labels=ui.glass.contentView!.subviews.compactMap { ($0 as? NSTextField)?.stringValue }
    precondition(labels.contains("Quota unavailable") && labels.contains("Activity unavailable"))
    ui.prefs.removeObject(forKey:ui.key)
}
print("PASS Lunar Glass, grouped quota selection, expired and unavailable states")

let sessions=home+"/.codex/sessions"
let fm=FileManager.default
try! fm.createDirectory(atPath:sessions,withIntermediateDirectories:true)
let rollout=sessions+"/new.jsonl"
func replace(_ text:String) { try! Data(text.utf8).write(to:URL(fileURLWithPath:rollout),options:.atomic) }
replace(event("task_started","silent",age:100000))
let replay=CodexLog()
precondition(replay.read([rollout]).count==1)
precondition(replay.reconcile(open:nil).count==1)
let alias=home+"/alias.jsonl"
try! fm.createSymbolicLink(atPath:alias,withDestinationPath:rollout)
for _ in 0..<2 {
    let holder=Process(), input=Pipe()
    holder.executableURL=URL(fileURLWithPath:home+"/codex")
    holder.arguments=[alias];holder.standardInput=input
    try! holder.run()
    for _ in 0..<50 {
        if nativeRollouts()?.contains(rollout)==true { break }
        usleep(10000)
    }
    precondition(nativeRollouts()==[rollout])
    try! input.fileHandleForWriting.close()
    holder.waitUntilExit()
    precondition(nativeRollouts()==[])
}
replace(event("task_started","replacement")+event("task_started","child"))
precondition(replay.read([rollout]).count==2)
let truncate=FileHandle(forWritingAtPath:rollout)!
try! truncate.truncate(atOffset:0)
try! truncate.close()
precondition(replay.read([rollout]).count==0)
print("PASS native open, symlink, exit, restart, failed reconciliation, rotation and truncation")

let statePath=home+"/.codex/state_5.sqlite"
precondition(sqlite3_open(statePath,&db)==SQLITE_OK)
let epoch=Int(now.timeIntervalSince1970)
execute("PRAGMA journal_mode=WAL; CREATE TABLE threads(rollout_path,updated_at,archived);")
precondition(replay.recent(at:now).isEmpty)
execute("INSERT INTO threads VALUES('\(rollout)',\(epoch-86390),0)")
precondition(replay.recent(at:now)==[rollout])
precondition(replay.recent(at:now.addingTimeInterval(11)).isEmpty)
sqlite3_close(db)
let summaries=Summaries()
for dir in agRoots {
    try! fm.createDirectory(atPath:dir,withIntermediateDirectories:true)
    precondition(sqlite3_open(dir+"/conversation_summaries.db",&db)==SQLITE_OK)
    execute("CREATE TABLE conversation_summaries(status,killed); INSERT INTO conversation_summaries VALUES('CASCADE_RUN_STATUS_RUNNING',0)")
    sqlite3_close(db)
}
precondition(summaries.count(nil)==3)
let firstDB=agRoots[0]+"/conversation_summaries.db"
precondition(sqlite3_open(firstDB,&db)==SQLITE_OK)
execute("BEGIN EXCLUSIVE; UPDATE conversation_summaries SET killed=1")
precondition(summaries.count([firstDB])==3)
execute("COMMIT")
sqlite3_close(db)
precondition(summaries.count([firstDB+"-wal"])==2)
try! fm.removeItem(atPath:firstDB)
precondition(summaries.count(nil)==2)
print("PASS WAL discovery, timed eviction, locked and missing databases, aggregate counts")

let zero=Limit(group:"",window:"Weekly",remaining:0,reset:now.addingTimeInterval(125))
var quota=QuotaCache(rows:[fresh],updated:now)
for interval:Double in [300,900] {
    precondition(!quota.due(at:now.addingTimeInterval(interval-1),interval:interval))
    precondition(quota.due(at:now.addingTimeInterval(interval),interval:interval))
}
quota.rows=[zero]
precondition(quota.nextWake(at:now,interval:900,visible:true,busy:false)==now.addingTimeInterval(5))
precondition(quota.nextWake(at:now,interval:900,visible:false,busy:false)==zero.reset)
for delay:Double in [30,60,120,240,300,300] {
    quota.receive([],started:now,now:now)
    precondition(quota.retry==now.addingTimeInterval(delay) && quota.rows==[zero])
}
let stuck=Process(), output=Pipe()
stuck.executableURL=URL(fileURLWithPath:"/bin/sh")
stuck.arguments=["-c","trap '' TERM; exec /bin/sleep 5"]
stuck.standardOutput=output
let stuckExit=try! launch(stuck)
let began=ProcessInfo.processInfo.systemUptime
precondition(collect(output,until:began+0.05)==nil)
stopProcess(stuck,stuckExit)
precondition(!stuck.isRunning && ProcessInfo.processInfo.systemUptime-began<2)
print("PASS fallback deadlines, countdowns, backoff, blocked pipe and cleanup")

var callbacks=0
var burst:ActivityMonitor?=ActivityMonitor(.ag) { _ in callbacks+=1 }
for _ in 0..<1000 { burst?.check([firstDB]);burst?.check() }
func pump(_ seconds:Double) { RunLoop.main.run(until:Date(timeIntervalSinceNow:seconds)) }
pump(0.6)
precondition(callbacks==2)
burst?.check()
burst=nil
pump(0.1)
precondition(callbacks==2)
ui.cache[.ag]=QuotaCache(rows:[fresh],updated:Date())
ui.cache[.codex]=QuotaCache(rows:[zero],updated:Date())
ui.selected = .ag
ui.pending.insert(.codex)
ui.wake()
precondition(ui.deadlineTimer?.isValid==true && !ui.busy)
ui.sleepNow()
precondition(ui.deadlineTimer==nil && ui.monitor==nil)
ui.wake()
ui.selected = .codex
ui.pending.remove(.codex)
ui.monitor=nil
ui.count=1
for _ in 0..<10 {
    ui.layout()
    let old=ui.glass.contentView!
    ui.layout()
    precondition(ui.glass.contentView===old)
    ui.popoverDidClose(Notification(name:NSPopover.didCloseNotification))
    precondition(ui.glass.contentView==nil)
}
ui.sleepNow()
print("PASS burst coalescing, teardown, pending provider isolation, sleep/wake and popover disposal")

let stamp=iso.string(from:Date())
replace("""
{"timestamp":"\(stamp)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":100,"window_minutes":10080}}}}

""")
let reading=replay.read([rollout])
precondition(reading.limits.first?.remaining==0)
let mixed=Pipe()
try! mixed.fileHandleForWriting.write(contentsOf:Data("ok".utf8))
precondition(chunk(mixed,until:ProcessInfo.processInfo.systemUptime+0.2)==Data("ok".utf8))
try! mixed.fileHandleForWriting.close()
precondition(collect(mixed,until:ProcessInfo.processInfo.systemUptime+0.2)==Data())
print("PASS session quota at zero, streaming pipe and EOF")

func descriptorCount()->Int {
    var list=[proc_fdinfo](repeating:proc_fdinfo(),count:1024)
    let stride=MemoryLayout<proc_fdinfo>.stride
    let n=proc_pidinfo(getpid(),PROC_PIDLISTFDS,0,&list,Int32(1024*stride))
    precondition(n>0 && n<1024*stride)
    return Int(n)/stride
}
pump(0.1)
let beforeFD=descriptorCount()
for _ in 0..<50 {
    autoreleasepool {
        let watch=Watch(.ag) { _ in }
        watch.sync([rollout])
        watch.sync([])
    }
}
pump(0.4)
precondition(descriptorCount()<=beforeFD+1)
func offlineFetch(_ provider:Provider)->[Limit] {
    let done=DispatchSemaphore(value:0)
    final class Result: @unchecked Sendable { var rows=[Limit]() }
    let result=Result()
    DispatchQueue.global().async { result.rows=fetch(provider);done.signal() }
    while done.wait(timeout:.now()) != .success { pump(0.01) }
    return result.rows
}
precondition(offlineFetch(.ag).isEmpty)
try! fm.moveItem(atPath:home+"/success",toPath:home+"/.local/bin/agy")
precondition(offlineFetch(.ag).first?.remaining==92)
precondition(offlineFetch(.codex).first?.remaining==88)
print("PASS descriptor teardown and offline provider CLI success and failure")

ui.asleep=false
ui.selected = .codex
ui.style = .flow
ui.count=1
func showQuota(_ n:Int,_ secondary:Int) {
    ui.cache[.codex]=QuotaCache(rows:[
        Limit(group:"",window:"5-hour",remaining:n,reset:nil),
        Limit(group:"",window:"Weekly",remaining:secondary,reset:nil)
    ],updated:Date())
    ui.layout()
}
showQuota(100,50)
let panel=ui.glass.contentView as! Canvas
let trails=panel.subviews.compactMap { ($0 as? MotionView)?.layer?.sublayers?.first }
precondition(trails.count==2)
let bar=panel.layer!.sublayers!.compactMap { $0 as? CAGradientLayer }.first!
precondition(abs(bar.frame.width-138)<0.01)
ui.count=3
showQuota(0,14)
precondition(ui.glass.contentView===panel && ui.remaining==0)
precondition(panel.sessionLabel?.stringValue=="3 active sessions")
precondition(abs(bar.frame.width-38.64)<0.01)
precondition(panel.subviews.compactMap { ($0 as? NSButton)?.toolTip }.contains { $0.contains("14%") })
precondition(trails.allSatisfy { $0.superlayer != nil })
showQuota(82,0)
precondition(bar.frame.width==0)
let cached=MotionView()
cached.aurora(center:.zero,radius:34,moving:false)
precondition((cached.layer!.sublayers!.first!.contents! as AnyObject) === (trails[0].contents! as AnyObject))
if !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency && !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
    precondition(ui.glass.style == .clear && panel.layer!.backgroundColor!.alpha<0.25)
}
print("PASS Amber Glass, quota and session updates, retained layers and shared Aurora pixels")
