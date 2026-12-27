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
precondition(interrupted.count==0 && interrupted.end == .interrupted)
append(event("task_started","fast")+event("task_complete","fast"))
let short=read()
precondition(short.count==0 && short.end == .finished)
precondition(read().end==nil)
append(event("task_started","one")+event("task_started","two"))
append(event("turn_aborted","one")+event("task_complete","two"))
let mixedTurns=read()
precondition(mixedTurns.count==0 && mixedTurns.end == .interrupted)
append(event("task_started","oldAbort",age:100)+event("turn_aborted","oldAbort",age:90))
precondition(read().end==nil)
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
                    let icon=statusImage(provider,n,true,nil,dark,layout,style)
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
    ui.session.count=1
    ui.layout()
    let canvas=ui.glass.contentView!
    precondition(canvas.frame.width==320)
    let choices=canvas.subviews.compactMap { $0 as? NSButton }.filter { $0.identifier != nil }
    precondition(choices.count==rows.count)
    let choice=choices.last!
    choice.performClick(nil)
    precondition(ui.chosen?.key==choice.identifier!.rawValue)
    ui.layout()
    let first=ui.glass.contentView!.subviews.compactMap { ($0 as? NSButton)?.identifier }.first
    precondition(first?.rawValue==rows[rows.count-2].key)
    ui.cache[provider]=QuotaCache(rows:[Limit(group:"",window:"Weekly",remaining:50,reset:.distantPast)])
    ui.layout()
    precondition(ui.chosen?.value==nil)
    ui.cache[provider]=QuotaCache(failures:1)
    ui.session.count=nil
    ui.layout()
    let labels=ui.glass.contentView!.subviews.compactMap { ($0 as? NSTextField)?.stringValue }
    precondition(labels.contains("Quota unavailable") && labels.contains("Activity unavailable"))
    ui.prefs.removeObject(forKey:"window."+ui.context.rawValue)
}
print("PASS Halo, grouped quota selection, expired and unavailable states")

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
precondition(ui.deadlineTimer==nil && ui.session.monitor==nil)
ui.wake()
ui.selected = .codex
ui.pending.remove(.codex)
ui.activity(.ag).stop()
ui.session.count=1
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
ui.session.count=1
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
let arcs=panel.layer!.sublayers!.compactMap { $0 as? CAShapeLayer }
precondition(arcs.count==4)
let outerFill=arcs[1],innerFill=arcs[3]
precondition(outerFill.strokeEnd==1 && innerFill.strokeEnd==0.5)
ui.session.count=3
showQuota(0,14)
precondition(ui.glass.contentView===panel && ui.chosen?.value==0)
precondition(panel.sessionLabel?.stringValue=="3 active sessions")
precondition(abs(innerFill.strokeEnd-0.14)<0.001 && outerFill.strokeEnd==0)
precondition(panel.subviews.compactMap { ($0 as? NSButton)?.toolTip }.contains { $0.contains("14%") })
precondition(trails.allSatisfy { $0.superlayer != nil })
showQuota(82,0)
precondition(innerFill.strokeEnd==0 && abs(outerFill.strokeEnd-0.82)<0.001)
let cached=MotionView()
cached.aurora(center:.zero,radius:61,moving:false,dark:panel.dark)
precondition((cached.layer!.sublayers!.first!.contents! as AnyObject) === (trails[0].contents! as AnyObject))
if !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency && !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
    precondition(ui.glass.style == .clear && panel.layer!.backgroundColor!.alpha<0.7)
}
print("PASS Amber Glass, quota and session updates, retained layers and shared Aurora pixels")

let trial="Usagi.Tests."+UUID().uuidString
let local=UserDefaults(suiteName:trial)!
defer { local.removePersistentDomain(forName:trial) }
let tracker=QuotaAlerts(prefs:local)
let clockStart=Date(timeIntervalSince1970:1800000000)
func sampleLimit(_ n:Int,_ window:String="5-hour",_ group:String="",_ end:Double=100)->Limit {
    Limit(group:group,window:window,remaining:n,reset:clockStart.addingTimeInterval(end))
}
func alerts(_ n:Int,_ at:Double=0,_ end:Double=100)->[String] {
    tracker.messages([sampleLimit(n,"5-hour","",end)],provider:.codex,now:clockStart.addingTimeInterval(at))
}
precondition(alerts(5).isEmpty)
for setting in Notice.allCases { local.set(true,forKey:setting.key) }
precondition(alerts(21).isEmpty && alerts(20).count==1 && alerts(18).isEmpty)
precondition(alerts(10).count==1 && alerts(4).count==1 && alerts(0).isEmpty)
precondition(alerts(100,101,200).count==1 && alerts(100,102,200).isEmpty)
precondition(alerts(4,103,200).count==1 && alerts(3,104,200).isEmpty)
precondition(alerts(1,201,200).isEmpty)
precondition(tracker.messages([sampleLimit(4)],provider:.ag,now:clockStart).count==1)
print("PASS opt-in alerts, threshold jumps, reset and provider isolation")

func quotaRow(_ group:String,_ window:String,_ n:Int,_ end:Date = .distantFuture)->Limit {
    Limit(group:group,window:window,remaining:n,reset:end)
}
let week=quotaRow("Gemini","Weekly",4)
let five=quotaRow("Gemini","5-hour",82)
let other=quotaRow("Claude","5-hour",2)
let mixedRows=[other,week,five]
let pair=OrbitPair(mixedRows,selected:week)
precondition(pair.outer==five && pair.inner==week)
precondition(OrbitPair([week],selected:week).outer==nil)
precondition(constrained(mixedRows,previous:week.key)==other)
precondition(constrained([five,quotaRow("Gemini","Weekly",81)],previous:five.key)==five)
precondition(constrained([five,quotaRow("Gemini","Weekly",0,.distantPast)],previous:nil)==five)
precondition(week.resetText(.day) != week.resetText(.relative))
precondition(quotaRow("","Weekly",12,.distantPast).resetText(.time)=="Updating…")
ui.barLayout = .dual
ui.cache[.codex]=QuotaCache(rows:[week,five],updated:Date())
ui.prefs.set(true,forKey:ui.smartKey)
ui.redraw()
precondition(ui.chosen==week && ui.item.button?.toolTip?.contains("82%")==true)
ui.pin(five.key,for:.codex)
precondition(!ui.smart && ui.chosen==five)
ui.prefs.removeObject(forKey:ui.smartKey)
ui.prefs.removeObject(forKey:"window."+ui.context.rawValue)
for theme in PanelTheme.allCases {
    ui.prefs.set(theme.rawValue,forKey:"theme")
    ui.layout()
    let surface=ui.glass.contentView as! Canvas
    if theme != .automatic { precondition(surface.dark == (theme == .dark)) }
    for label in surface.subviews.compactMap({ $0 as? NSTextField }) {
        precondition(label.frame.minX>=0 && label.frame.maxX<=surface.bounds.width)
    }
}
ui.prefs.removeObject(forKey:"theme")
print("PASS dual ring order, expiry, smart selection, manual pins, tooltip and appearances")

ui.selected = .codex
ui.style = .flow
ui.cache[.codex]=QuotaCache(rows:[week],updated:Date())
ui.layout()
let oneWindow=ui.glass.contentView as! Canvas
let singleArcs=oneWindow.layer!.sublayers!.compactMap { $0 as? CAShapeLayer }
precondition(singleArcs.count==4 && singleArcs[0].lineDashPattern != nil)
precondition(singleArcs[1].strokeEnd==0 && abs(singleArcs[3].strokeEnd-0.04)<0.001)
ui.pending.insert(.codex)
ui.layout()
precondition(ui.glass.contentView===oneWindow && oneWindow.spinner != nil)
ui.pending.remove(.codex)
ui.layout()
precondition(ui.glass.contentView===oneWindow && oneWindow.spinner==nil)
// Registration is opt-in. No global key is claimed by tests.
precondition(ui.shortcut==nil)
ui.session.count=0
ui.update(Activity(count:0,end:.finished),for:ui.selected)
precondition(ui.outcome == .finished)
ui.update(Activity(count:1),for:ui.selected)
precondition(ui.outcome==nil && ui.active)
ui.sleepNow()
print("PASS absent outer ring, stable refresh controls and rapid activity reversal")

let minute=Date(timeIntervalSince1970:floor(Date().timeIntervalSince1970/60)*60-60)
let refreshed=minute.addingTimeInterval(25)
let steady=App()
steady.selected = .codex
steady.session.count=1
steady.cache[.codex]=QuotaCache(rows:[five,week],updated:minute)
steady.update(Activity(count:1,limits:[five,week],timestamp:refreshed),for:steady.selected)
precondition(steady.cache[.codex]?.updated==refreshed)
precondition(steady.deadlineTimer?.fireDate==refreshed.addingTimeInterval(900))
steady.update(Activity(count:1,limits:[week],timestamp:minute),for:steady.selected)
precondition(steady.limits==[five,week])
steady.sleepNow()
precondition(steady.deadlineTimer==nil)
print("PASS duplicate readings advance deadlines and reject older events")

for outer:Int? in [nil,0,1,82,100] {
    for inner:Int? in [nil,0,1,64,100] {
        let width:CGFloat=70+(outer==100 ? 8:0)+(inner==100 ? 8:0)
        for dark in [false,true] {
            let icon=statusImage(.codex,outer,true,nil,dark,.dual,.flow,inner:inner)
            precondition(icon.size==NSSize(width:width,height:22))
        }
    }
}
precondition(lowerQuota(0,than:5) && !lowerQuota(64,than:64))
precondition(!lowerQuota(nil,than:12) && !lowerQuota(82,than:nil))
ui.asleep=false
ui.session.count=0
ui.session.outcome=nil
ui.selected = .codex
ui.style = .flow
ui.barLayout = .dual
ui.cache[.codex]=QuotaCache(rows:[five,week],updated:Date())
ui.drawItem()
let staticIcon=ui.item.button!.image!
ui.update(Activity(count:1),for:ui.selected)
precondition(ui.item.button?.image === staticIcon)
ui.update(interrupted,for:ui.selected)
precondition(ui.outcome == .interrupted && ui.session.completion?.isValid==true)
ui.update(Activity(count:1),for:ui.selected)
precondition(ui.outcome==nil && ui.session.completion?.isValid != true)
ui.selected = .ag
ui.update(Activity(count:1),for:.ag)
ui.update(Activity(count:0),for:ui.selected)
precondition(ui.outcome == .stopped)
ui.session.completion?.fire()
precondition(ui.outcome==nil)
print("PASS compact dual widths, bitmap reuse, interruption and Antigravity stop")

ui.selected = .codex
ui.session.count=2
let sampleReset=Date().addingTimeInterval(9250)
let soon=quotaRow("","5-hour",82,sampleReset)
let later=quotaRow("","Weekly",64,sampleReset.addingTimeInterval(270000))
for theme in [PanelTheme.light,.dark] {
    ui.prefs.set(theme.rawValue,forKey:"theme")
    ui.prefs.set(ResetFormat.relative.rawValue,forKey:"resetFormat")
    ui.cache[.codex]=QuotaCache(rows:[soon,later],updated:Date())
    ui.layout()
    let surface=ui.glass.contentView as! Canvas
    precondition(surface.frame.size==NSSize(width:320,height:328))
    let target=surface.subviews.compactMap { $0 as? RingTargets }.first!
    precondition(target.frame.midX==160 && target.frame.midY==133)
    let fields=surface.subviews.compactMap { $0 as? NSTextField }
    let left=fields.first { $0.stringValue=="82%" }!
    let right=fields.first { $0.stringValue=="64%" }!
    precondition(left.frame.maxX<95 && right.frame.minX>225 && right.textColor==surface.accent)
    let activeTrail=surface.subviews.compactMap { ($0 as? MotionView)?.layer?.sublayers?.first }.first!
    target.track(NSPoint(x:72,y:11))
    precondition(target.buttons[0]!.over && !target.buttons[1]!.over)
    precondition(fields.contains { $0.stringValue==soon.haloReset(.day).1 })
    target.track(NSPoint(x:72,y:26))
    precondition(!target.buttons[0]!.over && target.buttons[1]!.over)
    precondition(fields.contains { $0.stringValue==later.haloReset(.day).1 })
    target.track(NSPoint(x:72,y:72))
    precondition(!target.buttons[1]!.over && fields.filter { $0.stringValue=="Resets in" }.count==2)
    ui.cache[.codex]=QuotaCache(rows:[soon,quotaRow("","Weekly",100,sampleReset)],updated:Date())
    ui.layout()
    precondition(surface===ui.glass.contentView && activeTrail.superlayer != nil)
    precondition(left.textColor==surface.accent && right.textColor==surface.ink)
    precondition(right.stringValue=="100%" && right.intrinsicContentSize.width<=right.frame.width)
    precondition(abs(left.frame.minY+left.intrinsicContentSize.height/2-right.frame.minY-right.intrinsicContentSize.height/2)<1)
    for button in target.buttons.values {
        precondition(button.action == #selector(App.chooseRow(_:)) && button.accessibilityLabel()?.contains("Pin ")==true)
    }
    let picker=surface.subviews.compactMap { $0 as? NSButton }.first { $0.action == #selector(App.providerMenu(_:)) }
    precondition(picker?.accessibilityLabel()?.contains("Codex")==true)
    for format in ResetFormat.allCases {
        ui.prefs.set(format.rawValue,forKey:"resetFormat")
        ui.layout()
        let view=ui.glass.contentView!
        let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
        view.cacheDisplay(in:view.bounds,to:rep)
        precondition(rep.pixelsWide>=320 && rep.pixelsHigh>=282)
        precondition(view.subviews.allSatisfy { view.bounds.contains($0.frame) })
    }
}
ui.prefs.removeObject(forKey:"theme")
ui.prefs.removeObject(forKey:"resetFormat")
ui.sleepNow()
print("PASS Halo geometry, both appearances, reset modes, hover and emphasis reversal")

let observed=Date(timeIntervalSince1970:floor(Date().timeIntervalSince1970/60)*60)
let end5=observed.addingTimeInterval(9000)
let endWeek=observed.addingTimeInterval(3.25*86400)
func readings(_ n:Int,_ group:String="",reset:Date=end5)->[Limit] {
    [quotaRow(group,"5-hour",n,reset),quotaRow(group,"Weekly",64,endWeek)]
}
func insight(_ cache:QuotaCache,_ time:Date=observed)->QuotaInsight? {
    cache.insight(OrbitPair(cache.rows,selected:cache.rows.first),at:time,interval:900)
}
var history=QuotaCache()
for (offset,value) in [(-3600,90),(-1800,86),(0,82)] {
    history.receive(readings(value),started:observed.addingTimeInterval(Double(offset)))
}
let forecast=insight(history)!
precondition(forecast.expandable && forecast.trend?.projection?.remaining==62)
precondition(forecast.budget=="Weekly budget · 19.7% per day")
precondition(insight(history,observed.addingTimeInterval(540))?.trend?.projection?.remaining==62)
precondition(insight(history,observed.addingTimeInterval(901))?.trend==nil)
var changed=history
changed.receive(readings(5),started:observed.addingTimeInterval(-1))
precondition(insight(changed)==forecast)
changed.receive([],started:observed)
precondition(insight(changed)?.trend==nil && changed.rows==history.rows)
for values in [readings(83),readings(82,"Other"),readings(82,reset:end5.addingTimeInterval(60))] {
    var reset=history
    reset.receive(values,started:observed.addingTimeInterval(1))
    precondition(reset.trends.count==1 && reset.trends.values.first?.points.count==1)
}
var rapidSamples=QuotaTrend(reset:end5)
for tick in 0...7200 {
    rapidSamples.record(90,at:observed.addingTimeInterval(Double(tick)-7200))
}
precondition(rapidSamples.points.count<=61 && rapidSamples.projection==nil)
rapidSamples.record(88,at:observed.addingTimeInterval(1801))
precondition(rapidSamples.points.count==1)
var rapid=QuotaCache()
for (offset,value) in [(-900,35),(-450,20),(0,5)] {
    rapid.receive(readings(value),started:observed.addingTimeInterval(Double(offset)))
}
precondition(insight(rapid)?.trend?.projection?.time==observed.addingTimeInterval(150))
rapid.receive(readings(0),started:observed.addingTimeInterval(1))
precondition(insight(rapid,observed.addingTimeInterval(1))?.title=="5-hour quota used up")
rapid.receive([quotaRow("","Weekly",0,endWeek)],started:observed.addingTimeInterval(2))
precondition(insight(rapid,observed.addingTimeInterval(2))?.budget=="Weekly budget · 0.0% per day")
rapid.receive([fresh],started:observed.addingTimeInterval(3))
precondition(insight(rapid)==nil && rapid.trends.isEmpty)
print("PASS bounded forecast, sparse and stale readings, depletion, reset, group changes and weekly budget")

let demo=App()
demo.style = .flow
demo.selected = .codex
demo.pop.contentViewController=NSViewController()
demo.pop.contentViewController?.view=demo.glass
demo.cache[.codex]=history
demo.update(Activity(count:2),for:demo.selected)
precondition(demo.session.workingSince != nil)
demo.session.workingSince=Date().addingTimeInterval(-1080)
let startTime=demo.session.workingSince
demo.update(Activity(count:1),for:demo.selected)
precondition(demo.session.workingSince==startTime)
demo.update(Activity(count:2),for:demo.selected)
for theme in [PanelTheme.light,.dark] {
    demo.prefs.set(theme.rawValue,forKey:"theme")
    demo.layout()
    let base=demo.glass.contentView as! Canvas
    let action=base.subviews.compactMap { $0 as? GlassButton }.first { $0.action == #selector(App.toggleForecast) }!
    let motion=base.subviews.compactMap { ($0 as? MotionView)?.layer?.sublayers?.first }
    precondition(base.sessionLabel?.stringValue=="2 sessions · 18 min")
    let footer=base.sessionLabel!.frame
    for i in 0..<12 {
        action.performClick(nil)
        let open=i%2==0
        precondition(base.expanded==open && base===demo.glass.contentView)
        precondition(base.bounds.height==(open ? 476:328) && demo.pop.contentSize==base.bounds.size)
        precondition(base.subviews.allSatisfy { base.bounds.contains($0.frame) })
        let chart=base.subviews.compactMap { $0 as? ForecastPlot }.first
        precondition((chart != nil)==open && action.accessibilityLabel()!.contains(open ? "Hide":"Show"))
        precondition(base.sessionLabel!.frame==footer.offsetBy(dx:0,dy:open ? 148:0))
        precondition(motion.count==2 && motion.allSatisfy { $0.superlayer != nil })
        if let chart {
            let rep=chart.bitmapImageRepForCachingDisplay(in:chart.bounds)!
            chart.cacheDisplay(in:chart.bounds,to:rep)
            precondition(chart.trend==forecast.trend)
        }
    }
    demo.popoverDidClose(Notification(name:NSPopover.didCloseNotification))
    precondition(demo.glass.contentView==nil)
}
demo.prefs.removeObject(forKey:"theme")
demo.update(Activity(count:0),for:demo.selected)
precondition(demo.session.workingSince==nil)
demo.sleepNow()
print("PASS forecast disclosure, activity duration, accessibility, both themes and Aurora layer continuity")

var grouped=QuotaCache()
for (offset,value) in [(-3600,90),(-1800,86),(0,82)] {
    let rows=[readings(value,"Gemini")[0]]+readings(75,"Claude")
    grouped.receive(rows,started:observed.addingTimeInterval(Double(offset)))
}
precondition(grouped.trends.count==2 && insight(grouped)?.budget==nil)
precondition(grouped.trends["Claude · 5-hour"]?.projection==nil)
demo.selected = .ag
demo.cache[.ag]=grouped
demo.layout()
let groupedPanel=demo.glass.contentView as! Canvas
let initialHeight=groupedPanel.bounds.height
let modelButtons=groupedPanel.subviews.compactMap { $0 as? GlassButton }.filter {
    $0.identifier?.rawValue.hasPrefix("Claude") == true
}
let initialFrames=modelButtons.map(\.frame)
demo.toggleForecast()
precondition(modelButtons.count==2 && groupedPanel.bounds.height==initialHeight+122)
precondition(modelButtons.map(\.frame)==initialFrames.map { $0.offsetBy(dx:0,dy:122) })
precondition(groupedPanel.subviews.allSatisfy { groupedPanel.bounds.contains($0.frame) })
demo.cache[.ag]?.receive([],started:Date())
demo.layout()
precondition((demo.glass.contentView as! Canvas).expanded==false && demo.limits==grouped.rows)
demo.selected = .codex
demo.layout()
precondition((demo.glass.contentView as! Canvas).expanded==false)
precondition(insight(rapid)==nil)
print("PASS grouped forecasts, single window expansion, refresh failure and provider isolation")

import ServiceManagement

// No fixture touches the user's login items. An Open at Login entry may
// exist even though the service itself reports that it isn't registered.
for status in [SMAppService.Status.notRegistered,.notFound] {
    precondition(LoginState(status:status,current:true,broken:false) == .on)
    precondition(LoginState(status:status,current:false,broken:false) == .off)
    precondition(LoginState(status:status,current:false,broken:true) == .broken)
}
precondition(LoginState(status:.enabled,current:false,broken:false) == .on)
precondition(LoginState(status:.requiresApproval,current:true,broken:false) == .approval)
let lookupError=NSError(domain:NSPOSIXErrorDomain,code:Int(EPERM))
precondition(LoginState.canUseList(after:lookupError,status:.notRegistered))
precondition(!LoginState.canUseList(after:lookupError,status:.requiresApproval))
for code in [kSMErrorInvalidSignature,kSMErrorLaunchDeniedByUser,kSMErrorAuthorizationFailure] {
    precondition(!LoginState.canUseList(after:NSError(domain:SMAppServiceErrorDomain,code:Int(code)),status:.notRegistered))
}
let installedURL=root.appendingPathComponent("Applications/Usagi.app")
func brokenEntry(_ id:UInt32=42,_ name:String="Usagi",resolved:URL?=nil,app:URL=installedURL)->Bool {
    LoginState.ownsBrokenItem(id:id,name:name,resolved:resolved,savedID:42,savedPath:installedURL.path,app:app)
}
precondition(brokenEntry())
precondition(!brokenEntry(43) && !brokenEntry(42,"Other"))
let devCopy=root.appendingPathComponent("Projects/Usagi.app")
precondition(!brokenEntry(resolved:devCopy) && !brokenEntry(app:devCopy))
precondition(!LoginState.ownsBrokenItem(id:42,name:"Usagi",resolved:nil,savedID:nil,savedPath:nil,app:installedURL))
print("PASS login list and service status, approval, refusal and update identity")

// A broken bookmark must also report a missing target. Never rebind an
// existing entry on a transient error, a permission failure or a nil error.
precondition(LoginState.missingTarget(NSError(domain:NSPOSIXErrorDomain,code:Int(ENOENT))))
precondition(LoginState.missingTarget(NSError(domain:NSOSStatusErrorDomain,code:-43)))
precondition(LoginState.missingTarget(NSError(domain:NSCocoaErrorDomain,code:NSFileReadNoSuchFileError)))
precondition(!LoginState.missingTarget(nil))
precondition(!LoginState.missingTarget(lookupError))
precondition(!LoginState.missingTarget(NSError(domain:NSPOSIXErrorDomain,code:Int(ETIMEDOUT))))
precondition(!LoginState.missingTarget(NSError(domain:NSCocoaErrorDomain,code:NSFileReadNoPermissionError)))
precondition(!LoginState.missingTarget(NSError(domain:"Unrelated",code:Int(ENOENT))))
precondition(LoginState(status:.requiresApproval,current:false,broken:true) == .approval)
print("PASS login repair distinguishes missing files from temporary and permission errors")

// Both Providers uses the same offline home and CLI fixtures as single mode.
let duo=App()
duo.both=true
duo.selected = .codex
duo.style = .flow
duo.barLayout = .dual
duo.pop.contentViewController=NSViewController()
duo.pop.contentViewController?.view=duo.glass
let duoTime=Date()
let codexRows=[quotaRow("","5-hour",82,duoTime.addingTimeInterval(9000)),
               quotaRow("","Weekly",64,duoTime.addingTimeInterval(280800))]
let agRows=[quotaRow("Gemini","5-hour",48,duoTime.addingTimeInterval(2700)),
            quotaRow("Gemini","Weekly",91,duoTime.addingTimeInterval(439200)),
            quotaRow("Other","Weekly",0,duoTime.addingTimeInterval(3000))]
let fixtureKeys=["provider","bothProviders","theme","resetFormat","window.Codex","window.Antigravity","smart.Codex","smart.Antigravity"]
let oldDefaults=fixtureKeys.map { duo.prefs.object(forKey:$0) }
for k in fixtureKeys { duo.prefs.removeObject(forKey:k) }
defer { for (key,old) in zip(fixtureKeys,oldDefaults) { duo.prefs.set(old,forKey:key) } }
duo.cache[.codex]=QuotaCache(rows:codexRows,updated:duoTime)
duo.cache[.ag]=QuotaCache(rows:agRows,updated:duoTime)
duo.update(Activity(count:2),for:.codex)
let initialImage=duo.item.button!.image!
duo.update(Activity(count:1),for:.ag)
precondition(duo.activity(.ag).active && duo.activity(.codex).active)
precondition(duo.barProvider == .codex && duo.item.button!.image === initialImage)
precondition(duo.deadlineTimer?.fireDate==duoTime.addingTimeInterval(300))
let codexPick=NSMenuItem(title:"Weekly",action:nil,keyEquivalent:"")
codexPick.representedObject=Provider.codex
duo.update(Activity(count:0,end:.finished),for:.codex)
precondition(duo.barProvider == .ag && duo.item.button!.image !== initialImage)
precondition(duo.activity(.codex).outcome == .finished && duo.activity(.ag).outcome==nil)
duo.pick(codexPick)
precondition(duo.chosen(for:.codex)==codexRows[1] && duo.chosen(for:.ag)==agRows[0])
duo.activity(.codex).completion?.fire()
duo.update(Activity(count:0),for:.ag)
precondition(duo.activity(.ag).outcome == .stopped && duo.barProvider == .ag)
duo.update(Activity(count:3),for:.codex)
precondition(duo.barProvider == .codex && duo.activity(.ag).outcome == .stopped)
duo.activity(.ag).completion?.fire()
precondition(duo.item.button!.toolTip!.contains("Antigravity") && duo.item.button!.toolTip!.contains("Codex"))
print("PASS independent activity, overlapping work, adaptive Dual Ring, pinned menu actions and completions")

duo.pending=[.ag,.codex]
duo.scheduleDeadline()
precondition(duo.deadlineTimer?.fireDate==agRows[0].reset)
duo.received([],for:.ag,started:duoTime)
precondition(duo.cache[.ag]?.stale==true && duo.cache[.ag]?.rows==agRows && duo.busy)
precondition(duo.deadlineTimer?.fireDate==duo.cache[.ag]?.retry)
duo.received([zero],for:.codex,started:duoTime.addingTimeInterval(-1))
precondition(duo.cache[.codex]?.rows==codexRows && !duo.failed && duo.pending.isEmpty)
let codexReading=ProviderReading(.codex,cache:duo.cache[.codex],selection:codexRows[1],now:duoTime)
let staleReading=ProviderReading(.ag,cache:duo.cache[.ag],selection:agRows[0],now:duoTime)
precondition(staleReading.nextReset==nil && !ProviderReading.comparison([codexReading,staleReading]).contains("leads"))
duo.cache[.ag]=QuotaCache(rows:agRows,updated:duoTime)
let agReading=ProviderReading(.ag,cache:duo.cache[.ag],selection:agRows[0],now:duoTime)
precondition(ProviderReading.comparison([codexReading,agReading]).contains("Codex leads by 34"))
let missing=ProviderReading(.ag,cache:duo.cache[.ag],selection:agRows.last,now:duoTime)
precondition(missing.short==nil && missing.week?.value==0 && missing.nextReset==nil)
let oldReading=ProviderReading(.ag,cache:duo.cache[.ag],selection:agRows.first,now:duoTime.addingTimeInterval(301))
precondition(oldReading.nextReset==nil && !oldReading.fresh)
print("PASS per-provider deadlines, backoff, stale results, grouped comparisons, missing and zero quotas")

duo.update(Activity(count:1),for:.ag)
for theme in [PanelTheme.light,.dark] {
    duo.prefs.set(theme.rawValue,forKey:"theme")
    duo.layout()
    let panel=duo.glass.contentView as! Tandem
    precondition(panel.dark==(theme == .dark))
    let layerList=panel.layer!.sublayers!.compactMap { $0 as? CAShapeLayer }
    precondition(layerList.count==8)
    for (index,value) in [82,64,48,91].enumerated() {
        precondition(abs(layerList[index*2+1].strokeEnd-CGFloat(value)/100)<0.001)
    }
    let trails=panel.subviews.compactMap { ($0 as? MotionView)?.layer?.sublayers?.first }
    precondition(trails.count==2)
    if duo.canAnimate {
        let rotations=trails.compactMap { $0.animation(forKey:"activity") }
        precondition(rotations.count==2 && rotations.allSatisfy { $0.duration==2.64 })
        precondition(abs((rotations[0].beginTime-rotations[1].beginTime).remainder(dividingBy:2.64))<0.0001)
    }
    for format in ResetFormat.allCases {
        duo.prefs.set(format.rawValue,forKey:"resetFormat")
        duo.toggleTimeline()
        let plot=panel.subviews.compactMap { $0 as? ResetTimeline }.first!
        precondition(plot.markers.map(\.provider)==[.ag,.codex] && plot.hours==3)
        precondition(plot.accessibilityLabel()!.contains("Antigravity") && panel.frame.height==510)
        let rep=plot.bitmapImageRepForCachingDisplay(in:plot.bounds)!
        plot.cacheDisplay(in:plot.bounds,to:rep)
        precondition(panel.subviews.allSatisfy { panel.bounds.contains($0.frame) })
        duo.toggleTimeline()
        precondition(panel.frame.height==406 && plot.superview==nil)
        precondition(duo.glass.contentView===panel && trails.allSatisfy { $0.superlayer != nil })
    }
    let detail=panel.subviews.compactMap { $0 as? NSButton }.first { $0.identifier?.rawValue=="Antigravity" }!
    precondition(detail.accessibilityLabel()?.contains("Gemini")==true)
    detail.performClick(nil)
    precondition(duo.inspecting && duo.selected == .ag && duo.barProvider == .codex && duo.both)
    precondition(!(duo.glass.contentView is Tandem) && duo.pair.outer==agRows[0])
    duo.chooseBoth()
    duo.layout()
    precondition(duo.glass.contentView is Tandem)
    duo.popoverDidClose(Notification(name:NSPopover.didCloseNotification))
}
print("PASS Tandem, Timeline, Halo drill-down, both appearances, Aurora sync and retained layers")

duo.configure(.codex,both:true)
let retainedMonitor=duo.activity(.codex).monitor!
weak var disabledMonitor=duo.activity(.ag).monitor
precondition(disabledMonitor != nil)
duo.configure(.codex,both:false)
precondition(duo.session.monitor===retainedMonitor && disabledMonitor==nil)
duo.update(Activity(count:99),for:.ag)
precondition(duo.activity(.ag).count==nil && !duo.item.button!.toolTip!.contains("Antigravity"))
duo.configure(.codex,both:true)
duo.sleepNow()
precondition(duo.deadlineTimer==nil && duo.providers.allSatisfy { duo.activity($0).monitor==nil })
duo.wake()
precondition(duo.providers.allSatisfy { duo.activity($0).monitor != nil })
let firstMonitor=duo.session.monitor
duo.wake()
precondition(duo.session.monitor===firstMonitor && duo.deadlineTimer?.isValid==true)
duo.sleepNow()
print("PASS monitoring mode transitions, disabled callbacks and idempotent sleep/wake")

let concurrent=App()
concurrent.both=true
concurrent.selected = .codex
concurrent.manualRefresh()
concurrent.manualRefresh()
precondition(concurrent.pending==Set(Provider.allCases))
let refreshTimeout=Date().addingTimeInterval(5)
while !concurrent.pending.isEmpty && Date()<refreshTimeout { pump(0.02) }
precondition(concurrent.pending.isEmpty)
precondition(concurrent.cache[.codex]?.rows.first?.remaining==88)
precondition(concurrent.cache[.ag]?.rows.first?.remaining==92)
concurrent.sleepNow()

let common=duoTime.addingTimeInterval(4*3600)
let same=quotaRow("","5-hour",0,common)
let bothZero=Provider.allCases.map {
    ProviderReading($0,cache:QuotaCache(rows:[same],updated:duoTime),selection:same,now:duoTime)
}
let timeline=ResetTimeline(frame:NSRect(x:0,y:0,width:302,height:96))
timeline.update(bothZero,at:duoTime)
precondition(timeline.markers.count==2 && timeline.markers.allSatisfy { $0.date==common })
precondition(ProviderReading.comparison(bothZero).contains("Equal"))
timeline.update([missing,staleReading],at:duoTime)
precondition(timeline.markers.isEmpty)
print("PASS concurrent offline quota refresh, duplicate request suppression and coincident resets")

let assist=App()
assist.selected = .codex
assist.both=false
assist.style = .flow
assist.pop.contentViewController=NSViewController()
assist.pop.contentViewController?.view=assist.glass
assist.cache[.codex]=QuotaCache(rows:codexRows,updated:duoTime)
assist.cache[.ag]=QuotaCache(rows:agRows,updated:duoTime)
precondition(!assist.desktopEnabled)
assist.update(Activity(count:0),for:.codex)
let originalDeadline=assist.deadlineTimer?.fireDate
assist.desktopChanged(true)
precondition(assist.active && assist.count==0 && assist.session.workingSince==nil)
precondition(assist.item.button!.toolTip!.contains("Desktop activity detected"))
precondition(assist.deadlineTimer?.fireDate==originalDeadline)
for theme in [PanelTheme.light,.dark] {
    assist.prefs.set(theme.rawValue,forKey:"theme")
    assist.layout()
    let canvas=assist.glass.contentView as! Canvas
    precondition(canvas.sessionLabel?.stringValue=="Desktop activity detected")
    let image=assist.item.button!.image
    for _ in 0..<1000 { assist.desktopChanged(true) }
    assist.update(Activity(count:2),for:.codex)
    assist.layout()
    precondition(assist.session.workingSince != nil && assist.count==2)
    precondition(assist.item.button!.image===image && assist.glass.contentView===canvas)
    precondition(canvas.sessionLabel?.stringValue.hasPrefix("2 sessions")==true)
    assist.update(Activity(count:0,end:.finished),for:.codex)
    precondition(assist.active && assist.outcome==nil && assist.session.workingSince==nil)
    assist.session.completion?.fire()
    assist.layout()
    precondition(assist.glass.contentView===canvas && canvas.sessionLabel?.stringValue=="Desktop activity detected")
}
assist.desktopChanged(false)
precondition(!assist.active && assist.outcome==nil && assist.session.completion==nil)
assist.update(Activity(count:nil),for:.codex)
assist.desktopChanged(true)
assist.layout()
precondition(assist.count==nil && assist.active)
assist.desktopChanged(false)
precondition(!assist.active && assist.count==nil && assist.outcome==nil)
print("PASS Desktop hints never count sessions, manufacture completions or reset Aurora on overlap")
assist.both=true
assist.desktopChanged(true)
assist.layout()
let overview=assist.glass.contentView as! Tandem
precondition(overview.subviews.compactMap { $0 as? NSTextField }.contains { $0.stringValue=="Desktop activity" })
assist.update(Activity(count:1),for:.ag)
assist.desktopChanged(false)
precondition(assist.barProvider == .ag && assist.active)
assist.desktopChanged(true)
assist.sleepNow()
assist.desktopChanged(true)
precondition(!assist.activity(.codex).active && assist.deadlineTimer==nil)
assist.asleep=false
assist.both=false
assist.selected = .ag
assist.desktopChanged(true)
precondition(!assist.activity(.codex).active && !assist.active)
assist.sleepNow()
print("PASS Desktop Assist in Tandem, sleep and disabled Codex")

// Model the Accessibility hierarchy without talking to a real app or asking for permission.
do {
    let app=AXUIElementCreateApplication(getpid())
    let elements=(1...10).map {AXUIElementCreateApplication(getpid()+Int32($0))}
    let (window,list,button,badge,second,other,body)=(elements[0],elements[1],elements[2],elements[3],elements[4],elements[5],elements[6])
    var tree:[AXUIElement:[String:Any]]=[
        app:["AXWindows":[window]],
        window:["AXRole":"AXWindow","AXChildren":[body,elements[8]]], elements[8]:["AXRole":"AXGroup","AXDOMClassList":["sidebar-navigation"],"AXChildren":[list]],
        body:["AXRole":"AXTextArea","AXChildren":[badge]],
        list:["AXRole":"AXList","AXChildren":[button,second]],
        button:["AXRole":"AXButton","AXDOMClassList":["sidebar-item"],"AXChildren":[badge]],
        second:["AXRole":"AXButton","AXDOMClassList":["sidebar-item"],"AXChildren":[other]],
        badge:["AXRole":"AXGroup","AXTitle":"Working"],
        other:["AXRole":"AXGroup","AXTitle":"Working"]
    ]
    var reads=0
    let reader=DesktopReader(app:app) { node,key in
        reads+=1
        precondition(node != body || key=="AXRole")
        precondition(key != "AXTitle" || node==badge || node==other)
        return tree[node]?[key] as AnyObject?
    }
    precondition(reader.read())
    reads=0
    precondition(reader.read() && reads==1)
    tree[app]?["AXWindows"]=[app]
    precondition(reader.read())
    tree[badge]=nil
    precondition(reader.read()) // A duplicate disappeared during a sidebar rebuild.
    tree[other]?["AXTitle"]="Idle"
    precondition(!reader.read())
    tree[other]?["AXTitle"]="Working"
    precondition(reader.read())
    tree[other]=nil
    tree[list]=nil
    tree[elements[8]]=nil
    precondition(!reader.read())
    tree[app]?["AXWindows"]=[window]
    tree[elements[8]]=["AXRole":"AXGroup","AXDOMClassList":["sidebar-navigation"],"AXChildren":[list]]
    tree[list]=["AXRole":"AXList","AXChildren":[button]]
    tree[badge]=["AXRole":"AXGroup","AXTitle":"Working"]
    precondition(reader.read())
    print("PASS Desktop badge cache, duplicate replacement, missing sidebar and message exclusion")
}
