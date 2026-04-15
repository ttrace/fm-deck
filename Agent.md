# Agent UI Spec

## Layout
- 画面は2ペイン構成にする。
- 左ペインは `Playmat` と呼ぶ。
- 右ペインは `Hand` と呼ぶ。

## Left Pane: Playmat
- デッキの配置と接続を行うための領域。
- ノード（Input Deck / FM Deck / Output Deck など）を配置する。
- ノード間をネットワークラインで接続する。
- 接続編集（追加・変更・削除）は左ペイン上で完結させる。

## Right Pane: Hand
- 幅は固定で `450pt`。
- 情報表示専用ペインとする。

### Hand Top
- ノードエクスプローラーを表示する。
- 現在のノード一覧・選択状態・探索操作を提供する。

### Hand Bottom
- デッキプロパティを表示する。
- 選択中ノードに紐づくデッキのプロパティ編集を行う。

## Interaction Contract
- Playmat でノードを選択すると、Hand に選択ノード情報を反映する。
- Hand の Deck Property 編集結果は、選択中ノードのデッキへ即時反映する。

## Document Format
- プロジェクトは JSON 書類として保存/読込する。
- 基本フォーマットは以下:
  - `schemaVersion`
  - `decks`
  - `selectedNode`
  - `fmNameDraft`
  - `fmPromptDraft`
  - `fmNotesDraft`
  - `outputViewerMode`
  - `outputRawJSON`

## File Menu
- File メニューに以下を提供する。
  - `New Project`
  - `Open Project...`
  - `Save Project`
  - `Save Project As...`
