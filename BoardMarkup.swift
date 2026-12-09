import SwiftUI

struct BoardPoint: Codable, Equatable {
    var x: Double
    var y: Double
    init(_ point: CGPoint) { x = Double(point.x); y = Double(point.y) }
    var point: CGPoint { CGPoint(x: x, y: y) }
    var isValid: Bool { x.isFinite && y.isFinite && abs(x) <= 100_000 && abs(y) <= 100_000 }
}

// Board markup uses the same world coordinates as cards, independent of zoom.
struct BoardViewport {
    let center: CGPoint
    let scale: CGFloat
    let size: CGSize
    func screen(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - center.x) * scale + size.width / 2, y: (point.y - center.y) * scale + size.height / 2)
    }
    func world(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - size.width / 2) / scale + center.x, y: (point.y - size.height / 2) / scale + center.y)
    }
}

enum BoardMarkupTool: String, CaseIterable {
    case move, pen, highlight, circle, eraser
    var title: String {
        switch self { case .move: "Move"; case .pen: "Pen"; case .highlight: "Highlighter"; case .circle: "Circle"; case .eraser: "Eraser" }
    }
    var icon: String {
        switch self { case .move: "hand.draw"; case .pen: "pencil.tip"; case .highlight: "highlighter"; case .circle: "circle"; case .eraser: "eraser" }
    }
    var hint: String {
        switch self {
        case .move: "Drag cards or board notes to move them"
        case .pen: "Draw or write anywhere on the board"
        case .highlight: "Drag across anything to highlight it"
        case .circle: "Drag around a thought or connection"
        case .eraser: "Drag over markup to erase it"
        }
    }
}

struct BoardAnnotation: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case pen, highlight, circle, note }
    static let maximumText = 1_000
    static let maximumPoints = 4_096
    var id = UUID()
    var collectionID: UUID?
    var kind: Kind
    var color: WritingColor = .red
    var width: Double = 3
    var points: [BoardPoint]
    var text = ""
    var createdAt = Date()

    var isValid: Bool {
        guard width.isFinite, (1...40).contains(width), !points.isEmpty,
              points.count <= Self.maximumPoints, points.allSatisfy(\.isValid), text.count <= Self.maximumText else { return false }
        switch kind {
        case .note: return points.count == 1 && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .circle: return points.count == 2
        case .pen, .highlight: return true
        }
    }
    var bounds: CGRect {
        guard let first = points.first else { return .null }
        if kind == .note {
            return CGRect(x: first.point.x - TrailLayout.boardNoteWidth / 2, y: first.point.y - TrailLayout.boardNoteHeight / 2,
                          width: TrailLayout.boardNoteWidth, height: TrailLayout.boardNoteHeight)
        }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for point in points { minX = min(minX, point.x); maxX = max(maxX, point.x); minY = min(minY, point.y); maxY = max(maxY, point.y) }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
    var path: Path {
        if kind == .circle { return Path(ellipseIn: bounds) }
        return Path { path in
            guard let start = points.first else { return }
            path.move(to: start.point)
            for point in points.dropFirst() { path.addLine(to: point.point) }
        }
    }
    func moved(dx: Double, dy: Double) -> Self {
        var copy = self
        copy.points = points.map { BoardPoint(CGPoint(x: $0.x + dx, y: $0.y + dy)) }
        return copy
    }

    func erasing(from start: CGPoint, to end: CGPoint, radius: CGFloat) -> [Self] {
        if kind == .note { return intersectsSweep(from: start, to: end, radius: radius) ? [] : [self] }
        let samples: [BoardPoint]
        if kind == .circle {
            let count = max(64, min(Self.maximumPoints - 1, Int(ceil(.pi * max(bounds.width, bounds.height) / 4))))
            samples = (0...count).map { index in
                let angle = CGFloat(index) * 2 * .pi / CGFloat(count)
                return BoardPoint(CGPoint(x: bounds.midX + cos(angle) * bounds.width / 2,
                                          y: bounds.midY + sin(angle) * bounds.height / 2))
            }
        } else { samples = points }
        var ink = InkStroke(points: samples.map { InkPoint(x: $0.x, y: $0.y) },
                            appearance: InkAppearance(style: kind == .highlight ? .highlighter : .pen, color: color, width: width))
        ink.id = id
        let fragments = JournalStrokeEraser.removing(from: [ink], start: InkPoint(x: start.x, y: start.y),
                                                   end: InkPoint(x: end.x, y: end.y), width: Double(radius * 2))
        if fragments.count == 1, fragments[0].id == id { return [self] }
        return fragments.map { stroke in
            var fragment = self
            fragment.id = stroke.id
            fragment.points = stroke.points.map { BoardPoint(CGPoint(x: $0.x, y: $0.y)) }
            if kind == .circle { fragment.kind = .pen }
            return fragment
        }
    }

    // Test the entire eraser sweep, including between pointer samples. A circle's
    // empty center is not ink, and journal cards/threads never enter this test.
    func intersectsSweep(from a: CGPoint, to b: CGPoint, radius: CGFloat) -> Bool {
        let reach = radius + (kind == .note ? 0 : CGFloat(width) / 2)
        let sweepBounds = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            .insetBy(dx: -reach, dy: -reach)
        guard bounds.insetBy(dx: -reach, dy: -reach).intersects(sweepBounds) else { return false }
        let samples: [CGPoint]
        if kind == .note {
            if bounds.insetBy(dx: -radius, dy: -radius).contains(a) || bounds.insetBy(dx: -radius, dy: -radius).contains(b) { return true }
            samples = [CGPoint(x: bounds.minX, y: bounds.minY), CGPoint(x: bounds.maxX, y: bounds.minY),
                       CGPoint(x: bounds.maxX, y: bounds.maxY), CGPoint(x: bounds.minX, y: bounds.maxY),
                       CGPoint(x: bounds.minX, y: bounds.minY)]
        } else if kind == .circle {
            samples = (0...64).map { index in
                let angle = CGFloat(index) * .pi / 32
                return CGPoint(x: bounds.midX + cos(angle) * bounds.width / 2, y: bounds.midY + sin(angle) * bounds.height / 2)
            }
        } else { samples = points.map(\.point) }
        if samples.count == 1 { return Self.distance(samples[0], from: a, to: b) <= reach }
        return zip(samples, samples.dropFirst()).contains { c, d in Self.segmentDistance(a, b, c, d) <= reach }
    }
    private static func distance(_ p: CGPoint, from a: CGPoint, to b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy
        let t = length > 0 ? min(1, max(0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length)) : 0
        return hypot(p.x - a.x - t * dx, p.y - a.y - t * dy)
    }
    private static func segmentDistance(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> CGFloat {
        let ab = CGPoint(x: b.x - a.x, y: b.y - a.y), cd = CGPoint(x: d.x - c.x, y: d.y - c.y)
        let denominator = ab.x * cd.y - ab.y * cd.x
        if abs(denominator) > 0.000001 {
            let ac = CGPoint(x: c.x - a.x, y: c.y - a.y)
            let t = (ac.x * cd.y - ac.y * cd.x) / denominator
            let u = (ac.x * ab.y - ac.y * ab.x) / denominator
            if (0...1).contains(t) && (0...1).contains(u) { return 0 }
        }
        return min(distance(a, from: c, to: d), distance(b, from: c, to: d), distance(c, from: a, to: b), distance(d, from: a, to: b))
    }
}

struct BoardMarkupChange {
    var before: [BoardAnnotation]
    var after: [BoardAnnotation]
    var inverse: Self { Self(before: after, after: before) }
}

// Preview fragments while dragging, then commit the complete gesture once so
// Undo and Redo restore exact originals without changing other collections.
struct BoardEraserGesture {
    private var originals: [UUID: BoardAnnotation] = [:]
    private var replacements: [UUID: [BoardAnnotation]] = [:]

    func fragments(for mark: BoardAnnotation) -> [BoardAnnotation] { replacements[mark.id] ?? [mark] }

    mutating func erase(_ marks: [BoardAnnotation], from start: CGPoint, to end: CGPoint, radius: CGFloat) {
        for mark in marks {
            let before = fragments(for: mark)
            let after = before.flatMap { $0.erasing(from: start, to: end, radius: radius) }
            guard before != after else { continue }
            if originals[mark.id] == nil { originals[mark.id] = mark }
            replacements[mark.id] = after
        }
    }

    var change: BoardMarkupChange {
        let before = originals.values.sorted { $0.id.uuidString < $1.id.uuidString }
        return BoardMarkupChange(before: before, after: before.flatMap { replacements[$0.id] ?? [$0] })
    }
}

struct BoardMarkupHistory {
    private var past: [BoardMarkupChange] = []
    private var future: [BoardMarkupChange] = []
    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }
    mutating func record(_ change: BoardMarkupChange) {
        past.append(change)
        if past.count > 40 { past.removeFirst() }
        future.removeAll()
    }
    @MainActor mutating func undo(in journal: Journal) {
        guard let change = past.last else { return }
        guard journal.applyBoardMarkup(change.inverse) else { past.removeAll(); future.removeAll(); return }
        past.removeLast(); future.append(change)
    }
    @MainActor mutating func redo(in journal: Journal) {
        guard let change = future.last else { return }
        guard journal.applyBoardMarkup(change) else { past.removeAll(); future.removeAll(); return }
        future.removeLast(); past.append(change)
    }
}

extension Journal {
    @discardableResult func applyBoardMarkup(_ change: BoardMarkupChange) -> Bool {
        guard isReady, change.before != change.after, change.after.allSatisfy(\.isValid) else { return false }
        let beforeIDs = Set(change.before.map(\.id)), afterIDs = Set(change.after.map(\.id))
        guard beforeIDs.count == change.before.count, afterIDs.count == change.after.count,
              change.before.allSatisfy({ old in boardAnnotations.first { $0.id == old.id } == old }),
              change.after.allSatisfy({ new in beforeIDs.contains(new.id) || !boardAnnotations.contains { $0.id == new.id } }) else { return false }
        let removed = beforeIDs.union(afterIDs)
        var updated = boardAnnotations.filter { !removed.contains($0.id) } + change.after
        guard updated.count <= 3_000, updated.reduce(0, { $0 + $1.points.count }) <= 250_000 else {
            issue = "This board has a lot of markup. Erase some marks before adding more."
            return false
        }
        updated.sort { $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt < $1.createdAt }
        boardAnnotations = updated
        save()
        return true
    }
}

struct BoardMarkupDrawing: View {
    let annotations: [BoardAnnotation]
    let draft: BoardAnnotation?
    let viewport: BoardViewport
    var body: some View {
        Canvas { context, _ in
            context.translateBy(x: viewport.size.width / 2, y: viewport.size.height / 2)
            context.scaleBy(x: viewport.scale, y: viewport.scale)
            context.translateBy(x: -viewport.center.x, y: -viewport.center.y)
            for mark in annotations + (draft.map { [$0] } ?? []) where mark.kind != .note {
                var ink = context
                if mark.kind == .highlight { ink.blendMode = .multiply }
                let color = mark.color.color.opacity(mark.kind == .highlight ? TrailPalette.boardHighlightOpacity : 1)
                if mark.points.count == 1, let point = mark.points.first {
                    ink.fill(Path(ellipseIn: CGRect(x: point.point.x - mark.width / 2, y: point.point.y - mark.width / 2,
                                                  width: mark.width, height: mark.width)), with: .color(color))
                } else {
                    ink.stroke(mark.path, with: .color(color), style: StrokeStyle(lineWidth: mark.width, lineCap: .round, lineJoin: .round))
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct BoardMarkupPalette: View {
    @Binding var expanded: Bool
    @Binding var tool: BoardMarkupTool
    @Binding var color: WritingColor
    @Binding var bold: Bool
    let canUndo: Bool
    let canRedo: Bool
    let undo: () -> Void
    let redo: () -> Void
    let addNote: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if expanded {
                HStack(spacing: 0) {
                    ForEach(BoardMarkupTool.allCases, id: \.self) { item in
                        Button { tool = item; TrailFeedback.changedSelection() } label: {
                            Image(systemName: item.icon).frame(width: 44, height: 44)
                                .background(tool == item ? TrailPalette.confirmedThread.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 8))
                        }.help(item.title).accessibilityLabel(item.title)
                            .accessibilityAddTraits(tool == item ? .isSelected : [])
                    }
                    Button(action: addNote) { Image(systemName: "note.text.badge.plus").frame(width: 44, height: 44) }
                        .help("Add a board note").accessibilityLabel("Add Board Note")
                    Button { expanded = false } label: { Image(systemName: "checkmark").frame(width: 44, height: 44) }
                        .help("Finish markup").accessibilityLabel("Done with Markup")
                }
                Divider()
                HStack(spacing: 0) {
                    Menu {
                        ForEach(WritingColor.allCases, id: \.self) { ink in
                            Button { color = ink; TrailFeedback.changedSelection() } label: {
                                Label(ink.title, systemImage: color == ink ? "checkmark.circle.fill" : "circle.fill")
                            }.tint(ink.color)
                        }
                    } label: { Circle().fill(color.color).frame(width: 18, height: 18).frame(width: 44, height: 44) }
                        .accessibilityLabel("Markup color, \(color.title)")
                    Menu {
                        Button { bold = false } label: { Label("Fine", systemImage: bold ? "circle" : "checkmark.circle") }
                        Button { bold = true } label: { Label("Bold", systemImage: bold ? "checkmark.circle" : "circle") }
                    } label: { Image(systemName: "lineweight").frame(width: 44, height: 44) }
                        .accessibilityLabel("Markup thickness, \(bold ? "Bold" : "Fine")")
                    Button(action: undo) { Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44) }
                        .disabled(!canUndo).help("Undo markup").accessibilityLabel("Undo Markup")
                    Button(action: redo) { Image(systemName: "arrow.uturn.forward").frame(width: 44, height: 44) }
                        .disabled(!canRedo).help("Redo markup").accessibilityLabel("Redo Markup")
                    Text(tool.title).font(TrailTypography.caption).padding(.horizontal, 10)
                    Spacer(minLength: 0)
                }.frame(width: 308)
            } else {
                Button { expanded = true } label: {
                    Label("Markup", systemImage: "pencil.tip.crop.circle").font(TrailTypography.toolbar)
                        .padding(.horizontal, 14).frame(height: 44)
                }.accessibilityLabel("Show Board Markup Tools")
            }
        }
        .fixedSize(horizontal: true, vertical: true)
        .buttonStyle(.plain).foregroundStyle(TrailTheme.ink).padding(4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: TrailLayout.panelRadius))
        .shadow(color: TrailPalette.boardShadow.opacity(0.18), radius: 6, y: 3)
    }
}

struct BoardNoteDraft: Identifiable {
    var annotation: BoardAnnotation
    var isNew: Bool
    var id: UUID { annotation.id }
}

struct BoardNoteComposer: View {
    let draft: BoardNoteDraft
    let save: (String) -> Void
    let remove: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @FocusState private var focused: Bool
    init(draft: BoardNoteDraft, save: @escaping (String) -> Void, remove: @escaping () -> Void) {
        self.draft = draft; self.save = save; self.remove = remove
        _text = State(initialValue: draft.annotation.text)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Additional thoughts") {
                    TextEditor(text: $text).font(TrailTypography.body).focused($focused)
                        .frame(minHeight: 180).accessibilityLabel("Board note text")
                    Text("\(text.count) / \(BoardAnnotation.maximumText)").font(TrailTypography.caption)
                        .foregroundStyle(text.count > BoardAnnotation.maximumText ? TrailPalette.error : TrailTheme.mutedInk)
                }
                Text("This note stays with this board on this device. Drag it to place it beside a thought or connection.")
                    .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
                if !draft.isNew {
                    Button("Delete Board Note", role: .destructive) { remove(); dismiss() }
                }
            }.formStyle(.grouped)
                .navigationTitle(draft.isNew ? "Add Board Note" : "Edit Board Note")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction) }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { save(text.trimmingCharacters(in: .whitespacesAndNewlines)); dismiss() }
                            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.count > BoardAnnotation.maximumText)
                    }
                }.task { focused = true }
        }.font(TrailTypography.body).foregroundStyle(TrailTheme.ink)
            #if os(macOS)
            .frame(width: TrailLayout.dialogWidth, height: 440)
            #endif
    }
}

struct BoardNoteCard: View {
    let annotation: BoardAnnotation
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("BOARD NOTE", systemImage: "pencil").font(TrailTypography.boardCaption).tracking(1)
                .foregroundStyle(TrailTheme.mutedInk)
            Text(annotation.text).font(TrailTypography.boardAnnotation).lineLimit(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.padding(16).frame(width: TrailLayout.boardNoteWidth, height: TrailLayout.boardNoteHeight)
            .foregroundStyle(TrailTheme.ink).background(TrailPalette.boardNotePaper)
            .overlay(alignment: .top) { Rectangle().fill(TrailPalette.boardShadow.opacity(0.12)).frame(height: 2) }
            .shadow(color: TrailPalette.boardShadow.opacity(0.24), radius: 5, x: 2, y: 4)
            .contentShape(Rectangle())
    }
}
