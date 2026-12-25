import Foundation
import CoreServices

// FSEvents discovers files. A vnode source sees writes before the writer closes
// its descriptor. Deliver one batch for a burst of writes, not one read per byte.
final class Watch {
    private var stream: FSEventStreamRef?
    private var sources=[String:DispatchSourceFileSystemObject]()
    private var changed=Set<String>()
    private var scheduled=false
    private let provider:Provider
    private let receive:(Set<String>?) -> Void
    init(_ provider:Provider, receive:@escaping (Set<String>?)->Void) {
        self.provider=provider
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
            for path in paths where path.hasSuffix(".jsonl") {
                watcher.attach(path)
                watcher.queue(path)
            }
        },&ctx,[codexRoot] as CFArray,FSEventStreamEventId(kFSEventStreamEventIdSinceNow),0.2,FSEventStreamCreateFlags(flags))
        if let stream {
            FSEventStreamSetDispatchQueue(stream,.main)
            FSEventStreamStart(stream)
        }
    }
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

    init(_ provider:Provider, receive:@escaping (Activity)->Void) {
        self.provider=provider
        self.receive=receive
        watch=Watch(provider) { [weak self] in self?.check($0) }
        check()
    }
    private func schedule() {
        recovery?.invalidate()
        let timer=Timer(timeInterval:working ? 10:30,repeats:false) { [weak self] _ in self?.check() }
        timer.fireDate=Date(timeIntervalSinceNow:working ? 10:30)
        timer.tolerance=1
        RunLoop.main.add(timer,forMode:.common)
        recovery=timer
    }
    func check(_ paths:Set<String>?=nil) {
        if provider == .ag && paths == nil { watch.attachDatabases() }
        reader.async { [weak self,log,provider] in
            guard self != nil else { return }
            if provider == .codex && paths == nil {
                let opened=openRollouts()
                let targets=log.recent().union(opened ?? [])
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.watch.sync(targets)
                    self.readAfterAttach(opened)
                }
                return
            }
            let a=provider == .ag ? Activity(count:agCount()) : log.read(paths ?? [])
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
        let busy=(a.count ?? 0)>0
        if full || working != busy {
            working=busy
            schedule()
        }
        receive(a)
    }
    deinit { recovery?.invalidate() }
}
