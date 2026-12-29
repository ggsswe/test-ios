import Foundation

struct SheetPage: Identifiable {
    var id = UUID()
    let jpeg: Data
    var text: String
    var failed: Bool
    var enhanced: Data? = nil
    var detectPaper: Bool? = nil
    var screen: Bool? = nil
    var showOriginal = false
    var displayJPEG: Data { showOriginal ? jpeg : (enhanced ?? jpeg) }
}

struct PageInfo: Codable {
    let id: UUID
    let text: String
    let failed: Bool
    var detectPaper: Bool? = nil
    var screen: Bool? = nil
    var showOriginal: Bool? = nil // nil for legacy pages without a processed copy
}
struct Record: Codable, Identifiable {
    let id: UUID
    var name: String
    var folder: String
    var modified: Date
    let pages: [PageInfo]
}

struct Catalog: Codable {
    var folders: [String] = []
    var records: [Record] = []

    mutating func rename(_ id: UUID, to name: String) {
        if let i = records.firstIndex(where: { $0.id == id }) { records[i].name = name }
    }
    mutating func move(_ ids: Set<UUID>, to folder: String) {
        for i in records.indices where ids.contains(records[i].id) { records[i].folder = folder }
    }
    mutating func changeFolder(_ old: String, to new: String) {
        folders.removeAll { $0 == old }
        if !new.isEmpty { folders.append(new) }
        for i in records.indices where records[i].folder == old { records[i].folder = new }
    }
}

struct Archive {
    let root: URL
    private var index: URL { root.appendingPathComponent("catalog.json") }
    private func image(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString + ".jpg") }
    private func processed(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString + ".clean.jpg") }
    func read() throws -> Catalog {
        do { return try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: index)) }
        catch CocoaError.fileReadNoSuchFile { return Catalog() }
    }
    func load(_ record: Record) throws -> [SheetPage] {
        try record.pages.map {
            SheetPage(id: $0.id, jpeg: try Data(contentsOf: image($0.id), options: .mappedIfSafe),
                      text: $0.text, failed: $0.failed,
                      enhanced: $0.showOriginal == nil ? nil : (try? Data(contentsOf: processed($0.id), options: .mappedIfSafe)),
                      detectPaper: $0.detectPaper, screen: $0.screen, showOriginal: $0.showOriginal ?? true)
        }
    }
    func update(_ catalog: inout Catalog, _ edit: (inout Catalog) -> Void) throws {
        var next = catalog
        edit(&next)
        let fs = FileManager.default
        try fs.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(next).write(to: index, options: [.atomic, .completeFileProtection])
        let keep = Set(next.records.flatMap { $0.pages.map(\.id) })
        let old = catalog.records.flatMap { $0.pages.map(\.id) }
        catalog = next
        for id in old where !keep.contains(id) {
            try? fs.removeItem(at: image(id))
            try? fs.removeItem(at: processed(id))
        }
    }
    func save(_ catalog: inout Catalog, id: UUID, title: String, pages: [SheetPage]) throws {
        guard !pages.isEmpty else { return }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let previous = catalog.records.first { $0.id == id }
        let known = Set(previous?.pages.map(\.id) ?? [])
        for page in pages where !known.contains(page.id) {
            try page.jpeg.write(to: image(page.id), options: [.atomic, .completeFileProtection])
        }
        let processedIDs = Set(previous?.pages.compactMap { $0.showOriginal == nil ? nil : $0.id } ?? [])
        for page in pages where !processedIDs.contains(page.id) {
            try page.enhanced?.write(to: processed(page.id), options: [.atomic, .completeFileProtection])
        }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = Record(id: id, name: name.isEmpty ? "扫描件" : name,
                            folder: previous?.folder ?? "", modified: Date(),
                            pages: pages.map { PageInfo(id: $0.id, text: $0.text, failed: $0.failed, detectPaper: $0.detectPaper, screen: $0.screen, showOriginal: $0.enhanced == nil ? nil : $0.showOriginal) })
        try update(&catalog) {
            $0.records.removeAll { $0.id == id }
            $0.records.insert(record, at: 0)
        }
    }
    static func uniqueName(_ title: String, used: inout Set<String>) -> String {
        let clean = title.components(separatedBy: CharacterSet(charactersIn: "/:\\*?\"<>|").union(.controlCharacters))
            .joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        var base = String(clean.prefix(48))
        while base.utf8.count > 180 { base.removeLast() }
        if base.isEmpty { base = "扫描件" }
        var name = base, count = 1
        while !used.insert(name.lowercased()).inserted { count += 1; name = "\(base) (\(count))" }
        return name
    }
}
