import AppKit

/// Pure geometry of the island, kept free of live NSScreen state so it can be tested.
struct NotchGeometry: Equatable {
    static let wingWidth: CGFloat = 56
    static let expandedWidth: CGFloat = 392
    static let expandedBodyHeight: CGFloat = 350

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
    var expandedSize: CGSize { CGSize(width: Self.expandedWidth, height: notchHeight + Self.expandedBodyHeight) }

    func frame(expanded: Bool, scale: Double = 1.0) -> CGRect {
        let baseSize = expanded ? expandedSize : compactSize
        let size = expanded ? CGSize(width: baseSize.width * scale, height: notchHeight + (baseSize.height - notchHeight) * scale) : baseSize
        return CGRect(x: centerX - size.width / 2, y: screenFrame.maxY - size.height, width: size.width, height: size.height)
    }

    func isHovering(_ point: CGPoint, expanded: Bool) -> Bool {
        // CGRect.contains excludes the max edge, and the pointer pushed to the top sits exactly on it.
        let margin: CGFloat = expanded ? 16 : 4
        return frame(expanded: expanded).insetBy(dx: -margin, dy: -margin).contains(point)
    }
}
