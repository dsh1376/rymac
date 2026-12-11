import SwiftUI
import UniformTypeIdentifiers
import RykenData
import RykenFiles
import RykenProtocol

extension UTType {
    /// Recording, XOR 0x55 JSON (`type: regular_data`).
    static let rykenRecording = UTType(exportedAs: "local.ryken.rdb", conformingTo: .data)
    /// PD protocol capture.
    static let rykenPD = UTType(exportedAs: "local.ryken.rpd", conformingTo: .data)
    /// UFCS protocol capture.
    static let rykenUFCS = UTType(exportedAs: "local.ryken.rud", conformingTo: .data)
    /// Raw tester dump: 4-byte records, interval from the file name. macOS
    /// already maps `.bin` to MacBinary, so files arrive with that type.
    static let rykenBin = UTType("com.apple.macbinary-archive") ?? .data
}

/// Any file the app opens or saves.
struct RykenDocument: FileDocument {
    enum Content {
        case recording(Recording)
        case protocolLog(ProtocolLog, framesRead: Int64, elapsedMs: Int64)
    }

    var content: Content

    static let readableContentTypes: [UTType] = [.rykenRecording, .rykenPD, .rykenUFCS, .rykenBin]
    static let writableContentTypes: [UTType] = [.rykenRecording, .commaSeparatedText, .rykenPD, .rykenUFCS]

    init(_ content: Content) { self.content = content }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        let name = configuration.file.filename ?? "RYKEN Data"
        let stem = (name as NSString).deletingPathExtension
        content = try Self.read(data, fileExtension: (name as NSString).pathExtension, stem: stem)
    }

    /// Reads by file extension: content types are not reliable for `.bin`.
    static func read(_ data: Data, fileExtension: String, stem: String) throws -> Content {
        do {
            switch fileExtension.lowercased() {
            case "rpd": return .protocolLog(try RykenFile.readProtocolLog(data, kind: .pd), framesRead: 0, elapsedMs: 0)
            case "rud": return .protocolLog(try RykenFile.readProtocolLog(data, kind: .ufcs), framesRead: 0, elapsedMs: 0)
            case "bin": return .recording(RykenFile.readBin(data, title: stem, intervalMs: RykenFile.binIntervalMs(stem: stem)))
            default: return .recording(try RykenFile.readRecording(data, fallbackTitle: stem))
            }
        } catch {
            throw DocumentError(message: error.description)
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let data: Data
        switch (content, configuration.contentType) {
        case (.recording(let rec), .commaSeparatedText):
            data = Data(RykenFile.csv(rec).utf8)
        case (.recording(let rec), _):
            data = RykenFile.write(rec)
        case (.protocolLog(let log, let frames, let elapsed), _):
            data = RykenFile.write(log, framesRead: frames, elapsedMs: elapsed)
        }
        return FileWrapper(regularFileWithContents: data)
    }

    /// Types offered when exporting this content.
    var exportTypes: [UTType] {
        switch content {
        case .recording: [.rykenRecording, .commaSeparatedText]
        case .protocolLog(let log, _, _): [log.kind == .pd ? .rykenPD : .rykenUFCS]
        }
    }

    var defaultFilename: String {
        switch content {
        case .recording(let rec): rec.title.isEmpty ? "RYKEN Data" : rec.title
        case .protocolLog(let log, _, _): log.kind == .pd ? "RYKEN PD Data" : "RYKEN UFCS Data"
        }
    }
}

struct DocumentError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}
