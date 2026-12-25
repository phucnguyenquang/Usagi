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
    ui.cache[provider]=QuotaCache(rows:rows)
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
