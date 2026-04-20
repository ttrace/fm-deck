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
    @State private var dynamicConnections: [DynamicConnection] = makeDefaultConnections()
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
    @State private var deckIONode: NodeKind = .input
    @State private var payloadFieldDefinitions: [PayloadFieldDefinition] = makeDefaultPayloadFields()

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
                    Button("Constant Card") {
                        addStandaloneCard(type: .constant, at: playmatCenterCanvasPoint())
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
            let inputCardSize = inputCardSizeForFieldCount(payloadFieldDefinitions.count)

            ZStack {
                ZStack {
                    DotGridBackground(spacing: 24)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

                    ForEach(dynamicConnections) { connection in
                        if let start = portPoint(for: connection.source, side: .output, cardSize: cardSize),
                           let end = inputPortPoint(for: connection.target, cardSize: cardSize) {
                            ConnectionLine(start: start, end: end)
                                .stroke(.purple.opacity(0.75), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        }
                    }

                    if let pendingConnection {
                        let draggingOutputSide = pendingConnection.isDraggingOutputSide
                        ConnectionLine(start: pendingConnection.start, end: pendingConnection.current)
                            .stroke(
                                draggingOutputSide ? .purple.opacity(0.9) : .yellow.opacity(0.9),
                                style: StrokeStyle(
                                    lineWidth: 2.5,
                                    lineCap: .round,
                                    dash: draggingOutputSide ? [] : [6, 4]
                                )
                            )
                    }

                    InputPayloadCard(
                        title: "Input Card",
                        deckID: "Payload",
                        selectionStyle: selectionStyle(for: .fixed(.input)),
                        fields: $payloadFieldDefinitions,
                        onLoadJSON: importPayloadJSONFromPanel,
                        showInputPort: true,
                        showOutputPort: true,
                        onInputPortDragChanged: { value in
                            beginOrUpdateInputPortConnectionDrag(
                                target: .fixed(.input),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        },
                        onInputPortDragEnded: { value in
                            endInputPortConnectionDrag(
                                target: .fixed(.input),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        },
                        onOutputPortDragChanged: { value in
                            beginOrUpdateConnectionDrag(
                                anchor: .source(.fixed(.input)),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        },
                        onOutputPortDragEnded: { value in
                            endConnectionDrag(
                                anchor: .source(.fixed(.input)),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        }
                    )
                    .frame(width: inputCardSize.width, height: inputCardSize.height)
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
                        inputPorts: [.input, .schema, .prompt],
                        onInputPortDragChanged: { inputPort, value in
                            beginOrUpdateInputPortConnectionDrag(
                                target: .fixed(.fm, port: inputPort),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        },
                        onInputPortDragEnded: { inputPort, value in
                            endInputPortConnectionDrag(
                                target: .fixed(.fm, port: inputPort),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        },
                        onOutputPortDragChanged: { value in
                            beginOrUpdateConnectionDrag(
                                anchor: .source(.fixed(.fm)),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        },
                        onOutputPortDragEnded: { value in
                            endConnectionDrag(
                                anchor: .source(.fixed(.fm)),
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
                        onInputPortDragChanged: { _, value in
                            beginOrUpdateInputPortConnectionDrag(
                                target: .fixed(.router),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        },
                        onInputPortDragEnded: { _, value in
                            endInputPortConnectionDrag(
                                target: .fixed(.router),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        },
                        onOutputPortDragChanged: { value in
                            beginOrUpdateConnectionDrag(
                                anchor: .source(.fixed(.router)),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        },
                        onOutputPortDragEnded: { value in
                            endConnectionDrag(
                                anchor: .source(.fixed(.router)),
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
                        showOutputPort: true,
                        onInputPortDragChanged: { _, value in
                            beginOrUpdateInputPortConnectionDrag(
                                target: .fixed(.output),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        },
                        onInputPortDragEnded: { _, value in
                            endInputPortConnectionDrag(
                                target: .fixed(.output),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        },
                        onOutputPortDragChanged: { value in
                            beginOrUpdateConnectionDrag(
                                anchor: .source(.fixed(.output)),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        },
                        onOutputPortDragEnded: { value in
                            endConnectionDrag(
                                anchor: .source(.fixed(.output)),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        }
                    )
                    .frame(width: cardSize.width, height: cardSize.height)
                    .position(outputCardPosition)
                    .gesture(cardDragGesture(for: .output), including: .gesture)
                    .onTapGesture { handleCardTap(.fixed(.output)) }

                    ForEach(dynamicCards) { card in
                        DeckNodeCard(
                            style: dynamicCardStyle(card.type),
                            title: dynamicCardTitle(card.type),
                            deckID: card.deckID,
                            content: dynamicCardContent(card),
                            selectionStyle: selectionStyle(for: .dynamic(card.id)),
                            showInputPort: card.type != .constant,
                            showOutputPort: true,
                            onInputPortDragChanged: { _, value in
                                beginOrUpdateInputPortConnectionDrag(
                                    target: .dynamic(card.id),
                                    dragValue: value,
                                    cardSize: cardSize
                                )
                            },
                            onInputPortDragEnded: { _, value in
                                endInputPortConnectionDrag(
                                    target: .dynamic(card.id),
                                    dragValue: value,
                                    cardSize: cardSize
                                )
                            },
                            onOutputPortDragChanged: { value in
                                beginOrUpdateConnectionDrag(
                                    anchor: .source(.dynamic(card.id)),
                                    dragValue: value,
                                    cardSize: cardSize
                                )
                            },
                            onOutputPortDragEnded: { value in
                                endConnectionDrag(
                                    anchor: .source(.dynamic(card.id)),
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

                if connectionPickerVisible, let pendingConnection {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            dismissPendingConnectionMenu()
                        }

                    connectionCreationMenu
                        .position(canvasToView(point: pendingConnection.current))
                        .shadow(color: .black.opacity(0.18), radius: 14, x: 0, y: 8)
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
                    Button("Constant Card") {
                        addStandaloneCard(type: .constant, at: lastPointerCanvasPoint)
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
            .onChange(of: payloadFieldDefinitions.count) { oldCount, newCount in
                adjustInputCardCenterForHeightChange(oldFieldCount: oldCount, newFieldCount: newCount)
            }
            .onChange(of: connectionPickerVisible) { _, visible in
                if !visible {
                    pendingConnection = nil
                }
            }
        }
    }

    private var handPane: some View {
        VStack(spacing: 12) {
            handToolTabBar
            explorerPanel
            deckPropertiesPanel
            if deckIOPanelMode == .docked {
                deckIOPanel
                    .frame(height: 250)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Deck I/O is floating on the playmat.")
                        .foregroundStyle(.secondary)
                    Button("Dock Deck I/O") {
                        deckIOPanelMode = .docked
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            Spacer(minLength: 0)
        }
        .frame(width: 450)
    }

    private var handToolTabBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                handActionButton(symbol: "stop.fill", title: "stop", action: stopPipeline)
                handActionButton(symbol: "play.fill", title: "run", action: runPipeline)
            }
            .padding(.trailing, 2)

            Divider()
                .frame(height: 30)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    handToolChip(title: "Explorer", symbol: "square.stack.3d.up")
                    handToolChip(title: "Properties", symbol: "slider.horizontal.3")
                    handToolChip(title: "Deck I/O", symbol: "display")
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func handActionButton(symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 9, weight: .medium))
            }
            .frame(width: 34, height: 30)
        }
        .buttonStyle(.plain)
    }

    private func handToolChip(title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.04))
            .clipShape(Capsule())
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
                RichJSONViewer(title: "Session JSON", jsonText: sessionPreviewJSON)

            case .input:
                Text("Input Card はプレイマット左で入力ソースを扱います。")
                    .foregroundStyle(.secondary)
                Text("現在の入力")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(effectivePrompt.isEmpty ? "(empty)" : effectivePrompt)
                RichJSONViewer(title: "Input Payload JSON", jsonText: payloadPreviewJSON)
                RichJSONViewer(title: "Input Payload Schema", jsonText: payloadSchemaJSON)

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
                RichJSONViewer(title: "Output JSON", jsonText: outputRawJSON)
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
                Picker("Node", selection: $deckIONode) {
                    ForEach(NodeKind.allCases) { node in
                        Text(node.label).tag(node)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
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
                    ForEach(deckIOMessages.filter { $0.node == deckIONode }) { item in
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
                        Text("\(deckIONode.label) に送るメッセージをここから入力できます。")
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
                TextField("\(deckIONode.label) input...", text: $deckIOInputText)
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
            Text(deckIOPreviewText)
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

    private var connectionCreationMenu: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("New Card")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.top, 8)
                .padding(.bottom, 4)

            Button("Session Card") {
                createCardFromPendingConnection(type: .session)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)

            Button("Router Card") {
                createCardFromPendingConnection(type: .router)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)

            Button("Constant Card") {
                createCardFromPendingConnection(type: .constant)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)

            Divider()
                .padding(.vertical, 4)

            Button("Cancel") {
                dismissPendingConnectionMenu()
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
            .padding(.top, 2)
        }
        .frame(width: 156, alignment: .leading)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.white.opacity(0.42), lineWidth: 1)
        )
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

    private var deckIOPreviewText: String {
        switch deckIONode {
        case .input:
            return payloadPreviewJSON
        case .fm:
            let object: [String: Any] = [
                "deckID": effectiveFMDeckID,
                "name": effectiveFMName,
                "kind": effectiveDeckKindLabel,
                "prompt": effectivePrompt,
                "notes": effectiveFMNotes
            ]
            return prettifiedJSONString(from: object) ?? "{}"
        case .router:
            let object: [String: Any] = [
                "routingMode": routingMode.rawValue,
                "jsonPath": routingJSONPath
            ]
            return prettifiedJSONString(from: object) ?? "{}"
        case .output:
            return outputRawJSON
        }
    }

    private var payloadPreviewJSON: String {
        let object = payloadJSONObject()
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    private var payloadSchemaJSON: String {
        let object = payloadSchemaJSONObject()
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    private var sessionPreviewJSON: String {
        let object: [String: Any] = [
            "deckID": effectiveFMDeckID,
            "name": effectiveFMName,
            "kind": effectiveDeckKind.rawValue,
            "prompt": effectivePrompt,
            "notes": effectiveFMNotes,
            "guide": [
                "id": store.activeDeck?.guide.id ?? "@Guide",
                "purpose": store.activeDeck?.guide.purpose ?? ""
            ],
            "generable": [
                "id": store.activeDeck?.generable.id ?? "@Generable",
                "format": store.activeDeck?.generable.outputFormat ?? "json"
            ]
        ]
        return prettifiedJSONString(from: object) ?? "{}"
    }

    private func syncDraftsFromActiveDeck() {
        if let deck = store.activeDeck {
            fmNameDraft = deck.title
            fmDeckKindDraft = deck.kind
            fmPromptDraft = deck.prompt
            fmNotesDraft = deck.notes
        }
    }

    private func importPayloadJSONFromPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.title = "Load Payload JSON"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let object = try JSONSerialization.jsonObject(with: data, options: [])
            guard let dict = object as? [String: Any] else {
                throw PayloadImportError.topLevelNotObject
            }
            payloadFieldDefinitions = dict.keys.sorted().map { key in
                PayloadFieldDefinition(
                    name: key,
                    type: inferPayloadValueType(from: dict[key] ?? NSNull()),
                    defaultValue: stringifyPayloadDefaultValue(dict[key] ?? NSNull())
                )
            }
        } catch {
            showAlert(title: "Payload Import Failed", message: error.localizedDescription)
        }
    }

    private func payloadJSONObject() -> [String: Any] {
        var object: [String: Any] = [:]
        for field in payloadFieldDefinitions {
            let key = field.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            object[key] = convertPayloadDefaultValue(field)
        }
        return object
    }

    private func payloadSchemaJSONObject() -> [String: Any] {
        var properties: [String: Any] = [:]
        var required: [String] = []
        for field in payloadFieldDefinitions {
            let key = field.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }

            var descriptor: [String: Any] = [
                "type": field.type.jsonSchemaType
            ]
            descriptor["default"] = convertPayloadDefaultValue(field)
            properties[key] = descriptor
            required.append(key)
        }

        return [
            "$schema": "https://json-schema.org/draft/2020-12/schema",
            "type": "object",
            "additionalProperties": false,
            "properties": properties,
            "required": required
        ]
    }

    private func convertPayloadDefaultValue(_ field: PayloadFieldDefinition) -> Any {
        let text = field.defaultValue.trimmingCharacters(in: .whitespacesAndNewlines)
        switch field.type {
        case .string:
            return field.defaultValue
        case .number:
            return Double(text) ?? 0
        case .boolean:
            let normalized = text.lowercased()
            return normalized == "true" || normalized == "1" || normalized == "yes"
        case .object:
            guard let data = text.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data, options: []),
                  object is [String: Any] else {
                return [String: Any]()
            }
            return object
        case .array:
            guard let data = text.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data, options: []),
                  object is [Any] else {
                return [Any]()
            }
            return object
        case .null:
            return NSNull()
        }
    }

    private func inferPayloadValueType(from value: Any) -> PayloadValueType {
        switch value {
        case is String:
            return .string
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .boolean
            }
            return .number
        case is NSNull:
            return .null
        case is [String: Any]:
            return .object
        case is [Any]:
            return .array
        default:
            return .string
        }
    }

    private func stringifyPayloadDefaultValue(_ value: Any) -> String {
        switch value {
        case let string as String:
            return string
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return number.boolValue ? "true" : "false"
            }
            return number.stringValue
        case is NSNull:
            return ""
        case let object as [String: Any]:
            if let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
               let text = String(data: data, encoding: .utf8) {
                return text
            }
            return "{}"
        case let array as [Any]:
            if let data = try? JSONSerialization.data(withJSONObject: array, options: []),
               let text = String(data: data, encoding: .utf8) {
                return text
            }
            return "[]"
        default:
            return "\(value)"
        }
    }

    private func prettifiedJSONString(from object: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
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
        dynamicConnections = makeDefaultConnections()
        pendingConnection = nil
        connectionPickerVisible = false
        hasInitializedCardLayout = false
        routingMode = .full
        routingJSONPath = "$"
        deckIOPanelMode = .docked
        deckIOPanelPosition = CGPoint(x: 420, y: 170)
        deckIONode = .input
        deckIOMessages = []
        deckIOInputText = ""
        payloadFieldDefinitions = makeDefaultPayloadFields()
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
            outputRawJSON: outputRawJSON,
            payloadFieldDefinitions: payloadFieldDefinitions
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
        payloadFieldDefinitions = payload.payloadFieldDefinitions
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
            case .constant:
                selectedNode = .input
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

    private func canvasToView(point: CGPoint) -> CGPoint {
        CGPoint(
            x: (point.x * playmatScale) + playmatOffset.width,
            y: (point.y * playmatScale) + playmatOffset.height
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

    private func dynamicCardStyle(_ type: DynamicCardType) -> DeckNodeCardStyle {
        switch type {
        case .session:
            return .session
        case .router:
            return .router
        case .constant:
            return .constant
        }
    }

    private func dynamicCardTitle(_ type: DynamicCardType) -> String {
        switch type {
        case .session:
            return "Session Card"
        case .router:
            return "Router Card"
        case .constant:
            return "Constant Card"
        }
    }

    private func dynamicCardContent(_ card: DynamicCard) -> String {
        switch card.type {
        case .session:
            return "dynamic session"
        case .router:
            return "dynamic router"
        case .constant:
            return "\(card.constantName): \(card.constantType) = \(card.constantValue.isEmpty ? "\"\"" : card.constantValue)"
        }
    }

    private func beginOrUpdateConnectionDrag(
        anchor: ConnectionDragAnchor,
        dragValue: DragGesture.Value,
        cardSize: CGSize,
        detachedTarget: ConnectionTarget? = nil
    ) {
        let start: CGPoint?
        switch anchor {
        case .source(let source):
            start = portPoint(for: source, side: .output, cardSize: cardSize)
        case .target(let target):
            start = inputPortPoint(for: target, cardSize: cardSize)
        }
        guard let start else { return }
        let current = viewToCanvas(point: dragValue.location)
        pendingConnection = PendingConnection(anchor: anchor, start: start, current: current, detachedTarget: detachedTarget)
    }

    private func beginOrUpdateInputPortConnectionDrag(
        target: ConnectionTarget,
        dragValue: DragGesture.Value,
        cardSize: CGSize
    ) {
        if let existing = dynamicConnections.first(where: { $0.target == target }) {
            beginOrUpdateConnectionDrag(
                anchor: .source(existing.source),
                dragValue: dragValue,
                cardSize: cardSize,
                detachedTarget: target
            )
            return
        }
        beginOrUpdateConnectionDrag(
            anchor: .target(target),
            dragValue: dragValue,
            cardSize: cardSize
        )
    }

    private func endInputPortConnectionDrag(
        target: ConnectionTarget,
        dragValue: DragGesture.Value,
        cardSize: CGSize
    ) {
        if let existing = dynamicConnections.first(where: { $0.target == target }) {
            endConnectionDrag(
                anchor: .source(existing.source),
                dragValue: dragValue,
                cardSize: cardSize,
                detachedTarget: target
            )
            return
        }
        endConnectionDrag(
            anchor: .target(target),
            dragValue: dragValue,
            cardSize: cardSize
        )
    }

    private func endConnectionDrag(
        anchor: ConnectionDragAnchor,
        dragValue: DragGesture.Value,
        cardSize: CGSize,
        detachedTarget: ConnectionTarget? = nil
    ) {
        beginOrUpdateConnectionDrag(anchor: anchor, dragValue: dragValue, cardSize: cardSize, detachedTarget: detachedTarget)
        guard let pendingConnection else { return }

        if let resolved = resolveConnectionDrop(for: pendingConnection, cardSize: cardSize) {
            if let previousTarget = pendingConnection.detachedTarget, resolved.target != previousTarget {
                removeConnection(to: previousTarget)
            }
            connect(source: resolved.source, target: resolved.target)
            dismissPendingConnectionMenu()
            return
        }

        if let previousTarget = pendingConnection.detachedTarget {
            removeConnection(to: previousTarget)
            dismissPendingConnectionMenu()
            return
        }

        switch anchor {
        case .source:
            connectionPickerVisible = true
        case .target:
            dismissPendingConnectionMenu()
        }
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
        let allSelections: [CardSelection] = [.fixed(.input), .fixed(.fm), .fixed(.router), .fixed(.output)] + dynamicCards.map { .dynamic($0.id) }
        guard let bounds = boundsForSelections(allSelections) else { return }

        let contentWidth = max(bounds.width, 1)
        let contentHeight = max(bounds.height, 1)
        let padding: CGFloat = 48
        let availableWidth = max(playmatSize.width - (padding * 2), 1)
        let availableHeight = max(playmatSize.height - (padding * 2), 1)
        let fittedScale = clampPlaymatScale(min(availableWidth / contentWidth, availableHeight / contentHeight))
        let contentCenter = CGPoint(x: bounds.midX, y: bounds.midY)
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
        guard let bounds = boundsForSelections(selectedCards) else { return }
        let contentWidth = max(bounds.width, 1)
        let contentHeight = max(bounds.height, 1)
        let padding: CGFloat = 80
        let availableWidth = max(playmatSize.width - (padding * 2), 1)
        let availableHeight = max(playmatSize.height - (padding * 2), 1)
        let targetScale = clampPlaymatScale(min(availableWidth / contentWidth, availableHeight / contentHeight))
        let contentCenter = CGPoint(x: bounds.midX, y: bounds.midY)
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

    private func cardSize(for selection: CardSelection) -> CGSize {
        switch selection {
        case .fixed(let node):
            if node == .input {
                return inputCardSizeForFieldCount(payloadFieldDefinitions.count)
            }
            return CGSize(width: 250, height: 184)
        case .dynamic:
            return CGSize(width: 250, height: 184)
        }
    }

    private func boundsForSelections(_ selections: [CardSelection]) -> CGRect? {
        let centers = selections.compactMap { selection -> (CGPoint, CGSize)? in
            guard let center = centerPoint(for: selection) else { return nil }
            return (center, cardSize(for: selection))
        }
        guard let first = centers.first else { return nil }

        var minX = first.0.x - (first.1.width * 0.5)
        var maxX = first.0.x + (first.1.width * 0.5)
        var minY = first.0.y - (first.1.height * 0.5)
        var maxY = first.0.y + (first.1.height * 0.5)

        for (center, size) in centers.dropFirst() {
            minX = min(minX, center.x - (size.width * 0.5))
            maxX = max(maxX, center.x + (size.width * 0.5))
            minY = min(minY, center.y - (size.height * 0.5))
            maxY = max(maxY, center.y + (size.height * 0.5))
        }

        return CGRect(x: minX, y: minY, width: max(maxX - minX, 1), height: max(maxY - minY, 1))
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
        guard case .source(let source) = pendingConnection.anchor else {
            dismissPendingConnectionMenu()
            return
        }
        let card = DynamicCard(type: type, position: pendingConnection.current)
        dynamicCards.append(card)
        connect(source: source, target: .dynamic(card.id))
        dismissPendingConnectionMenu()
    }

    private func dismissPendingConnectionMenu() {
        pendingConnection = nil
        connectionPickerVisible = false
    }

    private func resolveConnectionDrop(
        for pending: PendingConnection,
        cardSize: CGSize
    ) -> (source: ConnectionSource, target: ConnectionTarget)? {
        let dropPoint = pending.current
        let snapDistance: CGFloat = 34

        switch pending.anchor {
        case .source(let source):
            guard let target = nearestInputTarget(
                to: dropPoint,
                excluding: source,
                cardSize: cardSize,
                maxDistance: snapDistance
            ) else {
                return nil
            }
            return (source, target)
        case .target(let target):
            guard let source = nearestOutputSource(
                to: dropPoint,
                excluding: target.source,
                cardSize: cardSize,
                maxDistance: snapDistance
            ) else {
                return nil
            }
            return (source, target)
        }
    }

    private func connect(source: ConnectionSource, target: ConnectionTarget) {
        guard source != target.source else { return }
        guard hasInputPort(target) else { return }
        guard hasOutputPort(source) else { return }

        removeConnection(to: target)
        if dynamicConnections.contains(where: { $0.source == source && $0.target == target }) {
            return
        }
        dynamicConnections.append(DynamicConnection(source: source, target: target))
    }

    private func removeConnection(to target: ConnectionTarget) {
        dynamicConnections.removeAll { $0.target == target }
    }

    private func nearestInputTarget(
        to point: CGPoint,
        excluding excluded: ConnectionSource,
        cardSize: CGSize,
        maxDistance: CGFloat
    ) -> ConnectionTarget? {
        var best: (target: ConnectionTarget, distance: CGFloat)?
        for source in allConnectionSources() where source != excluded {
            for target in inputTargets(for: source) {
                guard let port = inputPortPoint(for: target, cardSize: cardSize) else { continue }
                let distance = hypot(port.x - point.x, port.y - point.y)
                guard distance <= maxDistance else { continue }
                if let currentBest = best {
                    if distance < currentBest.distance {
                        best = (target, distance)
                    }
                } else {
                    best = (target, distance)
                }
            }
        }
        return best?.target
    }

    private func nearestOutputSource(
        to point: CGPoint,
        excluding excluded: ConnectionSource,
        cardSize: CGSize,
        maxDistance: CGFloat
    ) -> ConnectionSource? {
        var best: (source: ConnectionSource, distance: CGFloat)?
        for candidate in allConnectionSources() where candidate != excluded {
            if !hasOutputPort(candidate) { continue }
            guard let port = portPoint(for: candidate, side: .output, cardSize: cardSize) else { continue }
            let distance = hypot(port.x - point.x, port.y - point.y)
            guard distance <= maxDistance else { continue }
            if let currentBest = best {
                if distance < currentBest.distance {
                    best = (candidate, distance)
                }
            } else {
                best = (candidate, distance)
            }
        }
        return best?.source
    }

    private func allConnectionSources() -> [ConnectionSource] {
        [.fixed(.input), .fixed(.fm), .fixed(.router), .fixed(.output)] + dynamicCards.map { .dynamic($0.id) }
    }

    private func inputTargets(for source: ConnectionSource) -> [ConnectionTarget] {
        switch source {
        case .fixed(.fm):
            return [
                ConnectionTarget(source: source, port: .input),
                ConnectionTarget(source: source, port: .schema),
                ConnectionTarget(source: source, port: .prompt)
            ]
        default:
            guard hasInputPort(ConnectionTarget(source: source, port: .default)) else { return [] }
            return [ConnectionTarget(source: source, port: .default)]
        }
    }

    private func hasInputPort(_ target: ConnectionTarget) -> Bool {
        let normalizedPort = target.normalizedPort
        switch target.source {
        case .fixed:
            if case .fixed(.fm) = target.source {
                return [.input, .schema, .prompt].contains(normalizedPort)
            }
            return normalizedPort == .default
        case .dynamic(let id):
            guard let card = dynamicCards.first(where: { $0.id == id }) else { return false }
            guard card.type != .constant else { return false }
            return normalizedPort == .default
        }
    }

    private func hasOutputPort(_ source: ConnectionSource) -> Bool {
        switch source {
        case .fixed:
            return true
        case .dynamic(let id):
            return dynamicCards.contains(where: { $0.id == id })
        }
    }

    private func cardCenter(for source: ConnectionSource) -> CGPoint? {
        switch source {
        case .fixed(let node):
            return cardPosition(for: node)
        case .dynamic(let id):
            return dynamicCards.first(where: { $0.id == id })?.position
        }
    }

    private func connectionCardSize(for source: ConnectionSource, defaultCardSize: CGSize) -> CGSize? {
        switch source {
        case .fixed(let node):
            if node == .input {
                return inputCardSizeForFieldCount(payloadFieldDefinitions.count)
            }
            return defaultCardSize
        case .dynamic(let id):
            guard dynamicCards.contains(where: { $0.id == id }) else { return nil }
            return defaultCardSize
        }
    }

    private func portPoint(for source: ConnectionSource, side: CardPortSide, cardSize: CGSize) -> CGPoint? {
        guard let center = cardCenter(for: source) else { return nil }
        guard let resolvedCardSize = connectionCardSize(for: source, defaultCardSize: cardSize) else { return nil }
        return portPoint(for: center, side: side, cardSize: resolvedCardSize)
    }

    private func inputPortPoint(for target: ConnectionTarget, cardSize: CGSize) -> CGPoint? {
        guard hasInputPort(target) else { return nil }
        guard let center = cardCenter(for: target.source) else { return nil }
        guard let resolvedCardSize = connectionCardSize(for: target.source, defaultCardSize: cardSize) else { return nil }
        let base = portPoint(for: center, side: .input, cardSize: resolvedCardSize)
        let normalizedPort = target.normalizedPort

        if case .fixed(.fm) = target.source {
            let orderedPorts: [ConnectionInputPort] = [.input, .schema, .prompt]
            guard let index = orderedPorts.firstIndex(of: normalizedPort) else { return nil }
            let spacing: CGFloat = 24
            let offset = (CGFloat(index) - 1) * spacing
            return CGPoint(x: base.x, y: base.y + offset)
        }

        return base
    }

    private func inputCardSizeForFieldCount(_ count: Int) -> CGSize {
        let width: CGFloat = 500
        let rowCount = max(count, 1)
        let headerHeight: CGFloat = 44
        let toolbarHeight: CGFloat = 30
        let rowHeight: CGFloat = 34
        let addRowHeight: CGFloat = 30
        let paddingsAndGaps: CGFloat = 30
        let height = headerHeight + toolbarHeight + (CGFloat(rowCount) * rowHeight) + addRowHeight + paddingsAndGaps
        return CGSize(width: width, height: min(max(height, 142), 520))
    }

    private func adjustInputCardCenterForHeightChange(oldFieldCount: Int, newFieldCount: Int) {
        let oldHeight = inputCardSizeForFieldCount(oldFieldCount).height
        let newHeight = inputCardSizeForFieldCount(newFieldCount).height
        let topEdgeY = inputCardPosition.y - (oldHeight * 0.5)
        inputCardPosition.y = topEdgeY + (newHeight * 0.5)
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

    private func stopPipeline() {
        deckIOMessages.append(DeckIOMessage(node: .fm, role: .assistant, text: "[prototype] stop requested"))
    }

    private func runPipeline() {
        deckIOMessages.append(DeckIOMessage(node: .fm, role: .assistant, text: "[prototype] run requested"))
    }

    private func sendDeckIOInput() {
        let text = deckIOInputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        deckIOMessages.append(DeckIOMessage(node: deckIONode, role: .user, text: text))
        deckIOMessages.append(DeckIOMessage(node: deckIONode, role: .assistant, text: "[prototype] queued to \(deckIONode.label)"))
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

private enum PayloadValueType: String, CaseIterable, Codable, Hashable {
    case string
    case number
    case boolean
    case object
    case array
    case null

    var label: String { rawValue }

    var jsonSchemaType: String { rawValue }
}

private struct PayloadFieldDefinition: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var type: PayloadValueType
    var defaultValue: String

    init(id: UUID = UUID(), name: String, type: PayloadValueType, defaultValue: String) {
        self.id = id
        self.name = name
        self.type = type
        self.defaultValue = defaultValue
    }
}

private func makeDefaultPayloadFields() -> [PayloadFieldDefinition] {
    [
        PayloadFieldDefinition(name: "userMessage", type: .string, defaultValue: ""),
        PayloadFieldDefinition(name: "intent", type: .string, defaultValue: "general")
    ]
}

private func makeDefaultConnections() -> [DynamicConnection] {
    [
        DynamicConnection(source: .fixed(.input), target: .fixed(.fm, port: .input)),
        DynamicConnection(source: .fixed(.fm), target: .fixed(.router)),
        DynamicConnection(source: .fixed(.router), target: .fixed(.output))
    ]
}

private enum PayloadImportError: LocalizedError {
    case topLevelNotObject

    var errorDescription: String? {
        switch self {
        case .topLevelNotObject:
            return "Top-level JSON object is required."
        }
    }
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
    let node: NodeKind
    let role: Role
    let text: String
}

private enum DynamicCardType: String, Codable {
    case session
    case router
    case constant
}

private struct DynamicCard: Identifiable, Codable {
    let id: UUID
    var type: DynamicCardType
    var positionX: Double
    var positionY: Double
    var deckID: String
    var constantName: String
    var constantType: String
    var constantValue: String

    init(id: UUID = UUID(), type: DynamicCardType, position: CGPoint) {
        self.id = id
        self.type = type
        self.positionX = position.x
        self.positionY = position.y
        self.deckID = "\(type.rawValue)_\(id.uuidString.lowercased().prefix(6))"
        self.constantName = "prompt"
        self.constantType = "string"
        self.constantValue = ""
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

private enum ConnectionInputPort: String, Codable, Hashable, CaseIterable {
    case `default`
    case input
    case schema
    case prompt

    var label: String {
        switch self {
        case .default:
            return "input"
        case .input:
            return "input"
        case .schema:
            return "schema"
        case .prompt:
            return "prompt"
        }
    }
}

private struct ConnectionTarget: Codable, Hashable {
    var source: ConnectionSource
    var port: ConnectionInputPort

    init(source: ConnectionSource, port: ConnectionInputPort = .default) {
        self.source = source
        self.port = port
    }

    var normalizedPort: ConnectionInputPort {
        if case .fixed(.fm) = source, port == .default {
            return .input
        }
        return port
    }

    static func fixed(_ node: NodeKind, port: ConnectionInputPort = .default) -> ConnectionTarget {
        ConnectionTarget(source: .fixed(node), port: port)
    }

    static func dynamic(_ id: UUID, port: ConnectionInputPort = .default) -> ConnectionTarget {
        ConnectionTarget(source: .dynamic(id), port: port)
    }
}

private struct DynamicConnection: Identifiable, Codable {
    let id: UUID
    var source: ConnectionSource
    var target: ConnectionTarget

    enum CodingKeys: String, CodingKey {
        case id
        case source
        case target
        case targetCardID
    }

    init(id: UUID = UUID(), source: ConnectionSource, target: ConnectionTarget) {
        self.id = id
        self.source = source
        self.target = target
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        source = try container.decode(ConnectionSource.self, forKey: .source)
        if let target = try container.decodeIfPresent(ConnectionTarget.self, forKey: .target) {
            self.target = target
            return
        }
        if let legacyTarget = try container.decodeIfPresent(ConnectionSource.self, forKey: .target) {
            target = ConnectionTarget(source: legacyTarget)
            return
        }
        if let legacyTargetCardID = try container.decodeIfPresent(UUID.self, forKey: .targetCardID) {
            target = .dynamic(legacyTargetCardID)
            return
        }
        target = .fixed(.output)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(source, forKey: .source)
        try container.encode(target, forKey: .target)
    }
}

private enum ConnectionDragAnchor {
    case source(ConnectionSource)
    case target(ConnectionTarget)

    var source: ConnectionSource {
        switch self {
        case .source(let source):
            return source
        case .target(let target):
            return target.source
        }
    }

    var side: CardPortSide {
        switch self {
        case .source:
            return .output
        case .target:
            return .input
        }
    }
}

private struct PendingConnection {
    var anchor: ConnectionDragAnchor
    var start: CGPoint
    var current: CGPoint
    var detachedTarget: ConnectionTarget? = nil

    var isDraggingOutputSide: Bool {
        if case .source = anchor {
            return true
        }
        return false
    }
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
    var payloadFieldDefinitions: [PayloadFieldDefinition]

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
        case payloadFieldDefinitions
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
        outputRawJSON: String,
        payloadFieldDefinitions: [PayloadFieldDefinition]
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
        self.payloadFieldDefinitions = payloadFieldDefinitions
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
        payloadFieldDefinitions = try container.decodeIfPresent([PayloadFieldDefinition].self, forKey: .payloadFieldDefinitions) ?? makeDefaultPayloadFields()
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
            return 4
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

private struct InputPayloadCard: View {
    private let formFontSize: CGFloat = 10
    private let nameColumnWidth: CGFloat = 120
    private let typeColumnWidth: CGFloat = 80
    private let valueColumnWidth: CGFloat = 250

    let title: String
    let deckID: String
    let selectionStyle: CardSelectionStyle
    @Binding var fields: [PayloadFieldDefinition]
    let onLoadJSON: () -> Void
    let showInputPort: Bool
    let showOutputPort: Bool
    var onInputPortDragChanged: ((DragGesture.Value) -> Void)? = nil
    var onInputPortDragEnded: ((DragGesture.Value) -> Void)? = nil
    var onOutputPortDragChanged: ((DragGesture.Value) -> Void)? = nil
    var onOutputPortDragEnded: ((DragGesture.Value) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: -3) {
                    Image(systemName: "swift")
                        .font(.system(size: 15.6, weight: .semibold))
                    Image(systemName: "iphone.and.arrow.right.inward")
                        .font(.system(size: 13, weight: .semibold))
                }
                Text(title)
                    .font(.headline)
                    .bold()
                    .lineLimit(1)
                Spacer()
            }
            .foregroundStyle(DeckNodeCardStyle.input.headerForeground)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(DeckNodeCardStyle.input.headerBackground)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(deckID)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        onLoadJSON()
                    } label: {
                        Label("Load", systemImage: "document.badge.arrow.up.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach($fields) { $field in
                            let errorMessage = validationMessage(for: field)
                            HStack(spacing: 4) {
                                TextField("name", text: $field.name)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: formFontSize))
                                    .frame(width: nameColumnWidth, alignment: .leading)
                                Picker(selection: $field.type) {
                                    ForEach(PayloadValueType.allCases, id: \.self) { type in
                                        Text(type.label).tag(type)
                                    }
                                } label: {
                                    EmptyView()
                                }
                                .pickerStyle(.menu)
                                .labelsHidden()
                                .frame(width: typeColumnWidth)
                                .font(.system(size: formFontSize))
                                TextField("initial", text: $field.defaultValue)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: formFontSize))
                                    .frame(width: valueColumnWidth, alignment: .leading)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .stroke(errorMessage == nil ? Color.clear : Color.red.opacity(0.7), lineWidth: 1)
                                    }
                                    .overlay(alignment: .trailing) {
                                        if let errorMessage {
                                            Image(systemName: "exclamationmark.triangle.fill")
                                                .font(.system(size: 9, weight: .semibold))
                                                .foregroundStyle(.red)
                                                .padding(.trailing, 8)
                                                .help(errorMessage)
                                        }
                                    }
                                Button {
                                    removeField(id: field.id)
                                } label: {
                                    Image(systemName: "minus.circle")
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.red)
                            }
                        }
                    }
                    .padding(.trailing, 4)
                }
                .frame(maxHeight: min(CGFloat(max(fields.count, 1)) * 34 + 8, 220))

                HStack {
                    Button {
                        addField()
                    } label: {
                        Label("Add", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Spacer()
                }
            }
            .padding(10)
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
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named(playmatCoordinateSpaceName))
                            .onChanged { value in
                                onInputPortDragChanged?(value)
                            }
                            .onEnded { value in
                                onInputPortDragEnded?(value)
                            }
                    )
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

    private func addField() {
        fields.append(PayloadFieldDefinition(name: "field_\(fields.count + 1)", type: .string, defaultValue: ""))
    }

    private func removeField(id: UUID) {
        fields.removeAll { $0.id == id }
    }

    private func validationMessage(for field: PayloadFieldDefinition) -> String? {
        let text = field.defaultValue.trimmingCharacters(in: .whitespacesAndNewlines)
        switch field.type {
        case .string:
            return nil
        case .number:
            return Double(text) == nil ? "number expected (e.g. 42 or 3.14)" : nil
        case .boolean:
            let normalized = text.lowercased()
            return (normalized == "true" || normalized == "false") ? nil : "boolean expected: true / false"
        case .object:
            guard let data = text.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data, options: []),
                  object is [String: Any] else {
                return "object JSON expected (e.g. {\"key\":\"value\"})"
            }
            return nil
        case .array:
            guard let data = text.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data, options: []),
                  object is [Any] else {
                return "array JSON expected (e.g. [1,2,3])"
            }
            return nil
        case .null:
            return (text.isEmpty || text.lowercased() == "null") ? nil : "null type expects empty or \"null\""
        }
    }
}

private enum JSONViewerMode: String, CaseIterable {
    case form
    case raw
}

private struct RichJSONViewer: View {
    let title: String
    let jsonText: String
    @State private var mode: JSONViewerMode = .form

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Viewer", selection: $mode) {
                    Text("Form").tag(JSONViewerMode.form)
                    Text("Raw").tag(JSONViewerMode.raw)
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
            }

            switch mode {
            case .form:
                formView
            case .raw:
                rawView
            }
        }
    }

    private var formView: some View {
        Group {
            if let root = parseJSONObjectOrArray(from: jsonText) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(flatten(root: root)) { line in
                            HStack(alignment: .top, spacing: 6) {
                                Text(String(repeating: "  ", count: line.indent))
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.clear)
                                Text(line.key)
                                    .font(.system(.caption, design: .monospaced))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.blue.opacity(0.14))
                                    .clipShape(Capsule())
                                Text(line.value)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(line.valueColor)
                                    .textSelection(.enabled)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
                .frame(maxHeight: 180)
                .padding(8)
                .background(Color.black.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                Text("JSONが不正です。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.black.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private var rawView: some View {
        Text(jsonText)
            .font(.system(.caption, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(Color.black.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func parseJSONObjectOrArray(from text: String) -> Any? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [])
    }

    private func flatten(root: Any) -> [RichJSONLine] {
        var output: [RichJSONLine] = []
        appendLines(for: root, key: "root", indent: 0, to: &output)
        return output
    }

    private func appendLines(for value: Any, key: String, indent: Int, to output: inout [RichJSONLine]) {
        if let dict = value as? [String: Any] {
            output.append(RichJSONLine(key: key, value: "{...}", indent: indent, valueColor: .secondary))
            for childKey in dict.keys.sorted() {
                appendLines(for: dict[childKey] as Any, key: childKey, indent: indent + 1, to: &output)
            }
            return
        }

        if let array = value as? [Any] {
            output.append(RichJSONLine(key: key, value: "[\(array.count)]", indent: indent, valueColor: .secondary))
            for (index, child) in array.enumerated() {
                appendLines(for: child, key: "[\(index)]", indent: indent + 1, to: &output)
            }
            return
        }

        if value is NSNull {
            output.append(RichJSONLine(key: key, value: "null", indent: indent, valueColor: .gray))
            return
        }

        if let boolNumber = value as? NSNumber, CFGetTypeID(boolNumber) == CFBooleanGetTypeID() {
            output.append(RichJSONLine(key: key, value: boolNumber.boolValue ? "true" : "false", indent: indent, valueColor: .orange))
            return
        }

        if let number = value as? NSNumber {
            output.append(RichJSONLine(key: key, value: number.stringValue, indent: indent, valueColor: .mint))
            return
        }

        let text = value as? String ?? "\(value)"
        output.append(RichJSONLine(key: key, value: "\"\(text)\"", indent: indent, valueColor: .indigo))
    }
}

private struct RichJSONLine: Identifiable {
    let id = UUID()
    let key: String
    let value: String
    let indent: Int
    let valueColor: Color
}

private struct DeckNodeCard: View {
    let style: DeckNodeCardStyle
    let title: String
    let deckID: String
    let content: String
    let selectionStyle: CardSelectionStyle
    let showInputPort: Bool
    let showOutputPort: Bool
    var inputPorts: [ConnectionInputPort] = [.default]
    var onInputPortDragChanged: ((ConnectionInputPort, DragGesture.Value) -> Void)? = nil
    var onInputPortDragEnded: ((ConnectionInputPort, DragGesture.Value) -> Void)? = nil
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
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(inputPorts, id: \.self) { inputPort in
                        HStack(spacing: 6) {
                            CardPortView(kind: .input)
                                .highPriorityGesture(
                                    DragGesture(minimumDistance: 1, coordinateSpace: .named(playmatCoordinateSpaceName))
                                        .onChanged { value in
                                            onInputPortDragChanged?(inputPort, value)
                                        }
                                        .onEnded { value in
                                            onInputPortDragEnded?(inputPort, value)
                                        }
                                )
                            if inputPorts.count > 1 {
                                Text(inputPort.label)
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .offset(x: -7)
                .padding(.vertical, 12)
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
    case constant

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
        case .constant:
            return ["character"]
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
        case .constant:
            return .red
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
