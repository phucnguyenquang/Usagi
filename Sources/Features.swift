import AppKit
import Carbon.HIToolbox
import UserNotifications

enum PanelTheme:String,CaseIterable { case automatic="Automatic", light="Light", dark="Dark" }
enum ResetFormat:String,CaseIterable { case relative="Countdown", time="Time", day="Day and Time" }

extension Limit {
    var value:Int? { expired ? nil : remaining }
    var reading:String { value.map { "\($0)%" } ?? "—" }
    func resetText(_ format:ResetFormat)->String {
        guard let reset else { return "Reset unknown" }
        guard !expired else { return "Updating…" }
        switch format {
        case .relative: return countdown
        case .time: return "Resets at "+reset.formatted(date:.omitted,time:.shortened)
        case .day: return "Resets "+reset.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        }
    }
}

// Preserve provider grouping and the meaning of the two ring positions even
// when one of the two standard windows is temporarily missing.
struct OrbitPair {
    let outer:Limit?
    let inner:Limit?
    var rows:[Limit] { [outer,inner].compactMap { $0 } }
    init(_ limits:[Limit],selected:Limit?) {
        let group=limits.filter { $0.group==selected?.group }
        let short=group.first { $0.window=="5-hour" }
        let week=group.first { $0.window=="Weekly" }
        if selected?.window=="5-hour" || selected?.window=="Weekly" {
            outer=short ?? group.first { $0.window != "Weekly" }
            inner=week
        } else {
            outer=selected
            inner=week ?? group.first { $0.key != selected?.key }
        }
    }
}

func constrained(_ limits:[Limit],previous:String?)->Limit? {
    let live=limits.filter { !$0.expired }
    guard let low=live.min(by:{ $0.remaining<$1.remaining }) else { return limits.first }
    // Keep near-ties stable, except when the lower reading crosses a warning.
    if let current=live.first(where:{ $0.key==previous }),
       current.remaining-low.remaining<=1,
       ![0,5,10,20].contains(where:{ low.remaining <= $0 && current.remaining > $0 }) {
        return current
    }
    return low
}

enum Notice:String,CaseIterable {
    case twenty="20% remaining", ten="10% remaining", five="5% remaining"
    case reset="Quota reset", finished="Activity finished"
    var key:String { "notice."+rawValue }
}

struct QuotaAlerts {
    let prefs:UserDefaults
    func messages(_ rows:[Limit],provider:Provider,now:Date=Date())->[String] {
        let enabled=Notice.allCases.filter { $0 != .finished && prefs.bool(forKey:$0.key) }
        guard !enabled.isEmpty else { return [] }
        var result=[String]()
        for row in rows {
            guard let end=row.reset,end>now else { continue }
            let key="cycle."+provider.rawValue+"."+row.key
            let last=prefs.dictionary(forKey:key)
            let old=last?["end"] as? Date
            let renewed=old.map { $0<=now } ?? false
            if renewed && enabled.contains(.reset) { result.append("\(row.key) reset · \(row.remaining)% remaining") }
            var fired=renewed ? 101 : last?["lowest"] as? Int ?? 101
            for (level,notice) in [(5,Notice.five),(10,.ten),(20,.twenty)]
                where enabled.contains(notice) && row.remaining<=level && level<fired {
                result.append("\(row.key) · \(row.remaining)% remaining")
                fired=level
                break
            }
            if old != end || last?["lowest"] as? Int != fired {
                prefs.set(["end":end,"lowest":fired],forKey:key)
            }
        }
        return result
    }
}

// Register only this chord. No event tap or keyboard monitoring permission.
final class PopoverShortcut {
    private var key:EventHotKeyRef?
    private var handler:EventHandlerRef?
    private let invoke:()->Void
    init(_ invoke:@escaping ()->Void) { self.invoke=invoke }
    func enable()->Bool {
        let signature:UInt32=0x55534147
        var type=EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        guard InstallEventHandler(GetApplicationEventTarget(), { _,event,context in
            var id=EventHotKeyID()
            guard let context,GetEventParameter(event,EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),nil,MemoryLayout<EventHotKeyID>.size,nil,&id)==noErr,
                id.signature==0x55534147,id.id==1 else { return OSStatus(eventNotHandledErr) }
            Unmanaged<PopoverShortcut>.fromOpaque(context).takeUnretainedValue().invoke()
            return noErr
        },1,&type,Unmanaged.passUnretained(self).toOpaque(),&handler)==noErr else { return false }
        return RegisterEventHotKey(UInt32(kVK_ANSI_U),UInt32(cmdKey|optionKey),
            EventHotKeyID(signature:signature,id:1),GetApplicationEventTarget(),0,&key)==noErr
    }
    deinit {
        if let key { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
    }
}

extension App {
    func notify(_ messages:[String],for provider:Provider) {
        guard !messages.isEmpty,Bundle.main.bundleIdentifier=="local.phuc.Usagi" else { return }
        let content=UNMutableNotificationContent()
        content.title="Usagi · "+provider.rawValue
        content.body=messages.joined(separator:"\n")
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:UUID().uuidString,content:content,trigger:nil))
    }
    @objc func toggleNotice(_ sender:NSMenuItem) {
        guard let setting=Notice(rawValue:sender.title) else { return }
        if prefs.bool(forKey:setting.key) { prefs.set(false,forKey:setting.key);return }
        UNUserNotificationCenter.current().requestAuthorization(options:[.alert]) { [weak self] allowed,_ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.prefs.set(allowed,forKey:setting.key)
                if !allowed { self.explain("Allow notifications for Usagi in System Settings to enable this alert.") }
            }
        }
    }
    func explain(_ message:String) {
        let alert=NSAlert()
        alert.messageText=message
        alert.runModal()
    }
    func enableShortcut()->Bool {
        let binding=PopoverShortcut { [weak self] in
            guard let self,let button=self.item.button else { return }
            if self.pop.isShown { self.pop.performClose(nil) } else { self.showPopover(button) }
        }
        guard binding.enable() else { return false }
        shortcut=binding
        return true
    }
    @objc func toggleShortcut() {
        if shortcut != nil { shortcut=nil }
        else if !enableShortcut() { explain("Couldn’t register ⌥⌘U. Check for a conflicting shortcut.") }
        prefs.set(shortcut != nil,forKey:"shortcut")
    }
    @objc func toggleSmart(_ sender:NSMenuItem) {
        guard let provider=sender.representedObject as? Provider else { return }
        prefs.set(sender.state != .on,forKey:"smart."+provider.rawValue)
        redraw()
    }
    func pin(_ name:String,for provider:Provider) {
        prefs.set(false,forKey:"smart."+provider.rawValue)
        prefs.set(name,forKey:"window."+provider.rawValue)
        redraw()
    }
    @objc func setTheme(_ sender:NSMenuItem) {
        prefs.set(sender.title,forKey:"theme")
        redraw()
    }
    @objc func setResetFormat(_ sender:NSMenuItem) {
        prefs.set(sender.title,forKey:"resetFormat")
        redraw()
    }
}
