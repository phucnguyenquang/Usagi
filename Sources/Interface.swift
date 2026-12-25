import AppKit

let mint = NSColor(srgbRed:0.39,green:0.94,blue:0.79,alpha:1)
let amber = NSColor(srgbRed:1,green:0.73,blue:0.38,alpha:1)
func quotaColor(_ n:Int) -> NSColor { n < 10 ? .systemRed : n < 20 ? amber : mint }
func pill(_ rect:NSRect,_ color:NSColor) {
    color.setFill()
    NSBezierPath(roundedRect:rect,xRadius:min(rect.width,rect.height)/2,yRadius:min(rect.width,rect.height)/2).fill()
}
func waveform(_ x:CGFloat,_ y:CGFloat,_ phase:CGFloat) {
    for i in 0...2 {
        let h = 6+3.5*sin(phase+CGFloat(i)*1.8)
        pill(NSRect(x:x+CGFloat(i)*3.4,y:y-h/2,width:2.1,height:h),mint)
    }
}
final class Canvas:NSView {
    override var isFlipped:Bool { true }
    func label(_ text:String,_ x:CGFloat,_ y:CGFloat,_ size:CGFloat=13,_ color:NSColor = .labelColor,_ weight:NSFont.Weight = .regular,right:Bool=false) {
        let l = NSTextField(labelWithString:text)
        l.font = .systemFont(ofSize:size,weight:weight)
        l.textColor = color == .secondaryLabelColor ? .white.withAlphaComponent(0.72) : color; l.sizeToFit()
        l.frame.origin = NSPoint(x:right ? x-l.frame.width : x,y:y-l.frame.height/2)
        addSubview(l)
    }
    func shape(_ frame:NSRect,_ color:NSColor,_ radius:CGFloat) {
        let v = NSView(frame:frame)
        v.wantsLayer=true;v.layer?.backgroundColor=color.cgColor;v.layer?.cornerRadius=radius
        addSubview(v)
    }
    func button(_ rect:NSRect,_ title:String,_ image:NSImage?,_ target:AnyObject,_ action:Selector,_ tip:String) -> NSButton {
        let b = NSButton(title:title,target:target,action:action)
        b.frame=rect;b.isBordered=false;b.toolTip=tip;b.setAccessibilityLabel(tip)
        b.font = .systemFont(ofSize:12.5,weight:.medium)
        if let image { b.image=image;b.imagePosition=title.isEmpty ? .imageOnly : .imageLeading }
        addSubview(b)
        return b
    }
}
final class PulseView:NSView {
    var phase:CGFloat=0
    override func draw(_ rect:NSRect) { waveform(1,6,phase) }
}
extension App {
    func layout() {
        let rows = limits
        let groups = rows.reduce(into:[String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
        let headerHeight = groups.filter{!$0.isEmpty}.count*24
        let height = CGFloat(149+max(1,rows.count)*40+headerHeight+(failed ? 20:0))
        let size = NSSize(width:302,height:height)
        let v = Canvas(frame:NSRect(origin:.zero,size:size))
        let icon = NSApp.applicationIconImage
        let iv = NSImageView(frame:NSRect(x:15,y:13,width:28,height:28))
        iv.image=icon; v.addSubview(iv)
        v.label("Usagi",49,27,15,.labelColor,.semibold)
        let refresh = v.button(NSRect(x:222,y:12,width:30,height:30),"",NSImage(systemSymbolName:"arrow.clockwise",accessibilityDescription:nil),self,#selector(manualRefresh),"Refresh quota")
        refresh.isEnabled = !busy
        if busy {
            refresh.isHidden=true
            let progress = NSProgressIndicator(frame:NSRect(x:229,y:19,width:16,height:16))
            progress.style = .spinning;progress.controlSize = .small;v.addSubview(progress);progress.startAnimation(nil)
        }
        _ = v.button(NSRect(x:256,y:12,width:30,height:30),"",NSImage(systemSymbolName:"gearshape",accessibilityDescription:nil),self,#selector(settings(_:)),"Settings")
        v.shape(NSRect(x:16,y:50,width:270,height:30),NSColor.black.withAlphaComponent(0.3),15)
        for (index,p) in Provider.allCases.enumerated() {
            let frame=NSRect(x:index==0 ? 18:143,y:52,width:index==0 ? 125:141,height:26)
            if p==selected { v.shape(frame,.white.withAlphaComponent(0.20),13) }
            let logo = marks[p]!.copy() as! NSImage
            logo.size=NSSize(width:16,height:16)
            let b=v.button(frame,"",nil,self,#selector(choose(_:)),p.rawValue)
            let title = NSAttributedString(string:"  "+p.rawValue,attributes:[.font:NSFont.systemFont(ofSize:12.5,weight:.medium),.foregroundColor:NSColor.white])
            let attachment = NSTextAttachment()
            attachment.image=logo
            attachment.bounds=NSRect(x:0,y:-3.5,width:16,height:16)
            let caption=NSMutableAttributedString(attachment:attachment)
            caption.append(title)
            b.attributedTitle=caption
            b.tag=index;b.setAccessibilityValue(p==selected ? "Selected":"")
        }
        var y:CGFloat=94
        if rows.isEmpty { v.label(busy ? "Reading quota…" : "Quota unavailable",17,y+16,13,.secondaryLabelColor) }
        for group in groups {
            if !group.isEmpty { v.label(group,17,y+8,12,.secondaryLabelColor,.semibold);y+=24 }
            for row in rows where row.group==group {
                let color = quotaColor(row.remaining)
                v.label(row.window,17,y+8,13,.labelColor,.medium)
                v.label(row.countdown,94,y+8,11.5,.secondaryLabelColor)
                v.label(row.expired ? "—":"\(row.remaining)%",286,y+8,13,row.remaining<20 ? color:.labelColor,.semibold,right:true)
                v.shape(NSRect(x:19,y:y+22,width:264,height:4),.white.withAlphaComponent(0.16),2)
                if !row.expired && row.remaining>0 {
                    v.shape(NSRect(x:19,y:y+22,width:2.64*CGFloat(row.remaining),height:4),color,2)
                }
                y+=40
            }
        }
        if failed { v.label(rows.isEmpty ? "Check the CLI and sign-in, then refresh." : "Refresh failed · Last known quota",17,height-65,11,amber) }
        v.shape(NSRect(x:19,y:height-49,width:264,height:0.6),.white.withAlphaComponent(0.16),0)
        let y0=height-25
        pulse=nil
        if active {
            let bars = PulseView(frame:NSRect(x:18,y:y0-6,width:12,height:12))
            v.addSubview(bars);pulse=bars
        } else { v.shape(NSRect(x:19,y:y0-3,width:6,height:6),done ? mint:.lightGray,3) }
        v.label(active ? "Working":done ? "Finished":count==nil ? "Activity unavailable":"Idle",active ? 34:30,y0,12,active || done ? mint:.secondaryLabelColor,.medium)
        if let count { v.label(count==0 ? "No active sessions":"\(count) active session"+(count==1 ? "":"s"),286,y0,12,.secondaryLabelColor,.regular,right:true) }
        glass.contentView=v
        glass.setFrameSize(size)
        pop.contentSize=size
    }
}
