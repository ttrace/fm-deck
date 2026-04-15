import Testing
@testable import DeckCore

@Test func deckFactoryCreatesDeck() {
    let factory = DeckFactory()
    let deck = factory.makeDeck(
        title: "T",
        prompt: "P",
        notes: "N",
        guidePurpose: "G",
        outputFormat: "json"
    )

    #expect(deck.title == "T")
    #expect(deck.deckID.hasPrefix("t_"))
    #expect(deck.guide.id == "@Guide")
    #expect(deck.generable.id == "@Generable")
}

@Test func transferDocumentContainsTarget() {
    let factory = DeckFactory()
    let deck = factory.makeDeck(
        title: "Prompt Deck",
        prompt: "Hello",
        notes: "Note",
        guidePurpose: "Direction",
        outputFormat: "markdown"
    )

    let text = TransferDocumentBuilder().build(
        projectName: "FM Deck",
        objective: "Explore",
        deck: deck,
        network: DeckNetwork(),
        targetLLM: "Codex"
    )

    #expect(text.contains("Next Agent Target"))
    #expect(text.contains("Codex"))
    #expect(text.contains("Deck ID"))
}
