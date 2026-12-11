// Synthetic simulator app: no journal storage, accounts, credentials or network.
import SwiftUI
import UIKit
import PencilKit

@main struct JournalInkInputFixture: App {
    var body: some Scene { WindowGroup { InkInputFixtureView() } }
}

private struct InkInputFixtureView: View {
    @State private var entry: Entry = {
        var note = Entry()
        if ProcessInfo.processInfo.arguments.contains("--long-note") {
            note.bodyText = String(repeating: "Synthetic observation.\n", count: 55)
        }
        return note
    }()
    @State private var appearance = InkAppearance()
    @State private var saves = 0
    @State private var bareDrawing = false
    var body: some View {
        Group {
            if ProcessInfo.processInfo.arguments.contains("--bare-canvas") {
                VStack {
                    HStack {
                        Button("Read") { bareDrawing = false }.accessibilityIdentifier("journal-mode-read")
                        Button("Write") { bareDrawing = true }.accessibilityIdentifier("journal-mode-write")
                    }.frame(height: 60)
                    BareCanvas(drawing: bareDrawing)
                }
            } else {
                EntryView(entry: $entry, writing: $appearance, groups: [], theme: .fieldJournal,
                          save: { saves += 1 }, newNote: {}, organize: {}, grouping: false, deleteNote: {})
            }
        }
        .font(TrailTypography.body).tint(TrailPalette.actionAccent)
        .safeAreaInset(edge: .bottom) { InkInputStatus(entry: entry, saves: saves) }
    }
}

// Keep diagnostic refreshes outside the editor's SwiftUI state graph.
private struct InkInputStatus: View {
    let entry: Entry
    let saves: Int
    @State private var status = "Waiting"
    @State private var injected = false
    private let timer = Timer.publish(every: 0.15, on: .main, in: .common).autoconnect()
    var body: some View {
        Text(status).font(.system(size: 10)).accessibilityIdentifier("ink-test-status")
        .onReceive(timer) { _ in
            guard let canvas = canvas() else { return }
            if !injected && ProcessInfo.processInfo.arguments.contains("--stale-picker") {
                if #available(iOS 18.0, *) { canvas.isDrawingEnabled = false; injected = true }
            }
            let bound = entry.pages.reduce(0) { $0 + ((try? PKDrawing(data: $1.ink).strokes.count) ?? 0) }
            var enabled = canvas.isUserInteractionEnabled
            if #available(iOS 18.0, *) { enabled = enabled && canvas.isDrawingEnabled }
            let hit = canvas.window.flatMap { window in
                window.hitTest(canvas.convert(CGPoint(x: canvas.bounds.midX, y: min(180, canvas.bounds.height / 2)), to: window), with: nil)
            }
            let updated = "bound=\(bound) canvas=\(canvas.drawing.strokes.count) enabled=\(enabled) gesture=\(canvas.drawingGestureRecognizer.isEnabled) hit=\(hit?.isDescendant(of: canvas) ?? false) saves=\(saves) injected=\(injected) finite=\(canvas.contentSize.width.isFinite && canvas.contentSize.height.isFinite) tool=\(canvas.tool is PKInkingTool ? "ink" : "other") origin=\(Int(canvas.contentOffset.y)) id=\(ObjectIdentifier(canvas).hashValue)"
            if status != updated { status = updated }
            if canvas.accessibilityIdentifier != "journal-ink-canvas" {
                canvas.accessibilityIdentifier = "journal-ink-canvas"
                canvas.isAccessibilityElement = true
            }
        }
    }
    private func canvas() -> PKCanvasView? {
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
        return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).flatMap(descendants).compactMap { $0 as? PKCanvasView }.first
    }
}

// A native control distinguishes broken app integration from simulator input failure.
private struct BareCanvas: UIViewRepresentable {
    let drawing: Bool
    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.backgroundColor = .white
        canvas.drawingPolicy = .anyInput
        canvas.tool = PKInkingTool(.pen, color: .black, width: 4)
        return canvas
    }
    func updateUIView(_ canvas: PKCanvasView, context: Context) { canvas.isUserInteractionEnabled = drawing }
}
