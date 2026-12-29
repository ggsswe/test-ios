import SwiftUI
import AVFoundation

// Use the physical wide camera. The preview fits the entire photo aperture.
final class WideSession: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "qingpage.camera")
    private let output = AVCapturePhotoOutput()
    private var device: AVCaptureDevice?
    private var completion: ((Data?) -> Void)?
    private var captured: Data?
    @Published var ready = false
    @Published var failure = ""
    private var visible = false

    func start() {
        visible = true
        AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async {
                guard self.visible else { return }
                guard granted else { self.failure = "请在设置中允许清页使用相机"; return }
                self.queue.async { self.configure() }
            }
        }
    }
    private func configure() {
        guard let cam = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: cam) else { unavailable(); return }
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard session.canAddInput(input) else { session.commitConfiguration(); unavailable(); return }
        session.addInput(input)
        guard session.canAddOutput(output) else { session.commitConfiguration(); unavailable(); return }
        session.addOutput(output)
        output.maxPhotoQualityPrioritization = .quality
        if let size = cam.activeFormat.supportedMaxPhotoDimensions.filter({ Int($0.width)*Int($0.height) <= 13000000 }).last {
            output.maxPhotoDimensions = size
        }
        session.commitConfiguration()
        do {
            try cam.lockForConfiguration()
            defer { cam.unlockForConfiguration() }
            guard cam.minAvailableVideoZoomFactor <= 1, cam.maxAvailableVideoZoomFactor >= 1 else { unavailable(); return }
            cam.videoZoomFactor = 1
            if cam.isFocusModeSupported(.continuousAutoFocus) { cam.focusMode = .continuousAutoFocus }
            if cam.isExposureModeSupported(.continuousAutoExposure) { cam.exposureMode = .continuousAutoExposure }
        } catch { unavailable(); return }
        device = cam
        session.startRunning()
        guard session.isRunning else { unavailable(); return }
        DispatchQueue.main.async { self.ready = self.visible }
    }
    private func unavailable() {
        DispatchQueue.main.async { self.failure = "主摄无法启动，请返回选择系统扫描" }
    }
    func stop() {
        visible = false
        ready = false
        queue.async { self.session.stopRunning() }
    }
    func focus(at point: CGPoint) {
        queue.async {
            guard let cam = self.device, (try? cam.lockForConfiguration()) != nil else { return }
            defer { cam.unlockForConfiguration() }
            if cam.isFocusPointOfInterestSupported && cam.isFocusModeSupported(.continuousAutoFocus) {
                cam.focusPointOfInterest = point
                cam.focusMode = .continuousAutoFocus
            }
            if cam.isExposurePointOfInterestSupported && cam.isExposureModeSupported(.continuousAutoExposure) {
                cam.exposurePointOfInterest = point
                cam.exposureMode = .continuousAutoExposure
            }
        }
    }
    func shoot(_ callback: @escaping (Data?) -> Void) {
        queue.async {
            guard let connection = self.output.connection(with: .video), connection.isActive else {
                DispatchQueue.main.async { callback(nil) }; return
            }
            if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
            let settings = AVCapturePhotoSettings()
            settings.photoQualityPrioritization = .quality
            settings.maxPhotoDimensions = self.output.maxPhotoDimensions
            self.completion = callback
            self.captured = nil
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        queue.async { self.captured = data }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        queue.async {
            let callback = self.completion, data = self.captured
            self.completion = nil
            self.captured = nil
            DispatchQueue.main.async { if self.visible { callback?(error == nil ? data : nil) } }
        }
    }
}

private final class WideViewfinder: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    weak var camera: WideSession?
    @objc func focus(_ tap: UITapGestureRecognizer) {
        let p = preview.captureDevicePointConverted(fromLayerPoint: tap.location(in: self))
        if (0...1).contains(p.x) && (0...1).contains(p.y) { camera?.focus(at: p) }
    }
}

private struct Finder: UIViewRepresentable {
    let camera: WideSession
    func makeUIView(context: Context) -> WideViewfinder {
        let v = WideViewfinder()
        v.camera = camera
        v.preview.videoGravity = .resizeAspect
        v.preview.session = camera.session
        v.addGestureRecognizer(UITapGestureRecognizer(target: v, action: #selector(WideViewfinder.focus(_:))))
        return v
    }
    func updateUIView(_ view: WideViewfinder, context: Context) {
        if let connection = view.preview.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
    }
}

struct WideCamera: View {
    @StateObject private var camera = WideSession()
    @State private var busy = false
    @State private var screen = false
    let done: (Data?, Bool) -> Void

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Button("取消") { done(nil, false) }
                Spacer()
                Text("后置主摄  1×").font(.headline)
            }.padding(.horizontal)
            Finder(camera: camera).overlay {
                if !camera.ready && camera.failure.isEmpty { ProgressView().tint(.white) }
                if !camera.failure.isEmpty { Text(camera.failure).padding().background(.black.opacity(0.7)) }
            }
            Text(screen ? "黑白去网纹 · 尽量正对屏幕" : "请拍全四角，轻点文字对焦").font(.subheadline)
            Picker("处理模式", selection: $screen) {
                Text("文档高清").tag(false)
                Text("屏幕去纹").tag(true)
            }.pickerStyle(.segmented).padding(.horizontal, 36).disabled(busy)
            Button {
                busy = true
                camera.failure = ""
                camera.shoot { data in
                    busy = false
                    if let data { done(data, screen) }
                    else { camera.failure = "未能拍照，请重试" }
                }
            } label: {
                ZStack {
                    Circle().stroke(.white, lineWidth: 3).frame(width: 74, height: 74)
                    if busy { ProgressView().tint(.white) }
                    else { Circle().fill(.white).frame(width: 62, height: 62) }
                }
            }.disabled(!camera.ready || busy).accessibilityLabel("拍摄并增强").padding(.bottom, 8)
        }
        .background(Color.black.ignoresSafeArea()).foregroundStyle(.white).tint(.white)
        .environment(\.colorScheme, .dark)
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
    }
}
