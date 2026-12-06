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
    let saved: Int
    let processed: Int
    let onImage: (Photo) async throws -> (saved: Int, processed: Int)
    let onDone: () -> Void
    let onCancel: () -> Void

    static var available: Bool {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil
    }

    func makeUIViewController(context: Context) -> UIViewController {
        TicketCameraController(saved: saved, processed: processed, onImage: onImage, onDone: onDone, onCancel: onCancel)
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {
        (controller as? TicketCameraController)?.updateCounts(saved, processed)
    }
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
    private let framingHint = "一张票放入白框，按一次拍一张。可轻点文字对焦。"
    private let shutter = UIButton(type: .system)
    private let cancel = UIButton(type: .system)
    private let done = UIButton(type: .system)
    private let macro = UIButton(type: .system)
    private let counter = UILabel()
    private var saved: Int
    private var processed: Int
    private var manualMacro = false
    private var saving = false
    private let onImage: (TicketCameraInput.Photo) async throws -> (saved: Int, processed: Int)
    private let onDone: () -> Void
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

    init(saved: Int, processed: Int, onImage: @escaping (TicketCameraInput.Photo) async throws -> (saved: Int, processed: Int),
         onDone: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.saved = saved
        self.processed = processed
        self.onImage = onImage
        self.onDone = onDone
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
        cancel.setTitle("返回", for: .normal)
        cancel.tintColor = .white
        cancel.addTarget(self, action: #selector(close), for: .touchUpInside)
        view.addSubview(cancel)
        done.setTitle("完成", for: .normal)
        done.tintColor = .white
        done.addTarget(self, action: #selector(finishBatch), for: .touchUpInside)
        view.addSubview(done)
        counter.textColor = .white
        counter.font = .preferredFont(forTextStyle: .subheadline)
        counter.adjustsFontSizeToFitWidth = true
        counter.minimumScaleFactor = 0.7
        counter.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        counter.accessibilityIdentifier = "ticket-camera-count"
        view.addSubview(counter)
        macro.tintColor = .white
        macro.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        macro.layer.cornerRadius = 10
        macro.setTitle("微距：自动", for: .normal)
        macro.accessibilityHint = "切换自动镜头和超广角近摄"
        macro.isHidden = true
        macro.addTarget(self, action: #selector(toggleMacro), for: .touchUpInside)
        view.addSubview(macro)
        updateCounts(saved, processed)
    }

    func updateCounts(_ n: Int, _ completed: Int) {
        saved = n; processed = completed
        counter.text = " 已拍 \(n) 张 · 已处理 \(completed) 张 "
        done.isEnabled = n > 0 && !saving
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
            camera.start { [weak self] ready, supportsMacro in
                guard let self, visible else { return }
                shutter.isEnabled = ready
                macro.isHidden = !supportsMacro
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
        done.frame = CGRect(x: safe.maxX - 82, y: previewFrame.maxY, width: 74, height: controlsHeight)
        counter.frame = CGRect(x: safe.minX + 8, y: safe.minY + 4, width: max(1, safe.width - 126), height: 36)
        macro.frame = CGRect(x: safe.maxX - 105, y: safe.minY + 2, width: 97, height: 40)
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
                showFocus(at: marker, color: .white, message: "请看车次小字，清楚就可以拍。", dismiss: true)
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

    @objc private func close() { guard !saving else { return }; visible = false; onCancel() }
    @objc private func finishBatch() { guard saved > 0, !saving else { return }; visible = false; onDone() }
    @objc private func toggleMacro() {
        guard !saving else { return }
        let next = !manualMacro
        macro.isEnabled = false
        camera.setMacro(next) { [weak self] ok in
            guard let self, visible else { return }
            macro.isEnabled = true
            if ok { manualMacro = next; macro.setTitle(next ? "微距：开启" : "微距：自动", for: .normal) }
            else { instruction.text = "这台相机暂时无法切换微距。" }
        }
    }
    @objc private func capture() {
        let full = preview.layerRectConverted(fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1))
        let inset = guide.lineWidth / 2
        guard let connection = preview.connection, connection.isActive,
              let frame = TicketPhotoCrop.normalizedGuide(guideRect.insetBy(dx: inset, dy: inset), in: full) else {
            instruction.text = "取景框还没就绪，请稍后再拍。"
            view.setNeedsLayout()
            return
        }
        guard !saving, shutter.isEnabled else { return }
        saving = true
        shutter.isEnabled = false; cancel.isEnabled = false; done.isEnabled = false; macro.isEnabled = false
        camera.capture(orientation: connection.videoOrientation) { [weak self] data in
            guard let self, visible else { return }
            Task { @MainActor in
                defer {
                    saving = false; shutter.isEnabled = true; cancel.isEnabled = true; macro.isEnabled = true
                    updateCounts(saved, processed)
                }
                guard let data else { instruction.text = "这张没拍下来，请再拍一次。"; return }
                do {
                    let counts = try await onImage(.init(data: data, guide: frame))
                    updateCounts(counts.saved, counts.processed)
                    focusID = UUID(); focusMarker.opacity = 0
                    instruction.text = "这张已暂存，可以拍下一张。"
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } catch { instruction.text = "这张未暂存：\(error.localizedDescription)" }
            }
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
    private var captureID: Int64?
    private var subjectObserver: NSObjectProtocol?
    private var normalZoom: CGFloat = 1
    private var macroZoom: CGFloat?
    // Only accessed on queue. A new tap or closing the camera invalidates old callbacks.
    private var activeFocusID: UUID?
    private var focusObservation: NSKeyValueObservation?
    private var focusTrace: TicketFocusTrace?
    private var announcedScan = false

    private static func autoCamera() -> AVCaptureDevice? {
        for type: AVCaptureDevice.DeviceType in [.builtInTripleCamera, .builtInDualWideCamera] {
            if let d = AVCaptureDevice.default(type, for: .video, position: .back),
               d.constituentDevices.contains(where: { $0.deviceType == .builtInUltraWideCamera &&
                   ($0.isFocusModeSupported(.continuousAutoFocus) || $0.isFocusModeSupported(.autoFocus)) }),
               d.primaryConstituentDeviceSwitchingBehavior != .unsupported { return d }
        }
        return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    }
    private func tracking(_ d: AVCaptureDevice, at point: CGPoint) {
        if d.isFocusPointOfInterestSupported { d.focusPointOfInterest = point }
        if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
        if d.isExposurePointOfInterestSupported { d.exposurePointOfInterest = point }
        if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
        if d.isSmoothAutoFocusSupported { d.isSmoothAutoFocusEnabled = true }
        d.isSubjectAreaChangeMonitoringEnabled = true
    }
    private func configureLens(_ d: AVCaptureDevice) {
        guard (try? d.lockForConfiguration()) != nil else { return }
        defer { d.unlockForConfiguration() }
        if d.isVirtualDevice, d.primaryConstituentDeviceSwitchingBehavior != .unsupported,
           let first = d.virtualDeviceSwitchOverVideoZoomFactors.first {
            // Virtual zoom starts at the widest lens; 1× in the camera UI is the wide-camera threshold.
            normalZoom = min(d.maxAvailableVideoZoomFactor, max(d.minAvailableVideoZoomFactor, CGFloat(first.doubleValue)))
            if normalZoom > d.minAvailableVideoZoomFactor {
                macroZoom = d.minAvailableVideoZoomFactor
                d.setPrimaryConstituentDeviceSwitchingBehavior(.auto, restrictedSwitchingBehaviorConditions: [])
                d.videoZoomFactor = normalZoom
            }
        }
        tracking(d, at: CGPoint(x: 0.5, y: 0.5))
        if let subjectObserver { NotificationCenter.default.removeObserver(subjectObserver) }
        subjectObserver = NotificationCenter.default.addObserver(forName: AVCaptureDevice.subjectAreaDidChangeNotification,
            object: d, queue: nil) { [weak self] _ in
                guard let self else { return }
                queue.async { [self] in
                    guard session.isRunning, activeFocusID == nil, (try? d.lockForConfiguration()) != nil else { return }
                    tracking(d, at: CGPoint(x: 0.5, y: 0.5)); d.unlockForConfiguration()
                }
            }
    }
    func setMacro(_ enabled: Bool, reply: @escaping @MainActor @Sendable (Bool) -> Void) {
        queue.async { [self] in
            guard let d = (session.inputs.first as? AVCaptureDeviceInput)?.device, let macroZoom, session.isRunning,
                  (try? d.lockForConfiguration()) != nil else { Task { @MainActor in reply(false) }; return }
            endFocus()
            d.ramp(toVideoZoomFactor: enabled ? macroZoom : normalZoom, withRate: 8)
            tracking(d, at: CGPoint(x: 0.5, y: 0.5))
            d.unlockForConfiguration()
            Task { @MainActor in reply(true) }
        }
    }
    func start(_ ready: @escaping @MainActor @Sendable (Bool, Bool) -> Void) {
        queue.async { [self] in
            if session.inputs.isEmpty {
                guard let device = Self.autoCamera(),
                      let input = try? AVCaptureDeviceInput(device: device) else {
                    Task { @MainActor in ready(false, false) }; return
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
            guard output.connection(with: .video) != nil, let d = (session.inputs.first as? AVCaptureDeviceInput)?.device
            else { Task { @MainActor in ready(false, false) }; return }
            configureLens(d)
            session.startRunning()
            let running = session.isRunning
            let supportsMacro = macroZoom != nil
            Task { @MainActor in ready(running, supportsMacro) }
        }
    }
    func stop() {
        queue.async { [self] in
            endFocus()
            if let subjectObserver { NotificationCenter.default.removeObserver(subjectObserver); self.subjectObserver = nil }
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
                  let mode = [AVCaptureDevice.FocusMode.continuousAutoFocus, .autoFocus].first(where: device.isFocusModeSupported) else {
                DispatchQueue.main.async { completion(.unavailable) }
                return
            }
            let id = UUID()
            activeFocusID = id
            let target = CGPoint(x: min(1, max(0, point.x)), y: min(1, max(0, point.y)))
            startScan(device, at: target, mode: mode, id: id, reply: completion)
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
        if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = point }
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
            captureID = settings.uniqueID
            settings.maxPhotoDimensions = output.maxPhotoDimensions
            output.capturePhoto(with: settings, delegate: self)
        }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        finish(error == nil ? photo.fileDataRepresentation() : nil, id: photo.resolvedSettings.uniqueID)
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        if error != nil { finish(nil, id: resolvedSettings.uniqueID) }
    }
    private func finish(_ data: Data?, id: Int64) {
        queue.async { [self] in
            guard captureID == id, let reply = completion else { return }
            captureID = nil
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
