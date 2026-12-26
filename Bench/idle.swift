import Foundation

let app=Process()
app.executableURL=URL(fileURLWithPath:"Usagi.app/Contents/MacOS/Usagi")
app.arguments=[CommandLine.arguments[1],"-provider","Codex"]
try app.run()
defer { app.terminate(); app.waitUntilExit() }
func sample()->rusage_info_v4 {
    var r=rusage_info_v4()
    withUnsafeMutablePointer(to:&r) { ptr in
        precondition(proc_pid_rusage(app.processIdentifier,RUSAGE_INFO_V4,UnsafeMutableRawPointer(ptr).assumingMemoryBound(to:rusage_info_t?.self))==0)
    }
    return r
}
var tb=mach_timebase_info_data_t()
mach_timebase_info(&tb)
Thread.sleep(forTimeInterval:5)
var last=sample(), start=ProcessInfo.processInfo.systemUptime
print("seconds,cpuPercent,interruptWakeups,packageIdleWakeups,footprintBytes")
for _ in 1...9 {
    Thread.sleep(forTimeInterval:10)
    let r=sample(), now=ProcessInfo.processInfo.systemUptime
    let cpu=Double(r.ri_user_time+r.ri_system_time-last.ri_user_time-last.ri_system_time)*Double(tb.numer)/Double(tb.denom)/1e7/(now-start)
    print("\(now-start),\(cpu),\(r.ri_interrupt_wkups-last.ri_interrupt_wkups),\(r.ri_pkg_idle_wkups-last.ri_pkg_idle_wkups),\(r.ri_phys_footprint)")
    fflush(stdout)
    start=now;last=r
}
