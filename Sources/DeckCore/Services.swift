import Foundation

public struct ChatSession: Sendable {
    public private(set) var messages: [ChatMessage]

    public init(systemPrompt: String) {
        self.messages = [ChatMessage(role: .system, content: systemPrompt)]
    }

    public mutating func appendUser(_ content: String) {
        messages.append(ChatMessage(role: .user, content: content))
    }

    public mutating func appendAssistant(_ content: String) {
        messages.append(ChatMessage(role: .assistant, content: content))
    }
}

public struct DeckFactory: Sendable {
    public init() {}

    public func makeDeck(
        title: String,
        prompt: String,
        notes: String,
        guidePurpose: String,
        outputFormat: String,
        deckKind: Deck.DeckKind = .schema
    ) -> Deck {
        Deck(
            kind: deckKind,
            title: title,
            prompt: prompt,
            notes: notes,
            guide: DeckGuide(purpose: guidePurpose),
            generable: DeckGenerable(outputFormat: outputFormat)
        )
    }
}

public struct TransferDocumentBuilder: Sendable {
    public init() {}

    public func build(
        projectName: String,
        objective: String,
        deck: Deck,
        network: DeckNetwork,
        targetLLM: String
    ) -> String {
        let edgeLines = network.edges.compactMap { edge -> String? in
            guard let from = network.nodes.first(where: { $0.id == edge.fromNodeID }),
                  let to = network.nodes.first(where: { $0.id == edge.toNodeID }) else {
                return nil
            }
            return "- \(from.label) -> \(to.label) (\(edge.transitionRule))"
        }

        return """
        # Handoff: \(projectName)

        ## Objective
        \(objective)

        ## Active Deck
        - Title: \(deck.title)
        - Deck ID: \(deck.deckID)
        - Kind: \(deck.kind.rawValue)
        - Prompt: \(deck.prompt)
        - Notes: \(deck.notes)
        - Guide: \(deck.guide.id) -> \(deck.guide.purpose)
        - Generable: \(deck.generable.id) -> \(deck.generable.outputFormat)

        ## Deck Network
        \(edgeLines.isEmpty ? "- (No edges yet)" : edgeLines.joined(separator: "\n"))

        ## AI Control Hints
        - Keep the response deterministic when constraints are explicit.
        - Clearly separate assumptions from confirmed facts.
        - Emit machine-readable artifacts when possible.

        ## Next Agent Target
        \(targetLLM)

        ## Recommended Next Step
        1. Validate the prompt against at least one exploratory scenario.
        2. Materialize output into the next deck node.
        3. Record deltas in this handoff document.
        """
    }
}

public struct DeckStorage: Sendable {
    public init() {}

    public func save<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)
        try data.write(to: url, options: .atomic)
    }

    public func load<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }
}
