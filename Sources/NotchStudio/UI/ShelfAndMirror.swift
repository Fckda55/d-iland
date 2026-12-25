import SwiftUI
import AppKit
import AVFoundation
import QuickLookThumbnailing

/// Preview or icon of a file, made in the background.
/// Asking the system for an icon on the main thread can block, which would freeze the whole island.
struct FileThumbnail: View {
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            } else {
                Image(systemName: "doc").font(.system(size: 26, weight: .light)).foregroundStyle(.white.opacity(0.5))
            }
        }
        .frame(width: 46, height: 46)
        .task(id: url) { image = await Self.make(url) }
    }

    private static func make(_ url: URL) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 46, height: 46), scale: 2, representationTypes: .all)
            request.iconMode = true
            return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
        }.value
    }
}

/// Runs shelf actions so they survive the island closing.
@MainActor
final class ShelfTools: ObservableObject {
    static let shared = ShelfTools()
    @Published private(set) var busy: ShelfAction?
    @Published private(set) var message = ""

    func run(_ action: ShelfAction, on urls: [URL]) {
        let urls = urls.filter(action.accepts)
        guard busy == nil, !urls.isEmpty else { return }
        busy = action
        message = ""
        Task {
            var made: [URL] = []
            var text: [String] = []
            var problem: Error?
            // A PDF joins all files; the other actions make one result per file.
            for batch in action == .pdf ? [urls] : urls.map({ [$0] }) {
                let url = batch[0]
                do {
                    switch action {
                    case .cutout: made.append(try await Task.detached { try FileTools.cutout(url) }.value)
                    case .text: text.append(try await Task.detached { try FileTools.text(in: url) }.value)
                    case .compress: made.append(try await Task.detached { try await FileTools.compress(url) }.value)
                    case .pdf: made.append(try await Task.detached { try FileTools.pdf(from: batch) }.value)
                    }
                } catch { problem = error }
            }
            if !text.isEmpty { AppModel.shared.copyClipboard(text.joined(separator: "\n\n")) }
            AppModel.shared.shelf += made
            busy = nil
            if !text.isEmpty { message = "Текст скопирован" }
            else if let last = made.last { message = action == .compress ? "\(size(urls)) → \(size(made))" : "Готово: \(last.lastPathComponent)" }
            else { message = problem?.localizedDescription ?? "Не получилось" }
            AppModel.shared.flash(.message(icon: made.isEmpty && text.isEmpty ? "exclamationmark.triangle.fill" : "checkmark.circle.fill", text: message), for: 2.5)
        }
    }

    private func size(_ urls: [URL]) -> String { ByteCountFormatter.string(fromByteCount: Int64(urls.map(FileTools.size).reduce(0, +)), countStyle: .file) }
}

/// Files parked in the island: drag in, drag out, open, transform, or send with AirDrop.
struct ShelfView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var tools = ShelfTools.shared
    @State private var selected: Set<URL> = []

    private var chosen: [URL] { let picked = model.shelf.filter(selected.contains); return picked.isEmpty ? model.shelf : picked }

    var body: some View {
        if model.shelf.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "tray.and.arrow.down").font(.system(size: 24, weight: .light))
                Text("Перетащите сюда файл").font(.system(size: 12, weight: .medium))
                Text("Уберу фон с фото, вытащу текст, сожму или сделаю PDF").font(.system(size: 10))
            }
            .foregroundStyle(.white.opacity(0.55))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 8) {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) { ForEach(model.shelf, id: \.self) { tile($0) } }
                }.scrollIndicators(.never)
                HStack(spacing: 6) {
                    ForEach(ShelfAction.allCases) { action in
                        chip(action.title, action.icon, busy: tools.busy == action) { tools.run(action, on: chosen) }
                            .disabled(tools.busy != nil || !chosen.contains(where: action.accepts))
                            .opacity(chosen.contains(where: action.accepts) ? 1 : 0.35)
                    }
                    chip("AirDrop", "dot.radiowaves.left.and.right") { NSSharingService(named: .sendViaAirDrop)?.perform(withItems: chosen) }
                }
                HStack {
                    Text(tools.message.isEmpty ? (selected.isEmpty ? "Действие применится ко всем файлам" : "Выбрано: \(chosen.count)") : tools.message).lineLimit(1)
                    Spacer()
                    Button("Очистить полку") { model.shelf = []; selected = [] }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.8))
                }.font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
            }
        }
    }

    private func tile(_ url: URL) -> some View {
        VStack(spacing: 5) {
            FileThumbnail(url: url)
            Text(url.lastPathComponent).font(.system(size: 9)).foregroundStyle(.white.opacity(0.8)).lineLimit(2).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 4)
        .frame(width: 80, height: 88)
        .background(.white.opacity(selected.contains(url) ? 0.24 : 0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .onTapGesture { if selected.contains(url) { selected.remove(url) } else { selected.insert(url) } }
        .contextMenu {
            Button("Открыть") { NSWorkspace.shared.open(url) }
            Button("Показать в Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Убрать с полки") { model.shelf.removeAll { $0 == url }; selected.remove(url) }
        }
        .help("Клик — выбрать, двойной клик — открыть")
    }

    private func chip(_ title: String, _ icon: String, busy: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 3) {
                if busy { ProgressView().controlSize(.small).frame(height: 14) } else { Image(systemName: icon).font(.system(size: 12)).frame(height: 14) }
                Text(title).font(.system(size: 9, weight: .medium))
            }
            .frame(maxWidth: .infinity, minHeight: 38).background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous)).contentShape(Rectangle())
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
