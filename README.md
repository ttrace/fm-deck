# FM Deck

FM Deck is a Swift-native playground for building and running card-based pipelines on top of Apple Intelligence Foundation Models.

![screenshot](docs/screenshot.png)

## Requirements
- Apple Silicon Mac
- macOS 26.0+
- Xcode 26+
- Swift 6.2+

## Project Structure
- `Sources/FMDeckMacApp`: main macOS card playground app
- `Sources/FMDeckCLI`: CLI prototype (`fmdeck`)
- `Sources/DeckCore`: shared core models/services
- `scripts/launch_app_bundle.sh`: build and launch macOS app bundle

## Build
```bash
swift build
```

## Run macOS App
```bash
./scripts/launch_app_bundle.sh
open "./dist/FMDeck Playground.app"
```

## Run CLI
```bash
swift run fmdeck
```

## Current Highlights
- Fixed and dynamic cards (Session / Router / Merge / Constant)
- Connection graph with typed ports (`message`, `schema`, `prompt`, object ports)
- Dynamic session execution with Foundation Models
- Merge card with auto-expanding object input ports
- JSON output viewer and deck I/O panel

## Notes
- This project targets Apple Intelligence-capable environments.
- See `docs/ARCHITECTURE.md` for additional architecture notes.
