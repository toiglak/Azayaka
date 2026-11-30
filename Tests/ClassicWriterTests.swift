import AVFoundation

enum ClassicWriterTests {
    static func run() async throws {
        try await record(holdLastFrame: false)
        try await record(holdLastFrame: true)
    }

    private static func record(holdLastFrame: Bool) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        defer { try? FileManager.default.removeItem(at: url) }

        let writer = ClassicAssetWriterEngine(
            url: url, fileType: .mp4, codec: .h264, width: 320, height: 240, frameRate: 60, quality: 0.7,
            audioSettings: [AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVFormatIDKey: kAudioFormatMPEG4AAC,
                            AVEncoderBitRateKey: 192_000],
            recordMic: false, onFailure: { _ in }
        )
        try await writer.startWriter()

        var image: CVPixelBuffer?
        try expect(CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA, nil, &image) == kCVReturnSuccess)
        let pixelBuffer = try require(image)
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        memset(CVPixelBufferGetBaseAddress(pixelBuffer), 0, CVPixelBufferGetDataSize(pixelBuffer))
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        var format: CMVideoFormatDescription?
        try expect(CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixelBuffer, formatDescriptionOut: &format) == noErr)
        let videoFormat = try require(format)

        let audioFormat = try require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let silence = try require(AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: 800))
        silence.frameLength = 800
        for channel in 0..<2 {
            silence.floatChannelData?[channel].initialize(repeating: 0, count: 800)
        }
        let audioTemplate = try require(silence.makeSampleBuffer(at: .zero))

        let frameCount = holdLastFrame ? 240 : 780
        let end = CMTime(value: Int64(frameCount) * 10, timescale: 600)
        for frame in 0..<frameCount {
            let time = CMTime(value: Int64(frame) * 10, timescale: 600)
            var audioTiming = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: time, decodeTimeStamp: .invalid)
            var audio: CMSampleBuffer?
            try expect(CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: audioTemplate, sampleTimingEntryCount: 1,
                                                            sampleTimingArray: &audioTiming, sampleBufferOut: &audio) == noErr)
            let audioSample = try require(audio)
            if !holdLastFrame || frame < 60 {
                // A timing gap after ten seconds reproduced error -16341
                // with frame reordering enabled on the fragmented MP4.
                let gap = CMTime(value: frame >= 607 ? 100 : 0, timescale: 600)
                var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time + gap, decodeTimeStamp: .invalid)
                var video: CMSampleBuffer?
                try expect(CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixelBuffer, formatDescription: videoFormat,
                                                                    sampleTiming: &timing, sampleBufferOut: &video) == noErr)
                let videoSample = try require(video)
                writer.sampleQueue.sync {
                    writer.appendAudio(audioSample)
                    writer.appendVideo(videoSample)
                }
            } else {
                writer.sampleQueue.sync { writer.appendAudio(audioSample) }
            }
            try await Task.sleep(for: .milliseconds(3))
        }

        let stopTime = holdLastFrame ? end : end + CMTime(value: 100, timescale: 600)
        try await writer.finishWriter(at: stopTime)
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let video = try require(tracks.first)
        let videoRange = try await video.load(.timeRange)
        try expect(abs(CMTimeRangeGetEnd(videoRange).seconds - stopTime.seconds) < 0.15)
    }
}
