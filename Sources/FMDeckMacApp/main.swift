import SwiftUI
import DeckCore
import Foundation
import AppKit
import UniformTypeIdentifiers

@main
struct FMDeckMacAppEntry: App {
    @State private var store = DeckWorkbenchStore()
    @State private var selectedNode: NodeKind = .fm

    @State private var fmNameDraft: String = "FM Deck"
    @State private var fmDeckKindDraft: Deck.DeckKind = .schema
    @State private var fmPromptDraft: String = ""
    @State private var fmNotesDraft: String = ""
    @State private var outputViewerMode: OutputViewerMode = .jsonForm
    @State private var outputRawJSON: String = """
    {
      "title": "Weather Report",
      "summary": "Tokyo will be sunny with mild wind.",
      "temperatureC": 22,
      "confidence": 0.91,
      "tags": ["weather", "daily"],
      "meta": {
        "source": "foundation-models",
        "generatedAt": "2026-04-15T12:00:00Z"
      }
    }
    """
    @State private var currentProjectURL: URL?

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
            .onReceive(NotificationCenter.default.publisher(for: .fmdeckNewProject)) { _ in
                newProject()
            }
            .onReceive(NotificationCenter.default.publisher(for: .fmdeckOpenProject)) { _ in
                openProjectFromPanel()
            }
            .onReceive(NotificationCenter.default.publisher(for: .fmdeckSaveProject)) { _ in
                saveProject()
            }
            .onReceive(NotificationCenter.default.publisher(for: .fmdeckSaveProjectAs)) { _ in
                saveProjectAs()
            }
            .onAppear { syncDraftsFromActiveDeck() }
            .onChange(of: store.activeDeck?.id) { _, _ in
                syncDraftsFromActiveDeck()
            }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Project") {
                    NotificationCenter.default.post(name: .fmdeckNewProject, object: nil)
                }
                .keyboardShortcut("n", modifiers: .command)
            }
            CommandGroup(after: .newItem) {
                Button("Open Project...") {
                    NotificationCenter.default.post(name: .fmdeckOpenProject, object: nil)
                }
                .keyboardShortcut("o", modifiers: .command)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save Project") {
                    NotificationCenter.default.post(name: .fmdeckSaveProject, object: nil)
                }
                .keyboardShortcut("s", modifiers: .command)
                Button("Save Project As...") {
                    NotificationCenter.default.post(name: .fmdeckSaveProjectAs, object: nil)
                }
                .keyboardShortcut("S", modifiers: [.command, .shift])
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
                    content: "[\(effectiveDeckKindLabel)] " + (effectiveFMNotes.isEmpty ? "Process with Foundation Models" : effectiveFMNotes),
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
                Picker("FM Deck Type", selection: $fmDeckKindDraft) {
                    Text("Schema Deck").tag(Deck.DeckKind.schema)
                    Text("Structured Deck").tag(Deck.DeckKind.structured)
                }
                .pickerStyle(.segmented)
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
                            notes: fmNotesDraft,
                            kind: fmDeckKindDraft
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
                Text("Output Type: \(effectiveDeckKind == .structured ? "Structured JSON" : "Schema JSON")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Output Viewer", selection: $outputViewerMode) {
                    Text("JSON Form").tag(OutputViewerMode.jsonForm)
                    Text("Raw").tag(OutputViewerMode.raw)
                }
                .pickerStyle(.segmented)

                switch outputViewerMode {
                case .jsonForm:
                    outputJSONFormViewer
                case .raw:
                    outputRawViewer
                }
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

    private var effectiveDeckKind: Deck.DeckKind {
        if let deck = store.activeDeck { return deck.kind }
        return fmDeckKindDraft
    }

    private var effectiveDeckKindLabel: String {
        switch effectiveDeckKind {
        case .schema: return "Schema"
        case .structured: return "Structured"
        }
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
            fmDeckKindDraft = deck.kind
            fmPromptDraft = deck.prompt
            fmNotesDraft = deck.notes
        }
    }

    private func newProject() {
        store.decks = []
        selectedNode = .fm
        fmNameDraft = "FM Deck"
        fmDeckKindDraft = .schema
        fmPromptDraft = ""
        fmNotesDraft = ""
        outputViewerMode = .jsonForm
        outputRawJSON = defaultOutputJSON(for: .schema)
        currentProjectURL = nil
    }

    private func currentProjectPayload() -> FMDeckProjectPayload {
        FMDeckProjectPayload(
            schemaVersion: 1,
            decks: store.decks,
            selectedNode: selectedNode.rawValue,
            fmNameDraft: fmNameDraft,
            fmDeckKindDraft: fmDeckKindDraft.rawValue,
            fmPromptDraft: fmPromptDraft,
            fmNotesDraft: fmNotesDraft,
            outputViewerMode: outputViewerMode.rawValue,
            outputRawJSON: outputRawJSON
        )
    }

    private func applyProjectPayload(_ payload: FMDeckProjectPayload) {
        store.decks = payload.decks
        selectedNode = NodeKind(rawValue: payload.selectedNode) ?? .fm
        fmNameDraft = payload.fmNameDraft
        fmDeckKindDraft = Deck.DeckKind(rawValue: payload.fmDeckKindDraft) ?? .schema
        fmPromptDraft = payload.fmPromptDraft
        fmNotesDraft = payload.fmNotesDraft
        outputViewerMode = OutputViewerMode(rawValue: payload.outputViewerMode) ?? .jsonForm
        outputRawJSON = payload.outputRawJSON
    }

    private func openProjectFromPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "Open FM Deck Project"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let payload = try JSONDecoder().decode(FMDeckProjectPayload.self, from: data)
            applyProjectPayload(payload)
            currentProjectURL = url
        } catch {
            showAlert(title: "Open Failed", message: error.localizedDescription)
        }
    }

    private func saveProject() {
        if let url = currentProjectURL {
            writeProject(to: url)
        } else {
            saveProjectAs()
        }
    }

    private func saveProjectAs() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.title = "Save FM Deck Project"
        panel.nameFieldStringValue = "FMDeckProject.json"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        writeProject(to: url)
        currentProjectURL = url
    }

    private func writeProject(to url: URL) {
        do {
            let data = try JSONEncoder.fmdeck.encode(currentProjectPayload())
            try data.write(to: url, options: .atomic)
        } catch {
            showAlert(title: "Save Failed", message: error.localizedDescription)
        }
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }

    private var outputJSONFormViewer: some View {
        let parsed = parseTopLevelJSONObject(from: outputRawJSON)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Load \(effectiveDeckKind == .structured ? "Structured" : "Schema") Template") {
                    outputRawJSON = defaultOutputJSON(for: effectiveDeckKind)
                }
                .buttonStyle(.bordered)
                Spacer()
            }

            if let parsed {
                if effectiveDeckKind == .structured {
                    VStack(alignment: .leading, spacing: 8) {
                        StructuredFieldRow(key: "@Guide", value: readableJSONValue(parsed["guide"] ?? NSNull()))
                        StructuredFieldRow(key: "@Generable", value: readableJSONValue(parsed["generable"] ?? NSNull()))
                        StructuredFieldRow(key: "result", value: readableJSONValue(parsed["result"] ?? NSNull()))
                        if let missing = missingStructuredKeys(in: parsed), !missing.isEmpty {
                            Text("Missing keys: \(missing.joined(separator: ", "))")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(parsed.keys.sorted(), id: \.self) { key in
                                OutputFieldRow(
                                    key: key,
                                    value: readableJSONValue(parsed[key] ?? NSNull())
                                )
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                Text("JSON Formで表示するには、Rawが有効なJSONオブジェクトである必要があります。")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var outputRawViewer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Raw JSON")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextEditor(text: $outputRawJSON)
                .font(.system(.footnote, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Color.black.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func parseTopLevelJSONObject(from json: String) -> [String: Any]? {
        guard let data = json.data(using: .utf8) else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return object as? [String: Any]
    }

    private func readableJSONValue(_ value: Any) -> String {
        switch value {
        case let string as String:
            return string
        case let number as NSNumber:
            return number.stringValue
        case is NSNull:
            return "null"
        case let array as [Any]:
            if let data = try? JSONSerialization.data(withJSONObject: array, options: [.prettyPrinted]),
               let text = String(data: data, encoding: .utf8) {
                return text
            }
            return "\(array)"
        case let object as [String: Any]:
            if let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted]),
               let text = String(data: data, encoding: .utf8) {
                return text
            }
            return "\(object)"
        default:
            return "\(value)"
        }
    }

    private func missingStructuredKeys(in object: [String: Any]) -> [String]? {
        let required = ["guide", "generable", "result"]
        let missing = required.filter { object[$0] == nil }
        return missing
    }

    private func defaultOutputJSON(for kind: Deck.DeckKind) -> String {
        switch kind {
        case .schema:
            return """
            {
              "title": "Weather Report",
              "summary": "Tokyo will be sunny with mild wind.",
              "temperatureC": 22,
              "confidence": 0.91,
              "tags": ["weather", "daily"],
              "meta": {
                "source": "foundation-models",
                "generatedAt": "2026-04-15T12:00:00Z"
              }
            }
            """
        case .structured:
            return """
            {
              "guide": {
                "id": "@Guide",
                "purpose": "目的を明確化し出力方針を固定"
              },
              "generable": {
                "id": "@Generable",
                "format": "json"
              },
              "result": {
                "title": "Structured Output",
                "items": ["step1", "step2"]
              }
            }
            """
        }
    }
}

private enum OutputViewerMode: String, CaseIterable {
    case jsonForm
    case raw
}

private struct FMDeckProjectPayload: Codable {
    var schemaVersion: Int
    var decks: [Deck]
    var selectedNode: String
    var fmNameDraft: String
    var fmDeckKindDraft: String
    var fmPromptDraft: String
    var fmNotesDraft: String
    var outputViewerMode: String
    var outputRawJSON: String

    enum CodingKeys: String, CodingKey {
        case schemaVersion
        case decks
        case selectedNode
        case fmNameDraft
        case fmDeckKindDraft
        case fmPromptDraft
        case fmNotesDraft
        case outputViewerMode
        case outputRawJSON
    }

    init(
        schemaVersion: Int,
        decks: [Deck],
        selectedNode: String,
        fmNameDraft: String,
        fmDeckKindDraft: String,
        fmPromptDraft: String,
        fmNotesDraft: String,
        outputViewerMode: String,
        outputRawJSON: String
    ) {
        self.schemaVersion = schemaVersion
        self.decks = decks
        self.selectedNode = selectedNode
        self.fmNameDraft = fmNameDraft
        self.fmDeckKindDraft = fmDeckKindDraft
        self.fmPromptDraft = fmPromptDraft
        self.fmNotesDraft = fmNotesDraft
        self.outputViewerMode = outputViewerMode
        self.outputRawJSON = outputRawJSON
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        decks = try container.decodeIfPresent([Deck].self, forKey: .decks) ?? []
        selectedNode = try container.decodeIfPresent(String.self, forKey: .selectedNode) ?? "fm"
        fmNameDraft = try container.decodeIfPresent(String.self, forKey: .fmNameDraft) ?? "FM Deck"
        fmDeckKindDraft = try container.decodeIfPresent(String.self, forKey: .fmDeckKindDraft) ?? "schema"
        fmPromptDraft = try container.decodeIfPresent(String.self, forKey: .fmPromptDraft) ?? ""
        fmNotesDraft = try container.decodeIfPresent(String.self, forKey: .fmNotesDraft) ?? ""
        outputViewerMode = try container.decodeIfPresent(String.self, forKey: .outputViewerMode) ?? "jsonForm"
        outputRawJSON = try container.decodeIfPresent(String.self, forKey: .outputRawJSON) ?? "{}"
    }
}

private extension JSONEncoder {
    static var fmdeck: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private extension Notification.Name {
    static let fmdeckNewProject = Notification.Name("fmdeck.newProject")
    static let fmdeckOpenProject = Notification.Name("fmdeck.openProject")
    static let fmdeckSaveProject = Notification.Name("fmdeck.saveProject")
    static let fmdeckSaveProjectAs = Notification.Name("fmdeck.saveProjectAs")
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

private struct OutputFieldRow: View {
    let key: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(key)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(Color.black.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

private struct StructuredFieldRow: View {
    let key: String
    let value: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(key)
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.accentColor.opacity(0.15))
                .clipShape(Capsule())
            Text(value)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(Color.black.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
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
