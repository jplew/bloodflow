import AVFoundation

struct Failure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Transcript {
    private var state = core_Transcript()
    private var storage = [UInt8]()
    var preview: String { String(decoding: storage.prefix(Int(state.visible)), as: UTF8.self) }
    var final: String {
        String(decoding: storage.prefix(Int(state.committed)), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    mutating func apply(_ json: String) throws {
        var text = json
        try text.withUTF8 { try apply($0) }
    }

    mutating func apply(_ bytes: UnsafeBufferPointer<UInt8>) throws {
        let needed = Int(state.committed) + bytes.count
        if storage.count < needed {
            let capacity = max(needed, max(512, storage.count * 2))
            storage.append(contentsOf: repeatElement(0, count: capacity - storage.count))
        }
        let capacity = storage.count
        guard bf_apply(&state, bytes.baseAddress, bytes.count, &storage, capacity) else {
            throw Failure("Invalid speech recognition event")
        }
    }
}

// All model and session calls run on one serial queue. No cloud fallback.
final class Model {
    let handle: OpaquePointer
    init(resources: URL? = Bundle.main.resourceURL) throws {
        guard let root = resources else { throw Failure("Missing resources") }
        func path(_ name: String) -> String { root.appendingPathComponent(name).path }
        var error = [CChar](repeating: 0, count: 512)
        guard let model = tinyasr_load_file(path("english.tzf"), path("silero_vad.onnx"), &error, 512) else {
            throw Failure(String(cString: error))
        }
        guard tinyasr_set_para_file(model, path("tinypar.tpar"), &error, 512) == 1 else {
            tinyasr_free(model)
            throw Failure(String(cString: error))
        }
        tinyasr_set_threads(model, 4)
        handle = model
    }
    deinit { tinyasr_free(handle) }
}

// Keep 16 kHz mono Int16 samples in RAM (1.92 MB per minute). Only Esc
// requests persistence. The decoder queue is the sole writer.
final class AudioTake {
    private(set) var pcm = Data()
    func append(_ samples: UnsafePointer<Float>, count: Int) {
        var chunk = [Int16](repeating: 0, count: count)
        for i in chunk.indices {
            chunk[i] = Int16(max(-1, min(1, samples[i])) * 32767)
        }
        chunk.withUnsafeBytes { pcm.append(contentsOf: $0) }
    }
}

final class Stream {
    private let take: AudioTake?
    private let model: Model
    private let session: OpaquePointer
    private let converter: AVAudioConverter
    private var transcript = Transcript()
    private let target = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!

    init(_ model: Model, format: AVAudioFormat, take: AudioTake? = nil) throws {
        self.take = take
        self.model = model
        guard let converter = AVAudioConverter(from: format, to: target) else {
            throw Failure("Unsupported microphone format")
        }
        self.converter = converter
        var error = [CChar](repeating: 0, count: 512)
        guard let session = tinyasr_session_new(model.handle, "en", nil, 4, 0, &error, 512) else {
            throw Failure(String(cString: error))
        }
        self.session = session
    }
    deinit { tinyasr_session_free(session) }

    private func accept(_ json: UnsafePointer<CChar>?) throws {
        guard let json else { throw Failure("Speech recognition failed") }
        if strcmp(json, "[]") == 0 { return }
        let bytes = UnsafeRawPointer(json).assumingMemoryBound(to: UInt8.self)
        try transcript.apply(UnsafeBufferPointer(start: bytes, count: strlen(json)))
    }

    func push(_ input: AVAudioPCMBuffer?) throws -> String {
        var available = input
        let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 2048)!
        while true {
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, state in
                if let next = available {
                    available = nil
                    state.pointee = .haveData
                    return next
                }
                state.pointee = input == nil ? .endOfStream : .noDataNow
                return nil
            }
            if let error { throw error }
            if status == .error { throw Failure("Audio conversion failed") }
            if output.frameLength > 0 {
                take?.append(output.floatChannelData![0], count: Int(output.frameLength))
                try accept(tinyasr_session_push(session, output.floatChannelData![0], Int(output.frameLength)))
            }
            if status != .haveData || output.frameLength == 0 { break }
        }
        return transcript.preview
    }

    static func recover(_ audio: Data, resources: URL? = Bundle.main.resourceURL) throws -> String {
        guard !audio.isEmpty, audio.count.isMultiple(of: 2) else { throw Failure("Missing recording") }
        let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
        let stream = try Stream(Model(resources: resources), format: format)
        var chunk = [Float](repeating: 0, count: 2048)
        try audio.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            for offset in stride(from: 0, to: samples.count, by: chunk.count) {
                let length = min(chunk.count, samples.count - offset)
                for i in 0..<length { chunk[i] = Float(samples[offset + i]) / 32767 }
                try stream.accept(tinyasr_session_push(stream.session, chunk, length))
            }
        }
        try stream.accept(tinyasr_session_finish(stream.session))
        guard !stream.transcript.final.isEmpty else { throw Failure("No speech detected") }
        return stream.transcript.final
    }

    func finish() throws -> String {
        _ = try push(nil)
        try accept(tinyasr_session_finish(session))
        return transcript.final
    }
}
