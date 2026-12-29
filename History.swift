import SwiftUI

struct History: View {
    @Binding var catalog: Catalog
    let archive: Archive
    let open: (Record, [SheetPage]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var filter: String?
    @State private var search = ""
    @State private var selecting = false
    @State private var ids = Set<UUID>()
    @State private var draft = ""
    @State private var editingFolder = false
    @State private var prompt = ""
    @State private var renameID: UUID?
    @State private var problem = ""
    @State private var remove = false
    @State private var removeFolder = false
    @State private var output: Export?
    @State private var busy = false
    private var shown: [Record] {
        catalog.records.filter {
            (filter == nil || $0.folder == filter) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search))
        }
    }
    private var chosen: [Record] { catalog.records.filter { ids.contains($0.id) } }
    private var label: String {
        guard let filter else { return "全部文件" }
        return filter.isEmpty ? "未分类" : filter
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Menu {
                            Button("全部文件") { filter = nil }
                            Button("未分类") { filter = "" }
                            ForEach(catalog.folders, id: \.self) { folder in
                                Button(folder) { filter = folder }
                            }
                        } label: { Label(label, systemImage: "folder").lineLimit(1) }
                        Spacer()
                        Menu {
                            Button("新建文件夹", systemImage: "folder.badge.plus") { ask("新建文件夹") }
                            if let f = filter, !f.isEmpty {
                                Button("重命名文件夹") { ask("重命名文件夹", f) }
                                Button("删除文件夹", role: .destructive) { removeFolder = true }
                            }
                        } label: { Image(systemName: "folder.badge.plus").padding(8).accessibilityLabel("管理文件夹") }
                    }.buttonStyle(.borderless)
                }
                Section("最近修改 · \(shown.count) 份") {
                    if shown.isEmpty { Text("没有符合条件的扫描件").foregroundStyle(.secondary) }
                    ForEach(shown) { record in
                        HStack(spacing: 12) {
                            Button { tap(record) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: selecting ? (ids.contains(record.id) ? "checkmark.circle.fill" : "circle") : "doc.text.fill")
                                        .font(.title2).foregroundStyle(Color.accentColor)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(record.name).font(.headline).lineLimit(2)
                                        Text("\(record.pages.count) 页 · \(record.folder.isEmpty ? "未分类" : record.folder)")
                                        Text(record.modified.formatted(date: .numeric, time: .shortened))
                                    }.font(.caption).foregroundStyle(.primary)
                                    Spacer()
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            if !selecting {
                                Menu {
                                    Button("重命名", systemImage: "pencil") { renameID = record.id; ask("重命名文件", record.name) }
                                    moveMenu([record.id])
                                    Button("删除文件", role: .destructive) { ids = [record.id]; remove = true }
                                } label: { Image(systemName: "ellipsis.circle").padding(8).accessibilityLabel("文件操作") }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
            .navigationTitle("历史记录")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "按文件名搜索")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("返回") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(selecting ? "取消" : "选择") { selecting.toggle(); ids.removeAll() }
                }
            }
            .safeAreaInset(edge: .bottom) { if selecting { batch } }
            .onChange(of: filter) { _,_ in ids.removeAll() }
            .onChange(of: search) { _,_ in ids.removeAll() }
            .alert(prompt, isPresented: Binding(get: { !prompt.isEmpty }, set: { if !$0 { prompt = "" } })) {
                TextField("名称", text: $draft)
                Button("取消", role: .cancel) {}
                Button("保存") { commitName() }
            }
            .alert("操作未完成", isPresented: Binding(get: { !problem.isEmpty }, set: { if !$0 { problem = "" } })) {
                Button("知道了") {}
            } message: { Text(problem) }
            .confirmationDialog("永久删除选中的 \(ids.count) 份扫描件？", isPresented: $remove, titleVisibility: .visible) {
                Button("删除扫描件", role: .destructive) {
                    if change({ c in c.records.removeAll { ids.contains($0.id) } }) { finish() }
                }
            }
            .confirmationDialog("删除文件夹后，文件将移到未分类。", isPresented: $removeFolder, titleVisibility: .visible) {
                Button("删除文件夹", role: .destructive) {
                    if let f = filter, !f.isEmpty, change({ $0.changeFolder(f, to: "") }) { filter = "" }
                }
            }
        }
        .disabled(busy)
        .interactiveDismissDisabled(busy)
        .overlay { if busy { ProgressView("正在导出…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14)) } }
        .sheet(item: $output) { Share(urls: $0.urls) }
    }
    private var batch: some View {
        HStack {
            Button(ids.count == shown.count ? "取消全选" : "全选") {
                ids = ids.count == shown.count ? [] : Set(shown.map(\.id))
            }
            Spacer()
            moveMenu(ids).disabled(ids.isEmpty)
            Spacer()
            Menu {
                Button("PDF · 编辑后文字") { share("textpdf") }
                Button("PDF 当前图像") { share("pdf") }
                Button("Word 文字") { share("docx") }
                Button("TXT 文本") { share("txt") }
            } label: { Text("分享 (\(ids.count))") }.disabled(ids.isEmpty)
            Spacer()
            Button(role: .destructive) { remove = true } label: { Image(systemName: "trash").accessibilityLabel("删除所选") }.disabled(ids.isEmpty)
        }.padding().background(.bar)
    }
    private func moveMenu(_ set: Set<UUID>) -> some View {
        Menu("移动到") {
            ForEach([""] + catalog.folders, id: \.self) { target in
                Button(target.isEmpty ? "未分类" : target) {
                    if change({ $0.move(set, to: target) }) { finish(); filter = target; search = "" }
                }
            }
        }
    }
    private func finish() { ids.removeAll(); selecting = false }
    private func tap(_ r: Record) {
        if selecting {
            if !ids.insert(r.id).inserted { ids.remove(r.id) }
        } else {
            do { open(r, try archive.load(r)); dismiss() }
            catch { problem = error.localizedDescription }
        }
    }
    private func ask(_ action: String, _ value: String = "") {
        if action != "重命名文件" { renameID = nil }
        editingFolder = action == "重命名文件夹"; draft = value; prompt = action
    }
    private func commitName() {
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { problem = "名称不能为空"; return }
        if let id = renameID { _ = change { $0.rename(id, to: name) }; return }
        guard !catalog.folders.contains(name), !["未分类","全部文件"].contains(name) else { problem = "文件夹已存在，请使用其他名称。"; return }
        if change({ c in
            if editingFolder, let f = filter, !f.isEmpty { c.changeFolder(f, to: name) }
            else { c.folders.append(name) }
        }) { if !selecting { filter = name; search = "" } }
    }
    private func change(_ edit: (inout Catalog) -> Void) -> Bool {
        do { try archive.update(&catalog, edit); return true }
        catch { problem = error.localizedDescription; return false }
    }
    private func share(_ ext: String) {
        let list = chosen
        guard !list.isEmpty else { return }
        if ext != "pdf", let r = list.first(where: { $0.pages.contains { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }) {
            problem = "《\(r.name)》有空白文字页，请先补录或选择 PDF。"; return
        }
        busy = true
        let source = archive
        Task {
            defer { busy = false }
            do {
                let urls = try await Task.detached(priority: .userInitiated) {
                    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    var used = Set<String>()
                    return try list.map { record -> URL in
                        try autoreleasepool {
                            let name = Archive.uniqueName(record.name, used: &used)
                            let url = dir.appendingPathComponent(name).appendingPathExtension(ext == "textpdf" ? "pdf" : ext)
                            let lines = record.pages.map(\.text)
                            switch ext {
                            case "pdf": try Processing.pdf(source.load(record), to: url)
                            case "textpdf": try Processing.textPDF(lines, to: url)
                            case "docx": try Word.make(lines).write(to: url)
                            default: try lines.joined(separator: "\n\n").write(to: url, atomically: true, encoding: .utf8)
                            }
                            return url
                        }
                    }
                }.value
                output = Export(urls: urls)
            } catch { problem = error.localizedDescription }
        }
    }
}
