import AppKit
import AVFoundation

func transcribe(_ path: String) throws {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let format = file.processingFormat
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2048)!
    let model = try Model()
    let started = ProcessInfo.processInfo.systemUptime
    let stream = try Stream(model, format: format)
    var previous = ""
    while file.framePosition < file.length {
        try file.read(into: buffer)
        if buffer.frameLength == 0 { break }
        let text = try stream.push(buffer)
        if text != previous {
            print(String(format: "%.2f s  %@", Double(file.framePosition) / format.sampleRate, text))
            previous = text
        }
    }
    let final = try stream.finish()
    print("Final: \(final)")
    print(String(format: "%.2f s audio in %.3f s (excluding model load)",
                 Double(file.length) / format.sampleRate, ProcessInfo.processInfo.systemUptime - started))
}

if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--transcribe" {
    do { try transcribe(CommandLine.arguments[2]) }
    catch { print(error.localizedDescription); exit(1) }
    exit(0)
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.run()
