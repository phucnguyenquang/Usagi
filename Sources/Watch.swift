import Foundation
import CoreServices

// FSEvents coalesces bursts, including database WAL updates. Avoid watching -shm reads.
final class Watch {
    private var stream: FSEventStreamRef?
    let receive: ([String]) -> Void
    init(_ provider:Provider, receive:@escaping ([String])->Void) {
        self.receive = receive
        var ctx = FSEventStreamContext(version:0,info:Unmanaged.passUnretained(self).toOpaque(),retain:nil,release:nil,copyDescription:nil)
        let roots = provider == .codex ? [codexRoot] : agRoots
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagIgnoreSelf
        stream = FSEventStreamCreate(nil,{ _,info,_,raw,_,_ in
            guard let info else { return }
            let paths = Unmanaged<NSArray>.fromOpaque(raw).takeUnretainedValue() as? [String] ?? []
            let useful = paths.filter { $0.hasSuffix(".jsonl") || $0.hasSuffix("/conversation_summaries.db") || $0.hasSuffix("/conversation_summaries.db-wal") }
            if !useful.isEmpty { Unmanaged<Watch>.fromOpaque(info).takeUnretainedValue().receive(useful) }
        },&ctx,roots as CFArray,FSEventStreamEventId(kFSEventStreamEventIdSinceNow),0.4,FSEventStreamCreateFlags(flags))
        if let stream {
            FSEventStreamSetDispatchQueue(stream,.main)
            FSEventStreamStart(stream)
        }
    }
    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
