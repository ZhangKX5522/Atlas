import AppKit
import AVFoundation
import ScreenCaptureKit
import XCTest

/// Optional QA artifact. Restrict capture to the isolated test window and its attached sheets.
@available(macOS 15, *)
final class InteractionRecording: NSObject, SCRecordingOutputDelegate, @unchecked Sendable {
    private var stream: SCStream?
    private let finished = XCTestExpectation(description: "The test-window recording was written.")

    @MainActor
    func start(window: NSWindow, outputURL: URL) async throws {
        let content = try await SCShareableContent.currentProcess
        let target = try XCTUnwrap(content.windows.first { $0.windowID == window.windowNumber })
        let filter = SCContentFilter(desktopIndependentWindow: target)
        let config = SCStreamConfiguration()
        config.width = Int(window.frame.width) / 2 * 2
        config.height = Int(window.frame.height) / 2 * 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.ignoreShadowsSingleWindow = true
        config.includeChildWindows = true
        config.showsCursor = false
        let stream = SCStream(filter: filter, configuration: config, delegate: nil)
        let recording = SCRecordingOutputConfiguration()
        recording.outputURL = outputURL
        recording.outputFileType = .mp4
        let recorder = SCRecordingOutput(configuration: recording, delegate: self)
        try stream.addRecordingOutput(recorder)
        self.stream = stream
        try await stream.startCapture()
    }

    func stop() async throws {
        try await stream?.stopCapture()
        let result = await XCTWaiter.fulfillment(of: [finished], timeout: 8)
        XCTAssertEqual(result, .completed)
    }

    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        finished.fulfill()
    }

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        XCTFail(error.localizedDescription)
        finished.fulfill()
    }
}
