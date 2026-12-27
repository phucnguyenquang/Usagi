import AppKit

// Compare like windows only, within the model group selected for each provider.
// The percentage is a share of that provider's own allowance, not a token count.
struct ProviderReading {
    let provider:Provider
    let group:String
    let short:Limit?
    let week:Limit?
    let fresh:Bool
    let nextReset:Date?

    init(_ provider:Provider,cache:QuotaCache?,selection:Limit?,now:Date) {
        self.provider=provider
        group=selection?.group ?? ""
        let rows=cache?.rows.filter { $0.group==selection?.group } ?? []
        short=rows.first { $0.window=="5-hour" }
        week=rows.first { $0.window=="Weekly" }
        fresh=cache.map { !$0.stale && $0.updated<=now && !$0.due(at:now,interval:provider.refreshInterval) } ?? false
        nextReset=fresh ? short?.reset.flatMap { $0>now && $0.timeIntervalSince(now)<=18000 ? $0:nil }:nil
    }

    static func comparison(_ readings:[Self])->String {
        let values=readings.compactMap { $0.fresh ? $0.short?.value:nil }
        guard values.count==2 else { return "Waiting for both 5-hour readings" }
        let gap=abs(values[0]-values[1])
        guard gap>0 else { return "Equal shares left on both providers" }
        let lead=readings[values[0]>values[1] ? 0:1].provider
        return "\(lead.rawValue) leads by \(gap) percentage point"+(gap==1 ? "":"s")
    }
}

// A common time scale with separate lanes keeps coincident resets legible.
final class ResetTimeline:NSView {
    override var isFlipped:Bool { true }
    struct Marker:Equatable {
        let provider:Provider
        let date:Date
        let label:String
    }
    private(set) var markers=[Marker]()
    private var start=Date.distantPast
    private(set) var hours=3
    var ink=NSColor.labelColor
    private var logos=[Provider:NSImage]()
    func update(_ data:[ProviderReading],at now:Date) {
        let points=data.compactMap { reading -> Marker? in
            guard let date=reading.nextReset else { return nil }
            return Marker(provider:reading.provider,date:date,label:date.formatted(date:.omitted,time:.shortened))
        }.sorted { $0.date<$1.date }
        guard points != markers || floor(now.timeIntervalSince1970/60) != floor(start.timeIntervalSince1970/60) else { return }
        start=now
        markers=points
        hours=max(3,Int(ceil((points.last?.date ?? start).timeIntervalSince(start)/3600)))
        let labels=points.map { $0.provider.rawValue+" "+$0.label }
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("5-hour resets · "+labels.joined(separator:" · "))
        needsDisplay=true
    }
    override func draw(_ dirtyRect:NSRect) {
        let width=bounds.width-26
        func label(_ text:String,_ x:CGFloat,_ y:CGFloat) {
            let s=NSAttributedString(string:text,attributes:[.font:NSFont.systemFont(ofSize:11,weight:.medium),.foregroundColor:ink])
            s.draw(at:NSPoint(x:max(0,min(bounds.width-s.size().width,x-s.size().width/2)),y:y))
        }
        for i in 0...hours {
            let x=13+width*CGFloat(i)/CGFloat(hours)
            label(i==0 ? "Now":"+\(i)h",x,77)
            let line=NSBezierPath()
            line.move(to:NSPoint(x:x,y:2))
            line.line(to:NSPoint(x:x,y:74))
            ink.withAlphaComponent(0.13).setStroke();line.lineWidth=0.7;line.stroke()
        }
        for (i,p) in markers.enumerated() {
            let x=13+width*CGFloat(p.date.timeIntervalSince(start)/3600)/CGFloat(hours)
            let y=markers.count==1 ? 38:CGFloat(19+i*38)
            let rail=NSBezierPath()
            rail.move(to:NSPoint(x:13,y:y));rail.line(to:NSPoint(x:bounds.width-13,y:y))
            ink.withAlphaComponent(0.18).setStroke();rail.lineWidth=2;rail.stroke()
            let disc=NSRect(x:x-12,y:y-12,width:24,height:24)
            orange.setFill();NSBezierPath(ovalIn:disc).fill()
            if logos[p.provider]==nil { logos[p.provider]=tintedMark(p.provider,.black) }
            logos[p.provider]?.draw(in:disc.insetBy(dx:5,dy:5),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
            let text=p.provider.rawValue+" · "+p.label
            let font=NSFont.systemFont(ofSize:11.5,weight:.medium)
            let w=min(bounds.width/2-15,(text as NSString).size(withAttributes:[.font:font]).width+10)
            let rect=NSRect(x:x<bounds.midX ? x+15:x-15-w,y:y-10,width:w,height:20)
            NSColor.controlBackgroundColor.setFill()
            NSBezierPath(roundedRect:rect,xRadius:7,yRadius:7).fill()
            let style=NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingHead
            (text as NSString).draw(in:rect.insetBy(dx:5,dy:2),withAttributes:[.font:font,.foregroundColor:ink,.paragraphStyle:style])
        }
    }
}

final class Tandem:Canvas {
    private var columns=[Provider:(ProviderReading,App)->Void]()
    private var disclosure:GlassButton?
    private var summary:NSTextField?
    private var timeline:ResetTimeline?
    var solid=false

    func build(_ app:App) {
        let separator=ink.withAlphaComponent(0.16)
        shape(NSRect(x:167.7,y:67,width:0.6,height:158),separator,0)
        shape(NSRect(x:17,y:235,width:302,height:0.6),separator,0)
        for (i,caption) in ["5-hour","Weekly"].enumerated() {
            let y=CGFloat(264+i*53)
            shape(NSRect(x:161,y:y-12,width:14,height:3),i==0 ? orange:weeklyInk(dark),1.5)
            centered(caption,168,y+5,12,.secondaryLabelColor,.medium)
        }
        for (i,p) in Provider.allCases.enumerated() {
            column(p,x:i==0 ? 82:254,app:app)
        }
        shape(NSRect(x:17,y:345,width:302,height:0.6),separator,0)
        label("5-hour resets",18,365,13.5,ink,.semibold)
        summary=field(18,385,12,.secondaryLabelColor)
        let disclosure=button(NSRect(x:10,y:350,width:316,height:49),"",nil,app,#selector(App.toggleTimeline),"Show reset timeline")
        self.disclosure=disclosure
        disclosure.imagePosition = .imageTrailing
        disclosure.imageHugsTitle=false
        disclosure.contentTintColor=accent
        disclosure.symbolConfiguration = .init(pointSize:12,weight:.semibold)
    }

    private func column(_ p:Provider,x:CGFloat,app:App) {
        let center=CGPoint(x:x,y:113)
        let rings=[QuotaRing(self,center:center,radius:47,tint:orange,width:6),
                   QuotaRing(self,center:center,radius:35,tint:weeklyInk(dark),width:6)]
        let logo=NSImageView(frame:NSRect(x:x-19,y:94,width:38,height:38))
        logo.image=tintedMark(p,ink)
        logo.imageScaling = .scaleProportionallyUpOrDown
        addSubview(logo)
        func field(_ y:CGFloat,_ size:CGFloat,_ weight:NSFont.Weight,_ width:CGFloat)->NSTextField {
            let l=centered(" ",x,y,size,ink,weight)
            l.frame.origin.x=x-width/2
            l.frame.size.width=width
            return l
        }
        let name=field(181,16,.semibold,150)
        name.stringValue=p.rawValue
        let status=field(203,12,.medium,150),model=field(220,11,.medium,150)
        model.textColor=ink.withAlphaComponent(0.8)
        let numbers=[field(257,21,.semibold,110),field(310,21,.semibold,110)]
        let dates=[field(277,11.5,.regular,125),field(330,11.5,.regular,125)]
        let button=button(NSRect(x:x-74,y:57,width:148,height:174),"",nil,app,#selector(App.inspectProvider(_:)),"")
        button.isTransparent=true
        button.identifier=NSUserInterfaceItemIdentifier(p.rawValue)
        button.hoverColor=ink.withAlphaComponent(0.055)
        var motion:MotionView?
        var animationKey=""
        columns[p]={ [weak self] reading,app in
            guard let self else { return }
            let a=app.activity(p)
            let key="\(a.active)-\(app.canAnimate)-\(app.style)"
            if animationKey != key {
                animationKey=key
                motion?.removeFromSuperview()
                motion=nil
                if a.active {
                    let flow=app.style == .flow
                    let view=MotionView(frame:flow ? NSRect(x:x-56,y:57,width:112,height:112):NSRect(x:x-11,y:63,width:22,height:22))
                    if flow { view.aurora(center:CGPoint(x:56,y:56),radius:47,moving:app.canAnimate,dark:self.dark) }
                    else { view.update(active:true,moving:app.canAnimate,style:app.style,layout:.ring,dark:self.dark) }
                    self.addSubview(view)
                    motion=view
                }
            }
            let state=a.desktopOnly ? "Desktop activity":a.active ? "Working · \(a.count ?? 0) session"+(a.count==1 ? "":"s"):a.outcome?.rawValue ?? (a.count==nil ? "Activity unavailable":"Idle")
            if status.stringValue != state { status.stringValue=state }
            status.textColor=a.active || a.outcome != nil ? self.accent:self.ink.withAlphaComponent(0.8)
            let cache=app.cache[p]
            let note=cache?.rows.isEmpty != false ? (app.pending.contains(p) ? "Reading quota…":"Quota unavailable"):
                cache?.stale==true ? "Cached · Refresh failed":reading.group
            if model.stringValue != note { model.stringValue=note }
            var tip=["Show "+p.rawValue+" details",state,note]
            for (i,row) in [reading.short,reading.week].enumerated() {
                rings[i].set(row?.value)
                let value=row?.reading ?? "—"
                if numbers[i].stringValue != value { numbers[i].stringValue=value }
                numbers[i].textColor=readingInk(row?.value,emphasized:false,dark:self.dark,ink:self.ink)
                let date=dates[i]
                date.textColor=self.ink.withAlphaComponent(0.8)
                let reset=row?.resetText(app.resetFormat) ?? "Unavailable"
                if date.stringValue != reset { date.stringValue=reset }
                if let row { tip.append(row.key+" · "+row.reading+" · "+row.resetText(.day)) }
            }
            tip.append(app.freshness(p))
            let label=tip.filter { !$0.isEmpty }.joined(separator:" · ")
            if button.toolTip != label { button.toolTip=label;button.setAccessibilityLabel(label) }
        }
    }

    func refresh(_ app:App) {
        guard let disclosure,let summary else { return }
        refreshing(!app.pending.isEmpty)
        let now=Date()
        let data=Provider.allCases.map { ProviderReading($0,cache:app.cache[$0],selection:app.chosen(for:$0),now:now) }
        for reading in data { columns[reading.provider]?(reading,app) }
        let available=data.contains { $0.nextReset != nil }
        if !available { expanded=false }
        let comparison=ProviderReading.comparison(data)
        updateText(summary,comparison,width:276)
        disclosure.isHidden = !available
        let action=expanded ? "Hide reset timeline":"Show reset timeline"
        if disclosure.accessibilityLabel() != action {
            disclosure.image=NSImage(systemSymbolName:expanded ? "chevron.up":"chevron.down",accessibilityDescription:nil)
            disclosure.toolTip=action
            disclosure.setAccessibilityLabel(action)
        }
        if expanded {
            if timeline==nil {
                let plot=ResetTimeline(frame:NSRect(x:17,y:404,width:302,height:96))
                plot.ink=ink
                addSubview(plot)
                timeline=plot
            }
            timeline?.update(data,at:now)
        } else {
            timeline?.removeFromSuperview()
            timeline=nil
        }
        let height:CGFloat=expanded ? 510:406
        if frame.height != height { frame.size.height=height }
    }
}

extension App {
    func tandem(dark:Bool,opaque:Bool) {
        rendered=nil
        if let panel=glass.contentView as? Tandem,panel.dark==dark,panel.solid==opaque {
            panel.refresh(self)
            fit(panel)
            return
        }
        let v=Tandem(frame:NSRect(x:0,y:0,width:336,height:406))
        v.expanded=(glass.contentView as? Tandem)?.expanded ?? false
        v.solid=opaque
        prepare(v,dark:dark,opaque:opaque)
        v.build(self)
        v.refresh(self)
        fit(v)
        glass.contentView=v
    }
    @objc func toggleTimeline() {
        guard let v=glass.contentView as? Tandem else { return }
        v.expanded.toggle()
        layout()
        scheduleDeadline()
    }
    @objc func inspectProvider(_ sender:NSButton) {
        guard both,let name=sender.identifier?.rawValue,let p=Provider(rawValue:name) else { return }
        selected=p
        inspecting=true
        layout()
        scheduleDeadline()
    }
}
