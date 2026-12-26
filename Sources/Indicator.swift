import AppKit

private let burntOrange=NSColor(srgbRed:242/255,green:104/255,blue:34/255,alpha:1)

enum BarLayout: String, CaseIterable {
    case compact = "Compact", numeric = "Numeric", ring = "Ring Only", micro = "Micro"

    func width(_ n: Int?) -> CGFloat {
        switch self {
        case .compact: return n == 100 ? 57 : 50
        case .numeric: return n == 100 ? 46 : 39
        case .ring: return 22
        case .micro: return 16
        }
    }
}

enum ActivityStyle: String, CaseIterable {
    case orbit = "Orbit", flow = "Orbit Flow", pulse = "Pulse"
}

private func mark(_ file: String) -> NSImage {
    let source = NSImage(contentsOf: Bundle.main.resourceURL!.appendingPathComponent(file))!
    let image = NSImage(size: NSSize(width: 40, height: 40))
    image.lockFocus()
    let bounds = NSRect(origin: .zero, size: image.size)
    source.draw(in: bounds)
    NSColor.white.setFill()
    bounds.fill(using: .sourceAtop)
    image.unlockFocus()
    return image
}

let marks: [Provider:NSImage] = [.codex: mark("chatgpt.svg"), .ag: mark("antigravity.svg")]

func statusImage(_ provider: Provider, _ n: Int?, _ active: Bool, _ done: Bool,
                 _ dark: Bool, _ layout: BarLayout, _ style: ActivityStyle) -> NSImage {
    let ink: NSColor = dark ? .white : .black
    let size = NSSize(width: layout.width(n), height: 22)
    let image = NSImage(size: size)
    image.lockFocus()
    defer { image.unlockFocus() }
    let small = layout == .micro
    let radius: CGFloat = small ? 7 : 10
    let center = NSPoint(x:radius+1, y:11)
    let color = (n ?? 100) < 20 ? quotaColor(n ?? 0) : ink
    let extent = 3.6 * CGFloat(n ?? 0)

    func arc(_ r: CGFloat, _ start: CGFloat, _ length: CGFloat, _ width: CGFloat, _ tint: NSColor) {
        guard length > 0 else { return }
        let path = NSBezierPath()
        path.appendArc(withCenter:center, radius:r, startAngle:90-start, endAngle:90-start-length, clockwise:true)
        path.lineWidth = width
        path.lineCapStyle = .round
        tint.setStroke()
        path.stroke()
    }
    if n == nil {
        for i in 0..<8 { arc(radius,CGFloat(i)*45,20,1.4,ink.withAlphaComponent(0.55)) }
    } else {
        arc(radius,0,360,1.55,n==0 ? .systemRed : ink.withAlphaComponent(0.26))
    }
    arc(radius, 0, extent, 1.55, color)
    let orbit = active && style == .orbit
    let side: CGFloat = small ? (orbit ? 8 : 11) : (orbit ? 12 : 15)
    let rect = NSRect(x:center.x-side/2, y:center.y-side/2, width:side, height:side)
    marks[provider]?.draw(in:rect)
    if !dark { ink.setFill(); rect.fill(using:.sourceAtop) }
    if (active && style == .pulse) || done {
        let scale: CGFloat = small ? 0.75 : 0.95
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.saveGState()
        ctx.translateBy(x:size.width < 23 ? size.width-11*scale : 13, y:small ? 1 : 0)
        ctx.scaleBy(x:scale,y:scale)
        pill(NSRect(x:0,y:0,width:11,height:11),NSColor(white:0.11,alpha:1))
        if !active {
            let path = NSBezierPath()
            path.move(to:NSPoint(x:2,y:5.5));path.line(to:NSPoint(x:4.5,y:3));path.line(to:NSPoint(x:9,y:8))
            path.lineWidth=1.8;path.lineCapStyle = .round;orange.setStroke();path.stroke()
        }
        ctx.restoreGState()
    }
    if layout == .compact || layout == .numeric {
        let label = (n.map { String($0) + (layout == .compact ? "%" : "") } ?? "—") as NSString
        let attrs: [NSAttributedString.Key:Any] = [.font:NSFont.monospacedDigitSystemFont(ofSize:11.5,weight:.medium),.foregroundColor:color]
        let dimensions = label.size(withAttributes:attrs)
        label.draw(at:NSPoint(x:24+(size.width-24-dimensions.width)/2,y:(22-dimensions.height)/2),withAttributes:attrs)
    }
    return image
}

// Keep the quota and logo static. The compositor animates only the small accent layers.
final class MotionView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    private let period = 2.64

    private func add(_ animation: CAAnimation, to layer: CALayer, duration: Double) {
        animation.duration = duration
        animation.repeatCount = .infinity
        layer.add(animation, forKey:"activity")
    }

    func addPulse(origin: CGPoint, scale: CGFloat, moving: Bool) {
        wantsLayer=true
        for i in 0..<3 {
            let bar=CALayer()
            bar.bounds=CGRect(x:0,y:0,width:2.1*scale,height:9.5*scale)
            bar.position=CGPoint(x:origin.x+(1.05+CGFloat(i)*3.4)*scale,y:origin.y)
            bar.cornerRadius=scale
            bar.backgroundColor=orange.cgColor
            layer?.addSublayer(bar)
            let values=(0...32).map { k in
                (6+3.5*sin(Double(k)*Double.pi/16+Double(i)*1.8))/9.5
            }
            bar.transform=CATransform3DMakeScale(1,values[0],1)
            if moving {
                let anim=CAKeyframeAnimation(keyPath:"transform.scale.y")
                anim.values=values
                add(anim,to:bar,duration:period/2)
            }
        }
    }

    // Only immutable pixels are shared. Each view owns its animation and layer.
    private struct TrailKey:Hashable {
        let radius:CGFloat, dark:Bool, scale:CGFloat
    }
    private static var trails=[TrailKey:CGImage]()
    private func bitmap(radius:CGFloat,dark:Bool,scale:CGFloat,c:CGFloat)->CGImage? {
        let key=TrailKey(radius:radius,dark:dark,scale:window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1)
        if let bitmap=Self.trails[key] { return bitmap }
        let large = radius > 20
        let image=NSImage(size:NSSize(width:2*c,height:2*c))
        image.lockFocus()
        func dot(_ angle:CGFloat, _ size:CGFloat, _ color:NSColor) {
            let r=size*scale
            color.setFill()
            NSBezierPath(ovalIn:NSRect(x:c+radius*cos(angle)-r,y:c+radius*sin(angle)-r,
                                       width:2*r,height:2*r)).fill()
        }
        for i in 0...40 {
            let u=CGFloat(i)/40
            let angle=0.85+(1-u)*(large ? 1.13 : 1.75)
            let color=NSColor(srgbRed:min(1,(242+26*u)/255),green:(104+75*u)/255,blue:(34+73*u)/255,alpha:1)
            dot(angle,1.5+u,color.withAlphaComponent(0.035*u))
            dot(angle,0.46+0.98*u,color.withAlphaComponent(0.94*u))
        }
        dot(0.85,3.3,orange.withAlphaComponent(0.22))
        dot(0.85,2,dark ? apricot : burntOrange)
        dot(0.85,1.12,.white)
        image.unlockFocus()
        guard let bitmap=image.cgImage(forProposedRect:nil,context:nil,hints:nil) else { return nil }
        if Self.trails.count>=16 { Self.trails.removeAll(keepingCapacity:true) }
        Self.trails[key]=bitmap
        return bitmap
    }

    func aurora(center:CGPoint, radius:CGFloat, moving:Bool, dark:Bool = true) {
        wantsLayer=true
        let scale:CGFloat=radius>20 ? 1.7 : radius<8 ? 0.78 : 1
        let side=2*ceil(radius+4*scale)
        let trail=CALayer()
        trail.bounds=CGRect(x:0,y:0,width:side,height:side)
        trail.position=center
        trail.contents=bitmap(radius:radius,dark:dark,scale:scale,c:side/2)
        layer?.addSublayer(trail)
        if moving {
            let spin=CABasicAnimation(keyPath:"transform.rotation.z")
            spin.fromValue=0
            spin.toValue = -2*Double.pi
            spin.timingFunction=CAMediaTimingFunction(name:.linear)
            // Use a common phase so opening or refreshing the popover never resets the orbit.
            spin.beginTime=floor(CACurrentMediaTime()/period)*period
            add(spin,to:trail,duration:period)
        }
    }

    private var state = ""
    func update(active:Bool, moving:Bool, style:ActivityStyle, layout:BarLayout, dark:Bool) {
        wantsLayer=true
        let next="\(active)-\(moving)-\(style)-\(layout)-\(dark)"
        guard next != state else { return }
        state=next
        if !active && style == .flow && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
           let old=layer?.sublayers?.first,old.animation(forKey:"activity") != nil {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.22)
            CATransaction.setCompletionBlock { old.removeFromSuperlayer() }
            let fade=CABasicAnimation(keyPath:"opacity")
            fade.fromValue=1
            fade.toValue=0
            fade.duration=0.22
            old.opacity=0
            old.add(fade,forKey:"fade")
            CATransaction.commit()
            return
        }
        layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        guard active else { return }
        let accent = dark ? orange : burntOrange
        let small = layout == .micro
        let r: CGFloat = small ? 7 : 10
        let center = CGPoint(x:r+1,y:11)
        switch style {
        case .orbit:
            let ring=CAShapeLayer()
            ring.bounds=CGRect(x:0,y:0,width:22,height:22)
            ring.position=center
            let path=CGMutablePath()
            path.addArc(center:CGPoint(x:11,y:11),radius:r-2.6,startAngle:.pi/2,endAngle: -.pi/12,clockwise:true)
            ring.path=path
            ring.lineCap = .round
            ring.fillColor=nil
            ring.lineWidth=1.4
            ring.strokeColor=accent.cgColor
            layer?.addSublayer(ring)
            if moving {
                let spin=CABasicAnimation(keyPath:"transform.rotation.z")
                spin.fromValue=0
                spin.toValue = -2*Double.pi
                spin.timingFunction=CAMediaTimingFunction(name:.linear)
                add(spin,to:ring,duration:period)
            }
        case .flow:
            aurora(center:center,radius:r-0.3,moving:moving,dark:dark)
        case .pulse:
            let scale:CGFloat = small ? 0.75 : 0.95
            let x:CGFloat = bounds.width<23 ? bounds.width-11*scale : 13
            addPulse(origin:CGPoint(x:x+scale,y:(small ? 1 : 0)+5.5*scale),scale:scale,moving:moving)
        }
    }
}
