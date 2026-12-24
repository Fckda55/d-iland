import CoreGraphics
import Foundation

// Checks that the running app really put a window on screen.
let pid = Int(CommandLine.arguments[1])!
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
let mine = windows.filter { ($0[kCGWindowOwnerPID as String] as? Int) == pid }
for window in mine { print(window[kCGWindowBounds as String] ?? "", "layer", window[kCGWindowLayer as String] ?? "") }
// 27 is the main menu level plus 3, used by the island panel.
exit(mine.contains { ($0[kCGWindowLayer as String] as? Int) == 27 && (($0[kCGWindowBounds as String] as? [String: Any])?["Width"] as? Int ?? 0) > 100 } ? 0 : 1)
