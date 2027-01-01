import AVFoundation
import Accelerate

// Only the main thread starts and stops the engine. Each tap hands an owned
// buffer to the decoder, which serializes pushes and the final flush.
final class Capture {
    private let engine = AVAudioEngine()
    private let queue = DispatchQueue(label: "bloodflow.decoder", qos: .userInitiated)
    private var model: Model?
    private var stream: Stream?
    private var activeID: UUID?
    private var tapped = false
    private var observer: NSObjectProtocol?

    func warmUp() {
        queue.async { self.model = try? Model() }
    }

    func start(take: AudioTake, update: @escaping (CGFloat, String) -> Void, fail: @escaping (Error) -> Void) throws {
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              format.commonFormat == .pcmFormatFloat32, !format.isInterleaved else {
            throw Failure("Check the microphone in Sound settings")
        }
        let id = UUID()
        try queue.sync {
            activeID = id
            if model == nil { model = try Model() }
            stream = try Stream(model!, format: format, take: take)
        }
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            let n = buffer.frameLength
            guard n > 0, let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n),
                  let src = buffer.floatChannelData, let dst = copy.floatChannelData else { return }
            copy.frameLength = n
            for c in 0..<Int(format.channelCount) {
                dst[c].update(from: src[c], count: Int(n))
            }
            self?.queue.async { [weak self] in
                guard let self, self.activeID == id, let stream = self.stream else { return }
                var rms: Float = 0
                vDSP_rmsqv(copy.floatChannelData![0], 1, &rms, vDSP_Length(n))
                let amplitude = CGFloat(min(1, max(0, (20 * log10(max(rms, 0.00001)) + 60) / 50)))
                do {
                    let text = try stream.push(copy)
                    DispatchQueue.main.async { update(amplitude, text) }
                } catch {
                    self.stream = nil
                    DispatchQueue.main.async { fail(error) }
                }
            }
        }
        tapped = true
        try engine.start()
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
            object: engine, queue: .main) { _ in fail(Failure("Audio device changed. Try again.")) }
    }

    func stop(afterDrain: (() -> Void)? = nil, finish: ((Result<String, Error>) -> Void)? = nil) {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if tapped {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            tapped = false
        }
        queue.async {
            defer { self.stream = nil; self.activeID = nil }
            if let afterDrain {
                // Include queued tap buffers and the resampler tail, without finalizing ASR.
                _ = try? self.stream?.push(nil)
                DispatchQueue.main.async(execute: afterDrain)
            }
            guard let finish else { return }
            let result = Result {
                guard let stream = self.stream else { throw Failure("Recording interrupted") }
                return try stream.finish()
            }
            DispatchQueue.main.async { finish(result) }
        }
    }
}
