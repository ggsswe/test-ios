import SwiftUI
import VisionKit
import Vision
import ImageIO
import CoreText


enum Processing {
    static func read(_ data: Data, detectPaper: Bool, screen: Bool = false) -> SheetPage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3000
        ]
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary),
              let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.95) else { return nil }
        let clean = Document.render(cg, detectPaper: detectPaper, screen: screen)
        let enhanced = clean.flatMap { UIImage(cgImage: $0).jpegData(compressionQuality: 0.95) }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        do {
            try VNImageRequestHandler(cgImage: clean ?? cg, options: [:]).perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            return SheetPage(jpeg: jpeg, text: lines.joined(separator: "\n"), failed: false, enhanced: enhanced, detectPaper: detectPaper, screen: screen)
        } catch {
            return SheetPage(jpeg: jpeg, text: "", failed: true, enhanced: enhanced, detectPaper: detectPaper, screen: screen)
        }
    }

    // A distinct, selectable text export. Never paint corrected text over the scan.
    static func textPDF(_ pages: [String], to url: URL) throws {
        let box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let path = CGPath(rect: box.insetBy(dx: 48, dy: 56), transform: nil)
        var incomplete = false
        try UIGraphicsPDFRenderer(bounds: box).writePDF(to: url) { renderer in
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 5
            style.lineBreakMode = .byCharWrapping
            for text in pages {
                let body = NSAttributedString(string: text, attributes: [
                    .font: UIFont.systemFont(ofSize: 13.5), .foregroundColor: UIColor.black,
                    .paragraphStyle: style
                ])
                let setter = CTFramesetterCreateWithAttributedString(body)
                var start = 0
                while start < body.length {
                    let frame = CTFramesetterCreateFrame(setter, CFRange(location: start, length: 0), path, nil)
                    let count = CTFrameGetVisibleStringRange(frame).length
                    guard count > 0 else { incomplete = true; return }
                    renderer.beginPage()
                    let cg = renderer.cgContext
                    cg.saveGState()
                    cg.textMatrix = .identity
                    cg.translateBy(x: 0, y: box.height)
                    cg.scaleBy(x: 1, y: -1)
                    CTFrameDraw(frame, cg)
                    cg.restoreGState()
                    start += count
                }
            }
        }
        if incomplete { throw CocoaError(.fileWriteUnknown) }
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
