import SwiftUI
import VisionKit
import Vision
import ImageIO


enum Processing {
    static func read(_ data: Data, detectPaper: Bool) -> SheetPage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3000
        ]
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary),
              let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.95) else { return nil }
        let clean = Document.render(cg, detectPaper: detectPaper)
        let enhanced = clean.flatMap { UIImage(cgImage: $0).jpegData(compressionQuality: 0.95) }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        do {
            try VNImageRequestHandler(cgImage: clean ?? cg, options: [:]).perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            return SheetPage(jpeg: jpeg, text: lines.joined(separator: "\n"), failed: false, enhanced: enhanced)
        } catch {
            return SheetPage(jpeg: jpeg, text: "", failed: true, enhanced: enhanced)
        }
    }

    static func pdf(_ pages: [SheetPage], to url: URL) throws {
        let box = CGRect(x: 0, y: 0, width: 595, height: 842)
        try UIGraphicsPDFRenderer(bounds: box).writePDF(to: url) { context in
            for page in pages {
                autoreleasepool {
                    guard let image = UIImage(data: page.displayJPEG) else { return }
                    context.beginPage()
                    let scale = min(box.width / image.size.width, box.height / image.size.height)
                    let w = image.size.width * scale, h = image.size.height * scale
                    image.draw(in: CGRect(x: (box.width-w)/2, y: (box.height-h)/2, width: w, height: h))
                }
            }
        }
    }
}

struct Camera: UIViewControllerRepresentable {
    let done: (VNDocumentCameraScan?, Error?) -> Void
    func makeCoordinator() -> Delegate { Delegate(self) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let camera = VNDocumentCameraViewController()
        camera.delegate = context.coordinator
        return camera
    }
    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}
    final class Delegate: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: Camera
        init(_ parent: Camera) { self.parent = parent }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.done(nil, nil)
        }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            parent.done(scan, nil)
        }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            parent.done(nil, error)
        }
    }
}
