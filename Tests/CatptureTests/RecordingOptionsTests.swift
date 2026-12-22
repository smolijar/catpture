import AppKit
import AVFoundation
import CaptureCore
@testable import CaptureKit
import CoreImage
import ServiceManagement
import Testing
@testable import Catpture

private final class FakeLogin: LoginService {
    var status: SMAppService.Status = .notRegistered
    var fail = false
    func register() throws {
        if fail { throw CocoaError(.fileWriteNoPermission) }
        status = .enabled
    }
    func unregister() throws { status = .notRegistered }
}

@MainActor @Test func startupFollowsSystemAndAudioIsOptIn() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let login = FakeLogin()
    let prefs = Preferences(registerShortcut: false, defaults: defaults, loginService: login)
    #expect(!prefs.captureAudio && prefs.loginStatus == .notRegistered)
    prefs.captureAudio = true
    let restored = Preferences(registerShortcut: false, defaults: defaults, loginService: login)
    #expect(restored.captureAudio)
    login.fail = true
    prefs.setLaunchOnStartup(true)
    #expect(prefs.loginError != nil && prefs.loginStatus == .notRegistered)
    login.fail = false
    prefs.setLaunchOnStartup(true)
    #expect(prefs.loginError == nil && prefs.loginStatus == .enabled)
    prefs.setLaunchOnStartup(false)
    #expect(login.status == .notRegistered)
    login.status = .requiresApproval
    prefs.refreshLoginStatus()
    #expect(prefs.loginStatus == .requiresApproval)
}

/// Stereo PCM with a nonzero host timestamp, like ScreenCaptureKit. Never plays on the Mac.
private func audioSample(at time: CMTime) throws -> CMSampleBuffer {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
    let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800))
    pcm.frameLength = 4800
    let channels = try #require(pcm.floatChannelData)
    for i in 0..<4800 {
        let value = Float(0.1 * sin(2 * Double.pi * 440 * Double(i) / 48_000))
        channels[0][i] = value
        channels[1][i] = value
    }
    var sample: CMSampleBuffer?
    let status = CMAudioSampleBufferCreateWithPacketDescriptions(
        allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
        formatDescription: format.formatDescription, sampleCount: 4800, presentationTimeStamp: time,
        packetDescriptions: nil, sampleBufferOut: &sample)
    try #require(status == noErr)
    let buffer = try #require(sample)
    try buffer.setDataBuffer(fromAudioBufferList: pcm.audioBufferList)
    try buffer.setDataReadiness(.ready)
    return buffer
}

private func waitForInput(_ input: AVAssetWriterInput, writer: MovieWriter) async throws {
    for _ in 0..<1000 {
        if input.isReadyForMoreMediaData { return }
        if let error = writer.writer.error { throw error }
        try await Task.sleep(nanoseconds: 2_000_000)
    }
    throw CaptureError("Timed out waiting for encoder.")
}

func testRecording(at url: URL, image: CIImage) async throws -> MovieInfo {
    let pixels = Pixels(Int(image.extent.width), Int(image.extent.height))
    let writer = try MovieWriter(url: url, pixels: pixels, bitrate: 800_000, realtime: true, audio: true)
    let sound = try #require(writer.audioInput)
    let start = CMTime(value: 100_000, timescale: 1)
    for i in 0..<10 {
        let time = CMTime(value: Int64(i), timescale: 10)
        try await waitForInput(writer.input, writer: writer)
        try writer.append(image, at: time)
        try await waitForInput(sound, writer: writer)
        try writer.appendAudio(audioSample(at: start + time), since: start)
    }
    let _: URL = try await withCheckedThrowingContinuation { continuation in
        writer.finish(at: CMTime(value: 1, timescale: 1)) { continuation.resume(with: $0) }
    }
    return try await MovieInfo.read(url)
}

@MainActor @Test(arguments: [false, true])
func stillScreenHoldsUntilStopWithOrWithoutAudioSamples(hasSound: Bool) async throws {
    let source = try Files.temporaryMovie()
    defer { Files.removeTemporaryMovie(source) }
    let pixels = Pixels(320, 180)
    let writer = try MovieWriter(url: source, pixels: pixels, bitrate: 500_000, realtime: true, audio: true)
    try await waitForInput(writer.input, writer: writer)
    try writer.append(CIImage(color: .blue).cropped(to: CGRect(origin: .zero, size: pixels.size)), at: .zero)
    if hasSound {
        let sound = try #require(writer.audioInput)
        let start = CMTime(value: 500, timescale: 1)
        for i in 2..<32 {
            try await waitForInput(sound, writer: writer)
            try writer.appendAudio(audioSample(at: start + CMTime(value: Int64(i), timescale: 10)), since: start)
        }
    }
    let _: URL = try await withCheckedThrowingContinuation { continuation in
        writer.finish(at: CMTime(value: 4, timescale: 1)) { continuation.resume(with: $0) }
    }
    let info = try await MovieInfo.read(source)
    #expect(info.hasAudio == hasSound)
    #expect(abs(info.seconds - 4) < 0.02)
    if hasSound {
        let resized = source.deletingLastPathComponent().appendingPathComponent("resized.mp4")
        try await Exporter.encode(source: source, destination: resized, format: .mp4,
                                  output: pixels.fitting(width: 160), quality: .balanced) { _ in }
        #expect(abs(try await MovieInfo.read(resized).seconds - 4) < 0.02)
        let asset = AVURLAsset(url: resized)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try #require(tracks.first)
        // The track's timeRange includes the leading empty edit. Inspect the
        // actual audio segment to check alignment with the video timeline.
        let segments = try await track.load(.segments)
        let range = try #require(segments.first { !$0.isEmpty }).timeMapping.target
        #expect(abs(range.start.seconds - 0.2) < 0.06)
        #expect(abs(range.duration.seconds - 3) < 0.06)
    }
    let review = Review(source: source, info: info, format: .mp4)
    defer { review.discard() }
    review.changeAudio(true)
    #expect(review.includeAudio == hasSound && review.player.isMuted != hasSound && review.ready == source)
}

@MainActor @Test func soundSurvivesResizeAndCanBeRemovedBeforeCopyOrSave() async throws {
    let source = try Files.temporaryMovie()
    defer { Files.removeTemporaryMovie(source) }
    let clip = CIImage(color: .blue).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180))
    let info = try await testRecording(at: source, image: clip)
    try #require(info.hasAudio)
    #expect(abs(info.seconds - 1) < 0.04)
    let review = Review(source: source, info: info, format: .mp4)
    defer { review.discard() }
    #expect(review.ready == source && review.includeAudio)
    var copied: URL?
    review.onCopy = { copied = $0 }
    func prepare() async throws -> URL {
        review.saveOrPrepare()
        while review.progress != nil { try await Task.sleep(nanoseconds: 2_000_000) }
        #expect(review.error == nil)
        return try #require(review.ready)
    }
    review.changeAudio(false)
    #expect(review.player.isMuted && review.ready == nil)
    review.copy()
    #expect(copied == nil)
    let muted = try await prepare()
    #expect(try await MovieInfo.read(muted).hasAudio == false)
    #expect(try await AVURLAsset(url: muted).loadTracks(withMediaType: .audio).isEmpty)
    review.copy()
    #expect(copied == muted)
    review.changeAudio(true)
    #expect(!review.player.isMuted && review.ready == source)
    review.resize(info.pixels.fitting(width: 160))
    let resized = try await prepare()
    let resizedInfo = try await MovieInfo.read(resized)
    #expect(resizedInfo.hasAudio && resizedInfo.pixels.width == 160)
    let audioTracks = try await AVURLAsset(url: resized).loadTracks(withMediaType: .audio)
    let track = try #require(audioTracks.first)
    let range = try await track.load(.timeRange)
    #expect(abs(range.duration.seconds - 1) < 0.06)
    review.changeAudio(false)
    #expect(review.ready == nil && !FileManager.default.fileExists(atPath: resized.path))
    let smallMuted = try await prepare()
    #expect(try await MovieInfo.read(smallMuted).hasAudio == false)
    review.changeAudio(true)
    review.changeFormat(.gif)
    #expect(review.player.isMuted)
    let gif = try await prepare()
    #expect(try Data(contentsOf: gif).prefix(6) == Data("GIF89a".utf8))
    review.changeFormat(.mp4)
    #expect(!review.player.isMuted && review.ready == source)
}
