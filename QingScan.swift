import SwiftUI
import PhotosUI
import VisionKit
import AVFoundation

@main
struct QingScanApp: App {
    var body: some Scene { WindowGroup { Workspace() } }
}

struct Export: Identifiable {
    let id = UUID()
    let urls: [URL]
}
struct Share: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: urls, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct Workspace: View {
    private let archive = Archive(root: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Scans", isDirectory: true))
    @State private var catalog = Catalog()
    @State private var loaded = false
    @State private var current = UUID()
    @State private var saved = false
    @State private var history = false
    @State private var pages: [SheetPage] = []
    @State private var selected = 0
    @State private var editing = false
    @State private var compare = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var camera = false
    @State private var wideCamera = false
    @State private var enlarged = false
    @State private var progress = ""
    @State private var message = ""
    @State private var confirmClear = false
    @State private var output: Export?
    @State private var title = "扫描件-" + Date.now.ISO8601Format(Date.ISO8601FormatStyle().year().month().day())
    @FocusState private var typing: Bool
    @Environment(\.scenePhase) private var phase
    private let green = Color(red: 0.02, green: 0.47, blue: 0.39)
    private var missing: [Int] {
        pages.indices.filter { pages[$0].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                if pages.isEmpty { welcome } else { editor }
                if !typing { actions }
            }
            .padding(.horizontal).padding(.bottom, 12)
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("清页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !typing {
                        Button { if persist() { history = true } } label: { Label("历史记录", systemImage: "clock.arrow.circlepath") }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if typing { Button("完成") { typing = false } }
                    else if !pages.isEmpty {
                        Button("新建") { if persist() { reset() } }
                        Menu {
                            Button("Word · 可编辑文字", systemImage: "doc.text") { export("docx") }
                            Button("PDF · 编辑后文字") { export("textpdf") }
                            Button("PDF · 当前图像", systemImage: "doc.richtext") { export("pdf") }
                            Button("纯文本 · TXT", systemImage: "text.alignleft") { export("txt") }
                            Button("复制全部文字", systemImage: "doc.on.doc") {
                                UIPasteboard.general.string = pages.map(\.text).joined(separator: "\n\n")
                            }
                        } label: { Label("分享", systemImage: "square.and.arrow.up") }
                    }
                }
            }
            .confirmationDialog("确定删除本页？删除最后一页也会删除本机的这份扫描件。", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("删除本页", role: .destructive) {
                    if pages.count == 1 {
                        do {
                            try archive.update(&catalog) { c in c.records.removeAll { $0.id == current } }
                            reset()
                        } catch { message = error.localizedDescription }
                    } else if pages.indices.contains(selected) {
                        let old = selected
                        selected = min(old, pages.count-2)
                        pages.remove(at: old)
                        _ = persist()
                    }
                }
            }
        }
        .onAppear { if !loaded { _ = initialize() } }
        .onChange(of: phase) { _, value in if value != .active && !saved && !history { _ = persist() } }
        .fullScreenCover(isPresented: $history, onDismiss: {
            if let r = catalog.records.first(where: { $0.id == current }) { title = r.name }
            else { reset() }
        }) {
            History(catalog: $catalog, archive: archive) { record, items in
                current = record.id
                title = record.name
                pages = items
                selected = 0
                editing = false
                saved = true
            }.tint(green)
        }
        .tint(green)
        .disabled(!progress.isEmpty)
        .overlay {
            if !progress.isEmpty {
                ProgressView(progress).padding(28).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            }
        }
        .overlay { if phase != .active { Color(uiColor: .systemBackground).ignoresSafeArea() } }
        .fullScreenCover(isPresented: $wideCamera) {
            WideCamera { data, screen in
                wideCamera = false
                if let data {
                    Task { await ingest(1, detectPaper: true, screen: screen) { _ in data } }
                }
            }
        }
        .fullScreenCover(isPresented: $camera) {
            Camera { scan, error in
                camera = false
                if let error { message = error.localizedDescription }
                if let scan {
                    Task { await ingest(scan.pageCount, detectPaper: false) { i in
                        autoreleasepool { scan.imageOfPage(at: i).jpegData(compressionQuality: 0.96) }
                    } }
                }
            }.ignoresSafeArea()
        }
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            Task { await ingest(items.count, detectPaper: true) { i in try? await items[i].loadTransferable(type: Data.self) } }
        }
        .sheet(item: $output) { item in
            Share(urls: item.urls).presentationDetents([.medium, .large])
        }
        .alert("清页", isPresented: Binding(get: { !message.isEmpty }, set: { if !$0 { message = "" } })) {
            Button("知道了") { message = "" }
        } message: { Text(message) }
    }
    private func initialize() -> Bool {
        do { catalog = try archive.read(); loaded = true; return true }
        catch { message = "无法读取历史记录，已停止写入以保护原文件。" + error.localizedDescription; return false }
    }
    private func reset() {
        pages = []; selected = 0; current = UUID(); editing = false; saved = false
        title = "扫描件-" + Date.now.ISO8601Format(Date.ISO8601FormatStyle().year().month().day())
    }
    private func persist() -> Bool {
        guard loaded || initialize() else { return false }
        guard !pages.isEmpty else { return true }
        if saved { return true }
        do {
            try archive.save(&catalog, id: current, title: title, pages: pages)
            saved = true; return true
        } catch { message = "未能保存，请检查可用空间，或先导出文件。" + error.localizedDescription; return false }
    }
    private func changed() { saved = false; _ = persist() }
    private var welcome: some View {
        VStack(spacing: 18) {
            Spacer()
            ZStack {
                RoundedRectangle(cornerRadius: 18).fill(green.opacity(0.16))
                    .rotationEffect(.degrees(-12)).offset(x: -10, y: 4)
                RoundedRectangle(cornerRadius: 18).fill(Color(uiColor: .secondarySystemGroupedBackground))
                    .shadow(color: .black.opacity(0.08), radius: 12, y: 6)
                Image(systemName: "doc.text.viewfinder").font(.system(size: 74, weight: .light)).foregroundStyle(green)
            }.frame(width: 133, height: 170).padding(.bottom, 12)
            Text("扫描纸张，提取文字").font(.title2.bold())
            Text("支持多页扫描和中英文识别\n校对后可导出 Word 或 PDF").multilineTextAlignment(.center).foregroundStyle(.secondary)
            Spacer()
            Button { if persist() { history = true } } label: {
                Label("历史记录 · " + String(catalog.records.count) + " 份", systemImage: "folder")
            }.buttonStyle(.bordered)
            Label("本机处理 · 自动保存到清页", systemImage: "lock").font(.footnote).foregroundStyle(.secondary)
        }
    }
    private var actions: some View {
        HStack {
            PhotosPicker(selection: $photos, maxSelectionCount: 20, selectionBehavior: .ordered, matching: .images) {
                Label("相册", systemImage: "photo.on.rectangle").padding(.vertical, 8).frame(maxWidth: .infinity)
            }.buttonStyle(.bordered)
            Button { wideCamera = true } label: {
                Label(pages.isEmpty ? "扫描 1×" : "加页 1×", systemImage: "camera")
                    .padding(.vertical, 8).frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent)
            Button {
                guard VNDocumentCameraViewController.isSupported else { message = "当前设备不支持扫描，请从相册导入。"; return }
                let status = AVCaptureDevice.authorizationStatus(for: .video)
                if status == .denied || status == .restricted { message = "请在系统设置中允许清页使用相机，或从相册导入。" }
                else { camera = true }
            } label: {
                Label("系统连扫", systemImage: "doc.on.doc")
                    .padding(.vertical, 8).frame(maxWidth: .infinity)
            }.buttonStyle(.bordered)
        }.font(.subheadline).lineLimit(1).minimumScaleFactor(0.72).buttonBorderShape(.roundedRectangle(radius: 15))
    }
    @ViewBuilder private var editor: some View {
        if pages.indices.contains(selected) {
            let page = pages[selected]
            TextField("文件名称", text: Binding(get: { title }, set: { title = $0; changed() })).focused($typing).submitLabel(.done).font(.headline)
            Picker("查看方式", selection: $editing) {
                Text("扫描图像").tag(false)
                Text("编辑文字").tag(true)
            }.pickerStyle(.segmented)
            if editing {
                HStack {
                    Button(compare ? "收起对照" : "对照扫描件", systemImage: compare ? "chevron.up" : "doc.text.magnifyingglass") {
                        compare.toggle()
                    }
                    Spacer()
                    Text("\(page.text.count) 字").foregroundStyle(.secondary)
                }.font(.subheadline)
                if compare {
                    GeometryReader { area in
                        ScrollView([.horizontal, .vertical]) {
                            Image(uiImage: UIImage(data: page.displayJPEG) ?? UIImage())
                                .resizable().scaledToFit().frame(width: area.size.width * 1.25)
                        }.id(page.id)
                    }.frame(maxHeight: typing ? 96 : 155)
                }
                TextEditor(text: Binding(get: { pages.first { $0.id == page.id }?.text ?? "" }, set: { text in
                    if let i = pages.firstIndex(where: { $0.id == page.id }) { pages[i].text = text; changed() }
                })).id(page.id).focused($typing).autocorrectionDisabled().padding(6).background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 12))
                if !typing {
                    Text("修改自动保存，可导出 Word、TXT 或文字版 PDF。扫描图像保持原样。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                if page.enhanced != nil {
                    modePicker(page)
                } else {
                    Button("自动矫正与增强本页", systemImage: "wand.and.stars") { enhancePage(page) }
                }
                pagePreview(page)
            }
            if !typing {
                if missing.contains(selected) {
                    Text(page.failed ? "识别失败，可手动输入或重新扫描" : "本页没有文字，可切换到编辑文字补录").foregroundStyle(.orange).font(.footnote)
                }
                HStack {
                    Button("上一页", systemImage: "chevron.left") { selected -= 1 }.disabled(selected == 0)
                    Spacer()
                    Text("第 \(selected+1) / \(pages.count) 页").monospacedDigit()
                    Spacer()
                    Button("下一页", systemImage: "chevron.right") { selected += 1 }.disabled(selected+1 == pages.count)
                    Menu {
                        Button("重新矫正与去皱", systemImage: "wand.and.stars") { enhancePage(page) }
                        Button("前移一页") { move(-1) }.disabled(selected == 0)
                        Button("后移一页") { move(1) }.disabled(selected+1 == pages.count)
                        Button("删除本页", role: .destructive) {
                            confirmClear = true
                        }
                    } label: { Image(systemName: "ellipsis.circle").padding(8).accessibilityLabel("页面操作") }
                }.labelStyle(.iconOnly)
                Text(saved ? "已保存到本机 · 左上角查看历史记录" : "尚未保存，请重试或先导出").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private func modePicker(_ page: SheetPage) -> some View {
        Picker("预览与图像 PDF", selection: Binding<Int>(get: {
            page.showOriginal ? 0 : (page.screen == true ? 2 : 1)
        }, set: { mode in
            guard let i = pages.firstIndex(where: { $0.id == page.id }) else { return }
            if mode != 0 && (page.screen == true) != (mode == 2) {
                enhancePage(page, screen: mode == 2)
            } else {
                pages[i].showOriginal = mode == 0
                changed()
            }
        })) {
            Text("原图").tag(0)
            Text("文档高清").tag(1)
            Text("屏幕去纹").tag(2)
        }.pickerStyle(.segmented)
    }

    private func pagePreview(_ page: SheetPage) -> some View {
        GeometryReader { g in
            let picture = Image(uiImage: UIImage(data: page.displayJPEG) ?? UIImage()).resizable().scaledToFit()
            ZStack(alignment: .bottomTrailing) {
                Color(uiColor: .secondarySystemGroupedBackground)
                if enlarged {
                    ScrollView([.horizontal, .vertical]) {
                        picture.frame(width: g.size.width * 1.65)
                    }.id(page.id)
                } else {
                    picture.padding(8).frame(width: g.size.width, height: g.size.height)
                        .shadow(color: .black.opacity(0.1), radius: 3)
                }
                Button { enlarged.toggle() } label: {
                    Image(systemName: enlarged ? "minus.magnifyingglass" : "plus.magnifyingglass")
                        .padding(10).background(.regularMaterial, in: Circle())
                }.padding(8).accessibilityLabel(enlarged ? "整页查看" : "查看细节")
            }.clipShape(RoundedRectangle(cornerRadius: 12))
        }.onChange(of: page.id) { _,_ in enlarged = false }
    }

    @MainActor private func enhancePage(_ page: SheetPage, screen: Bool? = nil) {
        let useScreen = screen ?? page.screen ?? false
        progress = "正在增强扫描件"
        Task {
            defer { progress = "" }
            let result = await Task.detached(priority: .userInitiated) { () -> Data? in
                guard let image = UIImage(data: page.jpeg)?.cgImage,
                      let clean = Document.render(image, detectPaper: page.detectPaper ?? false, screen: useScreen) else { return nil }
                return UIImage(cgImage: clean).jpegData(compressionQuality: 0.95)
            }.value
            guard let result, let i = pages.firstIndex(where: { $0.id == page.id }) else {
                message = "未能增强，已保留原图。"; return
            }
            // A new image ID lets the archive commit both files before retiring the old pair.
            pages[i].id = UUID()
            pages[i].screen = useScreen
            pages[i].enhanced = result
            pages[i].showOriginal = false
            changed()
        }
    }
    private func move(_ delta: Int) {
        pages.swapAt(selected, selected+delta)
        selected += delta
        changed()
    }
    @MainActor private func ingest(_ count: Int, detectPaper: Bool, screen: Bool = false, load: (Int) async -> Data?) async {
        var skipped = 0
        let first = pages.count
        for i in 0..<count {
            progress = "正在矫正、去皱和识别 \(i+1) / \(count)"
            guard let data = await load(i) else { skipped += 1; continue }
            let page = await Task.detached(priority: .userInitiated) {
                autoreleasepool { Processing.read(data, detectPaper: detectPaper, screen: screen) }
            }.value
            if let page { pages.append(page); changed() } else { skipped += 1 }
        }
        if pages.count > first { selected = first; editing = false; enlarged = false }
        progress = ""
        if skipped > 0 { message = "\(skipped) 张图片无法读取，已跳过。请检查页序并重新导入。" }
    }
    private func export(_ ext: String) {
        if ext != "pdf", let blank = missing.first {
            selected = blank
            editing = true
            message = "第 \(blank+1) 页没有文字，请补录、删除空页，或选择 PDF 保留图像。"
            return
        }
        var used = Set<String>()
        let name = Archive.uniqueName(title, used: &used)
        let snapshot = pages
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = dir.appendingPathComponent(name).appendingPathExtension(ext == "textpdf" ? "pdf" : ext)
        progress = "正在生成文件"
        Task {
            defer { progress = "" }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let lines = snapshot.map(\.text)
                    switch ext {
                    case "pdf": try Processing.pdf(snapshot, to: url)
                    case "textpdf": try Processing.textPDF(lines, to: url)
                    case "docx": try Word.make(lines).write(to: url)
                    default: try lines.joined(separator: "\n\n").write(to: url, atomically: true, encoding: .utf8)
                    }
                }.value
                output = Export(urls: [url])
            } catch { message = "导出失败：" + error.localizedDescription }
        }
    }
}
