import MapKit

#if os(iOS)
@preconcurrency import AVFoundation
import SwiftUI
import UIKit

struct TicketCameraInput: UIViewControllerRepresentable {
    struct Photo: Sendable {
        let data: Data
        /// Guide in the upright full photo, measured from the top left.
        let guide: CGRect?
    }
    let onImage: (Photo) -> Void
    let onCancel: () -> Void

    static var available: Bool {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil
    }

    func makeUIViewController(context: Context) -> UIViewController {
        TicketCameraController(onImage: onImage, onCancel: onCancel)
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}

private final class TicketCameraController: UIViewController {
    private let camera = TicketCameraSession()
    private lazy var preview = AVCaptureVideoPreviewLayer(session: camera.session)
    private let guide = CAShapeLayer()
    private let instruction = UILabel()
    private let shutter = UIButton(type: .system)
    private let cancel = UIButton(type: .system)
    private let onImage: (TicketCameraInput.Photo) -> Void
    private let onCancel: () -> Void
    private var guideRect = CGRect.zero
    private var visible = false
    private var orientation: AVCaptureVideoOrientation {
        switch view.window?.windowScene?.interfaceOrientation {
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        case .portraitUpsideDown: return .portraitUpsideDown
        default: return .portrait
        }
    }
    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation { .portrait }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    init(onImage: @escaping (TicketCameraInput.Photo) -> Void, onCancel: @escaping () -> Void) {
        self.onImage = onImage
        self.onCancel = onCancel
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        preview.videoGravity = .resizeAspectFit
        view.layer.addSublayer(preview)
        guide.fillColor = UIColor.clear.cgColor
        guide.strokeColor = UIColor.white.cgColor
        guide.lineWidth = 2
        guide.shadowColor = UIColor.black.cgColor
        guide.shadowOpacity = 0.85
        guide.shadowRadius = 2
        guide.shadowOffset = .zero
        view.layer.addSublayer(guide)
        instruction.text = "将横放的车票对齐白框，四角留一点空隙"
        instruction.textColor = .white
        instruction.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        instruction.font = .preferredFont(forTextStyle: .subheadline)
        instruction.textAlignment = .center
        instruction.numberOfLines = 2
        view.addSubview(instruction)
        var style = UIButton.Configuration.filled()
        style.cornerStyle = .capsule
        style.baseBackgroundColor = .white
        style.baseForegroundColor = .black
        style.image = UIImage(systemName: "camera.fill")
        shutter.configuration = style
        shutter.accessibilityLabel = "拍摄纸票"
        shutter.accessibilityHint = "请将左上票号和下方身份行一起拍入"
        shutter.isEnabled = false
        shutter.addTarget(self, action: #selector(capture), for: .touchUpInside)
        view.addSubview(shutter)
        cancel.setTitle("取消", for: .normal)
        cancel.tintColor = .white
        cancel.addTarget(self, action: #selector(close), for: .touchUpInside)
        view.addSubview(cancel)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        visible = true
        Task {
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard visible else { return }
            guard granted else {
                instruction.text = "请在设置中允许使用相机，也可以从相册选票。"
                return
            }
            camera.start { [weak self] ready in
                guard let self, visible else { return }
                shutter.isEnabled = ready
                if !ready { instruction.text = "相机暂时无法打开，可返回后从相册选票。" }
                view.setNeedsLayout()
            }
        }
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        visible = false
        camera.stop()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let safe = view.bounds.inset(by: view.safeAreaInsets)
        let controlsHeight: CGFloat = safe.height < 490 ? 52 : 74
        let previewFrame = CGRect(x: safe.minX, y: safe.minY, width: safe.width,
                                  height: max(1, safe.height - controlsHeight))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview.frame = previewFrame
        if let connection = preview.connection, connection.isVideoOrientationSupported {
            connection.videoOrientation = orientation
        }
        let full = preview.layerRectConverted(fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1))
        let displayed = full.isEmpty ? preview.bounds : full.intersection(preview.bounds)
        let width = min(displayed.width * 0.92, displayed.height * 0.73 * 1.58)
        guideRect = CGRect(x: displayed.midX - width / 2, y: displayed.midY - width / 3.16,
                           width: width, height: width / 1.58)
        guide.frame = previewFrame
        guide.path = UIBezierPath(roundedRect: guideRect, cornerRadius: 7).cgPath
        CATransaction.commit()
        let labelWidth = min(safe.width - 12, 380)
        let labelY = min(previewFrame.minY + guideRect.maxY + 8, previewFrame.maxY - 38)
        instruction.frame = CGRect(x: safe.midX - labelWidth / 2, y: labelY, width: labelWidth, height: 38)
        let diameter = controlsHeight - 6
        shutter.frame = CGRect(x: safe.midX - diameter / 2, y: previewFrame.maxY + 3, width: diameter, height: diameter)
        cancel.frame = CGRect(x: safe.minX + 8, y: previewFrame.maxY, width: 66, height: controlsHeight)
    }

    @objc private func close() { visible = false; onCancel() }
    @objc private func capture() {
        shutter.isEnabled = false
        let full = preview.layerRectConverted(fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1))
        let hint: CGRect? = full.width > 0 && full.height > 0
            ? CGRect(x: (guideRect.minX - full.minX) / full.width, y: (guideRect.minY - full.minY) / full.height,
                     width: guideRect.width / full.width, height: guideRect.height / full.height) : nil
        camera.capture(orientation: orientation) { [weak self] data in
            guard let self, visible else { return }
            if let data { onImage(.init(data: data, guide: hint)) }
            else { instruction.text = "未能拍下照片，请再拍一次。"; shutter.isEnabled = true }
        }
    }
}

/// Configuration, capture and delegate state are serialized on queue.
private final class TicketCameraSession: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    typealias Reply = @MainActor @Sendable (Data?) -> Void
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "app.railwayatlas.ticket-camera")
    private let output = AVCapturePhotoOutput()
    private var completion: Reply?

    func start(_ ready: @escaping @MainActor @Sendable (Bool) -> Void) {
        queue.async { [self] in
            if session.inputs.isEmpty {
                guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                      let input = try? AVCaptureDeviceInput(device: device) else {
                    Task { @MainActor in ready(false) }; return
                }
                session.beginConfiguration()
                session.sessionPreset = .photo
                if session.canAddInput(input) { session.addInput(input) }
                if session.canAddOutput(output) { session.addOutput(output) }
                if output.connection(with: .video) != nil {
                    let dimensions = device.activeFormat.supportedMaxPhotoDimensions
                    let budget = dimensions.filter { Int($0.width) * Int($0.height) <= 16_000_000 }
                    if let size = (budget.last ?? dimensions.first) { output.maxPhotoDimensions = size }
                }
                session.commitConfiguration()
            }
            guard output.connection(with: .video) != nil else { Task { @MainActor in ready(false) }; return }
            session.startRunning()
            let running = session.isRunning
            Task { @MainActor in ready(running) }
        }
    }
    func stop() { queue.async { [self] in if session.isRunning { session.stopRunning() } } }
    func capture(orientation: AVCaptureVideoOrientation, completion: @escaping Reply) {
        queue.async { [self] in
            guard session.isRunning, let connection = output.connection(with: .video), self.completion == nil else {
                Task { @MainActor in completion(nil) }; return
            }
            if connection.isVideoOrientationSupported { connection.videoOrientation = orientation }
            self.completion = completion
            let settings = AVCapturePhotoSettings()
            settings.maxPhotoDimensions = output.maxPhotoDimensions
            output.capturePhoto(with: settings, delegate: self)
        }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        finish(error == nil ? photo.fileDataRepresentation() : nil)
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        if error != nil { finish(nil) }
    }
    private func finish(_ data: Data?) {
        queue.async { [self] in
            guard let reply = completion else { return }
            completion = nil
            Task { @MainActor in reply(data) }
        }
    }
}
#endif

final class RidePlaceAnnotation: MKPointAnnotation {}

extension MKMapView {
    @MainActor var hasLineFramingGesture: Bool {
        #if os(macOS)
        guard let event = NSApp.currentEvent, event.window === window else { return false }
        return [.leftMouseDragged, .scrollWheel, .magnify, .smartMagnify].contains(event.type)
        #else
        func manipulating(_ view: UIView) -> Bool {
            if (view.gestureRecognizers ?? []).contains(where: {
                ($0 is UIPanGestureRecognizer || $0 is UIPinchGestureRecognizer) &&
                    ($0.state == .began || $0.state == .changed)
            }) { return true }
            return view.subviews.contains(where: manipulating)
        }
        return manipulating(self)
        #endif
    }
    /// MapKit also sends region changes for playback. Only actual pan input detaches the camera.
    @MainActor var rideHasPanInput: Bool {
        #if os(macOS)
        guard let event = NSApp.currentEvent, event.window === window else { return false }
        return event.type == .leftMouseDragged ||
            (event.type == .scrollWheel && event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.control))
        #else
        func panning(_ view: UIView) -> Bool {
            if (view.gestureRecognizers ?? []).contains(where: {
                guard let pan = $0 as? UIPanGestureRecognizer else { return false }
                return (pan.state == .began || pan.state == .changed) && pan.numberOfTouches == 1
            }) { return true }
            return view.subviews.contains(where: panning)
        }
        return panning(self)
        #endif
    }
}
