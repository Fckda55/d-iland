import AppKit
import AVFoundation
import CoreImage
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

enum ShelfAction: String, CaseIterable, Identifiable {
    case cutout, text, compress, pdf
    var id: Self { self }
    var title: String { switch self { case .cutout: "Без фона"; case .text: "Текст"; case .compress: "Сжать"; case .pdf: "В PDF" } }
    var icon: String { switch self { case .cutout: "person.crop.rectangle"; case .text: "text.viewfinder"; case .compress: "arrow.down.right.and.arrow.up.left"; case .pdf: "doc.richtext" } }

    func accepts(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return self == .compress }
        switch self {
        case .cutout: return type.conforms(to: .image)
        case .text, .pdf: return type.conforms(to: .image) || type.conforms(to: .pdf)
        case .compress: return true
        }
    }
}

enum FileProblem: LocalizedError {
    case unreadable, noSubject, noText, alreadySmall, failed
    var errorDescription: String? {
        switch self {
        case .unreadable: "Не удалось открыть файл"
        case .noSubject: "На фото не найден объект"
        case .noText: "Текст не найден"
        case .alreadySmall: "Файл уже маленький"
        case .failed: "Не получилось обработать файл"
        }
    }
}

/// Everything runs on this Mac with Apple's own frameworks; originals are never changed.
enum FileTools {
    static func cutout(_ url: URL) throws -> URL {
        let image = try load(url)
        let handler = VNImageRequestHandler(cgImage: image)
        let request = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([request])
        guard let result = request.results?.first, !result.allInstances.isEmpty else { throw FileProblem.noSubject }
        let pixels = try result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: false)
        let output = destination(for: url, suffix: "без фона", ext: "png")
        try CIContext().writePNGRepresentation(of: CIImage(cvPixelBuffer: pixels), to: output, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return output
    }

    static func text(in url: URL) throws -> String {
        if isPDF(url) {
            guard let document = PDFDocument(url: url) else { throw FileProblem.unreadable }
            if let text = document.string?.trimmingCharacters(in: .whitespacesAndNewlines), text.count > 20 { return text }
            // A scan has no text of its own, so its pages are read as pictures.
            let pages = (0..<min(document.pageCount, 30)).compactMap { document.page(at: $0)?.thumbnail(of: CGSize(width: 2000, height: 2000), for: .mediaBox) }
            let text = try pages.compactMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) }.map(recognize).joined(separator: "\n\n")
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw FileProblem.noText }
            return text
        }
        let text = try recognize(load(url))
        if text.isEmpty { throw FileProblem.noText }
        return text
    }

    private static func recognize(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let wanted = ["ru-RU", "en-US", "uk-UA", "ro-RO"]
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        request.recognitionLanguages = wanted.filter(supported.contains)
        try VNImageRequestHandler(cgImage: onWhite(image)).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// Dark text on a transparent picture is invisible to recognition until it has a background.
    private static func onWhite(_ image: CGImage) -> CGImage {
        guard ![.none, .noneSkipLast, .noneSkipFirst].contains(image.alphaInfo),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(.white)
        context.fill(frame)
        context.draw(image, in: frame)
        return context.makeImage() ?? image
    }

    static func compress(_ url: URL) async throws -> URL {
        let type = UTType(filenameExtension: url.pathExtension)
        let output: URL
        if type?.conforms(to: .image) == true {
            let image = try load(url, maxSide: 2560)
            let transparent = ![.none, .noneSkipLast, .noneSkipFirst].contains(image.alphaInfo)
            output = destination(for: url, suffix: "сжатое", ext: transparent ? "heic" : "jpg")
            guard let writer = CGImageDestinationCreateWithURL(output as CFURL, (transparent ? UTType.heic : UTType.jpeg).identifier as CFString, 1, nil) else { throw FileProblem.failed }
            CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.72] as CFDictionary)
            guard CGImageDestinationFinalize(writer) else { throw FileProblem.failed }
        } else if type?.conforms(to: .movie) == true {
            output = destination(for: url, suffix: "сжатое", ext: "mp4")
            guard let session = AVAssetExportSession(asset: AVURLAsset(url: url), presetName: AVAssetExportPreset1280x720) else { throw FileProblem.failed }
            session.outputURL = output
            session.outputFileType = .mp4
            session.shouldOptimizeForNetworkUse = true
            await session.export()
            if session.status != .completed { throw session.error ?? FileProblem.failed }
        } else {
            output = destination(for: url, suffix: "", ext: "zip")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", url.path, output.path]
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus != 0 { throw FileProblem.failed }
            return output
        }
        if size(output) >= size(url) {
            try? FileManager.default.removeItem(at: output)
            throw FileProblem.alreadySmall
        }
        return output
    }

    /// Joins pictures and PDFs into one document, in shelf order.
    static func pdf(from urls: [URL]) throws -> URL {
        let document = PDFDocument()
        for url in urls {
            if isPDF(url) {
                guard let source = PDFDocument(url: url) else { continue }
                for index in 0..<source.pageCount { if let page = source.page(at: index) { document.insert(page, at: document.pageCount) } }
            } else {
                let image = try load(url, maxSide: 3000)
                if let page = PDFPage(image: NSImage(cgImage: image, size: NSSize(width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2))) { document.insert(page, at: document.pageCount) }
            }
        }
        guard document.pageCount > 0, let first = urls.first else { throw FileProblem.unreadable }
        let output = destination(for: first, suffix: urls.count > 1 ? "и другие" : "", ext: "pdf")
        guard document.write(to: output) else { throw FileProblem.failed }
        return output
    }

    static func isPDF(_ url: URL) -> Bool { url.pathExtension.lowercased() == "pdf" }
    static func size(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }

    /// Upright, and in a standard color space, whatever the camera wrote.
    static func load(_ url: URL, maxSide: Int = 6000) throws -> CGImage {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: maxSide]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw FileProblem.unreadable }
        return image
    }

    /// Next to the original, or in Downloads when that folder is read-only. Never overwrites anything.
    static func destination(for url: URL, suffix: String, ext: String) -> URL {
        let own = url.deletingLastPathComponent()
        let folder = FileManager.default.isWritableFile(atPath: own.path) ? own : URL.downloadsDirectory
        let base = [url.deletingPathExtension().lastPathComponent, suffix].filter { !$0.isEmpty }.joined(separator: " ")
        var result = folder.appendingPathComponent("\(base).\(ext)")
        var number = 2
        while FileManager.default.fileExists(atPath: result.path) {
            result = folder.appendingPathComponent("\(base) \(number).\(ext)")
            number += 1
        }
        return result
    }
}
