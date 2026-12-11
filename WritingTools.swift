import SwiftUI
import PencilKit

enum WritingStyle: String, Codable, CaseIterable {
    case pen, pencil, highlighter, eraser
    var title: String {
        switch self { case .pen: "Pen"; case .pencil: "Pencil"; case .highlighter: "Highlighter"; case .eraser: "Eraser" }
    }
    var icon: String {
        switch self { case .pen: "pencil.tip"; case .pencil: "pencil"; case .highlighter: "highlighter"; case .eraser: "eraser" }
    }
    var defaultWidth: Double {
        switch self { case .pen: 3; case .pencil: 2; case .highlighter: 18; case .eraser: 20 }
    }
    var widthRange: ClosedRange<Double> {
        switch self { case .highlighter: 8...36; case .eraser: 8...48; default: 1...12 }
    }
    var opacity: Double {
        switch self { case .pen: 1; case .pencil: 0.65; case .highlighter: 0.3; case .eraser: 0 }
    }
}

enum WritingColor: String, Codable, CaseIterable {
    case brown, black, blue, red, green, yellow
    var title: String { rawValue.capitalized }
    var color: Color { TrailPalette.writing(self) }

}

struct InkAppearance: Codable, Equatable {
    var style: WritingStyle = .pen
    var color: WritingColor = .brown
    var width: Double = 3

    #if os(iOS)
    var pencilTool: any PKTool {
        if style == .eraser {
            let range = PKEraserTool.EraserType.bitmap.validWidthRange
            return PKEraserTool(.bitmap, width: min(range.upperBound, max(range.lowerBound, CGFloat(width))))
        }
        let type: PKInkingTool.InkType
        switch style {
        case .pen: type = .pen
        case .pencil: type = .pencil
        case .highlighter: type = .marker
        case .eraser: type = .pen // The eraser returns above, before constructing ink.
        }
        return PKInkingTool(type, color: UIColor(color.color), width: width)
    }
    #endif
}

// Clear just the visible sheet, retaining the portions of legacy strokes that
// cross a page boundary. Native bitmap-erasure masks remain part of each stroke.
enum JournalInkPageClear {
    static func desktop(_ strokes: [InkStroke], in rect: CGRect) -> [InkStroke] {
        strokes.flatMap { stroke -> [InkStroke] in
            guard let first = stroke.points.first else { return [stroke] }
            func inside(_ y: Double) -> Bool { y >= rect.minY && y < rect.maxY }
            if stroke.points.count == 1 { return inside(first.y) ? [] : [stroke] }
            var fragments: [[InkPoint]] = [], current: [InkPoint] = []
            var changed = false
            func finish() { if !current.isEmpty { fragments.append(current); current = [] } }
            for (a, b) in zip(stroke.points, stroke.points.dropFirst()) {
                let dy = b.y - a.y
                var cuts = [0.0, 1.0]
                if dy != 0 {
                    for edge in [rect.minY, rect.maxY] {
                        let t = (edge - a.y) / dy
                        if t > 0 && t < 1 { cuts.append(t) }
                    }
                }
                cuts.sort()
                func point(_ t: Double) -> InkPoint { InkPoint(x: a.x + (b.x - a.x) * t, y: a.y + dy * t) }
                for (lo, hi) in zip(cuts, cuts.dropFirst()) {
                    if inside(point((lo + hi) / 2).y) { changed = true; finish() }
                    else {
                        let start = point(lo), end = point(hi)
                        if current.last != start { current.append(start) }
                        current.append(end)
                    }
                }
            }
            guard changed else { return [stroke] }
            finish()
            return fragments.map { points in
                var clip = stroke.verticalClip ?? InkVerticalClip(minY: -Double(JournalSecurityLimits.maximumPageHeight), maxY: Double(JournalSecurityLimits.maximumPageHeight))
                if points.allSatisfy({ $0.y <= rect.minY }) { clip.maxY = min(clip.maxY, rect.minY) }
                else { clip.minY = max(clip.minY, rect.maxY) }
                return InkStroke(points: points, appearance: stroke.appearance, verticalClip: clip)
            }
        }
    }

    static func pencil(_ drawing: PKDrawing, in rect: CGRect) -> PKDrawing {
        PKDrawing(strokes: drawing.strokes.compactMap { stroke in
            guard stroke.renderBounds.intersects(rect) else { return stroke }
            guard !rect.contains(stroke.renderBounds) else { return nil }
            var inverse = stroke.transform.inverted()
            let cut = CGPath(rect: rect, transform: &inverse)
            let base = stroke.mask?.cgPath ?? CGPath(rect: stroke.renderBounds.insetBy(dx: -1, dy: -1).applying(inverse), transform: nil)
            #if os(iOS)
            let rule: CGPathFillRule = stroke.mask?.usesEvenOddFillRule == true ? .evenOdd : .winding
            #else
            let rule: CGPathFillRule = stroke.mask?.windingRule == .evenOdd ? .evenOdd : .winding
            #endif
            let remaining = base.subtracting(cut, using: rule)
            #if os(iOS)
            let mask = UIBezierPath(cgPath: remaining)
            #else
            let mask = NSBezierPath(cgPath: remaining)
            #endif
            return PKStroke(ink: stroke.ink, path: stroke.path, transform: stroke.transform, mask: mask, randomSeed: stroke.randomSeed)
        })
    }
}

// Subtract the swept eraser from each polyline in paper coordinates. Interpolate
// cut points so even a stroke containing only two distant samples can be trimmed.
enum JournalStrokeEraser {
    static func removing(from strokes: [InkStroke], start: InkPoint, end: InkPoint, width: Double, within bounds: CGRect? = nil) -> [InkStroke] {
        guard width.isFinite, width > 0, [start.x, start.y, end.x, end.y].allSatisfy(\.isFinite) else { return strokes }
        let sweep = Sweep(start: start, end: end)
        return strokes.flatMap { stroke -> [InkStroke] in
            guard let first = stroke.points.first, stroke.appearance.width.isFinite,
                  stroke.appearance.width >= 0,
                  stroke.points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return [stroke] }
            // Include the ink radius so rounded fragment caps do not leave a mark
            // inside the erased area. Nothing is painted over the underlying page.
            let radius = (width + stroke.appearance.width) / 2
            if stroke.points.count == 1 {
                if let bounds, !bounds.contains(CGPoint(x: first.x, y: first.y)) { return [stroke] }
                return distanceSquared(first, to: start, end) > radius * radius ? [stroke] : []
            }
            var changed = false
            var fragments: [[InkPoint]] = []
            var points: [InkPoint] = []
            func append(_ point: InkPoint) {
                if let last = points.last, abs(last.x - point.x) < 1e-8, abs(last.y - point.y) < 1e-8 { return }
                points.append(point)
            }
            func finishFragment() {
                if !points.isEmpty { fragments.append(points); points = [] }
            }
            for (a, b) in zip(stroke.points, stroke.points.dropFirst()) {
                let swept = sweep.interval(from: a, to: b, radius: radius)
                let cut: ClosedRange<Double>?
                if let swept, let bounds { cut = clipped(swept, from: a, to: b, bounds: bounds) }
                else { cut = swept }
                guard let cut, cut.upperBound - cut.lowerBound > 1e-8 else {
                    append(a); append(b)
                    continue
                }
                changed = true
                if cut.lowerBound > 0 {
                    append(a); append(interpolate(a, b, at: cut.lowerBound))
                }
                finishFragment()
                if cut.upperBound < 1 {
                    append(interpolate(a, b, at: cut.upperBound)); append(b)
                }
            }
            guard changed else { return [stroke] }
            finishFragment()
            // New IDs let Undo replace all fragments with their exact original
            // stroke, and let the editor detect a trim that keeps the same count.
            return fragments.map { points in
                var clip = stroke.verticalClip
                if let bounds {
                    var limited = clip ?? InkVerticalClip(minY: -Double(JournalSecurityLimits.maximumPageHeight), maxY: Double(JournalSecurityLimits.maximumPageHeight))
                    if points.allSatisfy({ $0.y >= bounds.maxY }) { limited.minY = max(limited.minY, bounds.maxY); clip = limited }
                    else if points.allSatisfy({ $0.y <= bounds.minY }) { limited.maxY = min(limited.maxY, bounds.minY); clip = limited }
                }
                return InkStroke(points: points, appearance: stroke.appearance, verticalClip: clip)
            }
        }
    }

    private static func clipped(_ interval: ClosedRange<Double>, from a: InkPoint, to b: InkPoint, bounds: CGRect) -> ClosedRange<Double>? {
        var lo = interval.lowerBound, hi = interval.upperBound
        for (origin, delta, minimum, maximum) in [(a.x, b.x - a.x, bounds.minX, bounds.maxX), (a.y, b.y - a.y, bounds.minY, bounds.maxY)] {
            if delta == 0 { if origin < minimum || origin >= maximum { return nil } }
            else {
                let t1 = (minimum - origin) / delta, t2 = (maximum - origin) / delta
                lo = max(lo, min(t1, t2)); hi = min(hi, max(t1, t2))
                if lo >= hi { return nil }
            }
        }
        return lo...hi
    }

    private static func interpolate(_ a: InkPoint, _ b: InkPoint, at t: Double) -> InkPoint {
        InkPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    private struct Sweep {
        let start: InkPoint
        let end: InkPoint
        let length: Double
        let axis: InkPoint

        init(start: InkPoint, end: InkPoint) {
            self.start = start; self.end = end
            length = hypot(end.x - start.x, end.y - start.y)
            axis = length > 0 ? InkPoint(x: (end.x - start.x) / length, y: (end.y - start.y) / length) : InkPoint(x: 1, y: 0)
        }

        func interval(from a: InkPoint, to b: InkPoint, radius: Double) -> ClosedRange<Double>? {
            // A capsule is a rectangle joined to two circular end caps. Its
            // intersection with a line segment is a single contiguous interval.
            var intervals: [ClosedRange<Double>] = []
            if let cut = circleInterval(from: a, to: b, center: start, radius: radius) { intervals.append(cut) }
            if length > 0 {
                if let cut = circleInterval(from: a, to: b, center: end, radius: radius) { intervals.append(cut) }
                func local(_ p: InkPoint) -> InkPoint {
                    let x = p.x - start.x, y = p.y - start.y
                    return InkPoint(x: x * axis.x + y * axis.y, y: y * axis.x - x * axis.y)
                }
                let p = local(a), q = local(b)
                var lower = 0.0, upper = 1.0
                var intersects = true
                for (origin, delta, minimum, maximum) in [(p.x, q.x - p.x, 0.0, length), (p.y, q.y - p.y, -radius, radius)] {
                    if delta == 0 {
                        if origin < minimum || origin > maximum { intersects = false; break }
                    } else {
                        let t1 = (minimum - origin) / delta, t2 = (maximum - origin) / delta
                        lower = max(lower, min(t1, t2)); upper = min(upper, max(t1, t2))
                        if lower > upper { intersects = false; break }
                    }
                }
                if intersects { intervals.append(lower...upper) }
            }
            guard let lower = intervals.map(\.lowerBound).min(), let upper = intervals.map(\.upperBound).max() else { return nil }
            return lower...upper
        }

        private func circleInterval(from a: InkPoint, to b: InkPoint, center: InkPoint, radius: Double) -> ClosedRange<Double>? {
            let dx = b.x - a.x, dy = b.y - a.y, x = a.x - center.x, y = a.y - center.y
            let aa = dx * dx + dy * dy
            let cc = x * x + y * y - radius * radius
            guard aa > 0 else { return cc <= 0 ? 0...1 : nil }
            let bb = 2 * (x * dx + y * dy)
            let discriminant = bb * bb - 4 * aa * cc
            guard discriminant >= 0 else { return nil }
            let root = sqrt(discriminant)
            let lower = max(0, (-bb - root) / (2 * aa)), upper = min(1, (-bb + root) / (2 * aa))
            return lower <= upper ? lower...upper : nil
        }
    }

    private static func distanceSquared(_ point: InkPoint, to a: InkPoint, _ b: InkPoint) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y
        let length = dx * dx + dy * dy
        let t = length > 0 ? min(1, max(0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / length)) : 0
        let x = point.x - a.x - t * dx, y = point.y - a.y - t * dy
        return x * x + y * y
    }
}

// Keep only the strokes changed by each gesture, rather than full-page snapshots.
// A remote replacement invalidates this editor's history before it can undo it.
struct JournalInkHistory {
    private struct Edit {
        var added: Set<UUID>
        var removed: [(index: Int, stroke: InkStroke)]
    }
    private var edits: [Edit] = []
    private var expectedIDs: [UUID]?
    private static let maximumEdits = 50

    mutating func record(before: [InkStroke], after: [InkStroke]) {
        let beforeIDs = before.map(\.id), afterIDs = after.map(\.id)
        if let expectedIDs, expectedIDs != beforeIDs { edits = [] }
        expectedIDs = afterIDs
        let old = Set(beforeIDs), new = Set(afterIDs)
        let removed = before.enumerated().filter { !new.contains($0.element.id) }.map { (index: $0.offset, stroke: $0.element) }
        let added = new.subtracting(old)
        guard !added.isEmpty || !removed.isEmpty else { return }
        edits.append(Edit(added: added, removed: removed))
        if edits.count > Self.maximumEdits { edits.removeFirst() }
    }

    @discardableResult mutating func undo(_ strokes: inout [InkStroke]) -> Bool {
        guard expectedIDs == strokes.map(\.id) else { edits = []; expectedIDs = nil; return false }
        guard let edit = edits.popLast() else { return false }
        strokes.removeAll { edit.added.contains($0.id) }
        for removed in edit.removed { strokes.insert(removed.stroke, at: min(removed.index, strokes.count)) }
        expectedIDs = strokes.map(\.id)
        return true
    }
}
