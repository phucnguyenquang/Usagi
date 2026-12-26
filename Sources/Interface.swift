import AppKit

let orange = NSColor(srgbRed:1,green:138/255,blue:61/255,alpha:1)
let apricot = NSColor(srgbRed:1,green:179/255,blue:107/255,alpha:1)
private let amber = NSColor(srgbRed:1,green:208/255,blue:154/255,alpha:1)
private let coral = NSColor(srgbRed:1,green:98/255,blue:89/255,alpha:1)
func quotaColor(_ n:Int) -> NSColor { n < 10 ? coral : n < 20 ? .systemYellow : orange }
func pill(_ rect:NSRect,_ color:NSColor) {
    color.setFill()
    NSBezierPath(roundedRect:rect,xRadius:min(rect.width,rect.height)/2,yRadius:min(rect.width,rect.height)/2).fill()
}
struct PopoverState:Equatable {
    let provider:Provider,primary:String?,keys:[String],active:Bool,known:Bool
    let done:Bool,busy:Bool,failed:Bool,moving:Bool,style:ActivityStyle,opaque:Bool
}
private final class GlassButton:NSButton {
    private var hover:NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hover { removeTrackingArea(hover) }
        let area=NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self)
        addTrackingArea(area)
        hover=area
    }
    override func mouseEntered(with event:NSEvent) { layer?.backgroundColor=NSColor.white.withAlphaComponent(0.09).cgColor }
    override func mouseExited(with event:NSEvent) { layer?.backgroundColor=nil }
}

final class Canvas:NSView {
    // Bind values to the current layout. Closures capture controls, never the canvas.
    var readings=[Int:(Limit)->Void]()
    var sessionLabel:NSTextField?
    func update(_ limits:[Limit],count:Int?) {
        for (index,update) in readings { update(limits[index]) }
        if let count,let field=sessionLabel {
            let text=count==0 ? "No active sessions":"\(count) active session"+(count==1 ? "":"s")
            updateText(field,text,right:295)
        }
    }
    func field(_ x:CGFloat,_ y:CGFloat,_ size:CGFloat,_ color:NSColor,_ weight:NSFont.Weight = .regular)->NSTextField {
        return label(" ",x,y,size,color,weight)
    }
    override var isFlipped:Bool { true }
    @discardableResult func label(_ text:String,_ x:CGFloat,_ y:CGFloat,_ size:CGFloat=13,_ color:NSColor = .labelColor,_ weight:NSFont.Weight = .regular,maxWidth:CGFloat=280) -> NSTextField {
        let l = NSTextField(labelWithString:text)
        l.font = size>=30 ? .monospacedDigitSystemFont(ofSize:size,weight:weight):.systemFont(ofSize:size,weight:weight)
        l.textColor = color == .secondaryLabelColor ? .white.withAlphaComponent(0.80) : color; l.sizeToFit()
        if l.frame.width>maxWidth {
            l.frame.size.width=maxWidth
            l.lineBreakMode = .byTruncatingTail
            l.toolTip=text
        }
        l.frame.origin = NSPoint(x:x,y:y-l.frame.height/2)
        addSubview(l)
        return l
    }
    func shape(_ frame:NSRect,_ color:NSColor,_ radius:CGFloat) {
        let v = NSView(frame:frame)
        v.wantsLayer=true;v.layer?.backgroundColor=color.cgColor;v.layer?.cornerRadius=radius
        addSubview(v)
    }
    func button(_ rect:NSRect,_ title:String,_ image:NSImage?,_ target:AnyObject,_ action:Selector,_ tip:String) -> NSButton {
        let b = GlassButton(title:title,target:target,action:action)
        b.wantsLayer=true
        b.layer?.cornerRadius=min(15,rect.height/2)
        b.focusRingType = .exterior
        b.frame=rect;b.isBordered=false;b.toolTip=tip;b.setAccessibilityLabel(tip)
        b.font = .systemFont(ofSize:12.5,weight:.medium)
        if let image { b.contentTintColor = .white.withAlphaComponent(0.88);b.image=image;b.imagePosition=title.isEmpty ? .imageOnly : .imageLeading }
        addSubview(b)
        return b
    }
}


private func updateText(_ field:NSTextField,_ text:String,right:CGFloat?=nil,width:CGFloat=280) {
    guard field.stringValue != text else { return }
    field.stringValue=text
    field.sizeToFit()
    field.toolTip=field.frame.width>width ? text:nil
    field.lineBreakMode = .byTruncatingTail
    field.frame.size.width=min(width,field.frame.width)
    if let right { field.frame.origin.x=right-field.frame.width }
}

private func gauge(_ provider:Provider, _ n:Int?) -> NSImage {
    let image=NSImage(size:NSSize(width:76,height:76))
    image.lockFocus()
    let rect=NSRect(x:4,y:4,width:68,height:68)
    let track=NSBezierPath(ovalIn:rect)
    track.lineWidth=4.5
    if n == nil { track.setLineDash([5,5.68],count:2,phase:0) }
    (n == 0 ? coral : NSColor.white.withAlphaComponent(n == nil ? 0.5 : 0.20)).setStroke()
    track.stroke()
    if let n, n > 0, let ctx=NSGraphicsContext.current?.cgContext {
        ctx.saveGState()
        ctx.addArc(center:CGPoint(x:38,y:38),radius:34,startAngle:.pi/2,
                   endAngle:.pi/2-Double(n)*2*Double.pi/100,clockwise:true)
        ctx.setLineWidth(4.5)
        ctx.setLineCap(.round)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        let color=quotaColor(n)
        NSGradient(starting:n<20 ? color : amber,ending:color)?.draw(in:rect.insetBy(dx:-3,dy:-3),angle:45)
        ctx.restoreGState()
    }
    marks[provider]?.draw(in:NSRect(x:21,y:21,width:34,height:34))
    image.unlockFocus()
    return image
}

extension App {
    @objc func chooseRow(_ sender:NSButton) {
        guard let key=sender.identifier?.rawValue else { return }
        prefs.set(key,forKey:self.key)
        redraw()
    }

    func layout() {
        let primary=chosen
        let opaque=NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ||
                   NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let state=PopoverState(provider:selected,primary:primary?.key,keys:limits.map(\.key),
                               active:active,known:count != nil,done:done,busy:busy,failed:failed,moving:moving,style:style,opaque:opaque)
        if rendered==state,let canvas=glass.contentView as? Canvas {
            canvas.update(limits,count:count)
            return
        }
        rendered=state
        let rows=limits.filter { $0.key != primary?.key }
        var groups=rows.reduce(into:[String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
        // Keep the selected model’s other windows under its gauge.
        if let group=primary?.group,let index=groups.firstIndex(of:group) {
            groups.insert(groups.remove(at:index),at:0)
        }
        let headers=groups.filter { !$0.isEmpty && $0 != primary?.group }
        let height=CGFloat(78+(primary == nil ? 53 : 106)+rows.count*39+headers.count*31+46+(failed ? 20:0))
        let size=NSSize(width:310,height:height)
        let v=Canvas(frame:NSRect(origin:.zero,size:size))
        v.wantsLayer=true
        glass.style=opaque ? .regular:.clear
        v.layer?.cornerRadius=22
        v.layer?.cornerCurve = .continuous
        v.layer?.backgroundColor=NSColor(white:opaque ? 0.13:0.045,alpha:opaque ? 1:0.23).cgColor
        v.layer?.borderWidth=0.5
        v.layer?.borderColor=NSColor.white.withAlphaComponent(0.16).cgColor
        let icon = NSApp.applicationIconImage
        let iv = NSImageView(frame:NSRect(x:15,y:13,width:28,height:28))
        iv.image=icon; v.addSubview(iv)
        v.label("Usagi",51,27,16,.labelColor,.semibold)
        let refresh = v.button(NSRect(x:230,y:12,width:30,height:30),"",NSImage(systemSymbolName:"arrow.clockwise",accessibilityDescription:nil),self,#selector(manualRefresh),"Refresh quota")
        refresh.isEnabled = !busy
        if busy {
            refresh.isHidden=true
            let progress = NSProgressIndicator(frame:NSRect(x:237,y:19,width:16,height:16))
            progress.style = .spinning;progress.controlSize = .small;v.addSubview(progress);progress.startAnimation(nil)
        }
        _ = v.button(NSRect(x:264,y:12,width:30,height:30),"",NSImage(systemSymbolName:"gearshape",accessibilityDescription:nil),self,#selector(settings(_:)),"Settings")
        v.shape(NSRect(x:16,y:48,width:278,height:30),NSColor.black.withAlphaComponent(0.23),15)
        for (index,p) in Provider.allCases.enumerated() {
            let frame=NSRect(x:index==0 ? 18:145,y:50,width:index==0 ? 127:147,height:26)
            if p==selected { v.shape(frame,orange.withAlphaComponent(0.28),13) }
            let logo = marks[p]!.copy() as! NSImage
            logo.size=NSSize(width:16,height:16)
            let b=v.button(frame,"",nil,self,#selector(choose(_:)),p.rawValue)
            let title = NSAttributedString(string:"  "+p.rawValue,attributes:[.font:NSFont.systemFont(ofSize:12.5,weight:p==selected ? .semibold:.medium),.foregroundColor:p==selected ? amber:NSColor.white])
            let attachment = NSTextAttachment()
            attachment.image=logo
            attachment.bounds=NSRect(x:0,y:-3.5,width:16,height:16)
            let caption=NSMutableAttributedString(attachment:attachment)
            caption.append(title)
            b.attributedTitle=caption
            b.tag=index;b.setAccessibilityValue(p==selected ? "Selected":"")
        }
        var y:CGFloat=78
        if let primary,let index=limits.firstIndex(of:primary) {
            let iv=NSImageView(frame:NSRect(x:22,y:y+15,width:76,height:76))
            v.addSubview(iv)
            if active && style == .flow {
                let glow=MotionView(frame:iv.frame.insetBy(dx:-4,dy:-4))
                v.addSubview(glow)
                glow.aurora(center:CGPoint(x:42,y:42),radius:34,moving:moving)
            }
            let digits=v.field(113,y+32,37,.white,.semibold)
            let percent=v.field(113,y+36,22,.white,.medium)
            percent.stringValue="%"
            percent.sizeToFit()
            let title=primary.group.isEmpty ? primary.window+" remaining" : primary.key
            v.label(title,113,y+61,13,.white,.medium,maxWidth:182)
            let countdown=v.field(113,y+81,11.5,.secondaryLabelColor)
            v.readings[index]={ [selected] row in
                updateText(countdown,row.countdown,width:182)
                let value:Int?=row.expired ? nil:row.remaining
                let text=value.map(String.init) ?? "—"
                guard digits.stringValue != text else { return }
                iv.image=gauge(selected,value)
                updateText(digits,text)
                digits.textColor=value.map { $0<20 ? quotaColor($0):.white } ?? .white
                percent.textColor=digits.textColor
                percent.isHidden=value==nil
                percent.frame.origin.x=digits.frame.maxX+2
            }
            y+=106
        } else {
            v.label(busy ? "Reading quota…" : "Quota unavailable",16,y+25,13,.secondaryLabelColor)
            y+=53
        }
        let divider=NSColor.white.withAlphaComponent(0.16)
        for group in groups {
            if headers.contains(group) {
                v.shape(NSRect(x:17,y:y,width:276,height:0.6),divider,0)
                v.label(group,15,y+16,12,.secondaryLabelColor,.semibold,maxWidth:280)
                y+=31
            }
            for (index,row) in limits.enumerated() where row.group==group && row.key != primary?.key {
                v.label(row.window,15,y+8,13,.white,.medium,maxWidth:77)
                let countdown=v.field(92,y+8,11.5,.secondaryLabelColor)
                let value=v.field(295,y+8,13,.white,.semibold)
                v.shape(NSRect(x:17,y:y+22,width:276,height:4),divider,2)
                let bar=CAGradientLayer()
                bar.frame=NSRect(x:17,y:y+22,width:0,height:4)
                bar.startPoint=CGPoint(x:0,y:0.5)
                bar.endPoint=CGPoint(x:1,y:0.5)
                bar.cornerRadius=2
                v.layer?.addSublayer(bar)
                let button=v.button(NSRect(x:14,y:y-4,width:282,height:36),"",nil,self,#selector(chooseRow(_:)),"")
                button.identifier=NSUserInterfaceItemIdentifier(row.key)
                button.isTransparent=true
                button.layer?.cornerRadius=8
                v.readings[index]={ limit in
                    updateText(countdown,limit.countdown,width:154)
                    let expired=limit.expired
                    let text=expired ? "—" : "\(limit.remaining)%"
                    guard value.stringValue != text else { return }
                    updateText(value,text,right:295)
                    let color=quotaColor(limit.remaining)
                    value.textColor = !expired && limit.remaining<20 ? color:.white
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    bar.frame=NSRect(x:17,y:bar.frame.minY,width:expired ? 0:2.76*CGFloat(limit.remaining),height:4)
                    bar.colors=[(limit.remaining<20 ? color : amber).cgColor,color.cgColor]
                    CATransaction.commit()
                    let tip="Show \(limit.key) in menu bar · \(text)"
                    button.toolTip=tip
                    button.setAccessibilityLabel(tip)
                }
                y+=39
            }
        }
        if failed { v.label(primary == nil ? "Check the CLI and sign-in, then refresh." : "Refresh failed · Last known quota",15,height-58,11,amber) }
        v.shape(NSRect(x:17,y:height-46,width:276,height:0.6),divider,0)
        let y0=height-23
        if active {
            let badge=MotionView(frame:NSRect(x:17,y:y0-7,width:14,height:14))
            v.addSubview(badge)
            if style == .pulse {
                badge.addPulse(origin:CGPoint(x:1,y:7),scale:1,moving:moving)
            } else {
                badge.aurora(center:CGPoint(x:7,y:7),radius:5.4,moving:moving)
            }
        } else { v.shape(NSRect(x:17,y:y0-3,width:6,height:6),done ? apricot:.lightGray,3) }
        v.label(active ? "Working":done ? "Finished":count==nil ? "Activity unavailable":"Idle",active ? 35:28,y0,12,active || done ? apricot:.secondaryLabelColor,.medium)
        if count != nil { v.sessionLabel=v.field(295,y0,12,.secondaryLabelColor) }
        v.update(limits,count:count)
        glass.contentView=v
        glass.setFrameSize(size)
        pop.contentSize=size
    }
}
