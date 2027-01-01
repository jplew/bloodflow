import AVFoundation

// Use the production streaming path, with the model loaded once per pack.
let args = CommandLine.arguments
let model = try Model(resources: URL(fileURLWithPath: args[1]))
for path in args.dropFirst(2) {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let format = file.processingFormat
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2048)!
    let start = ProcessInfo.processInfo.systemUptime
    let stream = try Stream(model, format: format)
    while file.framePosition < file.length {
        try file.read(into: buffer)
        if buffer.frameLength == 0 { break }
        _ = try stream.push(buffer)
    }
    let text = try stream.finish()
    let elapsed = ProcessInfo.processInfo.systemUptime - start
    let row: [String: Any] = ["seconds": Double(file.length) / format.sampleRate,
                              "elapsed": elapsed, "text": text]
    print(String(decoding: try JSONSerialization.data(withJSONObject: row), as: UTF8.self))
}
