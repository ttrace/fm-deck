import SwiftUI
import DeckCore

@main
struct FMDeckMacApp: App {
    @State private var store = DeckWorkbenchStore()

    var body: some Scene {
        WindowGroup("FM Deck Playground") {
            ZStack {
                LinearGradient(
                    colors: [.blue.opacity(0.12), .mint.opacity(0.08)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                VStack(spacing: 20) {
                    deckComposer
                    deckStage
                }
                .padding(24)
                .frame(maxWidth: 920)
            }
        }
    }

    private var deckComposer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Deck Composer").font(.title3).bold()
            TextField("Deck Name (任意名)", text: $store.deckNameInput)
                .textFieldStyle(.roundedBorder)
            TextField("Prompt", text: $store.promptInput, axis: .vertical)
                .textFieldStyle(.roundedBorder)
            TextField("Notes", text: $store.notesInput, axis: .vertical)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Place Deck") { store.createDeck() }
                    .buttonStyle(.borderedProminent)
                Text("名前から deck ID を自動生成")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var deckStage: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(.quaternary, lineWidth: 1)
                )

            if let deck = store.activeDeck {
                VStack(alignment: .leading, spacing: 12) {
                    Text(deck.title)
                        .font(.title2)
                        .bold()
                    Group {
                        Text("Deck ID")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(deck.deckID)
                            .font(.system(.footnote, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    Divider()
                    Text(deck.prompt)
                        .font(.body)
                    if !deck.notes.isEmpty {
                        Text(deck.notes)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(20)
                .frame(width: 440, height: 280, alignment: .topLeading)
                .background(Color.white.opacity(0.72))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(0.08), radius: 20, x: 0, y: 8)
            } else {
                Text("中央ステージにデッキが表示されます")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(height: 420)
    }
}
