import SwiftUI
import AppKit
import AVFoundation

/// File icons drawn once into plain bitmaps.
/// Passing NSWorkspace's own icon image to SwiftUI on macOS 26 never finishes updating and freezes the app.
@MainActor
enum FileIcons {
    private static var cache: [URL: Image] = [:]

    static func image(for url: URL) -> Image {
        if let known = cache[url] { return known }
        let image = render(url).map { Image(decorative: $0, scale: 2) } ?? Image(systemName: "doc")
        cache[url] = image
        return image
    }

    private static func render(_ url: URL) -> CGImage? {
        let side = 128
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSWorkspace.shared.icon(forFile: url.path).draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        return bitmap.cgImage
    }
}

/// Files parked in the island: drag in, drag out, open, or send with AirDrop.
struct ShelfView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if model.shelf.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "tray.and.arrow.down").font(.system(size: 24, weight: .light))
                Text("Перетащите файлы сюда").font(.system(size: 11))
            }
            .foregroundStyle(.white.opacity(0.55))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 8) {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) { ForEach(model.shelf, id: \.self) { tile($0) } }
                }.scrollIndicators(.never)
                HStack(spacing: 8) {
                    action("AirDrop", "dot.radiowaves.left.and.right") {
                        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: model.shelf)
                    }
                    action("Очистить", "xmark") { model.shelf = [] }
                }
            }
        }
    }

    private func tile(_ url: URL) -> some View {
        VStack(spacing: 5) {
            FileIcons.image(for: url).resizable().scaledToFit().frame(width: 46, height: 46)
            Text(url.lastPathComponent).font(.system(size: 9)).foregroundStyle(.white.opacity(0.8)).lineLimit(2).multilineTextAlignment(.center)
        }
        .frame(width: 78, height: 88)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .onTapGesture { NSWorkspace.shared.open(url) }
        .contextMenu {
            Button("Открыть") { NSWorkspace.shared.open(url) }
            Button("Показать в Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Убрать с полки") { model.shelf.removeAll { $0 == url } }
        }
        .help(url.lastPathComponent)
    }

    private func action(_ title: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title, systemImage: icon).font(.system(size: 11, weight: .medium)).frame(maxWidth: .infinity, minHeight: 28)
                .background(.white.opacity(0.12), in: Capsule())
        }.buttonStyle(BounceButtonStyle()).foregroundStyle(.white)
    }
}

/// The camera runs only while this tab is on screen; nothing is recorded.
struct MirrorView: View {
    @State private var denied = false
    @State private var ready = false

    var body: some View {
        ZStack {
            Color.white.opacity(0.06)
            if denied {
                Button("Разрешить камеру в настройках") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
            } else if ready {
                CameraPreview()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .task {
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            denied = !allowed
            ready = allowed
        }
    }
}

private struct CameraPreview: NSViewRepresentable {
    final class Coordinator {
        let session = AVCaptureSession()
        let queue = DispatchQueue(label: "com.notchstudio.camera")
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let session = context.coordinator.session
        if let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) {
            session.addInput(input)
        }
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        if let connection = layer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        view.layer = layer
        view.wantsLayer = true
        context.coordinator.queue.async { session.startRunning() }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.queue.async { coordinator.session.stopRunning() }
    }
}
