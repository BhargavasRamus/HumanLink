import SwiftUI
#if os(iOS)
import PencilKit
#endif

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
            let range = PKEraserTool.EraserType.vector.validWidthRange
            return PKEraserTool(.vector, width: min(range.upperBound, max(range.lowerBound, CGFloat(width))))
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

// Hit-test the swept eraser segment in paper coordinates, including the ink's
// radius. Sparse pointer events must still erase a stroke crossed between them.
enum JournalStrokeEraser {
    static func removing(from strokes: [InkStroke], start: InkPoint, end: InkPoint, width: Double) -> [InkStroke] {
        guard width.isFinite, width > 0, [start.x, start.y, end.x, end.y].allSatisfy(\.isFinite) else { return strokes }
        return strokes.filter { stroke in
            guard let first = stroke.points.first else { return true }
            let radius = (width + stroke.appearance.width) / 2
            if stroke.points.count == 1 {
                return distanceSquared(first, to: start, end) > radius * radius
            }
            for (a, b) in zip(stroke.points, stroke.points.dropFirst()) {
                let dx = end.x - start.x, dy = end.y - start.y
                let sx = b.x - a.x, sy = b.y - a.y
                let cross = dx * sy - dy * sx
                if cross != 0 {
                    let ax = a.x - start.x, ay = a.y - start.y
                    let t = (ax * sy - ay * sx) / cross
                    let u = (ax * dy - ay * dx) / cross
                    if (0...1).contains(t), (0...1).contains(u) { return false }
                }
                let distance = min(distanceSquared(a, to: start, end), distanceSquared(b, to: start, end),
                                   distanceSquared(start, to: a, b), distanceSquared(end, to: a, b))
                if distance <= radius * radius { return false }
            }
            return true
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
