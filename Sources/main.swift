import AppKit
import ServiceManagement

final class App:NSObject,NSApplicationDelegate,NSPopoverDelegate {
    let prefs=UserDefaults.standard
    var barLayout = BarLayout(rawValue: UserDefaults.standard.string(forKey:"barLayout") ?? "") ?? .numeric
    var style = ActivityStyle(rawValue: UserDefaults.standard.string(forKey:"activityStyle") ?? "") ?? .flow
    lazy var item=NSStatusBar.system.statusItem(withLength:barLayout.width(nil))
    let pop=NSPopover()
    let glass=NSGlassEffectView()
    weak var pulse:PulseView?
    var selected=Provider(rawValue:UserDefaults.standard.string(forKey:"provider") ?? "") ?? .codex
    var watch:Watch?
    let reader=DispatchQueue(label:"Usagi.activity",qos:.utility)
    let log=CodexLog()
    var cache=[Provider:[Limit]]()
    var times=[Provider:Date]()
    var pending=Set<Provider>(), errors=Set<Provider>()
    var limits:[Limit] { cache[selected] ?? [] }
    var busy:Bool { pending.contains(selected) }
    var failed:Bool { errors.contains(selected) }
    var count:Int?
    var active:Bool { (count ?? 0)>0 }
    var done=false
    var animation:Timer?,minute:Timer?,completion:Timer?
    var interval:TimeInterval { selected == .ag ? 300:900 }
    var key:String { "window."+selected.rawValue }
    var chosen:Limit? { limits.first{$0.key==prefs.string(forKey:key)} ?? limits.first }
    var asleep=false
    func applicationDidFinishLaunching(_ notification:Notification) {
        guard let button=item.button else { return }
        button.target=self;button.action=#selector(clicked(_:))
        button.sendAction(on:[.leftMouseUp,.rightMouseUp])
        button.imagePosition = .imageOnly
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
        let timer=Timer(timeInterval:60,repeats:true){ [weak self] _ in self?.tick() }
        timer.tolerance=5;RunLoop.main.add(timer,forMode:.common);minute=timer
    }
    func popoverDidClose(_ notification: Notification) {
        glass.contentView=nil
    }
    @objc func sleepNow() { asleep=true;animation?.invalidate();animation=nil }
    @objc func wake() { asleep=false; tick();redraw() }
    func tick() {
        guard !asleep else { return }
        checkActivity(nil)
        refreshIfNeeded()
        if pop.isShown { layout() }
        drawItem()
    }
    func refreshIfNeeded() {
        let age=Date().timeIntervalSince(times[selected] ?? .distantPast)
        if age >= interval || (age>45 && limits.contains(where:{$0.expired})) { manualRefresh() }
    }
    func select(_ p:Provider) {
        selected=p;prefs.set(p.rawValue,forKey:"provider")
        count=nil;done=false;completion?.invalidate()
        watch=Watch(p){ [weak self] paths in self?.checkActivity(paths) }
        checkActivity(nil);refreshIfNeeded();redraw()
    }
    func checkActivity(_ paths:[String]?) {
        let provider=selected
        reader.async { [self] in
            let a:Activity
            if provider == .codex { a=log.read(paths ?? log.recent()) }
            else { a=Activity(count:agCount()) }
            DispatchQueue.main.async { [self] in
                guard provider==selected else { return }
                var change = count != a.count
                if !a.limits.isEmpty && a.timestamp > (times[provider] ?? .distantPast) && a.timestamp.timeIntervalSinceNow > -900 {
                    change = change || limits != a.limits || failed
                    cache[provider]=a.limits;times[provider]=a.timestamp;errors.remove(provider)
                }
                guard change else { return }
                let finished=active && a.count==0 && (provider == .ag || a.completed)
                count=a.count
                if active { done=false;completion?.invalidate() }
                if finished {
                    done=true;completion?.invalidate()
                    completion=Timer.scheduledTimer(withTimeInterval:5,repeats:false){ [weak self] _ in
                        self?.done=false;self?.redraw()
                    }
                }
                redraw()
            }
        }
    }
    @objc func manualRefresh() {
        guard !busy && !asleep else { return }
        let p=selected
        pending.insert(p);redraw()
        DispatchQueue.global(qos:.utility).async {
            let rows=fetch(p)
            DispatchQueue.main.async { [self] in
                pending.remove(p)
                if rows.isEmpty { errors.insert(p) }
                else { cache[p]=rows;errors.remove(p) }
                times[p]=Date()
                if selected==p { redraw() }
            }
        }
    }
    @objc func redraw() {
        let animate=active && !asleep && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animate && animation==nil {
            let timer=Timer(timeInterval:0.33,repeats:true){ [weak self] _ in self?.drawItem() }
            RunLoop.main.add(timer,forMode:.common);animation=timer
        } else if !animate { animation?.invalidate();animation=nil }
        drawItem()
        let reading = remaining.map { " · \($0)% remaining" } ?? " · Quota unavailable"
        let tip="Usagi · "+selected.rawValue+" · "+(chosen?.key ?? "")+reading+(failed ? " · Refresh failed":"")
        item.button?.toolTip=tip
        item.button?.setAccessibilityLabel(tip+(active ? " · Working":""))
        if pop.isShown { layout() }
    }
    private var frames=[Int:NSImage]()
    private var imageKey=""
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        if !pop.isShown,let button=item.button { clicked(button) }
        return true
    }
    var remaining: Int? { chosen?.expired == false && !failed ? chosen?.remaining : nil }
    func drawItem() {
        guard let b=item.button else { return }
        let frame = animation == nil ? 0 : Int(ProcessInfo.processInfo.systemUptime/0.33)%8
        let phase=Double(frame)/8
        let dark=b.effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        let n = remaining
        let width = barLayout.width(n)
        if item.length != width { item.length=width }
        let key = "\(barLayout)-\(style)-\(selected)-\(n ?? -1)-\(active)-\(done)-\(dark)"
        if imageKey != key { frames.removeAll(); imageKey=key }
        if frames[frame] == nil { frames[frame]=statusImage(selected,n,active,done,phase,dark,barLayout,style) }
        b.image=frames[frame]
        pulse?.phase=phase*4 * .pi;pulse?.needsDisplay=true
    }
    @objc func clicked(_ sender:NSStatusBarButton) {
        if pop.isShown { pop.performClose(nil);if NSApp.currentEvent?.type != .rightMouseUp { return } }
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control)==true {
            settings(sender);return
        }
        refreshIfNeeded();layout()
        pop.show(relativeTo:sender.bounds,of:sender,preferredEdge:.minY)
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

signal(SIGPIPE,SIG_IGN)
let application=NSApplication.shared
let delegate=App()
application.delegate=delegate
application.run()
