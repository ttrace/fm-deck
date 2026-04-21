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

## Release Build, Sign, Notarize
Use the local release script:

```bash
chmod +x ./scripts/build_release_macos.sh
```

Ad-hoc signed local artifacts:

```bash
APP_VERSION=0.1.1 APP_BUILD_NUMBER=1 ./scripts/build_release_macos.sh
```

Developer ID signed + notarized artifacts:

```bash
APP_VERSION=0.1.1 \
APP_BUILD_NUMBER=1 \
SIGN_IDENTITY="Developer ID Application: <Your Name> (<TEAMID>)" \
NOTARY_KEYCHAIN_PROFILE="<your-notarytool-profile>" \
./scripts/build_release_macos.sh
```

Release notes for `0.1.1`:
- `docs/releases/0.1.1.md`
- `docs/sample/noun-collection-sample.json` (article sample asset)
