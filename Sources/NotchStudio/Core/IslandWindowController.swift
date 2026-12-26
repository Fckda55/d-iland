import AppKit
import SwiftUI
import Combine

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
    private var scrollMonitor: Any?
    private var swipe = SwipeTracker()
    private var heldHeight: CGFloat = 0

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

        let p = IslandPanel(contentRect: geometry.windowFrame(scale: model.islandScale), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        // Above the menu bar that slides in over full-screen windows.
        p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        p.hidesOnDeactivate = false
        p.isMovable = false
        p.isReleasedWhenClosed = false
        p.ignoresMouseEvents = true
        p.onCancel = { AppModel.shared.isExpanded = false }
        let host = NSHostingView(rootView: IslandRootView(geometry: geometry).environmentObject(model))
        host.sizingOptions = []
        p.contentView = host
        applyFullScreenBehavior(to: p, show: model.showInFullScreen)
        p.orderFrontRegardless()
        panel = p

        model.$isExpanded.removeDuplicates().dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] expanded in
                if expanded && AppModel.shared.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
                else {
                    self?.panel?.makeFirstResponder(nil)
                    // Next time start from the player, once the closing animation is over.
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        if !AppModel.shared.isExpanded { AppModel.shared.musicPage = .player }
                    }
                }
            }.store(in: &subscriptions)
        model.$islandScale.removeDuplicates().dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] scale in
                if let self, let geometry = self.geometry { self.panel?.setFrame(geometry.windowFrame(scale: scale), display: true) }
            }.store(in: &subscriptions)
        model.$showInFullScreen.removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] value in if let p = self?.panel { self?.applyFullScreenBehavior(to: p, show: value) } }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.show() }.store(in: &subscriptions)

        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            MainActor.assumeIsolated { self?.handleScroll(event) == true } ? nil : event
        }
        trackingTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateHoverState() }
        }
    }

    private func tearDown() {
        trackingTimer?.invalidate()
        trackingTimer = nil
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
        subscriptions.removeAll()
        panel?.close()
        panel = nil
    }

    private func applyFullScreenBehavior(to panel: NSPanel, show: Bool) {
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, show ? .fullScreenAuxiliary : .fullScreenNone]
    }

    /// On the closed island a swipe changes the track or volume. On the open one, sideways changes the section.
    private func handleScroll(_ event: NSEvent) -> Bool {
        let model = AppModel.shared
        guard model.gesturesEnabled, let panel, event.window === panel, let geometry, !Prompter.shared.isRunning else { return false }
        let inHeader = NSEvent.mouseLocation.y > geometry.screenFrame.maxY - geometry.notchHeight
        let onPlayer = model.activeModule == .music && (model.musicPage == .player || model.musicPage == .cover)
        // The web chat and the shelf scroll sideways themselves.
        let ownsSideways = model.isExpanded && !inHeader && (model.activeModule == .ai || model.activeModule == .shelf)
        guard !ownsSideways else { return false }
        let ownsVertical = !model.isExpanded || inHeader || onPlayer
        guard event.momentumPhase.isEmpty else { return ownsVertical || swipe.isHorizontal }
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) { swipe.begin() }
        let scale = event.hasPreciseScrollingDeltas ? 1.0 : 10
        // With natural scrolling the content follows the fingers, so its direction is theirs.
        let direction = event.isDirectionInvertedFromDevice ? 1.0 : -1.0
        let action = swipe.move(right: event.scrollingDeltaX * scale * direction, up: -event.scrollingDeltaY * scale * direction)
        if swipe.isVertical && !ownsVertical { return false }
        switch action {
        case .next where model.isExpanded: model.switchModule(by: 1)
        case .previous where model.isExpanded: model.switchModule(by: -1)
        case let action?: model.perform(action)
        case nil: break
        }
        return ownsVertical || swipe.isHorizontal
    }

    private func updateHoverState() {
        let model = AppModel.shared
        guard let panel, let geometry else { return }
        let prompter = Prompter.shared
        if prompter.isRunning && !model.isExpanded {
            // While reading, hovering shows the prompter's controls instead of opening the island.
            let inside = geometry.bannerFrame(Prompter.size).contains(NSEvent.mouseLocation)
            if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
            if prompter.controlsVisible != inside { prompter.controlsVisible = inside }
            if model.isHovering { model.isHovering = false }
            hoverCandidateSince = nil
            return
        }
        var inside = geometry.isHovering(NSEvent.mouseLocation, expanded: model.isExpanded,
                                         bodyHeight: model.openBodyHeight, scale: model.islandScale)
        // The window is larger than the visible island, so let clicks through everywhere else.
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        // After switching to a shorter section the pointer may be left just below it: stay open there.
        if inside || !model.isExpanded { heldHeight = model.openBodyHeight }
        else if heldHeight > model.openBodyHeight {
            inside = geometry.isHovering(NSEvent.mouseLocation, expanded: true, bodyHeight: heldHeight, scale: model.islandScale)
        }
        if inside { model.openedManually = false }
        let swelling = inside && !model.isExpanded && model.hoverEnabled
        if model.isHovering != swelling { model.isHovering = swelling }
        guard model.hoverEnabled || model.isExpanded, inside != model.isExpanded, !model.openedManually else { hoverCandidateSince = nil; return }
        // Keep the panel open while typing or interacting with the embedded browser.
        if !inside && panel.isKeyWindow && (panel.firstResponder is NSTextView || model.activeModule == .ai) { hoverCandidateSince = nil; return }
        guard let since = hoverCandidateSince else { hoverCandidateSince = Date(); return }
        if Date().timeIntervalSince(since) >= (inside ? model.openDelay : model.closeDelay) {
            model.isExpanded = inside
            hoverCandidateSince = nil
        }
    }
}
