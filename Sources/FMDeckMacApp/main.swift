import SwiftUI
import DeckCore

@main
struct FMDeckMacAppEntry: App {
    @State private var store = DeckWorkbenchStore()
    @State private var selectedNode: NodeKind = .fm

    @State private var fmNameDraft: String = "FM Deck"
    @State private var fmPromptDraft: String = ""
    @State private var fmNotesDraft: String = ""

    var body: some Scene {
        WindowGroup("FM Deck Playground") {
            HStack(spacing: 14) {
                playmatPane
                handPane
            }
            .padding(16)
            .background(
                LinearGradient(
                    colors: [.cyan.opacity(0.09), .indigo.opacity(0.06)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()
            )
            .onAppear { syncDraftsFromActiveDeck() }
            .onChange(of: store.activeDeck?.id) { _, _ in
                syncDraftsFromActiveDeck()
            }
        }
    }

    private var playmatPane: some View {
        GeometryReader { geo in
            let cardSize = CGSize(width: 250, height: 184)
            let y = geo.size.height * 0.5

            let inputCenter = CGPoint(x: 170, y: y)
            let fmCenter = CGPoint(x: geo.size.width * 0.5, y: y)
            let outputCenter = CGPoint(x: geo.size.width - 170, y: y)

            ZStack {
                DotGridBackground(spacing: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

                ConnectionLine(
                    start: CGPoint(x: inputCenter.x + cardSize.width * 0.5, y: inputCenter.y),
                    end: CGPoint(x: fmCenter.x - cardSize.width * 0.5, y: fmCenter.y)
                )
                .stroke(.teal.opacity(0.85), style: StrokeStyle(lineWidth: 3, lineCap: .round))

                ConnectionLine(
                    start: CGPoint(x: fmCenter.x + cardSize.width * 0.5, y: fmCenter.y),
                    end: CGPoint(x: outputCenter.x - cardSize.width * 0.5, y: outputCenter.y)
                )
                .stroke(.orange.opacity(0.85), style: StrokeStyle(lineWidth: 3, lineCap: .round))

                DeckNodeCard(
                    title: "Input Deck",
                    deckID: "input_seed",
                    content: effectivePrompt.isEmpty ? "Raw user prompt / source context" : effectivePrompt,
                    selected: selectedNode == .input
                )
                .frame(width: cardSize.width, height: cardSize.height)
                .position(inputCenter)
                .onTapGesture { selectedNode = .input }

                DeckNodeCard(
                    title: effectiveFMName,
                    deckID: effectiveFMDeckID,
                    content: effectiveFMNotes.isEmpty ? "Process with Foundation Models" : effectiveFMNotes,
                    selected: selectedNode == .fm
                )
                .frame(width: cardSize.width, height: cardSize.height)
                .position(fmCenter)
                .onTapGesture { selectedNode = .fm }

                DeckNodeCard(
                    title: "Output Deck",
                    deckID: "output_result",
                    content: "Structured result / handoff artifact",
                    selected: selectedNode == .output
                )
                .frame(width: cardSize.width, height: cardSize.height)
                .position(outputCenter)
                .onTapGesture { selectedNode = .output }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(.quaternary, lineWidth: 1)
            )
        }
    }

    private var handPane: some View {
        VStack(spacing: 12) {
            Text("Hand")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)

            explorerPanel
            deckPropertiesPanel
        }
        .frame(width: 450)
    }

    private var explorerPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Node Explorer")
                .font(.title3)
                .bold()

            ForEach(NodeKind.allCases) { node in
                Button {
                    selectedNode = node
                } label: {
                    HStack {
                        Text(node.label)
                        Spacer()
                        Text(node.deckIDPreview(using: store.activeDeck))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 10)
                    .background(selectedNode == node ? Color.accentColor.opacity(0.15) : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var deckPropertiesPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Deck Properties")
                .font(.title3)
                .bold()

            switch selectedNode {
            case .fm:
                TextField("FM Deck Name", text: $fmNameDraft)
                    .textFieldStyle(.roundedBorder)
                TextField("Prompt", text: $fmPromptDraft, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                TextField("Notes", text: $fmNotesDraft, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button("Apply") {
                        store.upsertActiveDeck(
                            title: fmNameDraft,
                            prompt: fmPromptDraft,
                            notes: fmNotesDraft
                        )
                    }
                    .buttonStyle(.borderedProminent)

                    if let deck = store.activeDeck {
                        Text(deck.deckID)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

            case .input:
                Text("Input Deck はプレイマット左で入力ソースを扱います。")
                    .foregroundStyle(.secondary)
                Text("現在の入力")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(effectivePrompt.isEmpty ? "(empty)" : effectivePrompt)

            case .output:
                Text("Output Deck はプレイマット右で出力成果物を保持します。")
                    .foregroundStyle(.secondary)
                Text("出力プレビュー")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Structured result / handoff artifact")
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var effectiveFMName: String {
        if let deck = store.activeDeck { return deck.title }
        return fmNameDraft
    }

    private var effectiveFMDeckID: String {
        if let deck = store.activeDeck { return deck.deckID }
        return "fm_deck_pending"
    }

    private var effectiveFMNotes: String {
        if let deck = store.activeDeck { return deck.notes }
        return fmNotesDraft
    }

    private var effectivePrompt: String {
        if let deck = store.activeDeck { return deck.prompt }
        return fmPromptDraft
    }

    private func syncDraftsFromActiveDeck() {
        if let deck = store.activeDeck {
            fmNameDraft = deck.title
            fmPromptDraft = deck.prompt
            fmNotesDraft = deck.notes
        }
    }
}

private enum NodeKind: String, CaseIterable, Identifiable {
    case input
    case fm
    case output

    var id: String { rawValue }

    var label: String {
        switch self {
        case .input: return "Input Deck"
        case .fm: return "FM Deck"
        case .output: return "Output Deck"
        }
    }

    func deckIDPreview(using deck: Deck?) -> String {
        switch self {
        case .input:
            return "input_seed"
        case .fm:
            return deck?.deckID ?? "fm_deck_pending"
        case .output:
            return "output_result"
        }
    }
}

private struct DeckNodeCard: View {
    let title: String
    let deckID: String
    let content: String
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .bold()
            Text(deckID)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Divider()
            Text(content)
                .font(.subheadline)
                .lineLimit(5)
            Spacer()
        }
        .padding(12)
        .background(.regularMaterial)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(selected ? Color.accentColor : Color.clear, lineWidth: 2)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 10, x: 0, y: 5)
    }
}

private struct DotGridBackground: View {
    let spacing: CGFloat

    var body: some View {
        Canvas { context, size in
            var path = Path()
            let dotRadius: CGFloat = 1.2

            stride(from: CGFloat(0), through: size.width, by: spacing).forEach { x in
                stride(from: CGFloat(0), through: size.height, by: spacing).forEach { y in
                    let rect = CGRect(x: x - dotRadius, y: y - dotRadius, width: dotRadius * 2, height: dotRadius * 2)
                    path.addEllipse(in: rect)
                }
            }
            context.fill(path, with: .color(.gray.opacity(0.25)))
        }
    }
}

private struct ConnectionLine: Shape {
    let start: CGPoint
    let end: CGPoint

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: start)

        let controlOffset = abs(end.x - start.x) * 0.35
        let c1 = CGPoint(x: start.x + controlOffset, y: start.y)
        let c2 = CGPoint(x: end.x - controlOffset, y: end.y)
        path.addCurve(to: end, control1: c1, control2: c2)
        return path
    }
}
