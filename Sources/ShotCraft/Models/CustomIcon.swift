import Foundation

enum CustomIconFormat: String, Codable, CaseIterable {
    case svg
    case png

    var displayName: String {
        rawValue.uppercased()
    }
}

struct CustomIconItem: Identifiable, Codable, Equatable, Hashable {
    let id: UUID
    var name: String
    let fileName: String
    let format: CustomIconFormat
    let createdAt: Date

    init(id: UUID = UUID(), name: String, fileName: String, format: CustomIconFormat, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.fileName = fileName
        self.format = format
        self.createdAt = createdAt
    }
}
