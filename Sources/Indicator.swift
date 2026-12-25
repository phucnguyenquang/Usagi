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
                 _ phase: CGFloat, _ dark: Bool, _ layout: BarLayout, _ style: ActivityStyle) -> NSImage {
    let ink: NSColor = dark ? .white : .black
    let accent = dark ? mint : NSColor(srgbRed:0, green:0.53, blue:0.42, alpha:1)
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
    arc(radius, 0, 360, 1.55, ink.withAlphaComponent(0.26))
    arc(radius, 0, extent, 1.55, color)
    let orbit = active && style == .orbit
    let side: CGFloat = small ? (orbit ? 8 : 11) : (orbit ? 12 : 15)
    let rect = NSRect(x:center.x-side/2, y:center.y-side/2, width:side, height:side)
    marks[provider]?.draw(in:rect)
    if !dark { ink.setFill(); rect.fill(using:.sourceAtop) }
    if orbit {
        arc(radius-2.6, phase*360, 105, 1.4, accent)
    } else if active && style == .flow {
        // Keep a moving point visible on the track even when no quota remains.
        let span = extent > 0 ? extent : 360
        let head = phase * span
        let step = min(5, span/12)
        for i in 0..<8 {
            let angle = (span+head-CGFloat(i)*step).truncatingRemainder(dividingBy:span)
            arc(radius, angle, min(step,span-angle), 1.9, accent.withAlphaComponent(1-CGFloat(i)/8))
        }
        let theta = head * .pi/180
        let r = radius-0.75
        pill(NSRect(x:center.x+r*sin(theta)-1.75, y:center.y+r*cos(theta)-1.75, width:3.5, height:3.5), accent)
    } else if active || done {
        let scale: CGFloat = small ? 0.75 : 0.95
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.saveGState()
        ctx.translateBy(x:size.width < 23 ? size.width-11*scale : 13, y:small ? 1 : 0)
        ctx.scaleBy(x:scale,y:scale)
        pill(NSRect(x:0,y:0,width:11,height:11),NSColor(white:0.11,alpha:1))
        if active {
            waveform(1,5.5,phase*4 * .pi)
        } else {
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
