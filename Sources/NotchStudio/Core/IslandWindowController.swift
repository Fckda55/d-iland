import AppKit
import SwiftUI
import Combine
import QuartzCore

/// Borderless panels refuse keyboard focus and are pushed below the menu bar by default.
final class IslandPanel: NSPanel {
    var onCancel: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func cancelOperation(_ sender: Any?) { onCancel() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else { return false }
        let actions: [String: Selector] = ["x": #selector(NSText.cut(_:)), "c": #selector(NSText.copy(_:)),
                                           "v": #selector(NSText.paste(_:)), "a": #selector(NSText.selectAll(_:))]
        guard let action = actions[event.charactersIgnoringModifiers ?? ""] else { return false }
        return NSApp.sendAction(action, to: nil, from: self)
    }
}

@MainActor
final class IslandWindowController {
    private(set) var panel: IslandPanel?
    private var trackingTimer: Timer?
    private var subscriptions = Set<AnyCancellable>()
    private var geometry: NotchGeometry?
    private var hoverCandidateSince: Date?

    private var targetScreen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens.first
    }

    /// Safe to call repeatedly: the previous panel and observers are torn down first.
    func show() {
        tearDown()
        guard let screen = targetScreen else { return }
        let model = AppModel.shared
        let geometry = NotchGeometry(screen: screen)
        self.geometry = geometry
        model.isExpanded = false

        let p = IslandPanel(contentRect: geometry.frame(expanded: false), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        p.hidesOnDeactivate = false
        p.isMovable = false
        p.isReleasedWhenClosed = false
        p.onCancel = { AppModel.shared.isExpanded = false }
        let host = NSHostingView(rootView: IslandRootView(geometry: geometry).environmentObject(model))
        host.sizingOptions = []
        p.contentView = host
        applyFullScreenBehavior(to: p, show: model.showInFullScreen)
        p.orderFrontRegardless()
        panel = p

        model.$isExpanded.removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] in self?.resize(expanded: $0) }.store(in: &subscriptions)
        model.$islandScale.removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] _ in if let self { self.resize(expanded: AppModel.shared.isExpanded) } }
            .store(in: &subscriptions)
        model.$showInFullScreen.removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] value in if let p = self?.panel { self?.applyFullScreenBehavior(to: p, show: value) } }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.show() }.store(in: &subscriptions)

        trackingTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateHoverState() }
        }
    }

    private func tearDown() {
        trackingTimer?.invalidate()
        trackingTimer = nil
        subscriptions.removeAll()
        panel?.close()
        panel = nil
    }

    private func applyFullScreenBehavior(to panel: NSPanel, show: Bool) {
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, show ? .fullScreenAuxiliary : .fullScreenNone]
    }

    private func resize(expanded: Bool) {
        guard let panel, let geometry else { return }
        let model = AppModel.shared
        let frame = geometry.frame(expanded: expanded, scale: model.islandScale)
        if AppModel.shared.reduceMotion {
            panel.setFrame(frame, display: true)
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = model.animationDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(frame, display: true)
            }
        }
        if !expanded { panel.makeFirstResponder(nil) }
    }

    private func updateHoverState() {
        let model = AppModel.shared
        guard let panel, let geometry, model.hoverEnabled else { return }
        let inside = geometry.isHovering(NSEvent.mouseLocation, expanded: model.isExpanded)
        // Keep the panel open while typing or interacting with the embedded browser.
        if !inside && model.isExpanded && panel.isKeyWindow && (model.activeModule == .notes || model.activeModule == .ai) { hoverCandidateSince = nil; return }
        guard inside != model.isExpanded else { hoverCandidateSince = nil; return }
        let now = Date()
        if hoverCandidateSince == nil { hoverCandidateSince = now; return }
        let dwell = inside ? 0.12 : 0.30
        if now.timeIntervalSince(hoverCandidateSince!) >= dwell {
            model.isExpanded = inside
            hoverCandidateSince = nil
        }
    }
}
