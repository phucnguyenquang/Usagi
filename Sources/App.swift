import AppKit
import ServiceManagement

final class App:NSObject,NSApplicationDelegate,NSPopoverDelegate {
    let prefs=UserDefaults.standard
    var barLayout = BarLayout(rawValue: UserDefaults.standard.string(forKey:"barLayout") ?? "") ?? .dual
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
    // Duration of the current contiguous activity observed by Usagi.
    var workingSince:Date?
    var active:Bool { (count ?? 0)>0 }
    var outcome:ActivityEnd?
    var moving: Bool { active && !asleep && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var deadlineTimer:Timer?,completion:Timer?
    var rendered:PopoverState?
    var interval:TimeInterval { selected == .ag ? 300:900 }
    var key:String { "window."+selected.rawValue }
    var shortcut:PopoverShortcut?
    var theme:PanelTheme { PanelTheme(rawValue:prefs.string(forKey:"theme") ?? "") ?? .automatic }
    var resetFormat:ResetFormat { ResetFormat(rawValue:prefs.string(forKey:"resetFormat") ?? "") ?? .relative }
    var smartKey:String { "smart."+selected.rawValue }
    var smart:Bool { prefs.bool(forKey:smartKey) }
    private var previous=[Provider:String]()
    var chosen:Limit? {
        if smart { return constrained(limits,previous:previous[selected]) }
        let pinned=prefs.string(forKey:key)
        return limits.first { $0.key==pinned } ?? limits.first
    }
    var pair:OrbitPair { OrbitPair(limits,selected:chosen) }
    var freshness:String {
        guard let cached=cache[selected],cached.updated != .distantPast else { return "" }
        let date=cached.updated
        let stamp=date.formatted(date:Calendar.current.isDateInToday(date) ? .omitted:.abbreviated,time:.shortened)
        return (failed ? "Cached · ":"Updated ")+stamp
    }
    var asleep=false
    func applicationDidFinishLaunching(_ notification:Notification) {
        guard let button=item.button else { return }
        button.target=self;button.action=#selector(clicked(_:))
        button.sendAction(on:[.leftMouseUp,.rightMouseUp])
        button.imagePosition = .imageOnly
        button.addSubview(motion)
        let vc=NSViewController()
        glass.cornerRadius=24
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
        if prefs.bool(forKey:"shortcut") && !enableShortcut() { prefs.set(false,forKey:"shortcut") }
        select(selected)
        NotificationCenter.default.addObserver(self,selector:#selector(redraw),name:.NSSystemTimeZoneDidChange,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(clockChanged),name:.NSSystemClockDidChange,object:nil)
    }
    @objc func clockChanged() {
        deadlineTimer?.invalidate()
        monitor?.check()
        tick()
    }
    func scheduleDeadline() {
        let now=Date()
        var next=cache[selected]?.nextWake(at:now,interval:interval,visible:pop.isShown && resetFormat == .relative,busy:busy)
        if pop.isShown,active,let start=workingSince {
            let elapsed=max(0,now.timeIntervalSince(start))
            let minute=start.addingTimeInterval((floor(elapsed/60)+1)*60)
            next=min(next ?? minute,minute)
        }
        if pop.isShown,let cached=cache[selected],!cached.stale,let row=pair.outer,
           let projection=cached.trends[row.key]?.projection,projection.time>now {
            // Retire a depletion estimate as soon as it passes. Only the
            // provider's own deadline can trigger a refresh.
            next=min(next ?? projection.time,projection.time)
        }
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
        count=nil;workingSince=nil;outcome=nil;completion?.invalidate()
        monitor=ActivityMonitor(selected) { [weak self] in self?.update($0) }
    }
    func update(_ a:Activity) {
        var end:ActivityEnd?
        if a.count==0 {
            end=selected == .ag ? (active ? .stopped:nil):a.end
        }
        var change = count != a.count || end != nil
        let prior=cache[selected]?.updated ?? .distantPast
        if !a.limits.isEmpty && a.timestamp > prior && a.timestamp.timeIntervalSinceNow > -900 {
            // Identical readings still move the fallback deadline. The freshness
            // label and tooltip only display the time to the nearest minute.
            change = change || failed || limits != a.limits ||
                floor(prior.timeIntervalSince1970/60) != floor(a.timestamp.timeIntervalSince1970/60) ||
                a.limits.contains(where:{ $0.expired })
            cache[selected,default:QuotaCache()].receive(a.limits,started:a.timestamp)
            checkQuotaAlerts()
            if !change { scheduleDeadline() }
        }
        guard change else { return }
        if outcome != nil && a.count==0 && end==nil { redraw();return }
        if (a.count ?? 0)==0 { workingSince=nil }
        else if !active { workingSince=Date() }
        count=a.count
        outcome=end
        completion?.invalidate()
        if let end {
            if end != .interrupted && prefs.bool(forKey:Notice.finished.key) {
                notify([selected == .ag ? "Activity stopped" : "Task completed"],for:selected)
            }
            completion=Timer.scheduledTimer(withTimeInterval:5,repeats:false){ [weak self] _ in
                self?.outcome=nil;self?.redraw()
            }
        }
        redraw()
    }
    private func checkQuotaAlerts() {
        notify(QuotaAlerts(prefs:prefs).messages(limits,provider:selected),for:selected)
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
                if selected==p {
                    if !rows.isEmpty && cache[p]?.updated==started { checkQuotaAlerts() }
                    redraw()
                }
            }
        }
    }
    @objc func redraw() {
        let current=chosen
        if smart { previous[selected]=current?.key }
        drawItem()
        var lines=["Usagi · "+selected.rawValue]
        if limits.isEmpty { lines.append(busy ? "Reading quota…" : "Quota unavailable") }
        for row in limits {
            let mark = row.key==current?.key ? "• " : ""
            lines.append(mark+row.key+"   "+row.reading+"   "+row.resetText(.day))
        }
        if let count { lines.append(count==0 ? (outcome?.rawValue ?? "Idle") : "\(count) active session"+(count==1 ? "":"s")) }
        else { lines.append("Activity unavailable") }
        let stamp=freshness
        if !stamp.isEmpty { lines.append(stamp) }
        if failed { lines.append("Refresh failed") }
        let tip=lines.joined(separator:"\n")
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
        let windows=barLayout == .dual ? pair:nil
        let n = barLayout == .dual ? windows?.outer?.value : remaining
        let inner=windows?.inner?.value
        let width = barLayout.width(n,inner:inner)
        if item.length != width { item.length=width }
        // Aurora moves independently of the bitmap. Pausing motion or
        // starting a task with unchanged readings needs only a layer update.
        let hasBadge=active && style != .flow
        let key = "\(inner ?? -1)-\(barLayout)-\(style)-\(selected)-\(n ?? -1)-\(hasBadge)-\(outcome?.rawValue ?? "")-\(dark)"
        if key != imageKey {
            imageKey=key
            b.image = statusImage(selected,n,active,outcome,dark,barLayout,style,inner:inner)
            motion.frame=NSRect(x:(b.bounds.width-width)/2,y:(b.bounds.height-22)/2,width:width,height:22)
            motion.autoresizingMask=[.minXMargin,.maxXMargin,.minYMargin,.maxYMargin]
        }
        motion.update(active:active, moving:moving, style:style, layout:barLayout, dark:dark)
    }
    @objc func clicked(_ sender:NSStatusBarButton) {
        if pop.isShown { pop.performClose(nil);if NSApp.currentEvent?.type != .rightMouseUp { return } }
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control)==true {
            settings(sender);return
        }
        showPopover(sender)
    }
    func showPopover(_ sender:NSStatusBarButton) {
        refreshIfNeeded();layout()
        pop.show(relativeTo:sender.bounds,of:sender,preferredEdge:.minY)
        scheduleDeadline()
    }
    @objc func providerMenu(_ sender:NSButton) {
        let menu=NSMenu()
        for (index,provider) in Provider.allCases.enumerated() {
            let option=menu.addItem(withTitle:provider.rawValue,action:#selector(choose(_:)),keyEquivalent:"")
            option.tag=index
            option.target=self
            option.state=provider==selected ? .on:.off
        }
        menu.popUp(positioning:nil,at:NSPoint(x:0,y:sender.isFlipped ? sender.bounds.maxY:0),in:sender)
    }
    @objc func choose(_ sender:AnyObject) {
        let provider=Provider.allCases[sender.tag]
        if selected != provider { select(provider) }
    }
    @objc func pick(_ sender:NSMenuItem) { pin(sender.title) }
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
        _=add("Automatically Select Lowest Quota",#selector(toggleSmart),smart)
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
        choices("Appearance",PanelTheme.allCases.map(\.rawValue),theme.rawValue,#selector(setTheme(_:)))
        choices("Reset Display",ResetFormat.allCases.map(\.rawValue),resetFormat.rawValue,#selector(setResetFormat(_:)))
        let notices=NSMenu(title:"Notifications")
        for n in Notice.allCases {
            let m=notices.addItem(withTitle:n.rawValue,action:#selector(toggleNotice(_:)),keyEquivalent:"")
            m.target=self
            m.state=prefs.bool(forKey:n.key) ? .on:.off
        }
        menu.addItem(withTitle:"Notifications",action:nil,keyEquivalent:"").submenu=notices
        _=add("Toggle Usagi with ⌥⌘U",#selector(toggleShortcut),shortcut != nil)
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
