import AppKit
import ServiceManagement

final class App:NSObject,NSApplicationDelegate,NSPopoverDelegate {
    let prefs=UserDefaults.standard
    var barLayout = BarLayout(rawValue: UserDefaults.standard.string(forKey:"barLayout") ?? "") ?? .numeric
    var style = ActivityStyle(rawValue: UserDefaults.standard.string(forKey:"activityStyle") ?? "") ?? .flow
    lazy var item=NSStatusBar.system.statusItem(withLength:barLayout.width(nil))
    let pop=NSPopover()
    let glass=NSGlassEffectView()
    private let motion = MotionView()
    var selected=Provider(rawValue:UserDefaults.standard.string(forKey:"provider") ?? "") ?? .codex
    var monitor:ActivityMonitor?
    var cache=[Provider:QuotaCache]()
    var pending=Set<Provider>()
    var limits:[Limit] { cache[selected]?.rows ?? [] }
    var busy:Bool { pending.contains(selected) }
    var failed:Bool { cache[selected]?.stale ?? false }
    var count:Int?
    var active:Bool { (count ?? 0)>0 }
    var done=false
    var moving: Bool { active && !asleep && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var deadlineTimer:Timer?,completion:Timer?
    var rendered:PopoverState?
    var interval:TimeInterval { selected == .ag ? 300:900 }
    var key:String { "window."+selected.rawValue }
    var chosen:Limit? { limits.first{$0.key==prefs.string(forKey:key)} ?? limits.first }
    var asleep=false
    func applicationDidFinishLaunching(_ notification:Notification) {
        guard let button=item.button else { return }
        button.target=self;button.action=#selector(clicked(_:))
        button.sendAction(on:[.leftMouseUp,.rightMouseUp])
        button.imagePosition = .imageOnly
        button.addSubview(motion)
        let vc=NSViewController()
        glass.cornerRadius=22;glass.appearance=NSAppearance(named:.darkAqua)
        vc.view=glass
        pop.contentViewController=vc;pop.behavior = .transient;pop.delegate=self;pop.appearance=glass.appearance
        let nc=NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification,NSWorkspace.screensDidSleepNotification] {
            nc.addObserver(self,selector:#selector(sleepNow),name:name,object:nil)
        }
        for name in [NSWorkspace.didWakeNotification,NSWorkspace.screensDidWakeNotification] {
            nc.addObserver(self,selector:#selector(wake),name:name,object:nil)
        }
        nc.addObserver(self,selector:#selector(redraw),name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(redraw),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        DistributedNotificationCenter.default().addObserver(self,selector:#selector(redraw),name:NSNotification.Name("AppleInterfaceThemeChangedNotification"),object:nil)
        select(selected)
        NotificationCenter.default.addObserver(self,selector:#selector(clockChanged),name:.NSSystemClockDidChange,object:nil)
    }
    @objc func clockChanged() {
        deadlineTimer?.invalidate()
        monitor?.check()
        tick()
    }
    func scheduleDeadline() {
        let now=Date()
        let next=cache[selected]?.nextWake(at:now,interval:interval,visible:pop.isShown,busy:busy)
        if deadlineTimer?.isValid==true,deadlineTimer?.fireDate==next,!asleep { return }
        deadlineTimer?.invalidate()
        deadlineTimer=nil
        guard !asleep,let next else { return }
        let timer=Timer(fire:max(next,now.addingTimeInterval(0.01)),interval:0,repeats:false) { [weak self] _ in
            self?.tick()
        }
        timer.tolerance=pop.isShown ? 0.2:1
        RunLoop.main.add(timer,forMode:.common)
        deadlineTimer=timer
    }
    func popoverDidClose(_ notification: Notification) {
        glass.contentView=nil;rendered=nil;scheduleDeadline()
    }
    @objc func sleepNow() { asleep=true;monitor=nil;redraw() }
    @objc func wake() { asleep=false; if monitor==nil { startMonitoring() }; tick() }
    func tick() {
        guard !asleep else { return }
        refreshIfNeeded()
        redraw()
    }
    func refreshIfNeeded() {
        if (cache[selected] ?? QuotaCache()).due(at:Date(),interval:interval) { manualRefresh() }
    }
    func select(_ p:Provider) {
        selected=p;prefs.set(p.rawValue,forKey:"provider")
        startMonitoring()
        refreshIfNeeded();redraw()
    }
    func startMonitoring() {
        count=nil;done=false;completion?.invalidate()
        monitor=ActivityMonitor(selected) { [weak self] in self?.update($0) }
    }
    func update(_ a:Activity) {
        let finished = a.count==0 && (selected == .ag ? active : a.completed)
        var change = count != a.count || finished
        if !a.limits.isEmpty && a.timestamp > (cache[selected]?.updated ?? .distantPast) && a.timestamp.timeIntervalSinceNow > -900 {
            change = change || limits != a.limits || failed
            cache[selected,default:QuotaCache()].receive(a.limits,started:a.timestamp)
            if !change { scheduleDeadline() }
        }
        guard change else { return }
        if done && a.count==0 && !finished { redraw();return }
        count=a.count
        done=finished
        completion?.invalidate()
        if finished {
            completion=Timer.scheduledTimer(withTimeInterval:5,repeats:false){ [weak self] _ in
                self?.done=false;self?.redraw()
            }
        }
        redraw()
    }
    @objc func manualRefresh() {
        guard !busy && !asleep else { return }
        let p=selected, started=Date()
        pending.insert(p);redraw()
        DispatchQueue.global(qos:.utility).async {
            let rows=fetch(p)
            DispatchQueue.main.async { [self] in
                pending.remove(p)
                cache[p,default:QuotaCache()].receive(rows,started:started)
                if selected==p { redraw() }
            }
        }
    }
    @objc func redraw() {
        drawItem()
        let reading = remaining.map { " · \($0)% remaining" } ?? " · Quota unavailable"
        let tip="Usagi · "+selected.rawValue+" · "+(chosen?.key ?? "")+reading+(failed ? " · Cached · Refresh failed":"")
        if item.button?.toolTip != tip { item.button?.toolTip=tip }
        let label=tip+(active ? " · Working":"")
        if label != lastLabel { item.button?.setAccessibilityLabel(label);lastLabel=label }
        scheduleDeadline()
        if pop.isShown { layout() }
    }
    private var lastLabel=""
    private var imageKey=""
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        if !pop.isShown,let button=item.button { clicked(button) }
        return true
    }
    var remaining: Int? { chosen?.expired == false ? chosen?.remaining : nil }
    func drawItem() {
        guard let b=item.button else { return }
        let dark=b.effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        let n = remaining
        let width = barLayout.width(n)
        if item.length != width { item.length=width }
        let key = "\(barLayout)-\(style)-\(selected)-\(n ?? -1)-\(active)-\(done)-\(dark)-\(moving)"
        guard key != imageKey else { return }
        imageKey=key
        b.image = statusImage(selected,n,active,done,dark,barLayout,style)
        motion.frame=NSRect(x:(b.bounds.width-width)/2,y:(b.bounds.height-22)/2,width:width,height:22)
        motion.autoresizingMask=[.minXMargin,.maxXMargin,.minYMargin,.maxYMargin]
        motion.update(active:active, moving:moving, style:style, layout:barLayout, dark:dark)
    }
    @objc func clicked(_ sender:NSStatusBarButton) {
        if pop.isShown { pop.performClose(nil);if NSApp.currentEvent?.type != .rightMouseUp { return } }
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control)==true {
            settings(sender);return
        }
        refreshIfNeeded();layout()
        pop.show(relativeTo:sender.bounds,of:sender,preferredEdge:.minY)
        scheduleDeadline()
    }
    @objc func choose(_ sender:AnyObject) { select(Provider.allCases[sender.tag]) }
    @objc func pick(_ sender:NSMenuItem) { prefs.set(sender.title,forKey:key);redraw() }
    @objc func changeLayout(_ sender:NSMenuItem) {
        guard let choice=BarLayout(rawValue:sender.title) else { return }
        barLayout=choice
        prefs.set(choice.rawValue,forKey:"barLayout")
        redraw()
    }
    @objc func changeStyle(_ sender:NSMenuItem) {
        guard let choice=ActivityStyle(rawValue:sender.title) else { return }
        style=choice
        prefs.set(choice.rawValue,forKey:"activityStyle")
        redraw()
    }
    @objc func settings(_ sender:NSView) {
        let menu=NSMenu()
        func add(_ title:String,_ action:Selector,_ checked:Bool=false)->NSMenuItem {
            let m=menu.addItem(withTitle:title,action:action,keyEquivalent:"")
            m.target=self;m.state=checked ? .on:.off;return m
        }
        for (i,p) in Provider.allCases.enumerated() { add(p.rawValue,#selector(choose(_:)),selected==p).tag=i }
        if limits.count>1 {
            menu.addItem(.separator());menu.addItem(.sectionHeader(title:"Menu bar quota"))
            for r in limits { _=add(r.key,#selector(pick(_:)),chosen?.key==r.key) }
        }
        menu.addItem(.separator())
        func choices(_ title:String, _ values:[String], _ current:String, _ action:Selector) {
            let submenu=NSMenu(title:title)
            for value in values {
                let option=submenu.addItem(withTitle:value,action:action,keyEquivalent:"")
                option.target=self
                option.state = value == current ? .on : .off
            }
            menu.addItem(withTitle:title,action:nil,keyEquivalent:"").submenu=submenu
        }
        choices("Menu Bar Layout", BarLayout.allCases.map(\.rawValue), barLayout.rawValue, #selector(changeLayout(_:)))
        choices("Activity Style", ActivityStyle.allCases.map(\.rawValue), style.rawValue, #selector(changeStyle(_:)))
        menu.addItem(.separator())
        _=add("Launch at Login",#selector(login),SMAppService.mainApp.status == .enabled)
        _=add("Quit Usagi",#selector(quit))
        menu.popUp(positioning:nil,at:NSPoint(x:0,y:sender.isFlipped ? sender.bounds.maxY:0),in:sender)
    }
    @objc func login() {
        let service=SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() }
            else if service.status != .requiresApproval { try service.register() }
            if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch {
            let alert=NSAlert(error:error);alert.runModal()
        }
    }
    @objc func quit() { NSApp.terminate(nil) }
}
