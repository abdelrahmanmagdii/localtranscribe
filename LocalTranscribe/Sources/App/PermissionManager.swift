import AppKit
import AVFoundation
import CoreGraphics
import Foundation

enum CapturePermissionStatus: Equatable {
    case unknown
    case granted
    case needsRequest
    case denied

    var title: String {
        switch self {
        case .unknown:
            return "Unknown"
        case .granted:
            return "Granted"
        case .needsRequest:
            return "Needs approval"
        case .denied:
            return "Denied"
        }
    }
}

@MainActor
final class PermissionManager: ObservableObject {
    @Published var microphoneStatus: CapturePermissionStatus = .unknown
    @Published var screenAudioStatus: CapturePermissionStatus = .unknown

    func refresh() {
        microphoneStatus = status(for: AVCaptureDevice.authorizationStatus(for: .audio))
        screenAudioStatus = CGPreflightScreenCaptureAccess() ? .granted : .denied
    }

    func requestRequiredPermissionsIfNeeded() async {
        refresh()
        if microphoneStatus == .needsRequest {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        }
        if !CGPreflightScreenCaptureAccess() {
            _ = CGRequestScreenCaptureAccess()
        }
        refresh()
    }

    func requestMicrophoneAccess() async {
        _ = await AVCaptureDevice.requestAccess(for: .audio)
        refresh()
    }

    func requestScreenAudioAccess() {
        _ = CGRequestScreenCaptureAccess()
        refresh()
    }

    func openMicrophoneSettings() {
        openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    func openScreenRecordingSettings() {
        openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    }

    private func status(for authorizationStatus: AVAuthorizationStatus) -> CapturePermissionStatus {
        switch authorizationStatus {
        case .authorized:
            return .granted
        case .notDetermined:
            return .needsRequest
        case .denied, .restricted:
            return .denied
        @unknown default:
            return .unknown
        }
    }

    private func openSettings(_ string: String) {
        guard let url = URL(string: string) else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
