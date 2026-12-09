import SwiftUI
import UniformTypeIdentifiers

struct RelayBackupDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]

    var payload: RelayBackupPayload

    init(payload: RelayBackupPayload) {
        self.payload = payload
    }

    init(data: Data) throws {
        payload = try Self.makeDecoder().decode(RelayBackupPayload.self, from: data)
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self = try .init(data: data)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        .init(regularFileWithContents: try serializedData())
    }

    func serializedData() throws -> Data {
        try RelayBackupPayload.validate(version: payload.schemaVersion)
        return try Self.makeEncoder().encode(payload)
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
