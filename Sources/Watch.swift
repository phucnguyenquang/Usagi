import Foundation
import CoreServices

// FSEvents discovers files. A vnode source sees writes before the writer closes
// its descriptor. Deliver one batch for a burst of writes, not one read per byte.
final class Watch {
    private var stream: FSEventStreamRef?
    private var sources=[String:DispatchSourceFileSystemObject]()
    private var changed=Set<String>()
    private var scheduled=false
    private let receive:(Set<String>?) -> Void
    init(_ provider:Provider, receive:@escaping (Set<String>?)->Void) {
        self.receive=receive
        if provider == .ag { attachDatabases();return }
        var ctx=FSEventStreamContext(version:0,info:Unmanaged.passUnretained(self).toOpaque(),retain:nil,release:nil,copyDescription:nil)
        let flags=kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer
        stream=FSEventStreamCreate(nil,{ _,info,n,raw,flags,_ in
            guard let info else { return }
            let watcher=Unmanaged<Watch>.fromOpaque(info).takeUnretainedValue()
            let paths=Unmanaged<NSArray>.fromOpaque(raw).takeUnretainedValue() as? [String] ?? []
            if (0..<n).contains(where:{ flags[$0] & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0 }) {
                watcher.receive(nil)
            }
            for (i,raw) in paths.enumerated() where raw.hasSuffix(".jsonl") {
                // A live vnode already batches ordinary writes. Keep creation,
                // replacement and rename events even for a familiar path.
                let ordinary=UInt32(kFSEventStreamEventFlagItemModified | kFSEventStreamEventFlagItemIsFile)
                if flags[i] == ordinary && watcher.sources[raw] != nil { continue }
                let path=canonical(raw)
                if flags[i] == ordinary && watcher.sources[path] != nil { continue }
                watcher.attach(path)
                watcher.queue(path)
            }
        },&ctx,[codexRoot] as CFArray,FSEventStreamEventId(kFSEventStreamEventIdSinceNow),0.2,FSEventStreamCreateFlags(flags))
        if let stream {
            FSEventStreamSetDispatchQueue(stream,.main)
            FSEventStreamStart(stream)
        }
    }
    func track(_ path:String) { attach(path) }
    func sync(_ paths:Set<String>) {
        for path in sources.keys where !paths.contains(path) { sources.removeValue(forKey:path)?.cancel() }
        for path in paths { attach(path) }
    }
    func attachDatabases() {
        for root in agRoots {
            attach(root,directory:true)
            attach(root+"/conversation_summaries.db")
            attach(root+"/conversation_summaries.db-wal")
        }
    }
    private func attach(_ path:String,directory:Bool=false) {
        guard sources[path]==nil else { return }
        let fd=open(path,O_EVTONLY | O_CLOEXEC)
        guard fd>=0 else { return }
        let source=DispatchSource.makeFileSystemObjectSource(fileDescriptor:fd,eventMask:[.write,.extend,.delete,.rename,.revoke],queue:.main)
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in
            guard let self, let current=self.sources[path], current.handle==UInt(fd) else { return }
            let replaced = !current.data.intersection([.delete,.rename,.revoke]).isEmpty
            if replaced { self.sources.removeValue(forKey:path)?.cancel() }
            if directory {
                let before=self.sources.count
                self.attachDatabases()
                if before != self.sources.count || replaced { self.queue(path) }
            } else {
                if replaced { self.attach(path) }
                self.queue(path)
            }
        }
        sources[path]=source
        source.resume()
    }
    private func queue(_ path:String) {
        changed.insert(path)
        guard !scheduled else { return }
        scheduled=true
        DispatchQueue.main.asyncAfter(deadline:.now()+0.08) { [weak self] in
            guard let self else { return }
            let batch=self.changed
            self.changed.removeAll()
            self.scheduled=false
            self.receive(batch)
        }
    }
    deinit {
        sources.values.forEach { $0.cancel() }
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}

// A single serial reader owns all offsets. Dropping the monitor on a provider
// change invalidates any queued callbacks from the previous selection.
final class ActivityMonitor {
    private let provider:Provider
    private let receive:(Activity)->Void
    private let reader=DispatchQueue(label:"Usagi.activity",qos:.utility)
    private let log=CodexLog()
    private var watch:Watch!
    private var recovery:Timer?
    private var working=false
    private var desktopWorking=false
    private var desktop:DesktopAssist?
    func setDesktop(_ handler:((Bool)->Void)?) {
        guard provider == .codex else { return }
        guard let handler else {
            desktop=nil
            setHint(false)
            return
        }
        if desktop==nil {
            desktop=DesktopAssist { [weak self] active in
                self?.setHint(active)
                handler(active)
            }
        }
    }
    private func setHint(_ active:Bool) {
        guard desktopWorking != active else {return}
        desktopWorking=active
        if !working,active,(recovery?.fireDate.timeIntervalSinceNow ?? .infinity)>10 { schedule() }
    }

    init(_ provider:Provider, receive:@escaping (Activity)->Void) {
        self.provider=provider
        self.receive=receive
        watch=Watch(provider) { [weak self] in self?.check($0) }
        check()
    }
    private func schedule() {
        recovery?.invalidate()
        let timer=Timer(timeInterval:(working || desktopWorking) ? 10:30,repeats:false) { [weak self] _ in self?.check() }
        timer.fireDate=Date(timeIntervalSinceNow:(working || desktopWorking) ? 10:30)
        timer.tolerance=1
        RunLoop.main.add(timer,forMode:.common)
        recovery=timer
    }
    private let summaries=Summaries()
    private var reading=false
    private var fullPending=false
    private var changed=Set<String>()
    private var nextFallback=0.0

    func check(_ paths:Set<String>?=nil) {
        if reading {
            if let paths { changed.formUnion(paths) } else { fullPending=true }
            return
        }
        reading=true
        if paths == nil { desktop?.recover() }
        if provider == .ag && paths == nil {
            // A full summary read includes every root already queued.
            changed.removeAll()
            watch.attachDatabases()
        }
        reader.async { [weak self,log,provider,summaries,nextFallback] in
            guard self != nil else { return }
            if provider == .codex && paths == nil {
                // An FD may close between enumeration and inspection.
                let native=nativeRollouts() ?? nativeRollouts()
                let now=ProcessInfo.processInfo.systemUptime
                let fallback=native==nil && now>=nextFallback
                let opened=fallback ? openRollouts() : native
                let targets=log.recent().union(opened ?? [])
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if fallback { self.nextFallback=now+60 }
                    if opened != nil { self.watch.sync(targets) }
                    else { targets.forEach { self.watch.track($0) } }
                    self.readAfterAttach(opened)
                }
                return
            }
            let a=provider == .ag ? Activity(count:summaries.count(paths)) : log.read(paths ?? [])
            DispatchQueue.main.async { [weak self] in self?.deliver(a,full:paths==nil) }
        }
    }
    private func readAfterAttach(_ opened:Set<String>?) {
        reader.async { [weak self,log] in
            let a=log.reconcile(open:opened)
            DispatchQueue.main.async { [weak self] in self?.deliver(a,full:true) }
        }
    }
    private func deliver(_ a:Activity,full:Bool) {
        let busy=a.count.map { $0>0 } ?? working
        if full || working != busy {
            working=busy
            schedule()
        }
        if a.end != nil { desktop?.event() }
        receive(a)
        reading=false
        if fullPending {
            fullPending=false
            check()
        } else if !changed.isEmpty {
            let paths=changed
            changed.removeAll()
            check(paths)
        }
    }
    deinit { recovery?.invalidate() }
}
