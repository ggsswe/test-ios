import Foundation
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
