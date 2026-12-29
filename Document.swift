import Foundation
import CoreImage
import Vision

enum Document {
    static let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
    static let context = CIContext(options: [.workingColorSpace: rgb, .cacheIntermediates: false])

    // Vision and Core Image both use bottom-left coordinates on upright images.
    static func flatten(_ source: CGImage) -> CIImage {
        let image = CIImage(cgImage: source)
        let request = VNDetectDocumentSegmentationRequest()
        let rectangles = VNDetectRectanglesRequest()
        rectangles.minimumAspectRatio = 0.23
        rectangles.minimumSize = 0.24
        rectangles.minimumConfidence = 0.55
        rectangles.maximumObservations = 8
        rectangles.quadratureTolerance = 32
        let handler = VNImageRequestHandler(cgImage: source, options: [:])
        try? handler.perform([request])
        let documents = request.results ?? []
        try? handler.perform([rectangles])
        return crop(image, documents: documents, rectangles: rectangles.results ?? [])
    }

    static func crop(_ image: CIImage, documents: [VNRectangleObservation], rectangles: [VNRectangleObservation]) -> CIImage {
        // Prefer a segmented sheet. A larger rectangle may replace an inner
        // text block only when its border actually separates paper from desk.
        let preview = image.transformed(by: CGAffineTransform(scaleX: 320/image.extent.width, y: 320/image.extent.height))
        var pixels = [UInt8](repeating: 0, count: 320*320*4)
        context.render(preview, toBitmap: &pixels, rowBytes: 320*4, bounds: CGRect(x:0,y:0,width:320,height:320), format:.RGBA8, colorSpace:rgb)
        func luma(_ p: CGPoint) -> Int? {
            guard p.x >= 0, p.x < 1, p.y >= 0, p.y < 1 else { return nil }
            let i = (Int(p.y*320)*320 + Int(p.x*320))*4
            return (Int(pixels[i])+2*Int(pixels[i+1])+Int(pixels[i+2]))/4
        }
        var best: VNRectangleObservation?
        var score = 0.0
        for (index, candidate) in (documents + rectangles).enumerated() {
            let doc = index < documents.count
            let points = [candidate.topLeft,candidate.topRight,candidate.bottomRight,candidate.bottomLeft]
            let center = CGPoint(x:candidate.boundingBox.midX,y:candidate.boundingBox.midY)
            var area: CGFloat = 0
            var edges = 0
            for i in 0..<4 {
                let p = points[i], q = points[(i+1)%4]
                area += p.x*q.y - q.x*p.y
                var hits = 0
                for n in 1...9 {
                    let t = CGFloat(n)/10
                    let x = p.x + (q.x-p.x)*t, y = p.y + (q.y-p.y)*t
                    let dx = (center.x-x)*0.055, dy = (center.y-y)*0.055
                    if let inner = luma(CGPoint(x:x+dx,y:y+dy)), let outer = luma(CGPoint(x:x-dx,y:y-dy)),
                       inner > 105, abs(inner-outer) >= 15 { hits += 1 }
                }
                if hits >= 5 { edges += 1 }
            }
            let coverage = Double(abs(area))/2
            guard coverage >= 0.12, candidate.boundingBox.width > 0.22, candidate.boundingBox.height > 0.22 else { continue }
            guard (doc && candidate.confidence >= 0.6 && coverage >= 0.23) || edges >= 3 else { continue }
            let rank = coverage + Double(edges)*0.08 + (doc ? 0.12 : 0)
            if rank > score { score = rank; best = candidate }
        }
        guard let r = best else { return image }
        func point(_ p: CGPoint) -> CIVector {
            CIVector(x: p.x * image.extent.width, y: p.y * image.extent.height)
        }
        let corrected = image.applyingFilter("CIPerspectiveCorrection", parameters: [
            "inputTopLeft": point(r.topLeft), "inputTopRight": point(r.topRight),
            "inputBottomLeft": point(r.bottomLeft), "inputBottomRight": point(r.bottomRight)
        ])
        let rect = corrected.extent
        guard rect.width > 100, rect.height > 100, max(rect.width, rect.height) < 4500 else { return image }
        return corrected.transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
    }

    // Maximize alignment of horizontal stroke edges in a small preview.
    // Ignore the outer margin and reject weak peaks / nearly empty sheets.
    static func tilt(_ pixels: [UInt8], _ w: Int, _ h: Int) -> Double {
        guard min(w,h) >= 120 else { return 0 }
        var edges = [(Int, Int)]()
        for y in stride(from: h/12, to: h-h/12, by: 1) {
            for x in stride(from: w/12, to: w-w/12, by: 2) {
                let i = (y*w+x)*4+1
                if Int(pixels[i])-Int(pixels[i+4*w]) > 35 { edges.append((x,y)) }
            }
        }
        guard edges.count > w/2 else { return 0 }
        func score(_ degrees: Double) -> Double {
            let slope = tan(degrees * .pi / 180)
            var bins = [Int](repeating: 0, count: h + w)
            let step = max(1, edges.count / 24000)
            for i in stride(from: 0, to: edges.count, by: step) {
                let (x,y) = edges[i]
                let row = y + w/2 - Int((Double(x-w/2)*slope).rounded())
                bins[row] += 1
            }
            return bins.reduce(0.0) { $0 + Double($1 * $1) }
        }
        let baseline = score(0)
        var best = baseline, angle = 0.0
        for n in -24...24 {
            let a = Double(n)/4, s = score(a)
            if s > best { best = s; angle = a }
        }
        let coarse = angle
        for n in -4...4 {
            let a = coarse + Double(n)/20, s = score(a)
            if s > best { best = s; angle = a }
        }
        return best > baseline * 1.08 && abs(angle) >= 0.2 && abs(angle) < 6 ? angle : 0
    }

    static func straighten(_ image: CIImage) -> CIImage {
        let scale = min(1, 800 / max(image.extent.width, image.extent.height))
        let small = image.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, "inputAspectRatio": 1])
        let w = Int(small.extent.width), h = Int(small.extent.height)
        guard min(w,h) >= 120 else { return image }
        var pixels = [UInt8](repeating: 0, count: w*h*4)
        context.render(small, toBitmap: &pixels, rowBytes: w*4, bounds: CGRect(x: 0,y: 0,width: w,height: h), format: .RGBA8, colorSpace: rgb)
        let degrees = tilt(pixels,w,h)
        guard degrees != 0 else { return image }
        let rotated = image.transformed(by: CGAffineTransform(rotationAngle: CGFloat(-degrees * .pi / 180)))
        return rotated.composited(over: CIImage(color: CIColor.white)).cropped(to: rotated.extent.integral)
    }

    // Fit a shallow bow to repeated stroke edges, independently above and
    // below the centre. Opposite signs allow barrel-like line distortion.
    static func bow(_ pixels: [UInt8], _ w: Int, _ h: Int, upper: Bool) -> Double? {
        guard min(w,h) >= 180 else { return nil }
        let low = upper ? h/2 : h/10
        let high = upper ? h-h/10 : h/2
        var edges = [(Int,Double)]()
        var cells = Set<Int>()
        for y in low..<high {
            for x in stride(from: w/10, to: w-w/10, by: 2) {
                let i = (y*w+x)*4+1
                if Int(pixels[i])-Int(pixels[i+4*w]) > 30 {
                    let u = 2*Double(x)/Double(w)-1
                    edges.append((y,u*u))
                    cells.insert((y-low)*5/(high-low)*5 + x*5/w)
                }
            }
        }
        guard edges.count > w/2, cells.count >= 13 else { return nil }
        let limit = min(32,h/20)
        func score(_ amplitude: Double) -> Double {
            var bins = [Int](repeating: 0, count: h)
            for (y,q) in edges {
                bins[y-Int((q*amplitude).rounded())] += 1
            }
            return bins.reduce(0.0) { $0 + Double($1*$1) }
        }
        let base = score(0)
        var best = base, value = 0
        for a in -limit...limit {
            let s = score(Double(a))
            if s > best { best = s; value = a }
        }
        guard abs(value) < limit else { return nil }
        return best > base*1.12 && abs(value) >= 3 ? Double(value)/Double(h) : 0
    }

    static func dewarp(_ image: CIImage) -> CIImage {
        let rect = image.extent.integral
        let scale = min(1, 800/max(rect.width,rect.height))
        let normalized = image.transformed(by: CGAffineTransform(translationX: -rect.minX,y: -rect.minY))
        let preview = normalized.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, "inputAspectRatio": 1])
        let w = Int(rect.width * scale), h = Int(rect.height * scale)
        guard min(w,h) >= 180 else { return image }
        var small = [UInt8](repeating: 0, count: w*h*4)
        context.render(preview, toBitmap: &small, rowBytes: w*4, bounds: CGRect(x:0,y:0,width:w,height:h), format:.RGBA8, colorSpace:rgb)
        guard let a = bow(small,w,h,upper:false), let b = bow(small,w,h,upper:true),
              a != 0 || b != 0 else { return image }
        let width = Int(rect.width), height = Int(rect.height)
        var src = [UInt8](repeating: 0, count: width*height*4)
        context.render(image, toBitmap: &src, rowBytes: width*4, bounds: rect, format:.RGBA8, colorSpace:rgb)
        var dst = Data(count: src.count)
        let curve = (0..<width).map { x -> Double in
            let u = 2*Double(x)/Double(width)-1
            return u*u*Double(height)
        }
        // Fade displacement at page boundaries to retain all marginalia.
        dst.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            sampleRows(src, into: buffer.bindMemory(to: UInt8.self), curve: curve, lower: a, upper: b)
        }
        return CIImage(bitmapData: dst, bytesPerRow: width*4, size: rect.size, format:.RGBA8, colorSpace:rgb)
    }

    static func sampleRows(_ src: [UInt8], into output: UnsafeMutableBufferPointer<UInt8>,
                           curve: [Double], lower: Double, upper: Double) {
        let width = curve.count
        let height = src.count / (4 * width)
        for y in 0..<height {
            let v = Double(y) / Double(height-1)
            let t: Double = min(1.0, max(0.0, (v-0.3)/0.4))
            let fade: Double = min(1.0, min(v, 1.0-v)*12.0)
            let offset = (lower + (upper-lower)*t) * fade
            for x in 0..<width {
                let sourceY = Double(y) + offset * curve[x]
                let row = min(Double(height-1), max(0.0, sourceY))
                let lo = Int(row)
                let hi = min(height-1, lo+1)
                let f = Int((row-Double(lo))*256.0)
                let i = (y*width+x)*4
                let j = (lo*width+x)*4
                let k = (hi*width+x)*4
                for c in 0..<4 {
                    let first = Int(src[j+c]) * (256-f)
                    let second = Int(src[k+c]) * f
                    output[i+c] = UInt8((first + second + 128) / 256)
                }
            }
        }
    }

    // A finer closing follows fold shadows while bridging narrow strokes.
    static func suppressFolds(_ image: CIImage) -> CIImage {
        let rect = image.extent
        let scale = min(1, 1150/max(rect.width,rect.height))
        let fine = image.clampedToExtent().transformed(by: CGAffineTransform(scaleX:scale,y:scale))
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 3.0])
            .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: 3.0])
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 2.0])
            .transformed(by: CGAffineTransform(scaleX:1/scale,y:1/scale))
            .cropped(to: rect)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.0])
            .applyingFilter("CIColorClamp", parameters: ["inputMinComponents": CIVector(x:0.74,y:0.74,z:0.74,w:1)])
        let result = fine.applyingFilter("CIDivideBlendMode", parameters: [kCIInputBackgroundImageKey:image]).cropped(to:rect)
        return result.extent.isEmpty || result.extent.isNull ? image : result
    }

    static func sharpenText(_ image: CIImage) -> CIImage {
        let rect = image.extent
        // Local high-pass boost: flat areas have zero detail to add back.
        let detail = image.clampedToExtent()
            .applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: 1.35, kCIInputIntensityKey: 0.65])
            .cropped(to: rect)
        let result = detail.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: 0.38]).cropped(to: rect)
        return result.extent.isEmpty || result.extent.isNull ? image : result
    }

    static func enhance(_ image: CIImage) -> CIImage {
        // Estimate local paper color at low resolution. A maximum filter
        // closes narrow ink strokes before smoothing the illumination field.
        let rect = image.extent
        let scale = min(1, 480 / max(rect.width,rect.height))
        let reduced = image.clampedToExtent().transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let paper = reduced.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 5.0])
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 8.0])
            .transformed(by: CGAffineTransform(scaleX: 1/scale, y: 1/scale))
            .cropped(to: rect)
            .applyingFilter("CIColorClamp", parameters: ["inputMinComponents": CIVector(x: 0.55,y: 0.55,z: 0.55,w: 1)])
        // Divide blend = background / foreground. Keep chroma for red seals.
        let balanced = paper.applyingFilter("CIDivideBlendMode", parameters: [kCIInputBackgroundImageKey: image]).cropped(to:rect)
        let corrected = suppressFolds(balanced).cropped(to:rect)
        let adjusted = (corrected.extent.isEmpty ? balanced : corrected)
            .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.32, kCIInputBrightnessKey: -0.09, kCIInputSaturationKey: 1.06])
            .cropped(to: rect)
        return sharpenText(adjusted)
    }

    // Suppress panel subpixels before boosting text. Use a larger radius
    // for high-resolution photos; remove chroma only in explicit screen mode.
    static func prepareScreen(_ image: CIImage) -> CIImage {
        let rect = image.extent
        let sigma = max(0.85, min(2.1, max(rect.width, rect.height) / 1700))
        return image.clampedToExtent()
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.0])
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: sigma])
            .cropped(to: rect)
    }

    static func finish(_ page: CIImage, screen: Bool) -> CIImage {
        let input = screen ? prepareScreen(page) : page
        let clean = enhance(dewarp(straighten(input)))
        // White point around 0.90 (paper) or 0.80 (screen) with continuous
        // midtones, preserving antialiasing and colored ink in paper mode.
        let contrast = screen ? 1.55 : 1.15
        let brightness = screen ? 0.035 : 0.025
        return clean.applyingFilter("CIColorControls", parameters: [
            kCIInputContrastKey: contrast, kCIInputBrightnessKey: brightness
        ]).cropped(to: clean.extent)
    }

    static func render(_ source: CGImage, detectPaper: Bool, screen: Bool = false) -> CGImage? {
        let page = detectPaper ? flatten(source) : CIImage(cgImage: source)
        let result = finish(page, screen: screen)
        guard !result.extent.isEmpty else { return nil }
        return context.createCGImage(result, from: result.extent.integral, format: .RGBA8, colorSpace: rgb)
    }
}
