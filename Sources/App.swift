import AppKit

extension Provider {
    var refreshInterval:TimeInterval { self == .ag ? 300:900 }
}

// Main-thread state. A monitor owns its observation interval and can be
// retained when switching between one provider and both.
final class ProviderActivity {
    var monitor:ActivityMonitor?
    var count:Int?
    var workingSince:Date?
    var outcome:ActivityEnd?
    var completion:Timer?
    var desktop=false
    var localActive:Bool { (count ?? 0)>0 }
    var active:Bool { localActive || desktop }
    var desktopOnly:Bool { desktop && !localActive }
    var visibleOutcome:ActivityEnd? { active ? nil:outcome }
    func stop() {
        monitor?.setDesktop(nil)
        monitor=nil
        desktop=false
        completion?.invalidate()
        completion=nil
        count=nil
        workingSince=nil
        outcome=nil
    }
}

final class App:NSObject,NSApplicationDelegate,NSPopoverDelegate {
    let prefs=UserDefaults.standard
    var barLayout = BarLayout(rawValue: UserDefaults.standard.string(forKey:"barLayout") ?? "") ?? .dual
    var style = ActivityStyle(rawValue: UserDefaults.standard.string(forKey:"activityStyle") ?? "") ?? .flow
    lazy var item=NSStatusBar.system.statusItem(withLength:barLayout.width(nil))
    let pop=NSPopover()
    let glass=NSGlassEffectView()
    private let motion = MotionView()
    // Detail navigation must never retarget the adaptive menu bar.
    var selected=Provider(rawValue:UserDefaults.standard.string(forKey:"provider") ?? "") ?? .codex
    var both=UserDefaults.standard.bool(forKey:"bothProviders")
    var inspecting=false
    var overview:Bool { both && !inspecting }
    var providers:[Provider] { both ? Provider.allCases:[selected] }
    private var focus:Provider?
    var barProvider:Provider { both ? (focus ?? selected):selected }
    var context:Provider { overview ? barProvider:selected }
    private let codex=ProviderActivity(),antigravity=ProviderActivity()
    func activity(_ p:Provider)->ProviderActivity { p == .codex ? codex:antigravity }
    var session:ProviderActivity { activity(context) }
    var cache=[Provider:QuotaCache]()
    var pending=Set<Provider>()
    var limits:[Limit] { cache[context]?.rows ?? [] }
    var busy:Bool { pending.contains(context) }
    var failed:Bool { cache[context]?.stale ?? false }
    var count:Int? { session.count }
    var active:Bool { session.active }
    var outcome:ActivityEnd? { session.visibleOutcome }
    var canAnimate:Bool { !asleep && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var moving:Bool { active && canAnimate }
    var deadlineTimer:Timer?
    var rendered:PopoverState?
    var shortcut:PopoverShortcut?
    var theme:PanelTheme { PanelTheme(rawValue:prefs.string(forKey:"theme") ?? "") ?? .automatic }
    var resetFormat:ResetFormat { ResetFormat(rawValue:prefs.string(forKey:"resetFormat") ?? "") ?? .relative }
    var smartKey:String { "smart."+context.rawValue }
    var smart:Bool { prefs.bool(forKey:smartKey) }
    private var previous=[Provider:String]()
    func chosen(for p:Provider)->Limit? {
        let rows=cache[p]?.rows ?? []
        if prefs.bool(forKey:"smart."+p.rawValue) { return constrained(rows,previous:previous[p]) }
        let pinned=prefs.string(forKey:"window."+p.rawValue)
        return rows.first { $0.key==pinned } ?? rows.first
    }
    func pair(for p:Provider)->OrbitPair { OrbitPair(cache[p]?.rows ?? [],selected:chosen(for:p)) }
    var chosen:Limit? { chosen(for:context) }
    var pair:OrbitPair { pair(for:context) }
    func freshness(_ p:Provider)->String {
        guard let cached=cache[p],cached.updated != .distantPast else { return "" }
        let date=cached.updated
        let stamp=date.formatted(date:Calendar.current.isDateInToday(date) ? .omitted:.abbreviated,time:.shortened)
        return (cached.stale ? "Cached · ":"Updated ")+stamp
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
        configure(selected,both:both)
        do { try LoginItem.reconcile(onError:loginError) }
        catch { loginError(error) }
        NotificationCenter.default.addObserver(self,selector:#selector(redraw),name:.NSSystemTimeZoneDidChange,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(clockChanged),name:.NSSystemClockDidChange,object:nil)
    }
    @objc func clockChanged() {
        deadlineTimer?.invalidate()
        for p in providers { activity(p).monitor?.check() }
        tick()
    }
    func scheduleDeadline() {
        let now=Date()
        var next:Date?
        for p in providers {
            let visible=pop.isShown && (overview || p==selected) && resetFormat == .relative
            if let wake=(cache[p] ?? QuotaCache()).nextWake(at:now,interval:p.refreshInterval,visible:visible,busy:pending.contains(p)) {
                next=min(next ?? wake,wake)
            }
        }
        if pop.isShown,overview,(glass.contentView as? Canvas)?.expanded==true {
            let minute=Date(timeIntervalSince1970:(floor(now.timeIntervalSince1970/60)+1)*60)
            next=min(next ?? minute,minute)
        }
        if pop.isShown,!overview,active,let start=session.workingSince {
            let elapsed=max(0,now.timeIntervalSince(start))
            let minute=start.addingTimeInterval((floor(elapsed/60)+1)*60)
            next=min(next ?? minute,minute)
        }
        if pop.isShown,!overview,let cached=cache[selected],!cached.stale,let row=pair.outer,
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
        inspecting=false
        glass.contentView=nil;rendered=nil;scheduleDeadline()
    }
    @objc func sleepNow() {
        asleep=true
        for p in Provider.allCases { activity(p).stop() }
        redraw()
    }
    @objc func wake() { asleep=false; startMonitoring(); tick() }
    func tick() {
        guard !asleep else { return }
        refreshIfNeeded()
        redraw()
    }
    func refreshIfNeeded() {
        let now=Date()
        for p in providers where (cache[p] ?? QuotaCache()).due(at:now,interval:p.refreshInterval) {
            refresh(p)
        }
    }
    func configure(_ p:Provider,both enabled:Bool) {
        selected=p
        both=enabled
        inspecting=false
        focus=p
        prefs.set(p.rawValue,forKey:"provider")
        prefs.set(both,forKey:"bothProviders")
        startMonitoring()
        tick()
    }
    private func startMonitoring() {
        guard !asleep else { return }
        for p in Provider.allCases {
            let state=activity(p)
            guard providers.contains(p) else { state.stop();continue }
            if state.monitor==nil {
                state.monitor=ActivityMonitor(p) { [weak self] a in self?.update(a,for:p) }
            }
        }
        configureDesktop()
    }
    var desktopEnabled:Bool { prefs.bool(forKey:"desktopAssist") }
    private func configureDesktop() {
        if desktopEnabled {
            codex.monitor?.setDesktop { [weak self] in self?.desktopChanged($0) }
        } else {
            codex.monitor?.setDesktop(nil)
            desktopChanged(false)
        }
    }
    func desktopChanged(_ active:Bool) {
        guard !asleep,providers.contains(.codex),codex.desktop != active else {return}
        codex.desktop=active
        if !codex.localActive { redraw() }
    }
    @objc func toggleDesktop() {
        let enable = !desktopEnabled
        if enable { _=DesktopAssist.trusted(prompt:true) }
        prefs.set(enable,forKey:"desktopAssist")
        configureDesktop()
    }
    func update(_ a:Activity,for p:Provider) {
        guard !asleep,providers.contains(p) else { return }
        let state=activity(p)
        var end:ActivityEnd?
        if a.count==0 { end=p == .ag ? (state.active ? .stopped:nil):a.end }
        var change = state.count != a.count || end != nil
        let prior=cache[p]?.updated ?? .distantPast
        if !a.limits.isEmpty && a.timestamp > prior && a.timestamp.timeIntervalSinceNow > -900 {
            change = change || cache[p]?.stale==true || cache[p]?.rows != a.limits ||
                floor(prior.timeIntervalSince1970/60) != floor(a.timestamp.timeIntervalSince1970/60) ||
                a.limits.contains(where:{ $0.expired })
            cache[p,default:QuotaCache()].receive(a.limits,started:a.timestamp)
            checkQuotaAlerts(p)
            if !change { scheduleDeadline() }
        }
        guard change else { return }
        if state.outcome != nil && a.count==0 && end==nil { redraw();return }
        if (a.count ?? 0)==0 { state.workingSince=nil }
        else if !state.localActive { state.workingSince=Date() }
        state.count=a.count
        state.outcome=end
        state.completion?.invalidate()
        state.completion=nil
        if let end {
            if end != .interrupted && prefs.bool(forKey:Notice.finished.key) {
                let message=p == .ag ? "Activity stopped" : (state.desktop ? "Local task completed":"Task completed")
                notify([message],for:p)
            }
            state.completion=Timer.scheduledTimer(withTimeInterval:5,repeats:false){ [weak self,weak state] _ in
                state?.outcome=nil;state?.completion=nil;self?.redraw()
            }
        }
        redraw()
    }
    private func checkQuotaAlerts(_ p:Provider) {
        notify(QuotaAlerts(prefs:prefs).messages(cache[p]?.rows ?? [],provider:p),for:p)
    }
    @objc func manualRefresh() {
        for p in (overview ? providers:[selected]) { refresh(p) }
        redraw()
    }
    private func refresh(_ p:Provider) {
        guard !asleep,pending.insert(p).inserted else { return }
        let started=Date()
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let rows=fetch(p)
            DispatchQueue.main.async { [weak self] in self?.received(rows,for:p,started:started) }
        }
    }
    func received(_ rows:[Limit],for p:Provider,started:Date) {
        pending.remove(p)
        cache[p,default:QuotaCache()].receive(rows,started:started)
        guard providers.contains(p),!asleep else { return }
        if !rows.isEmpty && cache[p]?.updated==started { checkQuotaAlerts(p) }
        redraw()
    }
    @objc func redraw() {
        // Latch the working provider through overlaps and idle periods.
        if both,!activity(barProvider).active,let working=providers.first(where:{activity($0).active}) {
            focus=working
        }
        var lines=[String]()
        for p in providers {
            let current=chosen(for:p)
            if prefs.bool(forKey:"smart."+p.rawValue) { previous[p]=current?.key }
            let state=activity(p),rows=cache[p]?.rows ?? []
            lines.append("Usagi · "+p.rawValue+(both && barProvider==p ? " · Menu bar":""))
            if rows.isEmpty { lines.append(pending.contains(p) ? "Reading quota…" : "Quota unavailable") }
            for row in rows {
                let mark = row.key==current?.key ? "• " : ""
                lines.append(mark+row.key+"   "+row.reading+"   "+row.resetText(.day))
            }
            if state.desktopOnly { lines.append("Desktop activity detected") }
            else if let count=state.count { lines.append(count==0 ? (state.outcome?.rawValue ?? "Idle") : "\(count) active session"+(count==1 ? "":"s")) }
            else { lines.append("Activity unavailable") }
            let stamp=freshness(p)
            if !stamp.isEmpty { lines.append(stamp) }
            if cache[p]?.stale==true { lines.append("Refresh failed") }
        }
        drawItem()
        let tip=lines.joined(separator:"\n")
        if item.button?.toolTip != tip { item.button?.toolTip=tip }
        let label=tip+(activity(barProvider).active ? " · Working":"")
        if label != lastLabel { item.button?.setAccessibilityLabel(label);lastLabel=label }
        if pop.isShown { layout() }
        scheduleDeadline()
    }
    private var lastLabel=""
    private var imageKey=""
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        if !pop.isShown,let button=item.button { clicked(button) }
        return true
    }
    func drawItem() {
        guard let b=item.button else { return }
        let dark=b.effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        let p=barProvider,state=activity(p)
        let active=state.active,outcome=state.visibleOutcome
        let windows=barLayout == .dual ? pair(for:p):nil
        let n = barLayout == .dual ? windows?.outer?.value : chosen(for:p)?.value
        let inner=windows?.inner?.value
        let width = barLayout.width(n,inner:inner)
        if item.length != width { item.length=width }
        // Aurora moves independently of the bitmap. Pausing motion or
        // starting a task with unchanged readings needs only a layer update.
        let hasBadge=active && style != .flow
        let key = "\(inner ?? -1)-\(barLayout)-\(style)-\(p)-\(n ?? -1)-\(hasBadge)-\(outcome?.rawValue ?? "")-\(dark)"
        if key != imageKey {
            imageKey=key
            b.image = statusImage(p,n,active,outcome,dark,barLayout,style,inner:inner)
            motion.frame=NSRect(x:(b.bounds.width-width)/2,y:(b.bounds.height-22)/2,width:width,height:22)
            motion.autoresizingMask=[.minXMargin,.maxXMargin,.minYMargin,.maxYMargin]
        }
        motion.update(active:active, moving:active && canAnimate, style:style, layout:barLayout, dark:dark)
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
            option.state=(!both && provider==selected) ? .on:.off
        }
        let option=menu.addItem(withTitle:"Both Providers",action:#selector(chooseBoth),keyEquivalent:"")
        option.target=self;option.state=both ? .on:.off
        menu.popUp(positioning:nil,at:NSPoint(x:0,y:sender.isFlipped ? sender.bounds.maxY:0),in:sender)
    }
    @objc func choose(_ sender:AnyObject) {
        let provider=Provider.allCases[sender.tag]
        if both || selected != provider { configure(provider,both:false) }
    }
    @objc func chooseBoth() {
        if both { inspecting=false;redraw() }
        else { configure(selected,both:true) }
    }
    @objc func pick(_ sender:NSMenuItem) {
        guard let provider=sender.representedObject as? Provider else { return }
        pin(sender.title,for:provider)
    }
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
        for (i,p) in Provider.allCases.enumerated() { add(p.rawValue,#selector(choose(_:)),!both && selected==p).tag=i }
        _=add("Both Providers",#selector(chooseBoth),both)
        if both { menu.addItem(.sectionHeader(title:context.rawValue)) }
        // Activity may switch the menu bar while the menu is tracking.
        add("Automatically Select Lowest Quota",#selector(toggleSmart(_:)),smart).representedObject=context
        if limits.count>1 {
            menu.addItem(.separator());menu.addItem(.sectionHeader(title:"Menu bar quota"))
            for r in limits { add(r.key,#selector(pick(_:)),chosen?.key==r.key).representedObject=context }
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
        if providers.contains(.codex) {
            let denied=desktopEnabled && !DesktopAssist.trusted()
            add(denied ? "Desktop Activity Assist · Needs Access":"Desktop Activity Assist",
                #selector(toggleDesktop),desktopEnabled).toolTip="Detect Working badges in Codex Desktop. Requires Accessibility access."
        }
        _=add("Toggle Usagi with ⌥⌘U",#selector(toggleShortcut),shortcut != nil)
        _=add("Launch at Login",#selector(login(_:)),LoginItem.state == .on)
        _=add("Quit Usagi",#selector(quit))
        menu.popUp(positioning:nil,at:NSPoint(x:0,y:sender.isFlipped ? sender.bounds.maxY:0),in:sender)
    }
    private func loginError(_ error:Error) { explain(error.localizedDescription) }
    @objc func login(_ sender:NSMenuItem) {
        do { try LoginItem.setEnabled(sender.state != .on,onError:loginError) }
        catch { loginError(error) }
    }
    @objc func quit() { NSApp.terminate(nil) }
}
