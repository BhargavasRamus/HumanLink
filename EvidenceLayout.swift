import Foundation

struct BoardPlacement: Codable, Equatable {
    var x: Double
    var y: Double
    var rotation: Double
    var point: CGPoint { CGPoint(x: x, y: y) }
    var isValid: Bool { x.isFinite && y.isFinite && rotation.isFinite && abs(x) <= 100_000 && abs(y) <= 100_000 && abs(rotation) <= 12 }
}

struct BoardFocusRequest: Equatable {
    let id: UUID
    var revision = UUID()
}

struct EvidenceRoute: Identifiable {
    let thread: JournalThread
    let start: CGPoint
    let end: CGPoint
    let control: CGPoint
    let label: CGPoint
    let labelWidth: CGFloat
    let angle: Double
    var id: UUID { thread.id }
}

enum EvidenceLayout {
    static func cardSize(_ entry: Entry) -> CGSize {
        CGSize(width: TrailLayout.evidenceCardWidth, height: entry.allImages.isEmpty ? TrailLayout.evidenceTextHeight : TrailLayout.evidencePhotoHeight)
    }
    static func cardRect(_ entry: Entry, at placement: BoardPlacement) -> CGRect {
        let size = cardSize(entry)
        return CGRect(x: CGFloat(placement.x) - size.width / 2, y: CGFloat(placement.y), width: size.width, height: size.height)
    }

    static func anchor(_ entry: Entry, at placement: BoardPlacement, toward target: CGPoint) -> CGPoint {
        let size = cardSize(entry), angle = CGFloat(placement.rotation) * .pi / 180
        let dx = target.x - CGFloat(placement.x), dy = target.y - CGFloat(placement.y)
        let local = CGPoint(x: dx * cos(angle) + dy * sin(angle), y: -dx * sin(angle) + dy * cos(angle))
        let vx = local.x, vy = local.y - size.height / 2
        let factor = min((size.width / 2 - 6) / max(0.001, abs(vx)), (size.height / 2 - 6) / max(0.001, abs(vy)))
        let point = CGPoint(x: vx * factor, y: size.height / 2 + vy * factor)
        return CGPoint(x: CGFloat(placement.x) + point.x * cos(angle) - point.y * sin(angle),
                       y: CGFloat(placement.y) + point.x * sin(angle) + point.y * cos(angle))
    }

    // A stable starting arrangement for every connected component. Persisted card
    // positions override this layout without changing the actual note graph.
    static func arrange(entries: [Entry], threads: [JournalThread]) -> [UUID: BoardPlacement] {
        guard !entries.isEmpty else { return [:] }
        let notes = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let links = threads.filter { notes[$0.sourceID] != nil && notes[$0.targetID] != nil }.sorted { $0.id.uuidString < $1.id.uuidString }
        var neighbors: [UUID: Set<UUID>] = [:]
        for link in links {
            neighbors[link.sourceID, default: []].insert(link.targetID)
            neighbors[link.targetID, default: []].insert(link.sourceID)
        }
        let order = notes.keys.sorted {
            let left = neighbors[$0]?.count ?? 0, right = neighbors[$1]?.count ?? 0
            return left == right ? $0.uuidString < $1.uuidString : left > right
        }
        var remaining = Set(order), components: [[UUID]] = []
        for root in order where remaining.contains(root) {
            var queue = [root], cursor = 0
            remaining.remove(root)
            while cursor < queue.count {
                let next = queue[cursor]; cursor += 1
                for neighbor in (neighbors[next] ?? []).sorted(by: { $0.uuidString < $1.uuidString }) where remaining.remove(neighbor) != nil {
                    queue.append(neighbor)
                }
            }
            components.append(queue)
        }
        var result: [UUID: BoardPlacement] = [:]
        let rowWidth = max(1400, sqrt(CGFloat(entries.count)) * 660)
        var cursorX: CGFloat = 0, cursorY: CGFloat = 0, rowHeight: CGFloat = 0
        for ids in components {
            let componentIDs = Set(ids)
            let componentLinks = links.filter { componentIDs.contains($0.sourceID) && componentIDs.contains($0.targetID) }
            let positions = settle(ids: ids, links: componentLinks, notes: notes)
            var local: [UUID: BoardPlacement] = [:]
            for id in ids {
                let center = positions[id] ?? .zero
                let height = notes[id].map(cardSize)?.height ?? TrailLayout.evidenceTextHeight
                let hash = seed(id)
                local[id] = BoardPlacement(x: Double(center.x), y: Double(center.y - height / 2), rotation: Double(Int(hash % 71) - 35) / 10)
            }
            let box = bounds(entries: ids.compactMap { notes[$0] }, placements: local)
            if cursorX > 0 && cursorX + box.width > rowWidth { cursorX = 0; cursorY += rowHeight + 160; rowHeight = 0 }
            for (id, value) in local {
                result[id] = BoardPlacement(x: value.x + Double(cursorX - box.minX),
                                            y: value.y + Double(cursorY - box.minY), rotation: value.rotation)
            }
            cursorX += box.width + 160
            rowHeight = max(rowHeight, box.height)
        }
        let box = bounds(entries: entries, placements: result)
        for id in result.keys {
            result[id]?.x -= Double(box.midX)
            result[id]?.y -= Double(box.midY)
        }
        return result
    }

    private static func settle(ids: [UUID], links: [JournalThread], notes: [UUID: Entry]) -> [UUID: CGPoint] {
        var points: [UUID: CGPoint] = [:]
        for (index, id) in ids.enumerated() {
            let angle = CGFloat(index) * 2.3999632297 - .pi / 2
            let radius = index == 0 ? 0 : sqrt(CGFloat(index)) * 290 + 60
            points[id] = CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
        }
        guard ids.count > 1 else { return points }
        for _ in 0..<(ids.count < 150 ? 90 : 25) {
            var force = Dictionary(uniqueKeysWithValues: ids.map { ($0, CGPoint.zero) })
            for i in 0..<(ids.count - 1) {
                for j in (i + 1)..<ids.count {
                    let a = ids[i], b = ids[j]
                    let p = points[a] ?? .zero, q = points[b] ?? .zero
                    let dx = q.x - p.x, dy = q.y - p.y
                    let distance = max(1, hypot(dx, dy))
                    let repulsion = 32_000 / (distance * distance + 1000)
                    var fx = dx / distance * repulsion, fy = dy / distance * repulsion
                    let overlapX = TrailLayout.evidenceCardWidth + 90 - abs(dx)
                    let ah = notes[a].map(cardSize)?.height ?? TrailLayout.evidenceTextHeight
                    let bh = notes[b].map(cardSize)?.height ?? TrailLayout.evidenceTextHeight
                    let overlapY = (ah + bh) / 2 + 85 - abs(dy)
                    if overlapX > 0 && overlapY > 0 {
                        if overlapX < overlapY { fx += (dx >= 0 ? 1 : -1) * overlapX * 0.25 }
                        else { fy += (dy >= 0 ? 1 : -1) * overlapY * 0.25 }
                    }
                    force[a]?.x -= fx; force[a]?.y -= fy
                    force[b]?.x += fx; force[b]?.y += fy
                }
            }
            for link in links {
                let a = points[link.sourceID] ?? .zero, b = points[link.targetID] ?? .zero
                let dx = b.x - a.x, dy = b.y - a.y, distance = max(1, hypot(dx, dy))
                let spring = (distance - TrailLayout.evidenceSpacing) * 0.025
                force[link.sourceID]?.x += dx / distance * spring
                force[link.sourceID]?.y += dy / distance * spring
                force[link.targetID]?.x -= dx / distance * spring
                force[link.targetID]?.y -= dy / distance * spring
            }
            for id in ids {
                let point = points[id] ?? .zero, drift = force[id] ?? .zero
                points[id] = CGPoint(x: point.x + min(18, max(-18, drift.x - point.x * 0.002)),
                                     y: point.y + min(18, max(-18, drift.y - point.y * 0.002)))
            }
        }
        return points
    }

    static func bounds(entries: [Entry], placements: [UUID: BoardPlacement]) -> CGRect {
        var result = CGRect.null
        // CGRect union can round differently with a different accumulation order.
        // Stable bounds keep an identical graph in exactly the same position.
        for entry in entries.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            guard let placement = placements[entry.id], placement.isValid else { continue }
            result = result.union(cardRect(entry, at: placement).insetBy(dx: -24, dy: -24))
        }
        return result.isNull ? CGRect(x: -400, y: -300, width: 800, height: 600) : result
    }

    static func routes(entries: [Entry], threads: [JournalThread], placements: [UUID: BoardPlacement]) -> [EvidenceRoute] {
        let notes = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let cards = entries.compactMap { entry -> CGRect? in
            placements[entry.id].map { cardRect(entry, at: $0).insetBy(dx: -10, dy: -10) }
        }
        var labels: [CGRect] = []
        return threads.sorted { $0.id.uuidString < $1.id.uuidString }.compactMap { thread in
            guard let source = notes[thread.sourceID], let target = notes[thread.targetID],
                  let sourcePlacement = placements[source.id], let targetPlacement = placements[target.id] else { return nil }
            let sourceCenter = CGPoint(x: CGFloat(sourcePlacement.x), y: CGFloat(sourcePlacement.y) + cardSize(source).height / 2)
            let targetCenter = CGPoint(x: CGFloat(targetPlacement.x), y: CGFloat(targetPlacement.y) + cardSize(target).height / 2)
            let a = anchor(source, at: sourcePlacement, toward: targetCenter)
            let b = anchor(target, at: targetPlacement, toward: sourceCenter)
            let dx = b.x - a.x, dy = b.y - a.y, length = max(1, hypot(dx, dy))
            let sag = min(24, length * 0.035) * (seed(thread.id).isMultiple(of: 2) ? 1 : -1)
            let control = CGPoint(x: (a.x + b.x) / 2 - dy / length * sag, y: (a.y + b.y) / 2 + dx / length * sag)
            var angle = atan2(dy, dx) * 180 / .pi
            if angle > 90 { angle -= 180 }; if angle < -90 { angle += 180 }
            let radians = angle * .pi / 180
            let width = min(TrailLayout.evidenceLabelWidth, max(110, min(length * 0.8, CGFloat(thread.explanation.count) * 6.1 + 20)))
            var label = midpoint(a, control, b, t: 0.5)
            let normal = CGPoint(x: -sin(radians), y: cos(radians))
            label.x -= normal.x * 18; label.y -= normal.y * 18
            placement: for t in [CGFloat(0.5), 0.36, 0.64, 0.23, 0.77, 0.43, 0.57] {
                for side in [CGFloat(-1), 1] {
                    let point = midpoint(a, control, b, t: t)
                    let candidate = CGPoint(x: point.x + normal.x * 18 * side, y: point.y + normal.y * 18 * side)
                    let w = abs(cos(radians)) * width + abs(sin(radians)) * 20
                    let h = abs(sin(radians)) * width + abs(cos(radians)) * 20
                    let box = CGRect(x: candidate.x - w / 2, y: candidate.y - h / 2, width: w, height: h)
                    if !cards.contains(where: { $0.intersects(box) }) && !labels.contains(where: { $0.intersects(box) }) {
                        label = candidate; labels.append(box); break placement
                    }
                }
            }
            return EvidenceRoute(thread: thread, start: a, end: b, control: control, label: label, labelWidth: width, angle: Double(angle))
        }
    }

    private static func midpoint(_ a: CGPoint, _ control: CGPoint, _ b: CGPoint, t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(x: u * u * a.x + 2 * u * t * control.x + t * t * b.x,
                       y: u * u * a.y + 2 * u * t * control.y + t * t * b.y)
    }
    static func seed(_ id: UUID) -> UInt32 { id.uuidString.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 } }
}

extension Journal {
    @discardableResult func placeBoardNote(_ id: UUID, at placement: BoardPlacement) -> Bool {
        guard placement.isValid, entries.contains(where: { $0.id == id }) else { return false }
        boardPlacements[id] = placement
        save()
        return true
    }
    func arrangeBoardNotes(_ ids: Set<UUID>) {
        boardPlacements = boardPlacements.filter { !ids.contains($0.key) }
        save()
    }
}
