import AppKit

let orange = NSColor(srgbRed:1,green:138/255,blue:61/255,alpha:1)
let apricot = NSColor(srgbRed:1,green:179/255,blue:107/255,alpha:1)
private let amber = NSColor(srgbRed:1,green:208/255,blue:154/255,alpha:1)
private let coral = NSColor(srgbRed:1,green:98/255,blue:89/255,alpha:1)
func weeklyInk(_ dark:Bool)->NSColor { dark ? amber:NSColor(srgbRed:0.45,green:0.29,blue:0.25,alpha:1) }
func warning(_ n:Int,dark:Bool)->NSColor {
    if dark { return n<10 ? coral:.systemYellow }
    return n<10 ? NSColor(srgbRed:0.69,green:0.08,blue:0.06,alpha:1):NSColor(srgbRed:0.53,green:0.29,blue:0,alpha:1)
}
func pill(_ rect:NSRect,_ color:NSColor) {
    color.setFill()
    NSBezierPath(roundedRect:rect,xRadius:min(rect.width,rect.height)/2,yRadius:min(rect.width,rect.height)/2).fill()
}
struct PopoverState:Equatable {
    let provider:Provider,pair:[String],keys:[String],active:Bool,known:Bool, dark:Bool, format:ResetFormat
    let inspecting:Bool,hasInsight:Bool
    let outcome:ActivityEnd?,busy:Bool,failed:Bool,moving:Bool,style:ActivityStyle,opaque:Bool
}
func lowerQuota(_ value:Int?,than other:Int?)->Bool {
    guard let value,let other else { return false }
    return value<other
}

func readingInk(_ value:Int?,emphasized:Bool,dark:Bool,ink:NSColor)->NSColor {
    if let value,value<20 { return warning(value,dark:dark) }
    if emphasized { return dark ? apricot:NSColor(srgbRed:0.62,green:0.23,blue:0,alpha:1) }
    return ink
}

extension Limit {
    func haloReset(_ format:ResetFormat)->(String,String) {
        guard let reset else { return ("Reset","Unknown") }
        guard !expired else { return ("","Updating…") }
        switch format {
        case .relative: return ("Resets in",remainingTime)
        case .time: return ("Resets at",reset.formatted(date:.omitted,time:.shortened))
        case .day: return (reset.formatted(.dateTime.weekday(.abbreviated)),reset.formatted(date:.omitted,time:.shortened))
        }
    }
}

// Only the visible gauge tracks the pointer. Its two accessible number
// buttons also handle keyboard navigation, pinning and exact reset times.
final class RingTargets:NSView {
    var buttons=[Int:GlassButton]()
    private var current:Int?
    private var pressed:Int?
    override init(frame:NSRect) {
        super.init(frame:frame)
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.inVisibleRect,.activeAlways,.mouseEnteredAndExited,.mouseMoved],owner:self))
    }
    required init?(coder:NSCoder) { nil }
    func track(_ point:NSPoint) {
        let radius=hypot(point.x-bounds.midX,point.y-bounds.midY)
        let slot:Int? = (38...69).contains(radius) ? (radius<53.5 ? 1:0):nil
        guard slot != current else { return }
        if let current { buttons[current]?.setHover(false) }
        current=slot
        if let slot { buttons[slot]?.setHover(true) }
    }
    override func mouseEntered(with event:NSEvent) { mouseMoved(with:event) }
    override func mouseMoved(with event:NSEvent) { track(convert(event.locationInWindow,from:nil)) }
    override func mouseExited(with event:NSEvent) { track(.zero) }
    override func mouseDown(with event:NSEvent) {
        track(convert(event.locationInWindow,from:nil))
        pressed=current
    }
    override func mouseUp(with event:NSEvent) {
        track(convert(event.locationInWindow,from:nil))
        if let current,current==pressed { buttons[current]?.performClick(nil) }
        pressed=nil
    }
}

final class GlassButton:NSButton {
    var hoverColor=NSColor.white.withAlphaComponent(0.09)
    var onHover:((Bool)->Void)?
    private(set) var over=false
    func setHover(_ value:Bool) {
        guard value != over else { return }
        over=value
        layer?.backgroundColor=value ? hoverColor.cgColor:nil
        onHover?(value)
    }
    private var hover:NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hover { removeTrackingArea(hover) }
        let area=NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self)
        addTrackingArea(area)
        hover=area
    }
    override func highlight(_ flag:Bool) {
        super.highlight(flag)
        alphaValue=flag ? 0.65:1
    }
    override func mouseEntered(with event:NSEvent) { setHover(true) }
    override func mouseExited(with event:NSEvent) { setHover(false) }
}

class Canvas:NSView {
    // Bind values to the current layout. Closures capture controls, never the canvas.
    var readings=[Int:(Limit,Bool)->Void]()
    var expanded=false
    var showInsight:((QuotaInsight,Bool)->Void)?
    var sessionLabel:NSTextField?
    var stamp:NSTextField?
    var refresh:NSButton?
    var spinner:NSProgressIndicator?
    func refreshing(_ busy:Bool) {
        guard let refresh,refresh.isHidden != busy else { return }
        refresh.isHidden=busy
        if busy {
            let progress=NSProgressIndicator(frame:NSRect(x:refresh.frame.midX-8,y:17,width:16,height:16))
            progress.style = .spinning
            progress.controlSize = .small
            addSubview(progress)
            progress.startAnimation(nil)
            spinner=progress
        } else {
            spinner?.stopAnimation(nil)
            spinner?.removeFromSuperview()
            spinner=nil
        }
    }
    var dark=false
    var ink:NSColor { dark ? .white:NSColor(white:0.1,alpha:1) }
    var accent:NSColor { dark ? apricot:NSColor(srgbRed:0.62,green:0.23,blue:0,alpha:1) }
    func update(_ limits:[Limit],count:Int?,emphasis:String?,workingSince:Date?) {
        for (index,update) in readings { update(limits[index],limits[index].key==emphasis) }
        if let count,let field=sessionLabel {
            if count>0,let start=workingSince {
                let minutes=max(0,Int(-start.timeIntervalSinceNow/60))
                let time=minutes==0 ? "<1 min":minutes<60 ? "\(minutes) min":"\(minutes/60)h \(minutes%60)m"
                updateText(field,"\(count) session"+(count==1 ? "":"s")+" · "+time,right:302,width:200)
                field.toolTip="Time since Usagi observed continuous activity"
            } else {
                let text=count==0 ? "No active sessions":"\(count) active session"+(count==1 ? "":"s")
                updateText(field,text,right:302)
            }
        }
    }
    @discardableResult func centered(_ text:String,_ x:CGFloat,_ y:CGFloat,_ size:CGFloat,_ color:NSColor,_ weight:NSFont.Weight = .regular)->NSTextField {
        let field=label(text,x,y,size,color,weight,maxWidth:82)
        field.frame.origin.x=x-41
        field.frame.size.width=82
        field.alignment = .center
        field.usesSingleLineMode=true
        field.lineBreakMode = .byTruncatingTail
        return field
    }
    func field(_ x:CGFloat,_ y:CGFloat,_ size:CGFloat,_ color:NSColor,_ weight:NSFont.Weight = .regular)->NSTextField {
        return label(" ",x,y,size,color,weight)
    }
    override var isFlipped:Bool { true }
    @discardableResult func label(_ text:String,_ x:CGFloat,_ y:CGFloat,_ size:CGFloat=13,_ color:NSColor = .labelColor,_ weight:NSFont.Weight = .regular,maxWidth:CGFloat=280) -> NSTextField {
        let l = NSTextField(labelWithString:text)
        l.font = size>=30 ? .monospacedDigitSystemFont(ofSize:size,weight:weight):.systemFont(ofSize:size,weight:weight)
        l.textColor = color == .secondaryLabelColor ? ink.withAlphaComponent(0.80) : color == .labelColor ? ink:color; l.sizeToFit()
        if l.frame.width>maxWidth {
            l.frame.size.width=maxWidth
            l.lineBreakMode = .byTruncatingTail
            l.toolTip=text
        }
        l.frame.origin = NSPoint(x:x,y:y-l.frame.height/2)
        addSubview(l)
        return l
    }
    @discardableResult func shape(_ frame:NSRect,_ color:NSColor,_ radius:CGFloat)->NSView {
        let v = NSView(frame:frame)
        v.wantsLayer=true;v.layer?.backgroundColor=color.cgColor;v.layer?.cornerRadius=radius
        addSubview(v)
        return v
    }
    func button(_ rect:NSRect,_ title:String,_ image:NSImage?,_ target:AnyObject,_ action:Selector,_ tip:String) -> GlassButton {
        let b = GlassButton(title:title,target:target,action:action)
        b.wantsLayer=true
        b.layer?.cornerRadius=min(15,rect.height/2)
        b.focusRingType = .exterior
        b.frame=rect;b.isBordered=false;b.toolTip=tip;b.setAccessibilityLabel(tip)
        b.font = .systemFont(ofSize:12.5,weight:.medium)
        if let image { b.contentTintColor = ink.withAlphaComponent(0.88);b.image=image;b.imagePosition=title.isEmpty ? .imageOnly : .imageLeading }
        addSubview(b)
        return b
    }
}


func updateText(_ field:NSTextField,_ text:String,right:CGFloat?=nil,width:CGFloat=280) {
    guard field.stringValue != text else { return }
    field.stringValue=text
    field.sizeToFit()
    field.toolTip=field.frame.width>width ? text:nil
    field.lineBreakMode = .byTruncatingTail
    field.frame.size.width=min(width,field.frame.width)
    if let right { field.frame.origin.x=right-field.frame.width }
}

// Paths are in the flipped canvas. The rotating trail stays on its own layer.
final class QuotaRing {
    let fill=CAShapeLayer()
    private let track=CAShapeLayer()
    private let base:NSColor
    private var last:Int?
    init(_ canvas:Canvas,center:CGPoint,radius:CGFloat,tint:NSColor,width:CGFloat=7.5) {
        base=canvas.ink.withAlphaComponent(0.15)
        let path=CGMutablePath()
        path.addArc(center:center,radius:radius,startAngle: -.pi/2,endAngle:1.5 * .pi,clockwise:false)
        for layer in [track,fill] {
            layer.path=path
            layer.fillColor=nil
            layer.lineCap = .round
            layer.lineWidth=width
            canvas.layer?.addSublayer(layer)
        }
        track.strokeColor=base.cgColor
        track.lineDashPattern=[3,13]
        fill.strokeColor=tint.cgColor
        fill.strokeEnd=0
    }
    func set(_ value:Int?) {
        guard last != value else { return }
        let next=CGFloat(value ?? 0)/100
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.lineDashPattern=value==nil ? [3,13]:nil
        track.strokeColor=(value==0 ? coral:base).cgColor
        if last != nil && value != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let change=CABasicAnimation(keyPath:"strokeEnd")
            change.fromValue=fill.presentation()?.strokeEnd ?? fill.strokeEnd
            change.toValue=next
            change.duration=0.35
            change.timingFunction=CAMediaTimingFunction(name:.easeOut)
            fill.add(change,forKey:"quota")
        } else { fill.removeAnimation(forKey:"quota") }
        fill.strokeEnd=next
        last=value
        CATransaction.commit()
    }
}

extension App {
    @objc func chooseRow(_ sender:NSButton) {
        if let name=sender.identifier?.rawValue { pin(name,for:selected) }
    }

    func prepare(_ v:Canvas,dark:Bool,opaque:Bool) {
        glass.appearance=NSAppearance(named:dark ? .darkAqua:.aqua)
        pop.appearance=glass.appearance
        glass.style=opaque ? .regular:.clear
        v.dark=dark
        v.wantsLayer=true
        v.layer?.cornerRadius=24
        v.layer?.cornerCurve = .continuous
        v.layer?.backgroundColor=NSColor(white:dark ? 0.11:0.99,alpha:opaque ? 1:(dark ? 0.55:0.66)).cgColor
        v.layer?.borderWidth=0.5
        v.layer?.borderColor=NSColor.white.withAlphaComponent(dark ? 0.26:0.85).cgColor
        let right=v.bounds.width
        if both && inspecting {
            _=v.button(NSRect(x:10,y:9,width:32,height:32),"",NSImage(systemSymbolName:"chevron.left",accessibilityDescription:nil),self,#selector(chooseBoth),"Back to both providers")
        } else {
            let icon=NSImageView(frame:NSRect(x:14,y:10,width:30,height:30))
            icon.image=NSApp.applicationIconImage
            v.addSubview(icon)
        }
        let title=overview ? "Providers":selected.rawValue
        let width:CGFloat=overview ? 105:selected == .codex ? 74:117
        let picker=v.button(NSRect(x:44,y:8,width:width,height:34),title,
            NSImage(systemSymbolName:"chevron.down",accessibilityDescription:nil),
            self,#selector(providerMenu(_:)),"Switch monitoring mode · "+title)
        picker.font = .systemFont(ofSize:16,weight:.semibold)
        picker.imagePosition = .imageTrailing
        picker.symbolConfiguration = .init(pointSize:10,weight:.semibold)
        picker.attributedTitle=NSAttributedString(string:title+" ",attributes:[.font:picker.font!,.foregroundColor:v.ink])
        if !overview { v.stamp=v.field(52+width,26,11.5,.secondaryLabelColor) }
        v.refresh=v.button(NSRect(x:right-78,y:10,width:30,height:30),"",NSImage(systemSymbolName:"arrow.clockwise",accessibilityDescription:nil),self,#selector(manualRefresh),overview ? "Refresh both providers":"Refresh quota")
        _=v.button(NSRect(x:right-44,y:10,width:30,height:30),"",NSImage(systemSymbolName:"gearshape",accessibilityDescription:nil),self,#selector(settings(_:)),"Settings")
        v.shape(NSRect(x:17,y:49,width:right-34,height:0.6),v.ink.withAlphaComponent(0.16),0)
    }

    func fit(_ v:Canvas) {
        if pop.contentSize != v.frame.size {
            glass.setFrameSize(v.frame.size)
            pop.contentSize=v.frame.size
        }
    }

    private func halo(_ index:Int,canvas v:Canvas,x:CGFloat,y:CGFloat,ring:QuotaRing)->GlassButton {
        let row=limits[index],format=resetFormat
        let dark=v.dark,ink=v.ink
        let number=v.centered("—",x,y-4,30,ink,.medium)
        let caption=v.centered(" ",x,y+25,11,.secondaryLabelColor)
        let time=v.centered(" ",x,y+41,12,ink,.medium)
        let button=v.button(NSRect(x:x-41,y:y-59,width:82,height:115),"",nil,self,#selector(chooseRow(_:)),"")
        button.identifier=NSUserInterfaceItemIdentifier(row.key)
        button.isTransparent=true
        button.layer?.cornerRadius=12
        button.hoverColor=ink.withAlphaComponent(0.065)
        var current=row
        var wasEmphasized:Bool?
        button.onHover={ over in
            let (title,value)=current.haloReset(over ? .day:format)
            if caption.stringValue != title { caption.stringValue=title }
            if time.stringValue != value { time.stringValue=value }
        }
        v.readings[index]={ limit,emphasized in
            current=limit
            button.onHover?(button.over)
            let tip="Pin \(limit.key) · \(limit.reading) · \(limit.resetText(.day))"
            if button.toolTip != tip { button.toolTip=tip;button.setAccessibilityLabel(tip) }
            guard number.stringValue != limit.reading || emphasized != wasEmphasized else { return }
            wasEmphasized=emphasized
            let value=limit.value
            number.stringValue=limit.reading
            number.font = .monospacedDigitSystemFont(ofSize:value==100 ? 25:30,weight:emphasized ? .bold:.medium)
            number.frame.origin.y=y-4-number.intrinsicContentSize.height/2
            number.textColor=readingInk(value,emphasized:emphasized,dark:dark,ink:ink)
            ring.set(value)
        }
        return button
    }

    private func extra(_ index:Int,canvas v:Canvas,y:CGFloat) {
        let row=limits[index],format=resetFormat
        let dark=v.dark,ink=v.ink
        v.label(row.window,17,y+13,13,.labelColor,.semibold,maxWidth:90)
        let reset=v.field(111,y+13,11.5,.secondaryLabelColor)
        let number=v.field(302,y+12,14,.labelColor,.semibold)
        let bar=v.shape(NSRect(x:17,y:y+29,width:284,height:4),ink.withAlphaComponent(0.13),2)
        let progress=CALayer()
        progress.cornerRadius=2
        progress.backgroundColor=(row.window=="Weekly" ? weeklyInk(dark):orange).cgColor
        bar.layer?.addSublayer(progress)
        let button=v.button(NSRect(x:12,y:y-5,width:292,height:40),"",nil,self,#selector(chooseRow(_:)),"")
        button.identifier=NSUserInterfaceItemIdentifier(row.key)
        button.isTransparent=true
        button.layer?.cornerRadius=9
        v.readings[index]={ limit,_ in
            updateText(reset,limit.resetText(format),width:143)
            let tip="Pin \(limit.key) · \(limit.reading) · \(limit.resetText(.day))"
            if button.toolTip != tip { button.toolTip=tip;button.setAccessibilityLabel(tip) }
            guard number.stringValue != limit.reading else { return }
            updateText(number,limit.reading,right:302)
            number.textColor=readingInk(limit.value,emphasized:false,dark:dark,ink:ink)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            progress.frame=CGRect(x:0,y:0,width:2.84*CGFloat(limit.value ?? 0),height:4)
            CATransaction.commit()
        }
    }

    // Keep the chart inside the existing canvas. Expanding the panel only
    // moves the views below it, leaving both rotating layers in place.
    private func addInsight(_ canvas:Canvas,y:CGFloat) {
        let ink=canvas.ink
        let background=canvas.shape(NSRect(x:14,y:y,width:292,height:56),
            NSColor.white.withAlphaComponent(canvas.dark ? 0.09:0.58),16)
        background.layer?.borderColor=ink.withAlphaComponent(0.09).cgColor
        background.layer?.borderWidth=0.5
        let icon=NSImageView(frame:NSRect(x:25,y:y+16,width:24,height:24))
        icon.image=NSImage(systemSymbolName:"gauge.with.dots.needle.50percent",accessibilityDescription:nil)
        icon.symbolConfiguration = .init(pointSize:20,weight:.medium)
        icon.contentTintColor=canvas.accent
        canvas.addSubview(icon)
        let title=canvas.field(57,y+17,13.5,ink,.semibold)
        let detail=canvas.field(57,y+37,12,.secondaryLabelColor)
        let arrow=NSImageView(frame:NSRect(x:281,y:y+20,width:14,height:16))
        arrow.contentTintColor=canvas.accent
        arrow.symbolConfiguration = .init(pointSize:11,weight:.semibold)
        canvas.addSubview(arrow)
        let disclosure=canvas.button(background.frame,"",nil,self,#selector(toggleForecast),"Show forecast")
        disclosure.isTransparent=true
        disclosure.hoverColor=ink.withAlphaComponent(0.05)
        var plot:ForecastPlot?
        var previous:QuotaInsight?
        var wasOpen=false
        canvas.showInsight={ [weak canvas] info,expanded in
            guard let canvas else { return }
            let open=expanded && info.expandable
            guard previous != info || open != wasOpen else { return }
            previous=info
            wasOpen=open
            updateText(title,info.title,width:220)
            updateText(detail,info.detail,width:info.expandable ? 222:238)
            arrow.isHidden = !info.expandable
            arrow.image=NSImage(systemSymbolName:open ? "chevron.up":"chevron.down",accessibilityDescription:nil)
            disclosure.isHidden = !info.expandable
            let action=open ? "Hide forecast":"Show forecast"
            disclosure.toolTip=action
            disclosure.setAccessibilityLabel(action+" · "+info.title+" · "+info.detail)
            if open,let trend=info.trend {
                if plot==nil {
                    let chart=ForecastPlot(frame:NSRect(x:21,y:y+56,width:278,height:0))
                    chart.ink=ink;chart.accent=canvas.accent
                    canvas.addSubview(chart)
                    plot=chart
                }
                plot?.update(trend,info:info)
            } else {
                plot?.removeFromSuperview()
                plot=nil
            }
            let height:CGFloat=56+(plot?.frame.height ?? 0)
            let delta=height-background.frame.height
            guard delta != 0 else { return }
            // Only the model rows, refresh warning and footer follow this block.
            let bottom=background.frame.maxY
            let below=canvas.subviews.filter { $0.frame.minY>=bottom && $0 !== plot }
            background.frame.size.height=height
            canvas.frame.size.height+=delta
            for view in below { view.frame.origin.y+=delta }
        }
    }

    @objc func toggleForecast() {
        guard let v=glass.contentView as? Canvas else { return }
        v.expanded.toggle()
        layout()
    }

    func layout() {
        let dark=theme == .dark || (theme == .automatic && NSApp.effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua)
        let opaque=NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        if overview { tandem(dark:dark,opaque:opaque);return }
        let windows=pair
        let insight=cache[selected]?.insight(windows,at:Date(),interval:selected.refreshInterval)
        let state=PopoverState(provider:selected,pair:windows.rows.map(\.key),keys:limits.map(\.key),
            active:active,known:count != nil || active,dark:dark,format:resetFormat,inspecting:inspecting,hasInsight:insight != nil,outcome:outcome,busy:busy && limits.isEmpty,failed:failed,moving:moving,style:style,opaque:opaque)
        func update(_ v:Canvas) {
            v.refreshing(busy)
            if let stamp=v.stamp {
                let title=freshness(selected)
                let compact=selected == .ag && !failed
                updateText(stamp,compact ? title.replacingOccurrences(of:"Updated ",with:""):title,width:238-stamp.frame.minX)
                if compact && stamp.toolTip != title { stamp.toolTip=title }
            }
            let outer=windows.outer?.value,inner=windows.inner?.value
            let emphasis=lowerQuota(outer,than:inner) ? windows.outer?.key:
                lowerQuota(inner,than:outer) ? windows.inner?.key:nil
            v.update(limits,count:session.desktopOnly ? nil:count,emphasis:emphasis,workingSince:session.workingSince)
            if session.desktopOnly,let field=v.sessionLabel {
                updateText(field,"Desktop activity detected",right:302,width:200)
                field.toolTip=nil
            }
            if let insight {
                if !insight.expandable { v.expanded=false }
                v.showInsight?(insight,v.expanded)
            }
            fit(v)
        }
        if rendered==state,let canvas=glass.contentView as? Canvas {
            update(canvas)
            return
        }
        let keepOpen=rendered?.provider==selected && rendered?.pair==state.pair &&
            (glass.contentView as? Canvas)?.expanded==true
        rendered=state
        let group=windows.rows.first?.group ?? ""
        let extras=limits.indices.filter { !state.pair.contains(limits[$0].key) }
        var groups=[String]()
        for i in extras where !groups.contains(limits[i].group) { groups.append(limits[i].group) }
        let hasQuota = !windows.rows.isEmpty
        let top:CGFloat=group.isEmpty ? 49:74
        let body:CGFloat=hasQuota ? (insight==nil ? 188:234):60
        let height=top+body+CGFloat(extras.count*45+groups.filter{ !$0.isEmpty }.count*28)+(failed ? 24:0)+45
        let size=NSSize(width:320,height:height)
        let v=Canvas(frame:NSRect(origin:.zero,size:size))
        prepare(v,dark:dark,opaque:opaque)
        let divider=v.ink.withAlphaComponent(0.16)
        if !group.isEmpty { v.label(group,17,68,13,.labelColor,.semibold) }
        if hasQuota {
            let center=CGPoint(x:160,y:top+(insight==nil ? 94:84))
            let logo=NSImageView(frame:NSRect(x:136,y:center.y-24,width:48,height:48))
            logo.image=tintedMark(selected,v.ink)
            logo.imageScaling = .scaleProportionallyUpOrDown
            v.addSubview(logo)
            let targets=RingTargets(frame:NSRect(x:88,y:center.y-72,width:144,height:144))
            for (slot,row) in [windows.outer,windows.inner].enumerated() {
                let tint=slot==1 ? weeklyInk(dark):orange
                let ring=QuotaRing(v,center:center,radius:slot==0 ? 61:46,tint:tint)
                let x:CGFloat=slot==0 ? 48:272
                v.shape(NSRect(x:x-9,y:center.y-52,width:18,height:4),tint,2)
                let title=row?.window ?? (slot==0 ? "5-hour":"Weekly")
                v.centered(title,x,center.y-33,12.5,.secondaryLabelColor,.medium)
                if let row,let index=limits.firstIndex(of:row) {
                    targets.buttons[slot]=halo(index,canvas:v,x:x,y:center.y,ring:ring)
                } else {
                    v.centered("—",x,center.y-4,30,.secondaryLabelColor)
                    v.centered("Unavailable",x,center.y+25,11,.secondaryLabelColor)
                }
            }
            if active && style == .flow {
                let glow=MotionView(frame:targets.frame)
                v.addSubview(glow)
                glow.aurora(center:CGPoint(x:72,y:72),radius:61,moving:moving,dark:dark)
            }
            v.addSubview(targets)
        } else {
            v.label(busy ? "Reading quota…" : "Quota unavailable",17,top+30,13,.secondaryLabelColor)
        }
        if insight != nil {
            v.expanded=keepOpen
            addInsight(v,y:top+166)
        }
        var y=top+body
        for name in groups {
            if !name.isEmpty {
                v.label(name,17,y+12,12,.secondaryLabelColor,.semibold)
                y+=28
            }
            for index in extras where limits[index].group==name {
                extra(index,canvas:v,y:y)
                y+=45
            }
        }
        if failed { v.label(hasQuota ? "Refresh failed · Last known quota":"Check the CLI and sign-in, then refresh.",17,height-60,11.5,v.accent) }
        v.shape(NSRect(x:17,y:height-45,width:285,height:0.6),divider,0)
        let y0=height-23
        if active {
            let badge=MotionView(frame:NSRect(x:17,y:y0-7,width:14,height:14))
            v.addSubview(badge)
            if style == .pulse { badge.addPulse(origin:CGPoint(x:1,y:7),scale:1,moving:moving) }
            else { badge.aurora(center:CGPoint(x:7,y:7),radius:5.4,moving:moving,dark:dark) }
        } else if let outcome {
            let symbol=outcome == .finished ? "checkmark.circle.fill":"stop.circle.fill"
            let badge=NSImageView(image:NSImage(systemSymbolName:symbol,accessibilityDescription:nil)!)
            badge.frame=NSRect(x:17,y:y0-8,width:16,height:16)
            badge.contentTintColor=v.accent
            badge.wantsLayer=true
            v.addSubview(badge)
            if !asleep && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let reveal=CABasicAnimation(keyPath:"opacity")
                reveal.fromValue=0
                reveal.toValue=1
                reveal.duration=0.28
                badge.layer?.add(reveal,forKey:"finish")
            }
        } else { v.shape(NSRect(x:17,y:y0-3,width:6,height:6),.lightGray,3) }
        let status=active ? "Working":outcome?.rawValue ?? (count==nil ? "Activity unavailable":"Idle")
        let highlighted=active || outcome != nil
        v.label(status,highlighted ? 39:28,y0,12,highlighted ? v.accent:.secondaryLabelColor,.medium)
        if count != nil || active { v.sessionLabel=v.field(302,y0,12,.secondaryLabelColor) }
        update(v)
        glass.contentView=v
    }
}
