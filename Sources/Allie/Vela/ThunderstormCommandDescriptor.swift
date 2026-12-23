import DroppyKit
import Foundation

struct ThunderstormCommandDescriptor: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let detail: String
    let symbolName: String
    let keywords: [String]
    let rankingBias: Double
}
