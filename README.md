# FM Deck Suite (Swift Native)

Apple Intelligence Foundation Models の普及と開発支援を目的とした、Swiftネイティブ構成の初期プロジェクトです。

## Runtime Baseline
- Apple Intelligence 対応環境を前提
- Apple Silicon (`arm64`) 専用
- OS バージョン `26.0+`（macOS / iOS）

## What This Repository Provides
- Terminal コンソール (`fmdeck` CLI)
- 共有コアモジュール (`DeckCore`)
- Mac App 開発プレイグラウンド雛形 (`Apps/MacPlayground`)
- iOS App テスト探究雛形 (`Apps/iOSExplorer`)

## Feature Coverage (Initial)
- プロンプト + 自然文対話チャット: `fmdeck chat`
- `@Guide`, `@Generable` を含む構築デッキ: `Deck` モデル
- デッキをつなぐノードネットワーク: `DeckNetwork`
- AI制御コード + 引き継ぎ書出力: `TransferDocumentBuilder` / `fmdeck handoff`

## Quick Start

### 1) Build
```bash
swift build
```

### 1.1) Build macOS app bundle with Xcode toolchain
```bash
./scripts/launch_app_bundle.sh
open "./dist/FMDeck Playground.app"
```

### 2) Run CLI chat
```bash
swift run fmdeck chat --system "You are FM deck assistant" --save ./chat-log.json
```

### 3) Create decks
```bash
swift run fmdeck make-deck \
  --title "Guide Deck" \
  --prompt "ユーザー意図を抽出して構造化" \
  --notes "初期検証" \
  --guide "探索方針を明文化" \
  --format "markdown" \
  --out ./guide-deck.json

swift run fmdeck make-deck \
  --title "Generable Deck" \
  --prompt "実装ステップを出力" \
  --out ./generable-deck.json
```

### 4) Connect deck network
```bash
swift run fmdeck connect \
  --network ./network.json \
  --from-deck ./guide-deck.json \
  --to-deck ./generable-deck.json \
  --rule "guide output -> implementation plan"
```

### 5) Emit handoff for Codex / Claude Code
```bash
swift run fmdeck handoff \
  --project "FM Deck Suite" \
  --objective "Foundation Models exploration" \
  --deck ./guide-deck.json \
  --network ./network.json \
  --target "Codex" \
  --out ./handoff.md
```

## macOS / iOS App Setup
このリポジトリには SwiftUI のアプリ雛形コードを同梱しています。

1. Xcode で `File > New > Project...` から macOS App / iOS App を作成
2. 生成されたプロジェクトに `Apps/MacPlayground/FMDeckMacApp.swift` または `Apps/iOSExplorer/FMDeckiOSApp.swift` を取り込む
3. `Package Dependencies` でこのリポジトリのローカル `Package.swift` を追加
4. `import DeckCore` を有効化して実行

## Notes
- `DeckCore` は Swiftネイティブの再利用中心に設計
- Foundation Models 実呼び出し層は次フェーズで `AIController` 実装として追加可能
- 詳細は `docs/ARCHITECTURE.md`
