import Foundation
setbuf(stdout, nil)
let sample = Word.make(["清页 & <测试>\n  00123", "第二页 English 📝"])
try sample.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: root) }
let store = Archive(root: root)
var catalog = try store.read()
let a = UUID(), b = UUID()
let p = SheetPage(jpeg: Data([1,2]), text: "正文", failed: false)
var q = SheetPage(jpeg: Data([3,4]), text: "第二页", failed: false)
try store.save(&catalog, id: a, title: "第一份", pages: [p,q])
q.text = "校对"
try store.save(&catalog, id: a, title: "更名", pages: [q,p])
try store.save(&catalog, id: b, title: "另一份", pages: [SheetPage(jpeg: Data([5]), text: "B", failed: false)])
try store.update(&catalog) {
    $0.folders.append("工作")
    $0.move([a,b], to: "工作")
    $0.rename(b, to: "更名")
    $0.changeFolder("工作", to: "资料")
}
let restored = try store.read()
precondition(restored.records.count == 2 && restored.records.allSatisfy { $0.folder == "资料" && $0.name == "更名" })
let loaded = try store.load(restored.records[1])
precondition(loaded.map(\.text) == ["校对", "正文"] && loaded[0].jpeg == q.jpeg)
var used = Set<String>()
let names = restored.records.map { Archive.uniqueName($0.name, used: &used) }
precondition(names == ["更名", "更名 (2)"])
try store.update(&catalog) { $0.changeFolder("资料", to: ""); $0.records.removeAll { $0.id == a } }
let after = try store.read()
let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
precondition(after.records.count == 1 && after.records[0].folder.isEmpty && files.count == 2)
print("Archive OK")
var legacy = try store.load(after.records[0])
precondition(legacy[0].displayJPEG == Data([5]))
legacy[0].enhanced = Data([9])
legacy[0].showOriginal = false
try store.save(&catalog, id: b, title: "增强测试", pages: legacy)
let reopened = try store.load(store.read().records[0])
precondition(reopened[0].displayJPEG == Data([9]) && reopened[0].jpeg == Data([5]))
legacy[0].showOriginal = true
try store.save(&catalog, id: b, title: "增强测试", pages: legacy)
let reverted = try store.load(store.read().records[0])
precondition(reverted[0].displayJPEG == Data([5]) && reverted[0].enhanced == Data([9]))
try store.update(&catalog) { $0.records.removeAll() }
let remaining = try FileManager.default.contentsOfDirectory(atPath: root.path)
precondition(remaining == ["catalog.json"])

import CoreImage
let width = 600, height = 800
var rgba = [UInt8](repeating: 255, count: width * height * 4)
precondition(Document.tilt(rgba, width, height) == 0)
for y in 0..<height {
    for x in 0..<width {
        let i = 4 * (y * width + x)
        let paper = UInt8(170 + x / 10)
        let row = y - Int((Double(x-300) * tan(3.0 * Double.pi / 180)).rounded())
        let ink = row > 140 && row < 735 && row % 32 < 4 && x > 60 && x < 540 && x % 14 < 10
        let red = (96...100).contains(y)
        rgba[i] = red ? 175 : (ink ? 50 : paper)
        rgba[i+1] = red ? 25 : (ink ? 50 : paper)
        rgba[i+2] = rgba[i+1]
    }
}
let angle = Document.tilt(rgba,width,height)
print("Estimated angle", angle)
precondition(abs(angle - 3) < 0.25)
let original = CIImage(bitmapData: Data(rgba), bytesPerRow: width*4, size: CGSize(width: width,height: height), format: .RGBA8, colorSpace: Document.rgb)
let software = CIContext(options: [.useSoftwareRenderer: true, .workingColorSpace: Document.rgb])
func renderPixels(_ image: CIImage) -> [UInt8] {
    let rect = image.extent.integral
    precondition(!rect.isEmpty, "Empty Core Image extent")
    var data = [UInt8](repeating: 0, count: Int(rect.width * rect.height) * 4)
    software.render(image, toBitmap: &data, rowBytes: Int(rect.width)*4, bounds: rect, format: .RGBA8, colorSpace: Document.rgb)
    return data
}
print("Rendering enhanced page")
let clean = renderPixels(Document.enhance(original))
print("Enhanced bytes",clean.count)
let red = (98*width+300)*4, ink = (321*width+300)*4
print("Paper, red, green, ink:", clean[200], clean[red], clean[red+1], clean[ink])
precondition(clean[200] > 245 && clean[red] > 155 && clean[red+1] < 80 && clean[ink] < 70)
let straight = Document.straighten(original)
let size = straight.extent.integral
let error = Document.tilt(renderPixels(straight), Int(size.width), Int(size.height))
print("Residual tilt",error)
precondition(abs(error) < 0.3)
print("Document OK")

// Repeated bowed strokes over a narrow shadow. Use a separate soft edge for sharpening.
var folded = [UInt8](repeating: 255, count: width*height*4)
for x in 0..<width {
    let u = 2*Double(x)/Double(width)-1
    let shift = Int((20*u*u).rounded())
    let light = 240 - max(0, 78 - 4*abs(x-300))
    for y in 0..<height {
        let row = y-shift
        let line = row > 70 && row < 735 && row % 31 < 4 && x % 12 < 9
        let value = UInt8(line ? 36 : light)
        let i = (y*width+x)*4
        for c in 0..<3 { folded[i+c] = value }
    }
}
func sheet(_ data: [UInt8]) -> CIImage {
    CIImage(bitmapData: Data(data), bytesPerRow: width*4, size: CGSize(width: width,height: height), format:.RGBA8, colorSpace:Document.rgb)
}
print("Fold generated", folded.count)
let bent = sheet(folded)
let bow = Document.bow(folded,width,height,upper:false)!
print("Fitted bend",bow)
let fixed = renderPixels(Document.dewarp(bent))
print("Rendered bytes",fixed.count)
let residual = Document.bow(fixed,width,height,upper:false)!
print("Bend pixels",bow*800,residual*800)
precondition(abs(bow*800-20) <= 1 && abs(residual*800) < 2)
let crease = (50*width+300)*4
let restoredPaper = renderPixels(Document.enhance(bent))
print("Fold brightness",folded[crease],restoredPaper[crease])
precondition(Int(restoredPaper[crease]) > Int(folded[crease])+45)
let soft = bent.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey:1.5]).cropped(to:bent.extent)
let before = renderPixels(soft), afterSharp = renderPixels(Document.sharpenText(soft))
func contrast(_ data: [UInt8]) -> Int {
    var peak = 0
    for y in 160..<200 {
        let i = (y*width+184)*4
        peak = max(peak,abs(Int(data[i])-Int(data[i+width*4])))
    }
    return peak
}
print("Stroke contrast",contrast(before),contrast(afterSharp))
precondition(contrast(afterSharp) > contrast(before))
precondition(Document.bow([UInt8](repeating:255,count:folded.count),width,height,upper:true) == nil)
print("Dewarp OK")

import Vision
// A small page on a dark desktop, below the old 32% minimum coverage.
let desk = CIImage(color: CIColor(red:0.18,green:0.18,blue:0.18)).cropped(to:original.extent)
let inset = CGRect(x:150,y:200,width:300,height:400)
let paperPage = CIImage(color: CIColor.white).cropped(to:inset).composited(over:desk)
let sampleSheet = software.createCGImage(paperPage, from: original.extent)!
let cut = Document.flatten(sampleSheet)
print("Detected page",cut.extent.width,cut.extent.height)
precondition(abs(cut.extent.width-300)<12 && abs(cut.extent.height-400)<12)
let plain = software.createCGImage(desk, from: desk.extent)!
precondition(Document.flatten(plain).extent.size == desk.extent.size)

var grid = rgba
for y in 0..<height {
    for x in 0..<width {
        let i = (y*width+x)*4
        let stripe = x % 4 < 2
        let stroke = (y%32 < 5 && x%18 < 12)
        grid[i] = stroke ? 65 : (stripe ? 195 : 250)
        grid[i+1] = stroke ? 65 : (stripe ? 222 : 200)
        grid[i+2] = stroke ? 65 : (stripe ? 255 : 180)
    }
}
let screenPixels = renderPixels(Document.finish(sheet(grid), screen:true))
let whiteIndex = (112*width+180)*4
let darkIndex = (130*width+184)*4
let whiteBand = screenPixels[whiteIndex..<(whiteIndex+120)]
print("Screen white range and stroke",whiteBand.min()!,whiteBand.max()!,screenPixels[darkIndex])
precondition(whiteBand.min()! > 245 && screenPixels[darkIndex] < 80)
print("Camera processing OK")
