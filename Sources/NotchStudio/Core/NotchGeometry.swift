import AppKit

/// Pure geometry of the island, kept free of live NSScreen state so it can be tested.
struct NotchGeometry: Equatable {
    static let wingWidth: CGFloat = 56
    static let expandedWidth: CGFloat = 348
    static let maxBodyHeight: CGFloat = 330
    /// Transparent room around the open island for its shadow and spring overshoot.
    static let windowMargin: CGFloat = 36

    let screenFrame: CGRect
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let centerX: CGFloat
    let hasNotch: Bool

    /// `leftArea` / `rightArea` are the widths of the menu bar areas beside the camera housing.
    init(screenFrame: CGRect, safeTop: CGFloat, leftArea: CGFloat?, rightArea: CGFloat?) {
        self.screenFrame = screenFrame
        if safeTop > 0, let leftArea, let rightArea {
            hasNotch = true
            notchWidth = screenFrame.width - leftArea - rightArea
            notchHeight = safeTop
            centerX = screenFrame.minX + leftArea + notchWidth / 2
        } else {
            hasNotch = false
            notchWidth = 140
            notchHeight = 32
            centerX = screenFrame.midX
        }
    }

    init(screen: NSScreen) {
        self.init(screenFrame: screen.frame,
                  safeTop: screen.safeAreaInsets.top,
                  leftArea: screen.auxiliaryTopLeftArea?.width,
                  rightArea: screen.auxiliaryTopRightArea?.width)
    }

    var compactSize: CGSize { CGSize(width: notchWidth + Self.wingWidth * 2, height: notchHeight) }

    func expandedSize(bodyHeight: CGFloat = maxBodyHeight, scale: Double = 1) -> CGSize {
        CGSize(width: max(Self.expandedWidth, notchWidth + 150) * scale, height: notchHeight + bodyHeight)
    }

    private func topCentered(_ size: CGSize) -> CGRect {
        CGRect(x: centerX - size.width / 2, y: screenFrame.maxY - size.height, width: size.width, height: size.height)
    }

    func frame(expanded: Bool, bodyHeight: CGFloat = maxBodyHeight, scale: Double = 1) -> CGRect {
        topCentered(expanded ? expandedSize(bodyHeight: bodyHeight, scale: scale) : compactSize)
    }

    /// The window never changes size while animating; only its SwiftUI content moves.
    func windowFrame(scale: Double = 1) -> CGRect {
        let size = expandedSize(scale: scale)
        let width = max(size.width, IslandBanner.maxWidth)
        return topCentered(CGSize(width: width + Self.windowMargin * 2, height: size.height + Self.windowMargin))
    }

    /// The closed island grows sideways and down to hold a banner.
    func closedSize(banner: CGSize?) -> CGSize {
        CGSize(width: max(compactSize.width, banner?.width ?? 0), height: notchHeight + (banner?.height ?? 0))
    }

    func bannerFrame(_ banner: CGSize) -> CGRect { topCentered(closedSize(banner: banner)) }

    func isHovering(_ point: CGPoint, expanded: Bool, bodyHeight: CGFloat = maxBodyHeight, scale: Double = 1) -> Bool {
        // CGRect.contains excludes the max edge, and the pointer pushed to the top sits exactly on it.
        let margin: CGFloat = expanded ? 12 : 4
        return frame(expanded: expanded, bodyHeight: bodyHeight, scale: scale).insetBy(dx: -margin, dy: -margin).contains(point)
    }
}
