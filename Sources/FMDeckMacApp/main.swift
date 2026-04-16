import SwiftUI
import DeckCore
import Foundation
import AppKit
import UniformTypeIdentifiers

private let playmatCoordinateSpaceName = "playmatView"

@main
struct FMDeckMacAppEntry: App {
    private let minPlaymatScale: CGFloat = 0.5
    private let maxPlaymatScale: CGFloat = 2.5
    private let wheelZoomFactor: CGFloat = 0.003375
    private let pinchZoomSensitivity: CGFloat = 0.8

    @State private var store = DeckWorkbenchStore()
    @State private var selectedNode: NodeKind = .fm
    @State private var selectedCards: [CardSelection] = [.fixed(.fm)]

    @State private var fmNameDraft: String = "Session Card"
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
    @State private var inputCardPosition: CGPoint = CGPoint(x: 170, y: 340)
    @State private var sessionCardPosition: CGPoint = CGPoint(x: 560, y: 340)
    @State private var routerCardPosition: CGPoint = CGPoint(x: 760, y: 340)
    @State private var outputCardPosition: CGPoint = CGPoint(x: 950, y: 340)
    @State private var playmatScale: CGFloat = 1.0
    @State private var playmatScaleBase: CGFloat = 1.0
    @State private var playmatOffset: CGSize = .zero
    @State private var playmatPanBase: CGSize = .zero
    @State private var draggingNode: NodeKind?
    @State private var dragStartPosition: CGPoint = .zero
    @State private var dragStartPointerCanvasPoint: CGPoint = .zero
    @State private var hasInitializedCardLayout = false
    @State private var routingMode: RoutingMode = .full
    @State private var routingJSONPath: String = "$"
    @State private var isPointerInPlaymat = false
    @State private var scrollMonitorToken: Any?
    @State private var dynamicCards: [DynamicCard] = []
    @State private var dynamicConnections: [DynamicConnection] = []
    @State private var pendingConnection: PendingConnection?
    @State private var connectionPickerVisible = false
    @State private var playmatSize: CGSize = .zero
    @State private var lastPointerCanvasPoint: CGPoint = CGPoint(x: 320, y: 220)
    @State private var lastPointerViewPoint: CGPoint = CGPoint(x: 320, y: 220)
    @State private var deckIOPanelMode: DeckIOPanelMode = .docked
    @State private var deckIOPanelPosition: CGPoint = CGPoint(x: 420, y: 170)
    @State private var draggingDeckIOPanel = false
    @State private var deckIOPanelDragStartPosition: CGPoint = .zero
    @State private var deckIOInputText: String = ""
    @State private var deckIOMessages: [DeckIOMessage] = []

    var body: some Scene {
        WindowGroup("FM Cards Playground") {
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
            .onAppear {
                installScrollWheelMonitorIfNeeded()
            }
            .onDisappear {
                removeScrollWheelMonitor()
            }
            .confirmationDialog("Create Card From Output", isPresented: $connectionPickerVisible, titleVisibility: .visible) {
                Button("Session Card") {
                    createCardFromPendingConnection(type: .session)
                }
                Button("Router Card") {
                    createCardFromPendingConnection(type: .router)
                }
                Button("Cancel", role: .cancel) {
                    pendingConnection = nil
                }
            } message: {
                Text("Choose a card type to create at the drag endpoint.")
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
            CommandMenu("Deck") {
                Menu("New Card") {
                    Button("Session Card") {
                        addStandaloneCard(type: .session, at: playmatCenterCanvasPoint())
                    }
                    Button("Router Card") {
                        addStandaloneCard(type: .router, at: playmatCenterCanvasPoint())
                    }
                }
            }
            CommandGroup(after: .toolbar) {
                Button("Zoom In") {
                    zoomInByShortcut()
                }
                .keyboardShortcut("=", modifiers: .command)
                Button("Zoom Out") {
                    zoomOutByShortcut()
                }
                .keyboardShortcut("-", modifiers: .command)
                Divider()
                Button("Show All") {
                    showAllCards()
                }
                .keyboardShortcut("0", modifiers: .command)
                Button("Frame Selected") {
                    frameSelectedCard()
                }
                .keyboardShortcut("9", modifiers: .command)
            }
        }
    }

    private var playmatPane: some View {
        GeometryReader { geo in
            let cardSize = CGSize(width: 250, height: 184)
            let sessionOutputColor: Color = effectiveDeckKind == .structured ? .green : .cyan

            ZStack {
                ZStack {
                    DotGridBackground(spacing: 24)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

                    let inputOutputPort = portPoint(for: inputCardPosition, side: .output, cardSize: cardSize)
                    let sessionInputPort = portPoint(for: sessionCardPosition, side: .input, cardSize: cardSize)
                    let sessionOutputPort = portPoint(for: sessionCardPosition, side: .output, cardSize: cardSize)
                    let routerInputPort = portPoint(for: routerCardPosition, side: .input, cardSize: cardSize)
                    let routerOutputPort = portPoint(for: routerCardPosition, side: .output, cardSize: cardSize)
                    let outputInputPort = portPoint(for: outputCardPosition, side: .input, cardSize: cardSize)

                    ConnectionLine(
                        start: inputOutputPort,
                        end: sessionInputPort
                    )
                    .stroke(.gray.opacity(0.55), style: StrokeStyle(lineWidth: 3, lineCap: .round))

                    ConnectionLine(
                        start: sessionOutputPort,
                        end: routerInputPort
                    )
                    .stroke(sessionOutputColor.opacity(0.9), style: StrokeStyle(lineWidth: 3, lineCap: .round))

                    ConnectionLine(
                        start: routerOutputPort,
                        end: outputInputPort
                    )
                    .stroke(.indigo.opacity(0.8), style: StrokeStyle(lineWidth: 3, lineCap: .round))

                    ForEach(dynamicConnections) { connection in
                        if let start = outputPortPoint(for: connection.source, cardSize: cardSize),
                           let target = dynamicCards.first(where: { $0.id == connection.targetCardID }) {
                            let end = portPoint(for: target.position, side: .input, cardSize: cardSize)
                            ConnectionLine(start: start, end: end)
                                .stroke(.purple.opacity(0.75), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        }
                    }

                    if let pendingConnection {
                        ConnectionLine(start: pendingConnection.start, end: pendingConnection.current)
                            .stroke(.yellow.opacity(0.9), style: StrokeStyle(lineWidth: 2.5, dash: [6, 4]))
                    }

                    DeckNodeCard(
                        style: .input,
                        title: "Input Card",
                        deckID: "input_seed",
                        content: effectivePrompt.isEmpty ? "Raw user prompt / source context" : effectivePrompt,
                        selectionStyle: selectionStyle(for: .fixed(.input)),
                        showInputPort: true,
                        showOutputPort: true,
                        onOutputPortDragChanged: { value in
                            beginOrUpdateConnectionDrag(
                                source: .fixed(.input),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        },
                        onOutputPortDragEnded: { value in
                            endConnectionDrag(
                                source: .fixed(.input),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        }
                    )
                    .frame(width: cardSize.width, height: cardSize.height)
                    .position(inputCardPosition)
                    .gesture(cardDragGesture(for: .input), including: .gesture)
                    .onTapGesture { handleCardTap(.fixed(.input)) }

                    DeckNodeCard(
                        style: .session,
                        title: effectiveFMName,
                        deckID: effectiveFMDeckID,
                        content: "[\(effectiveDeckKindLabel)] " + (effectiveFMNotes.isEmpty ? "Process with Foundation Models" : effectiveFMNotes),
                        selectionStyle: selectionStyle(for: .fixed(.fm)),
                        showInputPort: true,
                        showOutputPort: true,
                        onOutputPortDragChanged: { value in
                            beginOrUpdateConnectionDrag(
                                source: .fixed(.fm),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        },
                        onOutputPortDragEnded: { value in
                            endConnectionDrag(
                                source: .fixed(.fm),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        }
                    )
                    .frame(width: cardSize.width, height: cardSize.height)
                    .position(sessionCardPosition)
                    .gesture(cardDragGesture(for: .fm), including: .gesture)
                    .onTapGesture { handleCardTap(.fixed(.fm)) }

                    DeckNodeCard(
                        style: .router,
                        title: "Router Card",
                        deckID: "router_main",
                        content: routingMode == .full ? "mode=full" : "mode=partial path=\(routingJSONPath)",
                        selectionStyle: selectionStyle(for: .fixed(.router)),
                        showInputPort: true,
                        showOutputPort: true,
                        onOutputPortDragChanged: { value in
                            beginOrUpdateConnectionDrag(
                                source: .fixed(.router),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        },
                        onOutputPortDragEnded: { value in
                            endConnectionDrag(
                                source: .fixed(.router),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        }
                    )
                    .frame(width: cardSize.width, height: cardSize.height)
                    .position(routerCardPosition)
                    .gesture(cardDragGesture(for: .router), including: .gesture)
                    .onTapGesture { handleCardTap(.fixed(.router)) }

                    DeckNodeCard(
                        style: .output,
                        title: "Output Card",
                        deckID: "output_result",
                        content: "Structured result / handoff artifact",
                        selectionStyle: selectionStyle(for: .fixed(.output)),
                        showInputPort: true,
                        showOutputPort: true
                    )
                    .frame(width: cardSize.width, height: cardSize.height)
                    .position(outputCardPosition)
                    .gesture(cardDragGesture(for: .output), including: .gesture)
                    .onTapGesture { handleCardTap(.fixed(.output)) }

                    ForEach(dynamicCards) { card in
                        DeckNodeCard(
                            style: card.type == .session ? .session : .router,
                            title: card.type == .session ? "Session Card" : "Router Card",
                            deckID: card.deckID,
                            content: card.type == .session ? "dynamic session" : "dynamic router",
                            selectionStyle: selectionStyle(for: .dynamic(card.id)),
                            showInputPort: true,
                            showOutputPort: true,
                            onOutputPortDragChanged: { value in
                                beginOrUpdateConnectionDrag(
                                    source: .dynamic(card.id),
                                    dragValue: value,
                                    cardSize: cardSize
                                )
                            },
                            onOutputPortDragEnded: { value in
                                endConnectionDrag(
                                    source: .dynamic(card.id),
                                    dragValue: value,
                                    cardSize: cardSize
                                )
                            }
                        )
                        .frame(width: cardSize.width, height: cardSize.height)
                        .position(card.position)
                        .gesture(dynamicCardDragGesture(cardID: card.id), including: .gesture)
                        .onTapGesture { handleCardTap(.dynamic(card.id)) }
                    }
                }
                .scaleEffect(playmatScale, anchor: .topLeading)
                .offset(playmatOffset)

                if deckIOPanelMode == .floating {
                    deckIOPanel
                        .frame(width: 360, height: 250)
                        .position(deckIOPanelPosition)
                        .shadow(color: .black.opacity(0.16), radius: 20, x: 0, y: 10)
                        .highPriorityGesture(deckIOPanelDragGesture())
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(.quaternary, lineWidth: 1)
            )
            .coordinateSpace(name: playmatCoordinateSpaceName)
            .clipped()
            .contentShape(Rectangle())
            .gesture(playmatPanGesture(), including: .gesture)
            .simultaneousGesture(playmatMagnificationGesture())
            .onHover { hovering in
                isPointerInPlaymat = hovering
            }
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let location):
                    lastPointerViewPoint = location
                    lastPointerCanvasPoint = viewToCanvas(point: location)
                case .ended:
                    break
                }
            }
            .contextMenu {
                Menu("New Card") {
                    Button("Session Card") {
                        addStandaloneCard(type: .session, at: lastPointerCanvasPoint)
                    }
                    Button("Router Card") {
                        addStandaloneCard(type: .router, at: lastPointerCanvasPoint)
                    }
                }
            }
            .onAppear {
                initializeCardLayoutIfNeeded(in: geo.size)
                playmatSize = geo.size
                lastPointerViewPoint = CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.5)
                lastPointerCanvasPoint = viewToCanvas(point: lastPointerViewPoint)
            }
            .onChange(of: geo.size) { _, newSize in
                initializeCardLayoutIfNeeded(in: newSize)
                playmatSize = newSize
                if !isPointerInPlaymat {
                    lastPointerViewPoint = CGPoint(x: newSize.width * 0.5, y: newSize.height * 0.5)
                    lastPointerCanvasPoint = viewToCanvas(point: lastPointerViewPoint)
                }
            }
        }
    }

    private var handPane: some View {
        VStack(spacing: 12) {
            Text("Hand")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)

            explorerPanel
            deckPropertiesPanel
            if deckIOPanelMode == .docked {
                deckIOPanel
                    .frame(height: 250)
            }
        }
        .frame(width: 450)
    }

    private var explorerPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Card Explorer")
                .font(.title3)
                .bold()

            ForEach(NodeKind.allCases) { node in
                Button {
                    selectSingleCard(.fixed(node))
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
            Text("Card Properties")
                .font(.title3)
                .bold()

            switch selectedNode {
            case .fm:
                Picker("Session Type", selection: $fmDeckKindDraft) {
                    Text("Schema").tag(Deck.DeckKind.schema)
                    Text("Structure").tag(Deck.DeckKind.structured)
                }
                .pickerStyle(.segmented)
                TextField("Session Card Name", text: $fmNameDraft)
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
                VStack(alignment: .leading, spacing: 6) {
                    Text("@Guide")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(sessionGuideText)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                    Text("@Generable")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(sessionGenerableText)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                }
                .padding(8)
                .background(Color.black.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            case .input:
                Text("Input Card はプレイマット左で入力ソースを扱います。")
                    .foregroundStyle(.secondary)
                Text("現在の入力")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(effectivePrompt.isEmpty ? "(empty)" : effectivePrompt)

            case .router:
                Text("Router Card は JSON を次カードへルーティングします。")
                    .foregroundStyle(.secondary)
                Picker("Routing Mode", selection: $routingMode) {
                    Text("Full").tag(RoutingMode.full)
                    Text("Partial").tag(RoutingMode.partial)
                }
                .pickerStyle(.segmented)

                if routingMode == .partial {
                    TextField("JSONPath (e.g. $.result.items[0])", text: $routingJSONPath)
                        .textFieldStyle(.roundedBorder)
                } else {
                    Text("全オブジェクトを次カードへ渡します。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

            case .output:
                Text("Output Card はプレイマット右で出力成果物を保持します。")
                    .foregroundStyle(.secondary)
                Text("Output Type: \(outputPayloadKind == .structured ? "Structure JSON" : "Schema JSON")")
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

    private var deckIOPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "display")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Deck I/O")
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                Button(deckIOPanelMode == .floating ? "Dock" : "Float") {
                    deckIOPanelMode = deckIOPanelMode == .floating ? .docked : .floating
                }
                .buttonStyle(.bordered)
                .tint(.white.opacity(0.28))
                .foregroundStyle(.white)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.black.opacity(0.82))

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(deckIOMessages) { item in
                        HStack(alignment: .top) {
                            Text(item.role.rawValue.uppercased())
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .frame(width: 46, alignment: .leading)
                            Text(item.text)
                                .font(.system(.footnote, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    if deckIOMessages.isEmpty {
                        Text("Input Cardに送るメッセージをここから入力できます。")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            .padding(6)
            .background(Color.black.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            HStack {
                TextField("User input...", text: $deckIOInputText)
                    .textFieldStyle(.roundedBorder)
                Button("Send") {
                    sendDeckIOInput()
                }
                .buttonStyle(.borderedProminent)
                .disabled(deckIOInputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            Text("Output Preview")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(outputRawJSON)
                .font(.system(.caption, design: .monospaced))
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
                .background(Color.black.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .padding(12)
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
        return "session_card_pending"
    }

    private var effectiveFMNotes: String {
        if let deck = store.activeDeck { return deck.notes }
        return fmNotesDraft
    }

    private var effectivePrompt: String {
        if let deck = store.activeDeck { return deck.prompt }
        return fmPromptDraft
    }

    private var sessionGuideText: String {
        if let deck = store.activeDeck {
            return "\(deck.guide.id): \(deck.guide.purpose)"
        }
        return "@Guide: 探索方針を定義"
    }

    private var sessionGenerableText: String {
        if let deck = store.activeDeck {
            return "\(deck.generable.id): \(deck.generable.outputFormat)"
        }
        return "@Generable: markdown"
    }

    private var outputPayloadKind: Deck.DeckKind {
        guard let parsed = parseTopLevelJSONObject(from: outputRawJSON) else { return .schema }
        let keys = Set(parsed.keys)
        if keys.contains("guide") || keys.contains("generable") || keys.contains("result") {
            return .structured
        }
        return .schema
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
        selectedCards = [.fixed(.fm)]
        fmNameDraft = "Session Card"
        fmDeckKindDraft = .schema
        fmPromptDraft = ""
        fmNotesDraft = ""
        outputViewerMode = .jsonForm
        outputRawJSON = defaultOutputJSON(for: .schema)
        currentProjectURL = nil
        playmatScale = 1.0
        playmatScaleBase = 1.0
        playmatOffset = .zero
        playmatPanBase = .zero
        inputCardPosition = CGPoint(x: 170, y: 340)
        sessionCardPosition = CGPoint(x: 560, y: 340)
        routerCardPosition = CGPoint(x: 760, y: 340)
        outputCardPosition = CGPoint(x: 950, y: 340)
        dynamicCards = []
        dynamicConnections = []
        pendingConnection = nil
        connectionPickerVisible = false
        hasInitializedCardLayout = false
        routingMode = .full
        routingJSONPath = "$"
        deckIOPanelMode = .docked
        deckIOPanelPosition = CGPoint(x: 420, y: 170)
        deckIOMessages = []
        deckIOInputText = ""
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
            routingMode: routingMode.rawValue,
            routingJSONPath: routingJSONPath,
            routerCardX: routerCardPosition.x,
            routerCardY: routerCardPosition.y,
            dynamicCards: dynamicCards,
            dynamicConnections: dynamicConnections,
            outputViewerMode: outputViewerMode.rawValue,
            outputRawJSON: outputRawJSON
        )
    }

    private func applyProjectPayload(_ payload: FMDeckProjectPayload) {
        store.decks = payload.decks
        selectedNode = NodeKind(rawValue: payload.selectedNode) ?? .fm
        selectedCards = [.fixed(selectedNode)]
        fmNameDraft = payload.fmNameDraft
        fmDeckKindDraft = Deck.DeckKind(rawValue: payload.fmDeckKindDraft) ?? .schema
        fmPromptDraft = payload.fmPromptDraft
        fmNotesDraft = payload.fmNotesDraft
        routingMode = RoutingMode(rawValue: payload.routingMode) ?? .full
        routingJSONPath = payload.routingJSONPath
        routerCardPosition = CGPoint(x: payload.routerCardX, y: payload.routerCardY)
        dynamicCards = payload.dynamicCards
        dynamicConnections = payload.dynamicConnections
        outputViewerMode = OutputViewerMode(rawValue: payload.outputViewerMode) ?? .jsonForm
        outputRawJSON = payload.outputRawJSON
    }

    private func openProjectFromPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "Open FM Cards Project"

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
        panel.title = "Save FM Cards Project"
        panel.nameFieldStringValue = "FMCardsProject.json"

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

    private func initializeCardLayoutIfNeeded(in size: CGSize) {
        guard !hasInitializedCardLayout else { return }
        let centerY = size.height * 0.5
        inputCardPosition = CGPoint(x: 170, y: centerY)
        sessionCardPosition = CGPoint(x: size.width * 0.40, y: centerY)
        routerCardPosition = CGPoint(x: size.width * 0.62, y: centerY)
        outputCardPosition = CGPoint(x: size.width - 170, y: centerY)
        hasInitializedCardLayout = true
    }

    private func playmatPanGesture() -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                guard draggingNode == nil, !draggingDeckIOPanel else { return }
                playmatOffset = CGSize(
                    width: playmatPanBase.width + value.translation.width,
                    height: playmatPanBase.height + value.translation.height
                )
            }
            .onEnded { _ in
                guard draggingNode == nil, !draggingDeckIOPanel else { return }
                playmatPanBase = playmatOffset
            }
    }

    private func playmatMagnificationGesture() -> some Gesture {
        MagnificationGesture()
            .onChanged { value in
                let adjustedMagnification = 1.0 + ((value - 1.0) * pinchZoomSensitivity)
                let nextScale = clampPlaymatScale(playmatScaleBase * adjustedMagnification)
                applyZoom(scale: nextScale, anchorInView: currentZoomAnchorInView())
            }
            .onEnded { _ in
                playmatScaleBase = playmatScale
            }
    }

    private func adjustPlaymatScale(withWheelDeltaY deltaY: CGFloat) {
        let nextScale = clampPlaymatScale(playmatScale + (deltaY * wheelZoomFactor))
        applyZoom(scale: nextScale, anchorInView: currentZoomAnchorInView())
    }

    private func installScrollWheelMonitorIfNeeded() {
        guard scrollMonitorToken == nil else { return }
        scrollMonitorToken = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard isPointerInPlaymat else { return event }
            adjustPlaymatScale(withWheelDeltaY: event.scrollingDeltaY)
            return event
        }
    }

    private func removeScrollWheelMonitor() {
        guard let token = scrollMonitorToken else { return }
        NSEvent.removeMonitor(token)
        scrollMonitorToken = nil
    }

    private func cardDragGesture(for node: NodeKind) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(playmatCoordinateSpaceName))
            .onChanged { value in
                if draggingNode != node {
                    draggingNode = node
                    dragStartPosition = cardPosition(for: node)
                    dragStartPointerCanvasPoint = viewToCanvas(point: value.startLocation)
                    selectSingleCard(.fixed(node))
                }

                let currentPointerCanvasPoint = viewToCanvas(point: value.location)
                let dx = currentPointerCanvasPoint.x - dragStartPointerCanvasPoint.x
                let dy = currentPointerCanvasPoint.y - dragStartPointerCanvasPoint.y
                setCardPosition(
                    CGPoint(x: dragStartPosition.x + dx, y: dragStartPosition.y + dy),
                    for: node
                )
            }
            .onEnded { _ in
                draggingNode = nil
            }
    }

    private func cardPosition(for node: NodeKind) -> CGPoint {
        switch node {
        case .input:
            return inputCardPosition
        case .fm:
            return sessionCardPosition
        case .router:
            return routerCardPosition
        case .output:
            return outputCardPosition
        }
    }

    private func setCardPosition(_ point: CGPoint, for node: NodeKind) {
        switch node {
        case .input:
            inputCardPosition = point
        case .fm:
            sessionCardPosition = point
        case .router:
            routerCardPosition = point
        case .output:
            outputCardPosition = point
        }
    }

    private func selectionStyle(for card: CardSelection) -> CardSelectionStyle {
        if selectedCards.first == card {
            return .primary
        }
        if selectedCards.contains(card) {
            return .secondary
        }
        return .none
    }

    private func handleCardTap(_ card: CardSelection) {
        if isMultiSelectModifierPressed() {
            if let index = selectedCards.firstIndex(of: card) {
                selectedCards.remove(at: index)
            } else {
                selectedCards.append(card)
            }
            if selectedCards.isEmpty {
                selectedCards = [.fixed(.fm)]
            }
            syncSelectedNodeFromPrimarySelection()
        } else {
            selectSingleCard(card)
        }
    }

    private func selectSingleCard(_ card: CardSelection) {
        selectedCards = [card]
        syncSelectedNodeFromPrimarySelection()
    }

    private func syncSelectedNodeFromPrimarySelection() {
        guard let primary = selectedCards.first else { return }
        switch primary {
        case .fixed(let node):
            selectedNode = node
        case .dynamic(let id):
            guard let card = dynamicCards.first(where: { $0.id == id }) else { return }
            switch card.type {
            case .session:
                selectedNode = .fm
            case .router:
                selectedNode = .router
            }
        }
    }

    private func isMultiSelectModifierPressed() -> Bool {
        let flags = NSEvent.modifierFlags
        return flags.contains(.shift) || flags.contains(.command)
    }

    private func dynamicCardDragGesture(cardID: UUID) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(playmatCoordinateSpaceName))
            .onChanged { value in
                guard let index = dynamicCards.firstIndex(where: { $0.id == cardID }) else { return }
                if draggingNode == nil {
                    draggingNode = .router
                    dragStartPosition = dynamicCards[index].position
                    dragStartPointerCanvasPoint = viewToCanvas(point: value.startLocation)
                    selectSingleCard(.dynamic(cardID))
                }
                let currentPointerCanvasPoint = viewToCanvas(point: value.location)
                let dx = currentPointerCanvasPoint.x - dragStartPointerCanvasPoint.x
                let dy = currentPointerCanvasPoint.y - dragStartPointerCanvasPoint.y
                dynamicCards[index].position = CGPoint(x: dragStartPosition.x + dx, y: dragStartPosition.y + dy)
            }
            .onEnded { _ in
                draggingNode = nil
            }
    }

    private func playmatCenterCanvasPoint() -> CGPoint {
        viewToCanvas(point: CGPoint(x: playmatSize.width * 0.5, y: playmatSize.height * 0.5))
    }

    private func viewToCanvas(point: CGPoint) -> CGPoint {
        CGPoint(
            x: (point.x - playmatOffset.width) / max(playmatScale, 0.0001),
            y: (point.y - playmatOffset.height) / max(playmatScale, 0.0001)
        )
    }

    private func addStandaloneCard(type: DynamicCardType, at point: CGPoint) {
        dynamicCards.append(
            DynamicCard(
                type: type,
                position: point
            )
        )
    }

    private func beginOrUpdateConnectionDrag(
        source: ConnectionSource,
        dragValue: DragGesture.Value,
        cardSize: CGSize
    ) {
        guard let start = outputPortPoint(for: source, cardSize: cardSize) else { return }
        let current = viewToCanvas(point: dragValue.location)
        pendingConnection = PendingConnection(source: source, start: start, current: current)
    }

    private func endConnectionDrag(
        source: ConnectionSource,
        dragValue: DragGesture.Value,
        cardSize: CGSize
    ) {
        beginOrUpdateConnectionDrag(source: source, dragValue: dragValue, cardSize: cardSize)
        connectionPickerVisible = true
    }

    private func zoomInByShortcut() {
        let nextScale = clampPlaymatScale(playmatScale * 1.12)
        applyZoom(scale: nextScale, anchorInView: currentZoomAnchorInView())
    }

    private func zoomOutByShortcut() {
        let nextScale = clampPlaymatScale(playmatScale / 1.12)
        applyZoom(scale: nextScale, anchorInView: currentZoomAnchorInView())
    }

    private func showAllCards() {
        guard playmatSize.width > 0, playmatSize.height > 0 else { return }
        let cardSize = CGSize(width: 250, height: 184)
        let halfW = cardSize.width * 0.5
        let halfH = cardSize.height * 0.5
        let allCenters = [
            inputCardPosition,
            sessionCardPosition,
            routerCardPosition,
            outputCardPosition
        ] + dynamicCards.map(\.position)
        guard let first = allCenters.first else { return }

        var minX = first.x - halfW
        var maxX = first.x + halfW
        var minY = first.y - halfH
        var maxY = first.y + halfH

        for center in allCenters.dropFirst() {
            minX = min(minX, center.x - halfW)
            maxX = max(maxX, center.x + halfW)
            minY = min(minY, center.y - halfH)
            maxY = max(maxY, center.y + halfH)
        }

        let contentWidth = max(maxX - minX, 1)
        let contentHeight = max(maxY - minY, 1)
        let padding: CGFloat = 48
        let availableWidth = max(playmatSize.width - (padding * 2), 1)
        let availableHeight = max(playmatSize.height - (padding * 2), 1)
        let fittedScale = clampPlaymatScale(min(availableWidth / contentWidth, availableHeight / contentHeight))
        let contentCenter = CGPoint(x: (minX + maxX) * 0.5, y: (minY + maxY) * 0.5)
        let viewCenter = CGPoint(x: playmatSize.width * 0.5, y: playmatSize.height * 0.5)
        let fittedOffset = CGSize(
            width: viewCenter.x - (contentCenter.x * fittedScale),
            height: viewCenter.y - (contentCenter.y * fittedScale)
        )

        playmatScale = fittedScale
        playmatScaleBase = fittedScale
        playmatOffset = fittedOffset
        playmatPanBase = fittedOffset
    }

    private func frameSelectedCard() {
        guard playmatSize.width > 0, playmatSize.height > 0 else { return }
        let cardSize = CGSize(width: 250, height: 184)
        let halfW = cardSize.width * 0.5
        let halfH = cardSize.height * 0.5
        let centers = selectedCards.compactMap(centerPoint(for:))
        guard let first = centers.first else { return }

        var minX = first.x - halfW
        var maxX = first.x + halfW
        var minY = first.y - halfH
        var maxY = first.y + halfH

        for center in centers.dropFirst() {
            minX = min(minX, center.x - halfW)
            maxX = max(maxX, center.x + halfW)
            minY = min(minY, center.y - halfH)
            maxY = max(maxY, center.y + halfH)
        }

        let contentWidth = max(maxX - minX, 1)
        let contentHeight = max(maxY - minY, 1)
        let padding: CGFloat = 80
        let availableWidth = max(playmatSize.width - (padding * 2), 1)
        let availableHeight = max(playmatSize.height - (padding * 2), 1)
        let targetScale = clampPlaymatScale(min(availableWidth / contentWidth, availableHeight / contentHeight))
        let contentCenter = CGPoint(x: (minX + maxX) * 0.5, y: (minY + maxY) * 0.5)
        let viewCenter = CGPoint(x: playmatSize.width * 0.5, y: playmatSize.height * 0.5)
        let fittedOffset = CGSize(
            width: viewCenter.x - (contentCenter.x * targetScale),
            height: viewCenter.y - (contentCenter.y * targetScale)
        )

        playmatScale = targetScale
        playmatScaleBase = targetScale
        playmatOffset = fittedOffset
        playmatPanBase = fittedOffset
    }

    private func centerPoint(for selection: CardSelection) -> CGPoint? {
        switch selection {
        case .fixed(let node):
            return cardPosition(for: node)
        case .dynamic(let id):
            return dynamicCards.first(where: { $0.id == id })?.position
        }
    }

    private func clampPlaymatScale(_ value: CGFloat) -> CGFloat {
        min(max(value, minPlaymatScale), maxPlaymatScale)
    }

    private func currentZoomAnchorInView() -> CGPoint {
        if isPointerInPlaymat {
            return lastPointerViewPoint
        }
        return CGPoint(x: playmatSize.width * 0.5, y: playmatSize.height * 0.5)
    }

    private func applyZoom(scale nextScale: CGFloat, anchorInView anchor: CGPoint) {
        let safeCurrentScale = max(playmatScale, 0.0001)
        let anchorInCanvas = CGPoint(
            x: (anchor.x - playmatOffset.width) / safeCurrentScale,
            y: (anchor.y - playmatOffset.height) / safeCurrentScale
        )
        let nextOffset = CGSize(
            width: anchor.x - (anchorInCanvas.x * nextScale),
            height: anchor.y - (anchorInCanvas.y * nextScale)
        )

        playmatScale = nextScale
        playmatScaleBase = nextScale
        playmatOffset = nextOffset
        playmatPanBase = nextOffset
        lastPointerCanvasPoint = viewToCanvas(point: anchor)
    }

    private func createCardFromPendingConnection(type: DynamicCardType) {
        guard let pendingConnection else { return }
        let card = DynamicCard(type: type, position: pendingConnection.current)
        dynamicCards.append(card)
        dynamicConnections.append(
            DynamicConnection(source: pendingConnection.source, targetCardID: card.id)
        )
        self.pendingConnection = nil
    }

    private func outputPortPoint(for source: ConnectionSource, cardSize: CGSize) -> CGPoint? {
        switch source {
        case .fixed(let node):
            switch node {
            case .input:
                return portPoint(for: inputCardPosition, side: .output, cardSize: cardSize)
            case .fm:
                return portPoint(for: sessionCardPosition, side: .output, cardSize: cardSize)
            case .router:
                return portPoint(for: routerCardPosition, side: .output, cardSize: cardSize)
            case .output:
                return portPoint(for: outputCardPosition, side: .output, cardSize: cardSize)
            }
        case .dynamic(let id):
            guard let card = dynamicCards.first(where: { $0.id == id }) else { return nil }
            return portPoint(for: card.position, side: .output, cardSize: cardSize)
        }
    }

    private func deckIOPanelDragGesture() -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                if !draggingDeckIOPanel {
                    draggingDeckIOPanel = true
                    deckIOPanelDragStartPosition = deckIOPanelPosition
                }
                deckIOPanelPosition = CGPoint(
                    x: deckIOPanelDragStartPosition.x + value.translation.width,
                    y: deckIOPanelDragStartPosition.y + value.translation.height
                )
            }
            .onEnded { _ in
                draggingDeckIOPanel = false
            }
    }

    private func sendDeckIOInput() {
        let text = deckIOInputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        deckIOMessages.append(DeckIOMessage(role: .user, text: text))
        deckIOMessages.append(DeckIOMessage(role: .assistant, text: "[prototype] queued to Input Card"))
        deckIOInputText = ""
    }

    private func portPoint(for center: CGPoint, side: CardPortSide, cardSize: CGSize) -> CGPoint {
        switch side {
        case .input:
            return CGPoint(x: center.x - cardSize.width * 0.5, y: center.y)
        case .output:
            return CGPoint(x: center.x + cardSize.width * 0.5, y: center.y)
        }
    }

    private var outputJSONFormViewer: some View {
        let parsed = parseTopLevelJSONObject(from: outputRawJSON)

        return VStack(alignment: .leading, spacing: 8) {
            if let parsed {
                if outputPayloadKind == .structured {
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
            ScrollView {
                Text(outputRawJSON)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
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

private enum RoutingMode: String, CaseIterable {
    case full
    case partial
}

private enum DeckIOPanelMode {
    case docked
    case floating
}

private struct DeckIOMessage: Identifiable {
    enum Role: String {
        case user
        case assistant
    }

    let id = UUID()
    let role: Role
    let text: String
}

private enum DynamicCardType: String, Codable {
    case session
    case router
}

private struct DynamicCard: Identifiable, Codable {
    let id: UUID
    var type: DynamicCardType
    var positionX: Double
    var positionY: Double
    var deckID: String

    init(id: UUID = UUID(), type: DynamicCardType, position: CGPoint) {
        self.id = id
        self.type = type
        self.positionX = position.x
        self.positionY = position.y
        self.deckID = "\(type.rawValue)_\(id.uuidString.lowercased().prefix(6))"
    }

    var position: CGPoint {
        get { CGPoint(x: positionX, y: positionY) }
        set {
            positionX = newValue.x
            positionY = newValue.y
        }
    }
}

private enum ConnectionSource: Codable, Hashable {
    case fixed(NodeKind)
    case dynamic(UUID)
}

private struct DynamicConnection: Identifiable, Codable {
    let id: UUID
    var source: ConnectionSource
    var targetCardID: UUID

    init(id: UUID = UUID(), source: ConnectionSource, targetCardID: UUID) {
        self.id = id
        self.source = source
        self.targetCardID = targetCardID
    }
}

private struct PendingConnection {
    var source: ConnectionSource
    var start: CGPoint
    var current: CGPoint
}

private struct FMDeckProjectPayload: Codable {
    var schemaVersion: Int
    var decks: [Deck]
    var selectedNode: String
    var fmNameDraft: String
    var fmDeckKindDraft: String
    var fmPromptDraft: String
    var fmNotesDraft: String
    var routingMode: String
    var routingJSONPath: String
    var routerCardX: Double
    var routerCardY: Double
    var dynamicCards: [DynamicCard]
    var dynamicConnections: [DynamicConnection]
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
        case routingMode
        case routingJSONPath
        case routerCardX
        case routerCardY
        case dynamicCards
        case dynamicConnections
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
        routingMode: String,
        routingJSONPath: String,
        routerCardX: Double,
        routerCardY: Double,
        dynamicCards: [DynamicCard],
        dynamicConnections: [DynamicConnection],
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
        self.routingMode = routingMode
        self.routingJSONPath = routingJSONPath
        self.routerCardX = routerCardX
        self.routerCardY = routerCardY
        self.dynamicCards = dynamicCards
        self.dynamicConnections = dynamicConnections
        self.outputViewerMode = outputViewerMode
        self.outputRawJSON = outputRawJSON
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        decks = try container.decodeIfPresent([Deck].self, forKey: .decks) ?? []
        selectedNode = try container.decodeIfPresent(String.self, forKey: .selectedNode) ?? "fm"
        fmNameDraft = try container.decodeIfPresent(String.self, forKey: .fmNameDraft) ?? "Session Card"
        fmDeckKindDraft = try container.decodeIfPresent(String.self, forKey: .fmDeckKindDraft) ?? "schema"
        fmPromptDraft = try container.decodeIfPresent(String.self, forKey: .fmPromptDraft) ?? ""
        fmNotesDraft = try container.decodeIfPresent(String.self, forKey: .fmNotesDraft) ?? ""
        routingMode = try container.decodeIfPresent(String.self, forKey: .routingMode) ?? "full"
        routingJSONPath = try container.decodeIfPresent(String.self, forKey: .routingJSONPath) ?? "$"
        routerCardX = try container.decodeIfPresent(Double.self, forKey: .routerCardX) ?? 760
        routerCardY = try container.decodeIfPresent(Double.self, forKey: .routerCardY) ?? 340
        dynamicCards = try container.decodeIfPresent([DynamicCard].self, forKey: .dynamicCards) ?? []
        dynamicConnections = try container.decodeIfPresent([DynamicConnection].self, forKey: .dynamicConnections) ?? []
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

private enum NodeKind: String, CaseIterable, Identifiable, Codable, Hashable {
    case input
    case fm
    case router
    case output

    var id: String { rawValue }

    var label: String {
        switch self {
        case .input: return "Input Card"
        case .fm: return "Session Card"
        case .router: return "Router Card"
        case .output: return "Output Card"
        }
    }

    func deckIDPreview(using deck: Deck?) -> String {
        switch self {
        case .input:
            return "input_seed"
        case .fm:
            return deck?.deckID ?? "fm_deck_pending"
        case .router:
            return "router_main"
        case .output:
            return "output_result"
        }
    }
}

private enum CardSelection: Hashable {
    case fixed(NodeKind)
    case dynamic(UUID)
}

private enum CardSelectionStyle {
    case none
    case primary
    case secondary

    var borderWidth: CGFloat {
        switch self {
        case .none:
            return 0
        case .primary:
            return 4
        case .secondary:
            return 1
        }
    }

    var borderColor: Color {
        switch self {
        case .none:
            return .clear
        case .primary:
            return .accentColor
        case .secondary:
            return .accentColor.opacity(0.38)
        }
    }
}

private struct DeckNodeCard: View {
    let style: DeckNodeCardStyle
    let title: String
    let deckID: String
    let content: String
    let selectionStyle: CardSelectionStyle
    let showInputPort: Bool
    let showOutputPort: Bool
    var onOutputPortDragChanged: ((DragGesture.Value) -> Void)? = nil
    var onOutputPortDragEnded: ((DragGesture.Value) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if style.symbolNames.count > 1 {
                    HStack(spacing: -3) {
                        ForEach(style.symbolNames, id: \.self) { symbolName in
                            Image(systemName: symbolName)
                                .font(.system(size: symbolFontSize(for: symbolName), weight: .semibold))
                        }
                    }
                } else if let symbolName = style.symbolNames.first {
                    Image(systemName: symbolName)
                        .font(.system(size: symbolFontSize(for: symbolName), weight: .semibold))
                }
                Text(title)
                    .font(.headline)
                    .bold()
                    .lineLimit(1)
                Spacer()
            }
            .foregroundStyle(style.headerForeground)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(style.headerBackground)

            VStack(alignment: .leading, spacing: 8) {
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
        }
        .background(.regularMaterial)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(selectionStyle.borderColor, lineWidth: selectionStyle.borderWidth)
        )
        .overlay(alignment: .leading) {
            if showInputPort {
                CardPortView(kind: .input)
                    .offset(x: -7)
            }
        }
        .overlay(alignment: .trailing) {
            if showOutputPort {
                CardPortView(kind: .output)
                    .offset(x: 7)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named(playmatCoordinateSpaceName))
                            .onChanged { value in
                                onOutputPortDragChanged?(value)
                            }
                            .onEnded { value in
                                onOutputPortDragEnded?(value)
                            }
                    )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 10, x: 0, y: 5)
    }

    private func symbolFontSize(for symbolName: String) -> CGFloat {
        if symbolName == "swift" {
            return 15.6
        }
        return 13
    }
}

private enum DeckNodeCardStyle {
    case input
    case session
    case output
    case router

    var symbolNames: [String] {
        switch self {
        case .input:
            return ["swift", "iphone.and.arrow.right.inward"]
        case .session:
            return ["apple.intelligence"]
        case .output:
            return ["iphone.and.arrow.right.outward", "swift"]
        case .router:
            return ["arrow.triangle.branch"]
        }
    }

    private var baseColor: Color {
        switch self {
        case .input:
            return .green
        case .session:
            return .blue
        case .output:
            return .indigo
        case .router:
            return .orange
        }
    }

    var headerBackground: some ShapeStyle {
        baseColor.opacity(0.24)
    }

    var headerForeground: some ShapeStyle {
        baseColor.opacity(0.92)
    }
}

private enum CardPortSide {
    case input
    case output
}

private struct CardPortView: View {
    let kind: CardPortSide

    var tint: Color {
        switch kind {
        case .input: return .blue
        case .output: return .mint
        }
    }

    var body: some View {
        Circle()
            .fill(tint)
            .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: 1))
            .frame(width: 14, height: 14)
            .shadow(color: .black.opacity(0.2), radius: 3, x: 0, y: 1)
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
