import SwiftUI
import AppKit
import AVFoundation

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
                if Probe.on("noscroll") {
                    HStack(spacing: 8) { ForEach(model.shelf, id: \.self) { tile($0) } }
                } else {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) { ForEach(model.shelf, id: \.self) { tile($0) } }
                    }.scrollIndicators(.never)
                }
                HStack(spacing: 8) {
                    action("AirDrop", "dot.radiowaves.left.and.right") {
                        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: model.shelf)
                    }
                    action("Очистить", "xmark") { model.shelf = [] }
                }
            }
        }
    }

    @ViewBuilder private func tile(_ url: URL) -> some View {
        if Probe.on("plain") { Text("x").frame(width: 78, height: 88) }
        else if Probe.on("nodrag") { base(url).onTapGesture {}.contextMenu { Button("a") {} }.help("x") }
        else if Probe.on("nomenu") { base(url).onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() } }
        else if Probe.on("noicon") { Text(url.lastPathComponent).font(.system(size: 9)).lineLimit(2).frame(width: 78, height: 88).onDrag { NSItemProvider() } }
        else { full(url) }
    }
    private func base(_ url: URL) -> some View {
        VStack(spacing: 5) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().scaledToFit().frame(width: 46, height: 46)
            Text(url.lastPathComponent).font(.system(size: 9)).lineLimit(2).multilineTextAlignment(.center)
        }.frame(width: 78, height: 88)
    }
    private func full(_ url: URL) -> some View {
        VStack(spacing: 5) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().scaledToFit().frame(width: 46, height: 46)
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
