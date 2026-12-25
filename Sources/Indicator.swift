import AppKit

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
    let image = NSImage(size: NSSize(width: 18, height: 18))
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
            path.lineWidth=1.8;path.lineCapStyle = .round;mint.setStroke();path.stroke()
        }
        ctx.restoreGState()
    }
    if layout == .compact || layout == .numeric {
        let label = (n.map { String($0) + (layout == .compact ? "%" : "") } ?? "—") as NSString
        let attrs: [NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize:11.5,weight:.medium),.foregroundColor:color]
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
            bar.backgroundColor=mint.cgColor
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

    func update(active:Bool, moving:Bool, style:ActivityStyle, layout:BarLayout, quota:Int?, dark:Bool) {
        wantsLayer=true
        layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        guard active else { return }
        let accent = dark ? mint : NSColor(srgbRed:0,green:0.53,blue:0.42,alpha:1)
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
            // Interpolate along the remaining arc. Reverse smoothly at partial quota endpoints.
            let fraction = (quota ?? 0)>0 ? Double(quota ?? 0)/100 : 1
            func point(_ t:Double) -> CGPoint {
                let angle = fraction == 1 ? t*2*Double.pi : fraction*Double.pi*(1-cos(2*Double.pi*t))
                return CGPoint(x:center.x+(r-0.75)*sin(angle),y:center.y+(r-0.75)*cos(angle))
            }
            for i in (0...5).reversed() {
                let dot=CALayer()
                let size:CGFloat = i==0 ? 3.5 : 2
                dot.bounds=CGRect(x:0,y:0,width:size,height:size)
                dot.cornerRadius=size/2
                dot.backgroundColor=accent.withAlphaComponent(1-Double(i)/6).cgColor
                let delay=Double(i)/80
                dot.position=point(0.25-delay)
                layer?.addSublayer(dot)
                if moving {
                    let path=CAKeyframeAnimation(keyPath:"position")
                    path.values=(0...64).map { NSValue(point:point(Double($0)/64-delay)) }
                    add(path,to:dot,duration:period)
                }
            }
        case .pulse:
            let scale:CGFloat = small ? 0.75 : 0.95
            let x:CGFloat = bounds.width<23 ? bounds.width-11*scale : 13
            addPulse(origin:CGPoint(x:x+scale,y:(small ? 1 : 0)+5.5*scale),scale:scale,moving:moving)
        }
    }
}
