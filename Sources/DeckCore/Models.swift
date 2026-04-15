import Foundation

public struct ChatMessage: Codable, Sendable, Identifiable {
    public let id: UUID
    public let role: Role
    public let content: String
    public let createdAt: Date

    public enum Role: String, Codable, Sendable {
        case system
        case user
        case assistant
    }

    public init(
        id: UUID = UUID(),
        role: Role,
        content: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
    }
}

public struct DeckGuide: Codable, Sendable {
    public var id: String
    public var purpose: String

    public init(id: String = "@Guide", purpose: String) {
        self.id = id
        self.purpose = purpose
    }
}

public struct DeckGenerable: Codable, Sendable {
    public var id: String
    public var outputFormat: String

    public init(id: String = "@Generable", outputFormat: String) {
        self.id = id
        self.outputFormat = outputFormat
    }
}

public struct Deck: Codable, Sendable, Identifiable {
    public let id: UUID
    public var deckID: String
    public var title: String
    public var prompt: String
    public var notes: String
    public var guide: DeckGuide
    public var generable: DeckGenerable
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        deckID: String? = nil,
        title: String,
        prompt: String,
        notes: String,
        guide: DeckGuide,
        generable: DeckGenerable,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.deckID = deckID ?? Self.makeDeckID(title: title)
        self.title = title
        self.prompt = prompt
        self.notes = notes
        self.guide = guide
        self.generable = generable
        self.createdAt = createdAt
    }

    public static func makeDeckID(title: String) -> String {
        let base = title
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))

        let safeBase = base.isEmpty ? "deck" : base
        let suffix = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        return "\(safeBase)_\(suffix)"
    }
}

public struct DeckNode: Codable, Sendable, Identifiable {
    public let id: UUID
    public var deckID: UUID
    public var label: String

    public init(id: UUID = UUID(), deckID: UUID, label: String) {
        self.id = id
        self.deckID = deckID
        self.label = label
    }
}

public struct DeckEdge: Codable, Sendable, Identifiable {
    public let id: UUID
    public let fromNodeID: UUID
    public let toNodeID: UUID
    public let transitionRule: String

    public init(
        id: UUID = UUID(),
        fromNodeID: UUID,
        toNodeID: UUID,
        transitionRule: String
    ) {
        self.id = id
        self.fromNodeID = fromNodeID
        self.toNodeID = toNodeID
        self.transitionRule = transitionRule
    }
}

public struct DeckNetwork: Codable, Sendable {
    public var nodes: [DeckNode]
    public var edges: [DeckEdge]

    public init(nodes: [DeckNode] = [], edges: [DeckEdge] = []) {
        self.nodes = nodes
        self.edges = edges
    }

    public mutating func connect(from: DeckNode, to: DeckNode, rule: String) {
        nodes = upsert(nodes: nodes, node: from)
        nodes = upsert(nodes: nodes, node: to)
        edges.append(DeckEdge(fromNodeID: from.id, toNodeID: to.id, transitionRule: rule))
    }

    private func upsert(nodes: [DeckNode], node: DeckNode) -> [DeckNode] {
        guard !nodes.contains(where: { $0.id == node.id }) else { return nodes }
        return nodes + [node]
    }
}
