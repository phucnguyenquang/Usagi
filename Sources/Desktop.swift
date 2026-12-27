import AppKit
import ApplicationServices

// A visible Working badge is a hint, never a session ID or completion event.
// Keep AX calls on one utility queue. Only the observer and scheduling run on main.
final class DesktopReader {
    typealias Element=AXUIElement
    private let app:Element
    private let copy:(Element,String)->AnyObject?
    private var marker:Element?
    private var sidebar:Element?
    private var visited=0
    private var deadline=0.0

    convenience init(pid:pid_t) {
        let app=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.25)
        self.init(app:app) { node,name in
            var value:CFTypeRef?
            guard AXUIElementCopyAttributeValue(node,name as CFString,&value) == .success else {return nil}
            return value
        }
    }
    init(app:Element,copy:@escaping (Element,String)->AnyObject?) {
        self.app=app
        self.copy=copy
    }
    private func children(_ node:Element)->[Element] {
        copy(node,kAXChildrenAttribute) as? [Element] ?? []
    }
    private func hasClass(_ node:Element,_ name:String)->Bool {
        (copy(node,"AXDOMClassList") as? [String])?.contains(name)==true
    }
    private func working(_ node:Element)->Bool {
        copy(node,kAXTitleAttribute) as? String == "Working"
    }
    // Only look at status decorations in the sidebar. A missing selector or
    // unsupported Desktop layout simply leaves the local monitor in charge.
    private func find(_ node:Element,depth:Int,inside:Bool)->Element? {
        guard depth<40,visited<(inside ? 1200:160),ProcessInfo.processInfo.systemUptime<deadline,
              let role=copy(node,kAXRoleAttribute) as? String else { return nil }
        visited+=1
        switch role {
        case kAXButtonRole:
            guard inside,hasClass(node,"sidebar-item") else {return nil}
            for child in children(node) where copy(child,kAXRoleAttribute) as? String == kAXGroupRole {
                if working(child) {return child}
            }
            return nil
        case kAXGroupRole:
            if !inside,hasClass(node,"sidebar-navigation") {return node}
        case kAXWindowRole,kAXScrollAreaRole,"AXWebArea",kAXSplitGroupRole,kAXListRole: break
        default: return nil
        }
        for child in children(node) {
            if let hit=find(child,depth:depth+1,inside:inside) {return hit}
        }
        return nil
    }
    func read()->Bool {
        let now=ProcessInfo.processInfo.systemUptime
        // Desktop can return the application itself instead of its window
        // while in the background. Keep a still-readable badge across that gap.
        if let marker,working(marker) {return true}
        marker=nil
        visited=0
        deadline=now+0.45
        if let sidebar,!hasClass(sidebar,"sidebar-navigation") {self.sidebar=nil}
        if sidebar==nil {
            for window in copy(app,kAXWindowsAttribute) as? [Element] ?? [] {
                guard !CFEqual(window,app) else {continue}
                if let panel=find(window,depth:0,inside:false) {sidebar=panel;break}
            }
        }
        if let sidebar {marker=find(sidebar,depth:0,inside:true)}
        return marker != nil
    }
}

// Owned by the Codex monitor on main. Keep a single request pending across
// bursts. A missed event is reconciled by the monitor's existing recovery.
final class DesktopAssist {
    static let bundle="com.openai.codex"
    static func trusted(prompt:Bool=false)->Bool {
        var options=[kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:prompt as Any]
        #if compiler(>=6.4)
        if #available(macOS 27.3,*) {
            options[kAXTrustedCheckOptionTargetBundleIdentifier as String]=bundle
        }
        #endif
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    private let receive:(Bool)->Void
    private let queue=DispatchQueue(label:"Usagi.desktop",qos:.utility)
    private var process:NSRunningApplication?
    private var observer:AXObserver?
    private var reader:DesktopReader?
    private var scheduled=false
    private var reading=false
    private var pending=false
    private var nextEvent=0.0
    private var last=false
    private let workspace=NSWorkspace.shared.notificationCenter

    init(_ receive:@escaping (Bool)->Void) {
        self.receive=receive
        for name in [NSWorkspace.didLaunchApplicationNotification,NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            workspace.addObserver(self,selector:#selector(changed),name:name,object:nil)
        }
        recover()
    }
    @objc private func changed(_ notification:Notification) {
        guard let app=notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier==Self.bundle else {return}
        recover()
    }
    private func detach() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(observer),.commonModes)
        }
        observer=nil
        reader=nil
        process=nil
    }
    deinit { workspace.removeObserver(self);detach() }

    func recover() {
        let allowed=Self.trusted()
        if process?.isTerminated != false || !allowed {
            detach()
            publish(false)
            guard allowed,let target=NSRunningApplication.runningApplications(withBundleIdentifier:Self.bundle).first(where:{!$0.isTerminated}) else {return}
            process=target
            let pid=target.processIdentifier
            reader=DesktopReader(pid:pid)
            let root=AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(root,0.25)
            if AXObserverCreate(pid,{ _,_,_,context in
                guard let context else {return}
                Unmanaged<DesktopAssist>.fromOpaque(context).takeUnretainedValue().event()
            },&observer) == .success,let observer {
                for name in [kAXCreatedNotification,kAXUIElementDestroyedNotification,kAXWindowCreatedNotification] {
                    AXObserverAddNotification(observer,root,name as CFString,Unmanaged.passUnretained(self).toOpaque())
                }
                CFRunLoopAddSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(observer),.commonModes)
            }
        }
        check()
    }
    func event() {
        guard !scheduled else {return}
        scheduled=true
        let wait=max(0.08,nextEvent-ProcessInfo.processInfo.systemUptime)
        DispatchQueue.main.asyncAfter(deadline:.now()+wait) { [weak self] in
            self?.scheduled=false
            self?.check()
        }
    }
    private func check() {
        guard let reader else {return}
        if reading { pending=true;return }
        reading=true
        queue.async { [weak self] in
            let found=Self.trusted() && reader.read()
            DispatchQueue.main.async { [weak self] in
                guard let self else {return}
                self.reading=false
                if self.reader===reader,self.process?.isTerminated==false {
                    self.nextEvent=ProcessInfo.processInfo.systemUptime+(found ? 1:5)
                    self.publish(found)
                }
                if self.pending { self.pending=false;self.event() }
            }
        }
    }
    private func publish(_ active:Bool) {
        if active != last {last=active;receive(active)}
    }
}
