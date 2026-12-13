// 扫一扫 › 识别屏幕上的二维码 (qr.scanScreens, capability `qrScreen`).
//
// One still image per display (ScreenCaptureKit SCScreenshotManager, macOS 14+), with Luna's own windows
// left out so the scanner dialog never hides the code behind it; QR codes are decoded right here with
// Vision. Only the decoded strings go back to Electron: the screenshots stay in this process's memory
// and are dropped when the scan returns (never written to disk, never sent over the socket).
// The grant is the same Screen & System Audio Recording permission system-audio capture uses.

import CoreGraphics
import Foundation
import LunaAudioCore
import ScreenCaptureKit
import Vision

enum ScreenQR {
    /// SCScreenshotManager is macOS 14+; on 13 the helper does not advertise `qrScreen`.
    static var isSupported: Bool {
        if #available(macOS 14.0, *) { return true }
        return false
    }

    /// QR texts in one image, in reading order (top to bottom, then left to right).
    static func decode(_ image: CGImage) throws -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        // Vision's boundingBox is normalized with the origin at the bottom left.
        let sorted = (request.results ?? []).sorted { a, b in
            if abs(a.boundingBox.maxY - b.boundingBox.maxY) > 0.02 { return a.boundingBox.maxY > b.boundingBox.maxY }
            return a.boundingBox.minX < b.boundingBox.minX
        }
        return sorted.compactMap(\.payloadStringValue)
    }

    /// Scans every display once. Throws `screen_recording_permission` (after showing the system prompt
    /// the first time) when the grant is missing, `qr_scan_failed` otherwise.
    @available(macOS 14.0, *)
    static func scanScreens(excludePids: [Int32]) async throws -> [String] {
        guard SystemCapture.preflightPermission() else {
            SystemCapture.requestPermission()
            throw HelperError(code: "screen_recording_permission", message: "Screen Recording access is not granted")
        }
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw classify(error)
        }
        let own = getpid()
        let excluded = content.applications.filter { $0.processID == own || excludePids.contains($0.processID) }
        var found: [String] = []
        for display in content.displays {
            let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
            let config = SCStreamConfiguration()
            let scale = CGFloat(filter.pointPixelScale)
            config.width = max(1, Int(CGFloat(display.width) * scale))
            config.height = max(1, Int(CGFloat(display.height) * scale))
            config.showsCursor = false
            config.capturesAudio = false
            let image: CGImage
            do {
                image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            } catch {
                throw classify(error)
            }
            found += (try? decode(image)) ?? []
        }
        let payloads = ScreenQRPayloads.normalize(found)
        Log.info("screen QR: \(content.displays.count) display(s), \(payloads.count) code(s)")
        return payloads
    }

    private static func classify(_ error: Error) -> Error {
        if error is HelperError { return error }
        if SystemCapture.isPermissionError(error) || !SystemCapture.preflightPermission() {
            return HelperError(code: "screen_recording_permission", message: (error as NSError).localizedDescription)
        }
        return HelperError(code: "qr_scan_failed", message: (error as NSError).localizedDescription)
    }
}
