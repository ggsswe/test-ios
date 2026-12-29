import SwiftUI
import PhotosUI
import VisionKit
import AVFoundation

@main
struct QingScanApp: App {
    var body: some Scene { WindowGroup { Workspace() } }
}

private struct Export: Identifiable {
    let id = UUID()
    let url: URL
}
private struct Share: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct Workspace: View {
    @State private var pages: [SheetPage] = []
    @State private var selected = 0
    @State private var editing = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var camera = false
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
                    if !pages.isEmpty { Button("清空", role: .destructive) { confirmClear = true } }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if typing { Button("完成") { typing = false } }
                    else if !pages.isEmpty {
                        Menu {
                            Button("Word · 可编辑文字", systemImage: "doc.text") { export("docx") }
                            Button("PDF · 扫描原图", systemImage: "doc.richtext") { export("pdf") }
                            Button("纯文本 · TXT", systemImage: "text.alignleft") { export("txt") }
                            Button("复制全部文字", systemImage: "doc.on.doc") {
                                UIPasteboard.general.string = pages.map(\.text).joined(separator: "\n\n")
                            }
                        } label: { Label("分享", systemImage: "square.and.arrow.up") }
                    }
                }
            }
            .confirmationDialog("清空后无法恢复，请先保存需要的文件。", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("清空全部页面", role: .destructive) {
                    typing = false
                    selected = 0
                    pages.removeAll()
                    editing = false
                }
            }
        }
        .tint(green)
        .disabled(!progress.isEmpty)
        .overlay {
            if !progress.isEmpty {
                ProgressView(progress).padding(28).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            }
        }
        .overlay { if phase != .active { Color(uiColor: .systemBackground).ignoresSafeArea() } }
        .fullScreenCover(isPresented: $camera) {
            Camera { scan, error in
                camera = false
                if let error { message = error.localizedDescription }
                if let scan {
                    Task { await ingest(scan.pageCount) { i in
                        autoreleasepool { scan.imageOfPage(at: i).jpegData(compressionQuality: 0.96) }
                    } }
                }
            }.ignoresSafeArea()
        }
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            Task { await ingest(items.count) { i in try? await items[i].loadTransferable(type: Data.self) } }
        }
        .sheet(item: $output) { item in
            Share(url: item.url).presentationDetents([.medium, .large])
        }
        .alert("清页", isPresented: Binding(get: { !message.isEmpty }, set: { if !$0 { message = "" } })) {
            Button("知道了") { message = "" }
        } message: { Text(message) }
    }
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
            Label("本机处理 · 退出前请导出保存", systemImage: "lock").font(.footnote).foregroundStyle(.secondary)
        }
    }
    private var actions: some View {
        HStack {
            PhotosPicker(selection: $photos, maxSelectionCount: 20, selectionBehavior: .ordered, matching: .images) {
                Label("相册", systemImage: "photo.on.rectangle").padding(.vertical, 8).frame(maxWidth: .infinity)
            }.buttonStyle(.bordered)
            Button {
                guard VNDocumentCameraViewController.isSupported else { message = "当前设备不支持扫描，请从相册导入。"; return }
                let status = AVCaptureDevice.authorizationStatus(for: .video)
                if status == .denied || status == .restricted { message = "请在系统设置中允许清页使用相机，或从相册导入。" }
                else { camera = true }
            } label: {
                Label(pages.isEmpty ? "开始扫描" : "继续扫描", systemImage: "viewfinder")
                    .padding(.vertical, 8).frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent)
        }.buttonBorderShape(.roundedRectangle(radius: 15))
    }
    @ViewBuilder private var editor: some View {
        if pages.indices.contains(selected) {
            let page = pages[selected]
            TextField("文件名称", text: $title).focused($typing).submitLabel(.done).font(.headline)
            Picker("查看方式", selection: $editing) {
                Text("原图").tag(false)
                Text("识别文字").tag(true)
            }.pickerStyle(.segmented)
            if editing {
                TextEditor(text: Binding(get: { pages.first { $0.id == page.id }?.text ?? "" }, set: { text in
                    if let i = pages.firstIndex(where: { $0.id == page.id }) { pages[i].text = text }
                })).id(page.id).focused($typing).padding(6).background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 12))
            } else {
                GeometryReader { g in
                    ScrollView {
                        Image(uiImage: UIImage(data: page.jpeg) ?? UIImage()).resizable().scaledToFit()
                            .frame(width: g.size.width).frame(minHeight: g.size.height)
                    }
                }
            }
            if !typing {
                if missing.contains(selected) {
                    Text(page.failed ? "识别失败，可手动输入或重新扫描" : "本页没有文字，可切换到识别文字补录").foregroundStyle(.orange).font(.footnote)
                }
                HStack {
                    Button("上一页", systemImage: "chevron.left") { selected -= 1 }.disabled(selected == 0)
                    Spacer()
                    Text("第 \(selected+1) / \(pages.count) 页").monospacedDigit()
                    Spacer()
                    Button("下一页", systemImage: "chevron.right") { selected += 1 }.disabled(selected+1 == pages.count)
                    Menu {
                        Button("前移一页") { move(-1) }.disabled(selected == 0)
                        Button("后移一页") { move(1) }.disabled(selected+1 == pages.count)
                        Button("删除本页", role: .destructive) {
                            let old = selected
                            selected = max(0, min(old, pages.count-2))
                            pages.remove(at: old)
                        }
                    } label: { Image(systemName: "ellipsis.circle").padding(8).accessibilityLabel("页面操作") }
                }.labelStyle(.iconOnly)
                Text("右上角分享并保存 · 退出后草稿可能丢失").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private func move(_ delta: Int) {
        pages.swapAt(selected, selected+delta)
        selected += delta
    }
    @MainActor private func ingest(_ count: Int, load: (Int) async -> Data?) async {
        var skipped = 0
        let first = pages.count
        for i in 0..<count {
            progress = "正在识别 \(i+1) / \(count)"
            guard let data = await load(i) else { skipped += 1; continue }
            let page = await Task.detached(priority: .userInitiated) {
                autoreleasepool { Processing.read(data) }
            }.value
            if let page { pages.append(page) } else { skipped += 1 }
        }
        if pages.count > first { selected = first; editing = false }
        progress = ""
        if skipped > 0 { message = "\(skipped) 张图片无法读取，已跳过。请检查页序并重新导入。" }
    }
    private func export(_ ext: String) {
        if ext != "pdf", let blank = missing.first {
            selected = blank
            editing = true
            message = "第 \(blank+1) 页没有文字，请补录、删除空页，或选择 PDF 保留原图。"
            return
        }
        let name = title.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        let snapshot = pages
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = dir.appendingPathComponent(name.isEmpty ? "扫描件" : String(name.prefix(48))).appendingPathExtension(ext)
        progress = "正在生成文件"
        Task {
            defer { progress = "" }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let lines = snapshot.map(\.text)
                    switch ext {
                    case "pdf": try Processing.pdf(snapshot, to: url)
                    case "docx": try Word.make(lines).write(to: url)
                    default: try lines.joined(separator: "\n\n").write(to: url, atomically: true, encoding: .utf8)
                    }
                }.value
                output = Export(url: url)
            } catch { message = "导出失败：" + error.localizedDescription }
        }
    }
}
