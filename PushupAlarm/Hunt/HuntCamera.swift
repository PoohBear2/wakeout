import AVFoundation
import SwiftUI
import UIKit

/// The back camera for the item hunt: a live picture, a shutter and a
/// torch. Photos exist only in memory, for as long as it takes to check
/// them; nothing is written to the photo library or to disk.
@MainActor
final class HuntCamera: NSObject, ObservableObject {
    @Published private(set) var session: AVCaptureSession?
    @Published private(set) var denied = false
    @Published private(set) var torchOn = false
    @Published private(set) var hasTorch = false

    struct Shot {
        let image: CGImage
        let orientation: CGImagePropertyOrientation
        /// Taken with the ultra-wide (0.5×) lens: things are half as big.
        var wide = false
    }

    /// A new one for every session: an output still held by a session that
    /// is shutting down cannot join the next.
    private var output: AVCapturePhotoOutput?
    private var device: AVCaptureDevice?
    /// The camera whose torch is used: the same one, if it has it.
    private var light: AVCaptureDevice?
    private var starting: Task<Void, Never>?
    private var horizon: HorizonLevelRotation?
    private var waiting: ((Shot?) -> Void)?

    func start() {
        guard session == nil, starting == nil else { return }
        #if DEBUG
        if DebugHuntPhotos.isOn { return }
        #endif
        starting = Task {
            defer { starting = nil }
            // The system prompt appears only if it was never answered; a
            // denial is respected and explained (see `CameraDeniedCard`).
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard !Task.isCancelled else { return }
            denied = !granted
            guard granted, let device = Self.camera() else { return }
            let output = AVCapturePhotoOutput()
            let built = await Task.detached(priority: .userInitiated) { Self.makeSession(device: device, output: output) }.value
            guard !Task.isCancelled, let built else { return }
            await Task.detached(priority: .userInitiated) { built.startRunning(); device.openUpWide() }.value
            guard !Task.isCancelled else {
                Task.detached { built.stopRunning() }
                return
            }
            self.output = output
            self.device = device
            light = device.hasTorch ? device : AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
            hasTorch = light?.hasTorch == true
            session = built
            // The photo comes out upright however the phone is held.
            horizon = HorizonLevelRotation(device: device, previewLayer: nil) { [weak output] angle in
                guard let connection = output?.connection(with: .video), connection.isVideoRotationAngleSupported(angle) else { return }
                connection.videoRotationAngle = angle
            }
        }
    }

    func stop() {
        starting?.cancel()
        starting = nil
        setTorch(false)
        horizon = nil
        finish(nil)
        if let session {
            Task.detached { session.stopRunning() }
        }
        session = nil
        output = nil
        device = nil
        light = nil
    }

    func setTorch(_ on: Bool) {
        guard let device = light, device.hasTorch, device.isTorchAvailable || !on else { torchOn = false; return }
        do {
            try device.lockForConfiguration()
            device.torchMode = on ? .on : .off
            device.unlockForConfiguration()
            torchOn = on
        } catch {
            torchOn = false
        }
    }

    /// Take one photo. Nil when the camera couldn't.
    func takePhoto(for item: HuntItem) async -> Shot? {
        #if DEBUG
        if DebugHuntPhotos.isOn { return DebugHuntPhotos.next(for: item) }
        #endif
        guard let output, session?.isRunning == true, waiting == nil, output.connection(with: .video)?.isActive == true else { return nil }
        return await withCheckedContinuation { continuation in
            waiting = { continuation.resume(returning: $0) }
            let settings = AVCapturePhotoSettings()
            settings.photoQualityPrioritization = .balanced
            output.capturePhoto(with: settings, delegate: self)
        }
    }

    private func finish(_ shot: Shot?) {
        let done = waiting
        waiting = nil
        var shot = shot
        shot?.wide = device?.deviceType == .builtInUltraWideCamera
        done?(shot)
    }

    /// The back camera that sees the most: the ultra-wide where there is one.
    private nonisolated static func camera() -> AVCaptureDevice? {
        AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
    }

    private nonisolated static func makeSession(device: AVCaptureDevice, output: AVCapturePhotoOutput) -> AVCaptureSession? {
        guard let input = try? AVCaptureDeviceInput(device: device) else { return nil }
        let session = AVCaptureSession()
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        guard session.canAddInput(input), session.canAddOutput(output) else { return nil }
        session.addInput(input)
        session.addOutput(output)
        return session
    }
}

extension HuntCamera: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        var shot: Shot?
        if error == nil, let image = photo.cgImageRepresentation() {
            let raw = photo.metadata[kCGImagePropertyOrientation as String] as? UInt32
            shot = Shot(image: image, orientation: raw.flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up)
        }
        Task { @MainActor [shot] in self.finish(shot) }
    }
}

#if DEBUG
/// The Simulator has no camera. The shutter can take its "photo" from a file:
///   -debugHuntPhoto <file or folder>   a folder holds <item>_1.jpg …
///   -debugHuntWrongFirst 1             the first photo is of something else
///   -debugHuntItem <item>              what the machine lands on
///   -debugHuntAuto 1                   pull, open the camera and shoot by itself
enum DebugHuntPhotos {
    static var path: String? { UserDefaults.standard.string(forKey: "debugHuntPhoto") }
    static var isOn: Bool { path != nil }
    private static var taken = 0
    /// Was the last photo handed over meant to be the right one?
    private(set) static var lastWasRight = false

    static func next(for item: HuntItem) -> HuntCamera.Shot? {
        guard let path else { return nil }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) else { return nil }
        var file = path
        if isFolder.boolValue {
            let wrong = UserDefaults.standard.bool(forKey: "debugHuntWrongFirst") && taken == 0
            file = path + "/" + (wrong ? "wall" : item.rawValue) + "_1.jpg"
        }
        taken += 1
        lastWasRight = !file.hasSuffix("wall_1.jpg")
        guard let image = UIImage(contentsOfFile: file)?.cgImage else { return nil }
        return HuntCamera.Shot(image: image, orientation: .up)
    }
}
#endif
