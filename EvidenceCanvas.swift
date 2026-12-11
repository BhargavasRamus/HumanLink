import SwiftUI
import ImageIO

struct EvidenceCanvas: View {
    @ObservedObject var journal: Journal
    let entries: [Entry]
    let threads: [JournalThread]
    let collectionID: UUID?
    let selectedID: UUID?
    let focusRequest: BoardFocusRequest?
    let select: (UUID) -> Void
    let inspect: (UUID) -> Void
    let open: (UUID) -> Void
    let review: (JournalThread) -> Void
    let connect: (UUID, UUID) -> Void
    @State private var automatic: [UUID: BoardPlacement] = [:]
    @State private var live: [UUID: BoardPlacement] = [:]
    @State private var zoom: CGFloat = 1
    @State private var followsGraphFit = true
    @State private var center = CGPoint.zero
    @State private var panOrigin: CGPoint?
    @State private var draggedID: UUID?
    @State private var dragOrigin: BoardPlacement?
    @State private var linkSource: UUID?
    @State private var linkStart: CGPoint?
    @State private var linkEnd: CGPoint?
    @State private var showExplanations = true
    @GestureState private var magnification: CGFloat = 1
    @State private var markupExpanded = false
    @State private var markupTool: BoardMarkupTool = .pen
    @State private var markupColor: WritingColor = .red
    @State private var boldMarkup = false
    @State private var markupHistory = BoardMarkupHistory()
    @State private var activeMark: BoardAnnotation?
    @State private var drawingViewport: BoardViewport?
    @State private var lastEraserPoint: CGPoint?
    @State private var eraserGesture = BoardEraserGesture()
    @State private var cancelledMarkupGesture = false
    @State private var noteDraft: BoardNoteDraft?
    @State private var movingNote: BoardAnnotation?
    @State private var noteDragOrigin: BoardAnnotation?
    @Environment(\.scenePhase) private var scenePhase

    private var graphKey: String {
        journal.entries.map { $0.id.uuidString }.sorted().joined() + journal.threads.map {
            $0.sourceID.uuidString + $0.targetID.uuidString
        }.sorted().joined()
    }
    private var placements: [UUID: BoardPlacement] {
        automatic.merging(journal.boardPlacements.filter { $0.value.isValid }, uniquingKeysWith: { _, saved in saved })
            .merging(live, uniquingKeysWith: { _, moved in moved })
    }
    private var scale: CGFloat { clampedZoom(zoom * magnification) }
    private var marking: Bool { markupExpanded && markupTool != .move }
    private var annotations: [BoardAnnotation] {
        journal.boardAnnotations.filter { $0.collectionID == collectionID }.flatMap { eraserGesture.fragments(for: $0) }.map {
            if let moved = movingNote, moved.id == $0.id { return moved }
            return $0
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let positions = placements
            let routes = EvidenceLayout.routes(entries: entries, threads: threads, placements: positions)
            let visibleWorld = CGRect(x: center.x - proxy.size.width / (2 * scale), y: center.y - proxy.size.height / (2 * scale),
                                      width: proxy.size.width / scale, height: proxy.size.height / scale).insetBy(dx: -320, dy: -320)
            let visibleEntries = entries.filter { entry in
                positions[entry.id].map { EvidenceLayout.cardRect(entry, at: $0).intersects(visibleWorld) } ?? false
            }
            ZStack {
                CorkSurface()
                    .contentShape(Rectangle()).gesture(panGesture)
                threadDrawing(routes, positions: positions, size: proxy.size).allowsHitTesting(false)
                ForEach(routes) { route in
                    let path = screenPath(route, size: proxy.size)
                    path.strokedPath(StrokeStyle(lineWidth: 28)).fill(.clear)
                        .contentShape(path.strokedPath(StrokeStyle(lineWidth: 28)))
                        .onTapGesture { review(route.thread) }
                        .gesture(panGesture)
                        .accessibilityHidden(true)
                }
                if showExplanations {
                    ForEach(routes.filter { visibleWorld.contains($0.label) }) { route in
                        connectionLabel(route)
                            .rotationEffect(.degrees(route.angle)).scaleEffect(scale)
                            .position(screen(route.label, size: proxy.size)).zIndex(7)
                    }
                }
                ForEach(visibleEntries) { entry in
                    if let placement = positions[entry.id] {
                        let cardSize = EvidenceLayout.cardSize(entry)
                        EvidencePaperCard(entry: entry, group: journal.groups.first { $0.id == entry.groupID }?.name,
                                          count: threads.filter { $0.otherEntryID(from: entry.id) != nil }.count,
                                          selected: selectedID == entry.id, cloudOnly: journal.isCloudOnly(entry.id))
                            .overlay(alignment: .top) {
                                EvidencePin(color: pinColor(entry.id))
                                    .frame(width: 44, height: 44).contentShape(Rectangle()).offset(y: -22)
                                    .highPriorityGesture(pinGesture(entry.id, size: proxy.size))
                                    .accessibilityHidden(true)
                            }
                            .rotationEffect(.degrees(placement.rotation), anchor: .top)
                            .scaleEffect(scale, anchor: .top)
                            .frame(width: cardSize.width * scale, height: cardSize.height * scale, alignment: .top)
                            .position(screen(CGPoint(x: CGFloat(placement.x), y: CGFloat(placement.y) + cardSize.height / 2), size: proxy.size))
                            .zIndex(draggedID == entry.id ? 6 : (selectedID == entry.id ? 4 : 2))
                            .onTapGesture(count: 2) { open(entry.id) }
                            .onTapGesture { select(entry.id) }
                            .gesture(cardGesture(entry, placement: placement))
                            .contextMenu {
                                Button("Open Note", systemImage: "doc.text") { open(entry.id) }
                                Button("Follow This Thought", systemImage: "point.3.connected.trianglepath.dotted") { inspect(entry.id) }
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(entry.threadTitle). \(entry.question). \(threads.filter { $0.otherEntryID(from: entry.id) != nil }.count) connections.")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { select(entry.id) }
                            .accessibilityAction(named: "Open Note") { open(entry.id) }
                            .accessibilityAction(named: "Follow This Thought") { inspect(entry.id) }
                            .accessibilityAction(named: "Move Left") { move(entry.id, placement: placement, dx: -40, dy: 0) }
                            .accessibilityAction(named: "Move Right") { move(entry.id, placement: placement, dx: 40, dy: 0) }
                            .accessibilityAction(named: "Move Up") { move(entry.id, placement: placement, dx: 0, dy: -40) }
                            .accessibilityAction(named: "Move Down") { move(entry.id, placement: placement, dx: 0, dy: 40) }
                    }
                }
                ForEach(routes) { route in
                    routePin(route.start, color: route.thread.status.color, noteID: route.thread.sourceID, size: proxy.size)
                    routePin(route.end, color: route.thread.status.color, noteID: route.thread.targetID, size: proxy.size)
                }
                markupLayer(viewport: BoardViewport(center: center, scale: scale, size: proxy.size))
                    .zIndex(10)
            }
            .coordinateSpace(name: "evidence-viewport").clipped()
            .simultaneousGesture(MagnificationGesture().updating($magnification) { value, state, _ in state = value }
                .onEnded { value in followsGraphFit = false; zoom = clampedZoom(zoom * value) })
            .overlay(alignment: .bottomTrailing) { zoomControls(size: proxy.size).padding(TrailLayout.boardControlInset) }
            .overlay(alignment: .topLeading) {
                Group {
                    if markupExpanded {
                        ScrollView(.horizontal, showsIndicators: false) { markupPalette }
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(width: max(0, min(proxy.size.width - 2 * TrailLayout.boardControlInset,
                                                     CGFloat(BoardMarkupTool.allCases.count + 2) * TrailLayout.touchTarget + 2 * TrailLayout.toolbarVerticalPadding)), alignment: .leading)
                    } else {
                        markupPalette
                    }
                }.padding(TrailLayout.boardControlInset)
            }
            .overlay(alignment: .bottomLeading) {
                if proxy.size.width > 700 {
                    Text(markupExpanded ? markupTool.hint : "Drag cards to arrange · Drag pins to connect · Pinch to zoom")
                        .font(TrailTypography.caption).foregroundStyle(TrailTheme.ink).lineLimit(1)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(.regularMaterial, in: Capsule()).padding(16).padding(.trailing, 250)
                        .allowsHitTesting(false)
                }
            }
            .task(id: graphKey) {
                automatic = EvidenceLayout.arrange(entries: journal.entries, threads: journal.threads)
                if followsGraphFit { fit(size: proxy.size) }
            }
            .onChange(of: proxy.size) { _, size in if followsGraphFit { fit(size: size) } }
            .onChange(of: magnification) { _, value in if value != 1 { cancelMarkupGesture(retainViewport: true) } }
            .onChange(of: markupExpanded) { _, _ in cancelMarkupGesture() }
            .onChange(of: markupTool) { old, tool in
                cancelMarkupGesture()
                if tool == .highlight { markupColor = .yellow }
                else if old == .highlight && markupColor == .yellow { markupColor = .red }
            }
            .onChange(of: scenePhase) { _, phase in if phase != .active { cancelMarkupGesture() } }
            .onChange(of: journal.isReady) { _, ready in
                if !ready { cancelMarkupGesture(); noteDraft = nil; movingNote = nil; markupHistory = BoardMarkupHistory() }
            }
            .onChange(of: focusRequest) { _, request in
                guard let request, let placement = positions[request.id], let note = entries.first(where: { $0.id == request.id }) else { return }
                followsGraphFit = false
                center = CGPoint(x: CGFloat(placement.x), y: CGFloat(placement.y) + EvidenceLayout.cardSize(note).height / 2)
                zoom = max(zoom, 0.7)
            }
        }
        .sheet(item: $noteDraft) { draft in
            BoardNoteComposer(draft: draft, save: { text in
                var updated = draft.annotation; updated.text = text
                commitMarkup(BoardMarkupChange(before: draft.isNew ? [] : [draft.annotation], after: [updated]))
                markupTool = .move
            }, remove: { commitMarkup(BoardMarkupChange(before: [draft.annotation], after: [])) })
        }
    }

    private var markupPalette: some View {
        BoardMarkupPalette(expanded: $markupExpanded, tool: $markupTool, color: $markupColor, bold: $boldMarkup,
                           canUndo: markupHistory.canUndo, canRedo: markupHistory.canRedo,
                           undo: { markupHistory.undo(in: journal) }, redo: { markupHistory.redo(in: journal) },
                           addNote: addBoardNote)
    }

    @ViewBuilder private func markupLayer(viewport: BoardViewport) -> some View {
        ZStack {
            ForEach(annotations.filter { $0.kind == .note }) { note in
                BoardNoteCard(annotation: note)
                    .scaleEffect(viewport.scale)
                    .frame(width: TrailLayout.boardNoteWidth * viewport.scale, height: TrailLayout.boardNoteHeight * viewport.scale)
                    .position(viewport.screen(note.points[0].point))
                    .onTapGesture { noteDraft = BoardNoteDraft(annotation: note, isNew: false) }
                    .gesture(boardNoteGesture(note, viewport: viewport))
                    .contextMenu {
                        Button("Edit Board Note", systemImage: "pencil") { noteDraft = BoardNoteDraft(annotation: note, isNew: false) }
                        Button("Delete Board Note", systemImage: "trash", role: .destructive) {
                            commitMarkup(BoardMarkupChange(before: [note], after: []))
                        }
                    }
                    .accessibilityElement(children: .ignore).accessibilityLabel("Board note. \(note.text)")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { noteDraft = BoardNoteDraft(annotation: note, isNew: false) }
                    .accessibilityAction(named: "Move Left") { moveBoardNote(note, dx: -40, dy: 0) }
                    .accessibilityAction(named: "Move Right") { moveBoardNote(note, dx: 40, dy: 0) }
                    .accessibilityAction(named: "Move Up") { moveBoardNote(note, dx: 0, dy: -40) }
                    .accessibilityAction(named: "Move Down") { moveBoardNote(note, dx: 0, dy: 40) }
            }
            BoardMarkupDrawing(annotations: annotations, draft: activeMark, viewport: viewport)
            if marking {
                Color.clear.contentShape(Rectangle())
                    .gesture(markupGesture(viewport: viewport)).accessibilityHidden(true)
            }
        }
        // An empty, non-drawing layer must let background, card and string gestures through.
        .allowsHitTesting(marking || annotations.contains(where: { $0.kind == .note }))
    }
    private func addBoardNote() {
        let mark = BoardAnnotation(collectionID: collectionID, kind: .note,
                                   points: [BoardPoint(CGPoint(x: center.x + 130, y: center.y - 90))])
        noteDraft = BoardNoteDraft(annotation: mark, isNew: true)
    }
    private func commitMarkup(_ change: BoardMarkupChange) {
        if journal.applyBoardMarkup(change) { markupHistory.record(change) }
    }
    private func moveBoardNote(_ note: BoardAnnotation, dx: Double, dy: Double) {
        commitMarkup(BoardMarkupChange(before: [note], after: [note.moved(dx: dx, dy: dy)]))
    }
    private func boardNoteGesture(_ note: BoardAnnotation, viewport: BoardViewport) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named("evidence-viewport"))
            .onChanged { value in
                if noteDragOrigin == nil { noteDragOrigin = note }
                movingNote = noteDragOrigin?.moved(dx: Double(value.translation.width / viewport.scale),
                                                  dy: Double(value.translation.height / viewport.scale))
            }.onEnded { _ in
                if let original = noteDragOrigin, let moved = movingNote {
                    commitMarkup(BoardMarkupChange(before: [original], after: [moved])); TrailFeedback.placedItem()
                }
                movingNote = nil; noteDragOrigin = nil
            }
    }
    private func cancelMarkupGesture(retainViewport: Bool = false) {
        activeMark = nil; eraserGesture = BoardEraserGesture(); lastEraserPoint = nil
        if !retainViewport { drawingViewport = nil }
        cancelledMarkupGesture = true
    }
    private func markupGesture(viewport: BoardViewport) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("evidence-viewport"))
            .onChanged { value in
                if drawingViewport == nil {
                    guard magnification == 1 else { return }
                    cancelledMarkupGesture = false; drawingViewport = viewport
                }
                guard !cancelledMarkupGesture, let frozen = drawingViewport else { return }
                let point = frozen.world(value.location)
                if markupTool == .eraser {
                    let start = lastEraserPoint ?? frozen.world(value.startLocation)
                    eraserGesture.erase(journal.boardAnnotations.filter { $0.collectionID == collectionID },
                                        from: start, to: point, radius: 14 / frozen.scale)
                    lastEraserPoint = point
                } else {
                    if activeMark == nil {
                        let kind: BoardAnnotation.Kind = markupTool == .highlight ? .highlight : (markupTool == .circle ? .circle : .pen)
                        let width = (kind == .highlight ? TrailLayout.boardHighlighterWidth : TrailLayout.boardPenWidth) * (boldMarkup ? 1.6 : 1)
                        activeMark = BoardAnnotation(collectionID: collectionID, kind: kind, color: markupColor, width: width,
                                                     points: [BoardPoint(frozen.world(value.startLocation))])
                    }
                    guard var mark = activeMark else { return }
                    if mark.kind == .circle { mark.points = [mark.points[0], BoardPoint(point)] }
                    else if let last = mark.points.last, hypot(last.point.x - point.x, last.point.y - point.y) * frozen.scale >= 1.5 {
                        if mark.points.count == BoardAnnotation.maximumPoints {
                            mark.points = stride(from: 0, to: mark.points.count, by: 2).map { mark.points[$0] }
                        }
                        mark.points.append(BoardPoint(point))
                    }
                    activeMark = mark
                }
            }.onEnded { _ in
                defer { activeMark = nil; drawingViewport = nil; eraserGesture = BoardEraserGesture(); lastEraserPoint = nil; cancelledMarkupGesture = false }
                guard !cancelledMarkupGesture else { return }
                if markupTool == .eraser {
                    let change = eraserGesture.change
                    if !change.before.isEmpty { commitMarkup(change) }
                } else if let mark = activeMark, mark.isValid,
                          mark.kind != .circle || (mark.bounds.width * viewport.scale > 5 && mark.bounds.height * viewport.scale > 5) {
                    commitMarkup(BoardMarkupChange(before: [], after: [mark]))
                }
            }
    }

    private func clampedZoom(_ value: CGFloat) -> CGFloat {
        min(TrailLayout.evidenceMaximumZoom, max(TrailLayout.evidenceMinimumZoom, value))
    }
    private func screen(_ point: CGPoint, size: CGSize) -> CGPoint {
        BoardViewport(center: center, scale: scale, size: size).screen(point)
    }
    private func world(_ point: CGPoint, size: CGSize) -> CGPoint {
        BoardViewport(center: center, scale: scale, size: size).world(point)
    }
    private func fit(size: CGSize) {
        var box = EvidenceLayout.bounds(entries: entries, placements: placements)
        for mark in annotations { box = box.union(mark.bounds.insetBy(dx: -24, dy: -24)) }
        center = CGPoint(x: box.midX, y: box.midY)
        followsGraphFit = true
        let horizontalPadding = min(TrailLayout.boardFitPadding, size.width * 0.06)
        let verticalPadding = min(max(TrailLayout.boardFitPadding, TrailLayout.touchTarget + 2 * TrailLayout.boardControlInset), size.height * 0.2)
        zoom = clampedZoom(min(TrailLayout.boardFitMaximumZoom, min(max(1, size.width - 2 * horizontalPadding) / max(1, box.width),
                                      max(1, size.height - 2 * verticalPadding) / max(1, box.height))))
    }
    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 5).onChanged { value in
            followsGraphFit = false
            if panOrigin == nil { panOrigin = center }
            let origin = panOrigin ?? center
            center = CGPoint(x: origin.x - value.translation.width / scale, y: origin.y - value.translation.height / scale)
        }.onEnded { _ in panOrigin = nil }
    }
    private func cardGesture(_ entry: Entry, placement: BoardPlacement) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named("evidence-viewport"))
            .onChanged { value in
                if dragOrigin == nil { dragOrigin = placement; draggedID = entry.id }
                guard let origin = dragOrigin, draggedID == entry.id else { return }
                live[entry.id] = BoardPlacement(x: origin.x + Double(value.translation.width / scale),
                                               y: origin.y + Double(value.translation.height / scale), rotation: origin.rotation)
            }
            .onEnded { _ in
                if let moved = live[entry.id] {
                    journal.placeBoardNote(entry.id, at: moved)
                    TrailFeedback.placedItem()
                }
                live.removeValue(forKey: entry.id); dragOrigin = nil; draggedID = nil
            }
    }
    private func pinGesture(_ id: UUID, size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("evidence-viewport"))
            .onChanged { value in
                linkSource = id
                if linkStart == nil { linkStart = world(value.startLocation, size: size) }
                linkEnd = world(value.location, size: size)
            }
            .onEnded { value in
                let endpoint = world(value.location, size: size)
                let target = entries.filter { $0.id != id }.filter { note in
                    guard let placement = placements[note.id] else { return false }
                    return EvidenceLayout.cardRect(note, at: placement).insetBy(dx: -24, dy: -30).contains(endpoint)
                }.min { a, b in
                    let pa = placements[a.id]?.point ?? .zero, pb = placements[b.id]?.point ?? .zero
                    return hypot(pa.x - endpoint.x, pa.y - endpoint.y) < hypot(pb.x - endpoint.x, pb.y - endpoint.y)
                }
                linkSource = nil; linkStart = nil; linkEnd = nil
                if let target { connect(id, target.id) }
            }
    }
    private func move(_ id: UUID, placement: BoardPlacement, dx: Double, dy: Double) {
        journal.placeBoardNote(id, at: BoardPlacement(x: placement.x + dx, y: placement.y + dy, rotation: placement.rotation))
    }
    private func pinColor(_ id: UUID) -> Color {
        let links = threads.filter { $0.otherEntryID(from: id) != nil }
        return !links.isEmpty && links.allSatisfy { $0.status.isSuggested } ? TrailPalette.suggestedThread : TrailPalette.confirmedThread
    }
    private func routePin(_ point: CGPoint, color: Color, noteID: UUID, size: CGSize) -> some View {
        EvidencePin(color: color).scaleEffect(scale * 0.7).frame(width: 44, height: 44).contentShape(Circle())
            .position(screen(point, size: size)).zIndex(5)
            .gesture(pinGesture(noteID, size: size)).accessibilityHidden(true)
    }
    private func screenPath(_ route: EvidenceRoute, size: CGSize) -> Path {
        Path { path in
            path.move(to: screen(route.start, size: size))
            path.addQuadCurve(to: screen(route.end, size: size), control: screen(route.control, size: size))
        }
    }
    private func threadDrawing(_ routes: [EvidenceRoute], positions: [UUID: BoardPlacement], size: CGSize) -> some View {
        Canvas { context, _ in
            for route in routes {
                let path = screenPath(route, size: size)
                let style = StrokeStyle(lineWidth: max(1.2, 2.8 * scale), lineCap: .round,
                                        dash: route.thread.status.isSuggested ? [max(3, 8 * scale), max(2, 5 * scale)] : [])
                var shadow = context
                shadow.translateBy(x: 1, y: 2)
                shadow.stroke(path, with: .color(TrailPalette.boardShadow.opacity(0.25)), style: style)
                context.stroke(path, with: .color(route.thread.status.color), style: style)
            }
            if let source = linkSource, let start = linkStart ?? positions[source]?.point, let end = linkEnd {
                var path = Path(); path.move(to: screen(start, size: size)); path.addLine(to: screen(end, size: size))
                context.stroke(path, with: .color(TrailPalette.confirmedThread), style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
            }
        }
    }
    private func connectionLabel(_ route: EvidenceRoute) -> some View {
        Button { review(route.thread) } label: {
            HStack(spacing: 4) {
                if route.thread.status.isSuggested { Image(systemName: "sparkles").font(TrailTypography.boardCaption) }
                Text(route.thread.explanation).lineLimit(1).minimumScaleFactor(0.75)
            }
            .font(TrailTypography.threadExplanation).foregroundStyle(TrailTheme.ink)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .frame(width: route.labelWidth)
            .background(TrailPalette.boardPaper.opacity(0.96), in: RoundedRectangle(cornerRadius: 2))
            .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(TrailTheme.ink.opacity(0.15), lineWidth: 0.5) }
            .shadow(color: TrailPalette.boardShadow.opacity(0.18), radius: 2, x: 1, y: 2)
        }
        .buttonStyle(.plain).help(route.thread.explanation)
        .accessibilityLabel("\(route.thread.status.label). \(route.thread.explanation). Review connection")
    }
    private func zoomControls(size: CGSize) -> some View {
        HStack(spacing: 0) {
            Button { followsGraphFit = false; zoom = clampedZoom(zoom / 1.2) } label: { Image(systemName: "minus").frame(width: 44, height: 44) }
                .accessibilityLabel("Zoom out")
            Text("\(Int(scale * 100))%").font(TrailTypography.caption).monospacedDigit().frame(width: 42)
            Button { followsGraphFit = false; zoom = clampedZoom(zoom * 1.2) } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
                .accessibilityLabel("Zoom in")
            Divider().frame(height: 20)
            Button { fit(size: size) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 44, height: 44) }
                .help("Fit the whole story").accessibilityLabel("Fit all thoughts")
            Menu {
                Toggle("Show Thread Explanations", isOn: $showExplanations)
                Button("Auto Arrange Notes", systemImage: "rectangle.3.group") {
                    journal.arrangeBoardNotes(Set(entries.map(\.id))); fit(size: size)
                }
            } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
                .accessibilityLabel("Board options")
        }
        .buttonStyle(.plain).foregroundStyle(TrailTheme.ink)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .shadow(color: TrailPalette.boardShadow.opacity(0.18), radius: 6, y: 3)
    }
}

private struct EvidencePaperCard: View {
    let entry: Entry
    let group: String?
    let count: Int
    let selected: Bool
    let cloudOnly: Bool
    private var photo: CGImage? { entry.allImages.first.flatMap { BoardThumbnailCache.shared.image($0) } }

    var body: some View {
        let size = EvidenceLayout.cardSize(entry)
        VStack(alignment: .leading, spacing: 8) {
            Text((group ?? "FIELD NOTE").uppercased()).font(TrailTypography.boardCaption).tracking(1.2)
                .foregroundStyle(TrailTheme.mutedInk).lineLimit(1)
            if let photo {
                Image(decorative: photo, scale: 1).resizable().scaledToFill()
                    .frame(width: size.width - 28, height: 116).clipped()
                    .overlay { Rectangle().strokeBorder(TrailTheme.ink.opacity(0.15), lineWidth: 0.7) }
            }
            Text(entry.threadTitle).font(TrailTypography.boardTitle).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if !entry.question.isEmpty {
                Text(entry.question).font(TrailTypography.boardBody).lineLimit(photo == nil ? 3 : 1)
                    .foregroundStyle(TrailTheme.mutedInk)
            }
            if photo == nil, !entry.allBodyText.isEmpty, !cloudOnly {
                Text(JournalThread.oneLine(entry.allBodyText)).font(TrailTypography.boardBody)
                    .foregroundStyle(TrailTheme.mutedInk.opacity(0.85)).lineLimit(2)
            }
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                Image(systemName: cloudOnly ? "icloud.and.arrow.down" : "point.3.connected.trianglepath.dotted")
                Text(cloudOnly ? "OPEN TO DOWNLOAD" : "\(count) \(count == 1 ? "CONNECTION" : "CONNECTIONS")")
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
            }.font(TrailTypography.boardCaption).foregroundStyle(TrailTheme.mutedInk)
        }
        .padding(.horizontal, 14).padding(.top, 20).padding(.bottom, 14)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .foregroundStyle(TrailTheme.ink)
        .background {
            ClippedPaper().fill(entry.allImages.isEmpty ? TrailPalette.boardPaper : TrailPalette.boardPhotoPaper)
                .shadow(color: TrailPalette.boardShadow.opacity(0.38), radius: 7, x: 3, y: 5)
        }
        .overlay { ClippedPaper().strokeBorderColor(selected ? TrailPalette.confirmedThread : TrailTheme.ink.opacity(0.18), width: selected ? 2 : 0.7) }
        .contentShape(Rectangle())
    }
}

private struct EvidencePin: View {
    let color: Color
    var body: some View {
        ZStack {
            Circle().fill(TrailPalette.boardShadow.opacity(0.35)).frame(width: 17, height: 17).offset(x: 2, y: 3)
            Circle().fill(color).frame(width: 16, height: 16)
            Circle().fill(TrailPalette.onAccent.opacity(0.7)).frame(width: 5, height: 5).offset(x: -3, y: -3)
        }
    }
}

private struct ClippedPaper: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - 2))
            for i in stride(from: 10, through: 0, by: -1) {
                path.addLine(to: CGPoint(x: rect.minX + rect.width * CGFloat(i) / 10,
                                        y: rect.maxY - (i.isMultiple(of: 2) ? 0 : 2.5)))
            }
            path.closeSubpath()
        }
    }
    func strokeBorderColor(_ color: Color, width: CGFloat) -> some View { stroke(color, lineWidth: width) }
}

private struct CorkSurface: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [TrailPalette.boardCorkLight, TrailPalette.boardCork], startPoint: .topLeading, endPoint: .bottomTrailing)
            Canvas { context, size in
                var dark = Path(), light = Path()
                for n in 0..<3400 {
                    let x = CGFloat((n * 139 + n * n * 7) % 4093) / 4093 * size.width
                    let y = CGFloat((n * 227 + n * n * 13) % 4091) / 4091 * size.height
                    let width: CGFloat = n.isMultiple(of: 3) ? 2 : 0.8
                    let mark = CGRect(x: x, y: y, width: width, height: n.isMultiple(of: 4) ? 0.8 : 2)
                    if n.isMultiple(of: 2) { dark.addEllipse(in: mark) } else { light.addEllipse(in: mark) }
                }
                context.fill(dark, with: .color(TrailPalette.boardShadow.opacity(0.16)))
                context.fill(light, with: .color(TrailPalette.boardPaper.opacity(0.2)))
            }
        }.accessibilityHidden(true)
    }
}

@MainActor final class BoardThumbnailCache {
    static let shared = BoardThumbnailCache()
    private let cache = NSCache<NSString, CGImage>()
    private init() { cache.countLimit = 100; cache.totalCostLimit = 48 * 1024 * 1024 }
    func clear() { cache.removeAllObjects() }
    func image(_ image: JournalImage) -> CGImage? {
        let key = "\(image.id)-\(image.data.count)" as NSString
        if let result = cache.object(forKey: key) { return result }
        guard let source = CGImageSourceCreateWithData(image.data as CFData, nil),
              let result = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 640
              ] as CFDictionary) else { return nil }
        cache.setObject(result, forKey: key, cost: result.bytesPerRow * result.height)
        return result
    }
}
