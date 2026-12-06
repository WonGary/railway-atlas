import MapKit

/// An accepted focus-mode assignment is not evidence of lens activity.
struct TicketFocusTrace {
    enum Outcome: Equatable { case waiting, scanning, settled, noFeedback, stillScanning }
    let initialLens: Float
    private var sawActivity = false
    init(initialLens: Float) { self.initialLens = initialLens }

    mutating func sample(adjusting: Bool, lens: Float, oneShotLocked: Bool,
                         expired: Bool = false) -> Outcome {
        if adjusting { sawActivity = true; return expired ? .stillScanning : .scanning }
        if sawActivity || (lens.isFinite && initialLens.isFinite && abs(lens - initialLens) > 0.002) {
            sawActivity = true
            return .settled
        }
        // A one-shot autofocus can finish at the original position without moving the lens.
        if oneShotLocked { return .settled }
        return expired ? .noFeedback : .waiting
    }
}

#if os(iOS)
@preconcurrency import AVFoundation
import SwiftUI
import UIKit

struct TicketCameraInput: UIViewControllerRepresentable {
    struct Photo: Sendable {
        let data: Data
        /// Guide in the upright full photo, measured from the top left.
        let guide: CGRect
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

private final class TicketCameraPreview: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var videoLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}

private enum TicketFocusFeedback: Sendable {
    case scanning, settled, noFeedback, stillScanning, unavailable
}

private final class TicketCameraController: UIViewController {
    private let camera = TicketCameraSession()
    private let previewView = TicketCameraPreview()
    private var preview: AVCaptureVideoPreviewLayer { previewView.videoLayer }
    private let guide = CAShapeLayer()
    private let focusMarker = CALayer()
    private let instruction = UILabel()
    private let framingHint = "将一张票完整放入白框，轻点文字对焦。只识别框内内容。"
    private let shutter = UIButton(type: .system)
    private let cancel = UIButton(type: .system)
    private let onImage: (TicketCameraInput.Photo) -> Void
    private let onCancel: () -> Void
    private var guideRect = CGRect.zero
    private var visible = false
    private var focusID = UUID()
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
        view.addSubview(previewView)
        preview.session = camera.session
        preview.videoGravity = .resizeAspect
        focusMarker.bounds = CGRect(x: 0, y: 0, width: 52, height: 52)
        focusMarker.borderColor = UIColor.systemYellow.cgColor
        focusMarker.borderWidth = 2
        focusMarker.cornerRadius = 4
        focusMarker.opacity = 0
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapToFocus(_:)))
        previewView.addGestureRecognizer(tap)
        guide.fillColor = UIColor.clear.cgColor
        guide.strokeColor = UIColor.white.cgColor
        guide.lineWidth = 2
        guide.shadowColor = UIColor.black.cgColor
        guide.shadowOpacity = 0.85
        guide.shadowRadius = 2
        guide.shadowOffset = .zero
        view.layer.addSublayer(guide)
        view.layer.addSublayer(focusMarker)
        instruction.text = framingHint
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
        shutter.accessibilityHint = "只识别白框内的内容，请把整张票放入框内。"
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
        focusID = UUID()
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
        previewView.frame = previewFrame
        if let connection = preview.connection, connection.isVideoOrientationSupported {
            connection.videoOrientation = orientation
        }
        let full = preview.layerRectConverted(fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1))
        let displayed = full.isEmpty ? preview.bounds : full.intersection(preview.bounds)
        let width = min(displayed.width * 0.92, displayed.height * 0.73 * 1.58)
        guideRect = CGRect(x: displayed.midX - width / 2, y: displayed.midY - width / 3.16,
                           width: width, height: width / 1.58)
        guide.frame = previewFrame
        guide.path = UIBezierPath(rect: guideRect).cgPath
        CATransaction.commit()
        let labelWidth = min(safe.width - 12, 380)
        let labelY = min(previewFrame.minY + guideRect.maxY + 8, previewFrame.maxY - 38)
        instruction.frame = CGRect(x: safe.midX - labelWidth / 2, y: labelY, width: labelWidth, height: 38)
        let diameter = controlsHeight - 6
        shutter.frame = CGRect(x: safe.midX - diameter / 2, y: previewFrame.maxY + 3, width: diameter, height: diameter)
        cancel.frame = CGRect(x: safe.minX + 8, y: previewFrame.maxY, width: 66, height: controlsHeight)
    }

    @objc private func tapToFocus(_ tap: UITapGestureRecognizer) {
        guard visible, shutter.isEnabled else { return }
        let location = tap.location(in: previewView)
        let image = preview.layerRectConverted(fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !image.isEmpty, image.contains(location) else {
            instruction.text = "请轻点取景画面里的票面文字。"
            return
        }
        let point = preview.captureDevicePointConverted(fromLayerPoint: location)
        let id = UUID()
        focusID = id
        let marker = previewView.convert(location, to: view)
        showFocus(at: marker, color: .systemYellow, message: "已收到点按，正在请求对焦。")
        camera.focus(at: point) { [weak self] feedback in
            guard let self, visible, shutter.isEnabled, focusID == id else { return }
            switch feedback {
            case .scanning:
                showFocus(at: marker, color: .systemYellow, message: "镜头正在调焦。")
            case .settled:
                showFocus(at: marker, color: .systemGreen, message: "调焦已结束，请看票面文字是否清楚。", dismiss: true)
            case .noFeedback:
                showFocus(at: marker, color: .systemOrange, message: "没有收到调焦反馈。请稍微拉远，再点一次票号。", dismiss: true)
            case .stillScanning:
                showFocus(at: marker, color: .systemOrange, message: "镜头仍在调焦。请稳住手机，或稍微拉远。", dismiss: true)
            case .unavailable:
                showFocus(at: marker, color: .systemOrange, message: "当前相机无法在所点位置对焦。", dismiss: true)
            }
        }
    }

    private func showFocus(at point: CGPoint, color: UIColor, message: String, dismiss: Bool = false) {
        instruction.text = message
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        focusMarker.position = point
        focusMarker.borderColor = color.cgColor
        focusMarker.opacity = 1
        CATransaction.commit()
        guard dismiss else { return }
        let id = focusID
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, focusID == id, visible, shutter.isEnabled else { return }
            focusMarker.opacity = 0
            instruction.text = framingHint
        }
    }

    @objc private func close() { visible = false; onCancel() }
    @objc private func capture() {
        let full = preview.layerRectConverted(fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1))
        let inset = guide.lineWidth / 2
        guard let connection = preview.connection, connection.isActive,
              let frame = TicketPhotoCrop.normalizedGuide(guideRect.insetBy(dx: inset, dy: inset), in: full) else {
            instruction.text = "取景框还没就绪，请稍后再拍。"
            view.setNeedsLayout()
            return
        }
        shutter.isEnabled = false
        camera.capture(orientation: connection.videoOrientation) { [weak self] data in
            guard let self, visible else { return }
            if let data { onImage(.init(data: data, guide: frame)) }
            else { instruction.text = "未能拍下照片，请再拍一次。"; shutter.isEnabled = true }
        }
    }
}

/// Configuration, capture and delegate state are serialized on queue.
private final class TicketCameraSession: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    typealias Reply = @MainActor @Sendable (Data?) -> Void
    typealias FocusReply = @MainActor @Sendable (TicketFocusFeedback) -> Void
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "app.railwayatlas.ticket-camera")
    private let output = AVCapturePhotoOutput()
    private var completion: Reply?
    // Only accessed on queue. A new tap or closing the camera invalidates old callbacks.
    private var activeFocusID: UUID?
    private var focusObservation: NSKeyValueObservation?
    private var focusTrace: TicketFocusTrace?
    private var announcedScan = false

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
    func stop() {
        queue.async { [self] in
            endFocus()
            if session.isRunning { session.stopRunning() }
        }
    }
    private func endFocus() {
        activeFocusID = nil
        focusObservation?.invalidate()
        focusObservation = nil
        focusTrace = nil
    }
    func focus(at point: CGPoint, completion: @escaping FocusReply) {
        queue.async { [self] in
            endFocus()
            guard session.isRunning, let device = (session.inputs.first as? AVCaptureDeviceInput)?.device,
                  device.isFocusPointOfInterestSupported, point.x.isFinite, point.y.isFinite,
                  let mode = [AVCaptureDevice.FocusMode.autoFocus, .continuousAutoFocus].first(where: device.isFocusModeSupported),
                  (try? device.lockForConfiguration()) != nil else {
                DispatchQueue.main.async { completion(.unavailable) }
                return
            }
            let id = UUID()
            activeFocusID = id
            let target = CGPoint(x: min(1, max(0, point.x)), y: min(1, max(0, point.y)))
            if device.isFocusModeSupported(.locked) {
                // Wait for the frame on which the old focus operation actually stopped.
                // Repeated taps at the same point must each start a new AF operation.
                device.setFocusModeLocked(lensPosition: AVCaptureDevice.currentLensPosition) { [weak self] _ in
                    guard let self else { return }
                    queue.async { [self] in
                        startScan(device, at: target, mode: mode, id: id, reply: completion)
                    }
                }
                device.unlockForConfiguration()
            } else {
                device.unlockForConfiguration()
                startScan(device, at: target, mode: mode, id: id, reply: completion)
            }
            queue.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, activeFocusID == id, focusObservation == nil else { return }
                // Some devices do not report the lock frame. Still request AF once.
                startScan(device, at: target, mode: mode, id: id, reply: completion)
            }
        }
    }

    private func startScan(_ device: AVCaptureDevice, at point: CGPoint, mode: AVCaptureDevice.FocusMode,
                           id: UUID, reply: @escaping FocusReply) {
        guard activeFocusID == id, focusObservation == nil else { return }
        guard session.isRunning, (try? device.lockForConfiguration()) != nil else {
            endFocus()
            DispatchQueue.main.async { reply(.unavailable) }
            return
        }
        let oneShot = mode == .autoFocus
        focusTrace = TicketFocusTrace(initialLens: device.lensPosition)
        announcedScan = false
        focusObservation = device.observe(\.isAdjustingFocus, options: [.new]) { [weak self] _, change in
            guard let self, let scanning = change.newValue else { return }
            queue.async { [self] in
                guard activeFocusID == id else { return }
                receiveFocusSample(device, adjusting: scanning, oneShot: oneShot, reply: reply)
            }
        }
        device.focusPointOfInterest = point
        device.focusMode = mode
        device.unlockForConfiguration()
        let deadline = DispatchTime.now() + 2.5
        pollScan(device, id: id, oneShot: oneShot, deadline: deadline, reply: reply)
    }

    private func receiveFocusSample(_ device: AVCaptureDevice, adjusting: Bool, oneShot: Bool,
                                    expired: Bool = false, reply: @escaping FocusReply) {
        guard let outcome = focusTrace?.sample(adjusting: adjusting, lens: device.lensPosition,
                oneShotLocked: oneShot && device.focusMode == .locked, expired: expired) else { return }
        let feedback: TicketFocusFeedback
        switch outcome {
        case .waiting: return
        case .scanning:
            guard !announcedScan else { return }
            announcedScan = true
            feedback = .scanning
        case .noFeedback: endFocus(); feedback = .noFeedback
        case .stillScanning: endFocus(); feedback = .stillScanning
        case .settled: endFocus(); feedback = .settled
        }
        DispatchQueue.main.async { reply(feedback) }
    }
    private func pollScan(_ device: AVCaptureDevice, id: UUID, oneShot: Bool,
                          deadline: DispatchTime, reply: @escaping FocusReply) {
        queue.asyncAfter(deadline: .now() + .milliseconds(100)) { [weak self] in
            guard let self, activeFocusID == id else { return }
            receiveFocusSample(device, adjusting: device.isAdjustingFocus, oneShot: oneShot,
                               expired: DispatchTime.now() >= deadline, reply: reply)
            if activeFocusID == id { pollScan(device, id: id, oneShot: oneShot, deadline: deadline, reply: reply) }
        }
    }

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
