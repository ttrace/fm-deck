# FM Deck Suite Architecture

## Target Platforms
- Terminal (CLI): quick experimentation and artifact generation
- macOS App: development playground for @Guide / @Generable deck authoring
- iOS App: testing and possibility exploration in mobile context

## Core Module
`DeckCore` is the shared Swift-native foundation.

- `Models.swift`
  - Chat messages
  - Deck entities (`Deck`, `@Guide`, `@Generable`)
  - Node network (`DeckNode`, `DeckEdge`, `DeckNetwork`)
- `Services.swift`
  - `DeckFactory`: create decks
  - `ChatSession`: prompt + natural language interaction history
  - `TransferDocumentBuilder`: generate handoff docs for Codex / Claude Code
  - `DeckStorage`: JSON persistence
- `AppSupport.swift`
  - `DeckWorkbenchStore`: shared observable app state for SwiftUI

## CLI Flow
1. Author deck JSON with `make-deck`
2. Connect deck outputs using `connect`
3. Emit handoff markdown via `handoff`
4. Optional `chat` for conversational prompt probes

## App Flow
- Both apps import `DeckCore` and use the same store shape.
- macOS focuses on productivity (playground).
- iOS focuses on compact test loops and exploratory use.
