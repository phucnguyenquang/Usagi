import AppKit

// One series per provider, model group and five-hour reset. Whole-percent
// readings are noisy over short spans. Keep only the last hour, at minute resolution.
struct QuotaTrend:Equatable {
    struct Point:Equatable {
        let time:Date
        let remaining:Int
    }
    let reset:Date
    private(set) var points=[Point]()
    mutating func record(_ value:Int,at time:Date) {
        if let last=points.last {
            guard time>=last.time else { return }
            if value>last.remaining || time.timeIntervalSince(last.time)>1800 {
                points.removeAll(keepingCapacity:true)
            } else if floor(time.timeIntervalSince1970/60)==floor(last.time.timeIntervalSince1970/60) {
                points.removeLast()
            }
        }
        if let first=points.first,time.timeIntervalSince(first.time)>3600 {
            points.removeAll { time.timeIntervalSince($0.time)>3600 }
        }
        points.append(Point(time:time,remaining:value))
    }

    // Project from the observation time, never from the time the popover opens.
    var projection:Point? {
        guard points.count>=3,let first=points.first,let last=points.last,
              last.remaining>0,reset>last.time else { return nil }
        let span=last.time.timeIntervalSince(first.time)
        let used=first.remaining-last.remaining
        guard span>=900,used>=2 else { return nil }
        let rate=Double(used)/span
        let exhaustion=last.time.addingTimeInterval(Double(last.remaining)/rate)
        if exhaustion<reset { return Point(time:exhaustion,remaining:0) }
        let left=Double(last.remaining)-rate*reset.timeIntervalSince(last.time)
        return Point(time:reset,remaining:Int(left.rounded()))
    }
}

struct QuotaInsight:Equatable {
    let title:String
    let detail:String
    let trend:QuotaTrend?
    let budget:String?
    var expandable:Bool { trend != nil }
}

extension QuotaCache {
    mutating func sampleTrends() {
        // A missing model group must not contribute history to its replacement.
        for key in trends.keys where !rows.contains(where:{ $0.key==key }) { trends[key]=nil }
        for row in rows where row.window=="5-hour" {
            guard let reset=row.reset,reset>updated,reset.timeIntervalSince(updated)<=18000,
                  (0...100).contains(row.remaining) else { trends[row.key]=nil;continue }
            if trends[row.key]?.reset != reset { trends[row.key]=QuotaTrend(reset:reset) }
            trends[row.key]?.record(row.remaining,at:updated)
        }
    }

    func insight(_ pair:OrbitPair,at now:Date,interval:TimeInterval)->QuotaInsight? {
        let short=pair.outer.flatMap { $0.window=="5-hour" && $0.reset != nil ? $0:nil }
        let week=pair.inner.flatMap { $0.window=="Weekly" && $0.reset != nil ? $0:nil }
        guard short != nil || week != nil else { return nil }
        guard !stale,updated<=now,now.timeIntervalSince(updated)<=interval else {
            return QuotaInsight(title:"Forecast paused",detail:"Waiting for a fresh reading",trend:nil,budget:nil)
        }
        var budget:String?
        if let week,let end=week.reset,end>now,(0...100).contains(week.remaining) {
            let days=end.timeIntervalSince(now)/86400
            if days>=1 {
                let daily=String(format:"%.1f",Double(week.remaining)/days)
                budget="Weekly budget · \(daily)% per day"
            } else {
                budget="Weekly quota · \(week.remaining)% until reset"
            }
        }
        if let short,let end=short.reset,end>now {
            if short.remaining==0 {
                return QuotaInsight(title:"5-hour quota used up",detail:budget ?? short.resetText(.time),trend:nil,budget:budget)
            }
            if let trend=trends[short.key],let projected=trend.projection {
                guard projected.time>now else {
                    return QuotaInsight(title:"Forecast paused",detail:"Waiting for a fresh reading",trend:nil,budget:nil)
                }
                let early=projected.time<end
                let title=early ? "May run out early":projected.remaining==0 ? "Close to the limit":"On track"
                let detail=early ? "5-hour limit around "+projected.time.formatted(date:.omitted,time:.shortened)
                    : "About \(projected.remaining)% left at the 5-hour reset"
                return QuotaInsight(title:title,detail:detail,trend:trend,budget:budget)
            }
            return QuotaInsight(title:"Learning your pace",detail:budget ?? "Needs more 5-hour usage data",trend:nil,budget:budget)
        }
        if let budget { return QuotaInsight(title:"Weekly pace",detail:budget,trend:nil,budget:budget) }
        return QuotaInsight(title:"Waiting for reset",detail:"No current forecast",trend:nil,budget:nil)
    }
}

// A static plot. AppKit redraws it only when the visible data or size changes.
final class ForecastPlot:NSView {
    override var isFlipped:Bool { true }
    private(set) var trend:QuotaTrend?
    private var budget:String?
    func update(_ series:QuotaTrend,info:QuotaInsight) {
        trend=series
        budget=info.budget
        frame.size.height=budget==nil ? 122:148
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        let last=series.points.last.map { "\($0.remaining)% remaining" } ?? ""
        setAccessibilityLabel(["5-hour forecast",last,info.detail,budget].compactMap{$0}.joined(separator:" · "))
        needsDisplay=true
    }

    var ink=NSColor.labelColor
    var accent=NSColor.labelColor

    override func draw(_ dirtyRect:NSRect) {
        guard let trend,let start=trend.points.first,let last=trend.points.last,
              let end=trend.projection else { return }
        func label(_ value:String,_ y:CGFloat,_ size:CGFloat,_ color:NSColor,right:Bool=false) {
            let text=NSAttributedString(string:value,attributes:[.font:NSFont.systemFont(ofSize:size,weight:.medium),.foregroundColor:color])
            text.draw(at:NSPoint(x:right ? bounds.width-6-text.size().width:6,y:y))
        }
        label("5-hour forecast",5,12,ink)
        label("– –   Projected",5,11.5,accent,right:true)
        if let budget { label(budget,120,12,ink) }
        let span=end.time.timeIntervalSince(start.time)
        let range=CGFloat(max(10,start.remaining-end.remaining))
        func point(_ p:QuotaTrend.Point)->CGPoint {
            let fraction=p.time.timeIntervalSince(start.time)/span
            return CGPoint(x:8+(bounds.width-16)*fraction,y:35+52*CGFloat(start.remaining-p.remaining)/range)
        }
        let grid=NSBezierPath()
        for y in [35,61,87] {
            grid.move(to:CGPoint(x:8,y:CGFloat(y)));grid.line(to:CGPoint(x:bounds.width-8,y:CGFloat(y)))
        }
        ink.withAlphaComponent(0.13).setStroke();grid.lineWidth=0.6;grid.stroke()
        let line=NSBezierPath()
        line.move(to:point(start))
        for p in trend.points.dropFirst() { line.line(to:point(p)) }
        line.lineWidth=2.5;line.lineJoinStyle = .round
        accent.setStroke();line.stroke()
        let forecast=NSBezierPath()
        forecast.move(to:point(last));forecast.line(to:point(end))
        forecast.lineWidth=2;forecast.setLineDash([4,3],count:2,phase:0);forecast.stroke()
        for p in [last,end] {
            let pos=point(p)
            accent.setFill()
            NSBezierPath(ovalIn:NSRect(x:pos.x-3,y:pos.y-3,width:6,height:6)).fill()
        }
        for p in [start,end] {
            let stamp=p.time.formatted(date:.omitted,time:.shortened)
            label("\(p.remaining)% · "+stamp,95,11,ink,right:p==end)
        }
    }
}
