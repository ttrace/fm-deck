import SwiftUI
import DeckCore

@main
struct FMDeckiOSApp: App {
    @State private var store = DeckWorkbenchStore()

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                VStack(spacing: 16) {
                    Text("FM Deck iOS Explorer")
                        .font(.title2)
                        .bold()

                    TextField("Prompt", text: $store.promptInput, axis: .vertical)
                        .textFieldStyle(.roundedBorder)

                    TextField("Notes", text: $store.notesInput, axis: .vertical)
                        .textFieldStyle(.roundedBorder)

                    Button("Add Deck") { store.createDeck() }
                        .buttonStyle(.borderedProminent)

                    List(store.decks) { deck in
                        VStack(alignment: .leading) {
                            Text(deck.title).font(.headline)
                            Text(deck.prompt).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding()
                .navigationTitle("Test & Explore")
            }
        }
    }
}
