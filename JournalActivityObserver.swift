import SwiftUI
#if os(macOS)
import AppKit
struct JournalActivityObserver: ViewModifier {
    let activity: () -> Void
    @State private var monitor: Any?
    func body(content: Content) -> some View {
        content.onAppear {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .scrollWheel]) { event in
                Task { @MainActor in activity() }
                return event
            }
        }.onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
#else
import UIKit
struct JournalActivityObserver: ViewModifier {
    let activity: () -> Void
    func body(content: Content) -> some View {
        content.background(ActivityView(activity: activity).frame(width: 0, height: 0))
            .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidChangeNotification)) { _ in activity() }
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidChangeNotification)) { _ in activity() }
    }
}
private struct ActivityView: UIViewRepresentable {
    let activity: () -> Void
    func makeUIView(context: Context) -> ObserverView { ObserverView(activity: activity) }
    func updateUIView(_ view: ObserverView, context: Context) { view.recognizer.activity = activity }
    static func dismantleUIView(_ view: ObserverView, coordinator: ()) { view.detach() }
}
private final class ObserverView: UIView {
    let recognizer = ActivityRecognizer()
    private weak var installedWindow: UIWindow?
    init(activity: @escaping () -> Void) {
        super.init(frame: .zero)
        recognizer.activity = activity
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesBegan = false
        recognizer.delaysTouchesEnded = false
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError("Not used") }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        detach()
        window?.addGestureRecognizer(recognizer)
        installedWindow = window
    }
    func detach() { installedWindow?.removeGestureRecognizer(recognizer); installedWindow = nil }
}
private final class ActivityRecognizer: UIGestureRecognizer {
    var activity: (() -> Void)?
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { activity?() }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { activity?() }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { activity?(); state = .failed }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}
#endif
