import Foundation

#if canImport(Observation)
import Observation

@Observable
public final class DeckWorkbenchStore {
    public var deckNameInput: String = ""
    public var promptInput: String = ""
    public var notesInput: String = ""
    public var decks: [Deck] = []

    private let factory = DeckFactory()

    public init() {}

    public var activeDeck: Deck? {
        decks.first
    }

    public func createDeck() {
        let name = deckNameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        guard !promptInput.isEmpty else { return }

        let deck = factory.makeDeck(
            title: name,
            prompt: promptInput,
            notes: notesInput,
            guidePurpose: "探索方針を定義",
            outputFormat: "markdown",
            deckKind: .schema
        )
        decks.insert(deck, at: 0)
        deckNameInput = ""
        promptInput = ""
        notesInput = ""
    }

    public func upsertActiveDeck(
        title: String,
        prompt: String,
        notes: String,
        kind: Deck.DeckKind
    ) {
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedTitle.isEmpty, !normalizedPrompt.isEmpty else { return }

        if decks.isEmpty {
            let deck = factory.makeDeck(
                title: normalizedTitle,
                prompt: normalizedPrompt,
                notes: notes,
                guidePurpose: "探索方針を定義",
                outputFormat: "markdown",
                deckKind: kind
            )
            decks = [deck]
            return
        }

        var deck = decks[0]
        let oldTitle = deck.title
        deck.title = normalizedTitle
        deck.prompt = normalizedPrompt
        deck.notes = notes
        deck.kind = kind
        if oldTitle != normalizedTitle {
            deck.deckID = Deck.makeDeckID(title: normalizedTitle)
        }
        decks[0] = deck
    }
}
#endif
