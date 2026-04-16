# Agent UI Spec

## Layout
- 画面は2ペイン構成にする。
- 左ペインは `Playmat` と呼ぶ。
- 右ペインは `Hand` と呼ぶ。

## Left Pane: Playmat
- カードの配置と接続を行うための領域。
- ノード（Input Card / Session Card / Output Card など）を配置する。
- カードは自由配置（ドラッグ移動）可能。
- ノード間をネットワークライン（Bezier）で接続する。
- 接続編集（追加・変更・削除）は左ペイン上で完結させる。
- マットはパンと拡大縮小に対応する。
- `Router Card` を配置し、JSONの `full` / `partial` ルーティングを切り替える。

## Right Pane: Hand
- 幅は固定で `450pt`。
- 情報表示専用ペインとする。
- Overlay Panel は通常 Hand にドック表示し、必要時に Playmat 上へフロートできる。

### Hand Top
- ノードエクスプローラーを表示する。
- 現在のノード一覧・選択状態・探索操作を提供する。

### Hand Bottom
- カードプロパティを表示する。
- 選択中ノードに紐づくカードのプロパティ編集を行う。

## Interaction Contract
- Playmat でノードを選択すると、Hand に選択ノード情報を反映する。
- Hand の Card Property 編集結果は、選択中ノードのカードへ即時反映する。
- フロートOverlay Panelはドラッグで自由移動できる。
- Playmat はホイール操作でも拡大縮小できる。
- ポインティング操作（ドラッグ/接続/ズーム）の追従は、監視フィードバックではなく座標変換で実装する。
- レスポンス低下を招く監視ベース処理は極力排し、必要最小限にとどめる。

## Terminology
- デッキはカードの集合体とする。
- プロジェクト内のカード群がデッキを構成する。
- 現時点のカード種別は `input` / `session` / `output` を扱う。
- Session Card は `Schema` と `Structure` を切り替え可能とする。
- Session から出るネットワークライン色:
  - `Schema`: 水色
  - `Structure`: 緑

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
