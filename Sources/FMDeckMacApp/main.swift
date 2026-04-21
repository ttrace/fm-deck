import SwiftUI
import DeckCore
import Foundation
import AppKit
import UniformTypeIdentifiers
import FoundationModels

private let playmatCoordinateSpaceName = "playmatView"
private let allFixedNodes: [NodeKind] = [.input, .schema, .fm, .router, .output]

@main
struct FMDeckMacAppEntry: App {
    private let minPlaymatScale: CGFloat = 0.5
    private let maxPlaymatScale: CGFloat = 2.5
    private let pinchZoomSensitivity: CGFloat = 0.8

    @State private var store = DeckWorkbenchStore()
    @State private var selectedNode: NodeKind = .fm
    @State private var selectedCards: [CardSelection] = [.fixed(.fm)]
    @State private var deletedFixedNodes: Set<NodeKind> = []

    @State private var fmNameDraft: String = "Session Card"
    @State private var fmDeckKindDraft: Deck.DeckKind = .schema
    @State private var fmPromptDraft: String = ""
    @State private var fmNotesDraft: String = ""
    @State private var sessionMessageDraft: String = ""
    @State private var sessionSchemaDraft: String = ""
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
    @State private var schemaCardPosition: CGPoint = CGPoint(x: 380, y: 340)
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
    @State private var dynamicCards: [DynamicCard] = []
    @State private var dynamicConnections: [DynamicConnection] = makeDefaultConnections()
    @State private var pendingConnection: PendingConnection?
    @State private var connectionPickerVisible = false
    @State private var playmatSize: CGSize = .zero
    @State private var inputPortPointOverrides: [ConnectionTarget: CGPoint] = [:]
    @State private var outputPortPointOverrides: [ConnectionSource: CGPoint] = [:]
    @State private var deckIOPanelMode: DeckIOPanelMode = .docked
    @State private var deckIOPanelPosition: CGPoint = CGPoint(x: 420, y: 170)
    @State private var draggingDeckIOPanel = false
    @State private var deckIOPanelDragStartPosition: CGPoint = .zero
    @State private var deckIOInputText: String = ""
    @State private var deckIOMessages: [DeckIOMessage] = []
    @State private var pipelineTask: Task<Void, Never>? = nil
    @State private var isPipelineRunning = false
    @State private var pipelineTimedOut = false
    @State private var sessionRunStartedAt: Date? = nil
    @State private var sessionLastRunDuration: TimeInterval? = nil
    @State private var sessionTimeoutOption: SessionTimeoutOption = .untilContextWindowExhausted
    @State private var sessionCustomTimeoutSeconds: String = "30"
    @State private var deckIONode: NodeKind = .input
    @State private var payloadFieldDefinitions: [PayloadFieldDefinition] = makeDefaultPayloadFields()
    @State private var schemaFieldDefinitions: [PayloadFieldDefinition] = makeDefaultPayloadFields()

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
            .onDeleteCommand {
                deleteSelectedCards()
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
                    Button("Schema Card") {
                        addStandaloneCard(type: .schema, at: playmatCenterCanvasPoint())
                    }
                    Button("Session Card") {
                        addStandaloneCard(type: .session, at: playmatCenterCanvasPoint())
                    }
                    Button("Router Card") {
                        addStandaloneCard(type: .router, at: playmatCenterCanvasPoint())
                    }
                    Button("Merge Card") {
                        addStandaloneCard(type: .merge, at: playmatCenterCanvasPoint())
                    }
                    Button("Constant Card") {
                        addStandaloneCard(type: .constant, at: playmatCenterCanvasPoint())
                    }
                }
                Button("Delete Selected Cards") {
                    deleteSelectedCards()
                }
                .keyboardShortcut(.delete, modifiers: [])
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
                .keyboardShortcut("1", modifiers: .command)
            }
        }
    }

    private var playmatPane: some View {
        GeometryReader { geo in
            let cardSize = CGSize(width: 250, height: 184)
            let inputCardSize = inputCardSizeForFieldCount(payloadFieldDefinitions.count)
            let schemaCardSize = schemaCardSizeForFieldCount(schemaFieldDefinitions.count)
            let sessionCardSize = self.sessionCardSize()
            let routerCardSize = self.routerCardSize()

            ZStack {
                ZStack {
                    DotGridBackground(spacing: 24)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

                    ForEach(dynamicConnections.filter(shouldRenderConnection)) { connection in
                        if let start = portPoint(for: connection.source, side: .output, cardSize: cardSize),
                           let end = inputPortPoint(for: connection.target, cardSize: cardSize) {
                            let isTypeMismatch = connectionHasTypeMismatch(connection)
                            ConnectionLine(start: start, end: end)
                                .stroke(
                                    connectionStrokeColor(connection, isTypeMismatch: isTypeMismatch),
                                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                                )
                            if isTypeMismatch {
                                EdgeTypeMismatchBadge()
                                    .position(x: (start.x + end.x) * 0.5, y: (start.y + end.y) * 0.5)
                            }
                        }
                    }

                    if let pendingConnection {
                        let draggingOutputSide = pendingConnection.isDraggingOutputSide
                        ConnectionLine(
                            start: pendingConnection.start,
                            end: pendingConnection.current,
                            startSide: pendingConnection.anchor.side
                        )
                            .stroke(
                                draggingOutputSide ? .purple.opacity(0.9) : .yellow.opacity(0.9),
                                style: StrokeStyle(
                                    lineWidth: 2.5,
                                    lineCap: .round,
                                    dash: draggingOutputSide ? [] : [6, 4]
                                )
                            )
                    }

                    if isFixedCardVisible(.input) {
                        InputPayloadCard(
                        title: "Input Card",
                        deckID: "Payload",
                        selectionStyle: selectionStyle(for: .fixed(.input)),
                        fields: $payloadFieldDefinitions,
                        onLoadJSON: importPayloadJSONFromPanel,
                        showInputPort: true,
                        showOutputPort: true,
                        inputPortTint: .teal,
                        outputPortTint: .teal,
                        outputPortLabel: "object",
                        onInputPortPositionChanged: { point in
                            inputPortPointOverrides[ConnectionTarget.fixed(.input)] = viewToCanvas(point: point)
                        },
                        onOutputPortPositionChanged: { point in
                            outputPortPointOverrides[.fixed(.input)] = viewToCanvas(point: point)
                        },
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
                    }

                    if isFixedCardVisible(.schema) {
                        InputPayloadCard(
                        title: "Schema Card",
                        deckID: "schema_main",
                        selectionStyle: selectionStyle(for: .fixed(.schema)),
                        fields: $schemaFieldDefinitions,
                        onLoadJSON: importSchemaJSONFromPanel,
                        showInputPort: false,
                        showOutputPort: true,
                        style: .schema,
                        headerSymbolNames: ["curlybraces.square"],
                        useSchemaModelerLayout: true,
                        inputPortTint: .teal,
                        outputPortTint: .teal,
                        outputPortLabel: "schema",
                        onOutputPortPositionChanged: { point in
                            outputPortPointOverrides[.fixed(.schema)] = viewToCanvas(point: point)
                        },
                        onOutputPortDragChanged: { value in
                            beginOrUpdateConnectionDrag(
                                anchor: .source(.fixed(.schema)),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        },
                        onOutputPortDragEnded: { value in
                            endConnectionDrag(
                                anchor: .source(.fixed(.schema)),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        }
                        )
                        .frame(width: schemaCardSize.width, height: schemaCardSize.height)
                        .position(schemaCardPosition)
                        .gesture(cardDragGesture(for: .schema), including: .gesture)
                        .onTapGesture { handleCardTap(.fixed(.schema)) }
                    }

                    if isFixedCardVisible(.fm) {
                        SessionDeckNodeCard(
                        title: effectiveFMName,
                        deckID: effectiveFMDeckID,
                        selectionStyle: selectionStyle(for: .fixed(.fm)),
                        isRunning: isPipelineRunning,
                        runStartedAt: sessionRunStartedAt,
                        lastRunDuration: sessionLastRunDuration,
                        timeoutOption: $sessionTimeoutOption,
                        customTimeoutSeconds: $sessionCustomTimeoutSeconds,
                        messageValue: $sessionMessageDraft,
                        schemaValue: $sessionSchemaDraft,
                        promptValue: $fmPromptDraft,
                        isMessageConnected: hasIncomingConnection(to: .fixed(.fm, port: .input)),
                        isSchemaConnected: hasIncomingConnection(to: .fixed(.fm, port: .schema)),
                        isPromptConnected: hasIncomingConnection(to: .fixed(.fm, port: .prompt)),
                        onInputPortPositionChanged: { port, point in
                            inputPortPointOverrides[ConnectionTarget.fixed(.fm, port: port)] = viewToCanvas(point: point)
                        },
                        onOutputPortPositionChanged: { point in
                            outputPortPointOverrides[.fixed(.fm)] = viewToCanvas(point: point)
                        },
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
                        .frame(width: sessionCardSize.width, height: sessionCardSize.height)
                        .position(sessionCardPosition)
                        .gesture(cardDragGesture(for: .fm), including: .gesture)
                        .onTapGesture { handleCardTap(.fixed(.fm)) }
                    }

                    if isFixedCardVisible(.router) {
                        RouterDeckNodeCard(
                        title: "Router Card",
                        selectionStyle: selectionStyle(for: .fixed(.router)),
                        outputLabels: routerOutputLabelsForConnectedSchema(),
                        onInputPortDragChanged: { value in
                            beginOrUpdateInputPortConnectionDrag(
                                target: .fixed(.router),
                                dragValue: value,
                                cardSize: cardSize
                            )
                        },
                        onInputPortDragEnded: { value in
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
                        .frame(width: routerCardSize.width, height: routerCardSize.height)
                        .position(routerCardPosition)
                        .gesture(cardDragGesture(for: .router), including: .gesture)
                        .onTapGesture { handleCardTap(.fixed(.router)) }
                    }

                    if isFixedCardVisible(.output) {
                        DeckNodeCard(
                        style: .output,
                        title: "Output Card",
                        deckID: "output_result",
                        content: "Structured result / handoff artifact",
                        selectionStyle: selectionStyle(for: .fixed(.output)),
                        showInputPort: true,
                        showOutputPort: true,
                        inputPortTint: .teal,
                        outputPortTint: .teal,
                        outputPortLabel: "message",
                        onInputPortPositionChanged: { _, point in
                            inputPortPointOverrides[ConnectionTarget.fixed(.output)] = viewToCanvas(point: point)
                        },
                        onOutputPortPositionChanged: { point in
                            outputPortPointOverrides[.fixed(.output)] = viewToCanvas(point: point)
                        },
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
                    }

                    ForEach(dynamicCards) { card in
                        let cardID = card.id
                        if card.type == .constant {
                            ConstantDeckNodeCard(
                                title: dynamicCardTitle(card.type),
                                deckID: dynamicCardValue(id: cardID, keyPath: \.deckID, defaultValue: card.deckID),
                                selectionStyle: selectionStyle(for: .dynamic(cardID)),
                                label: bindingForDynamicCardField(id: cardID, keyPath: \.constantName, defaultValue: ""),
                                valueType: bindingForDynamicCardConstantPayloadType(id: cardID),
                                value: bindingForDynamicCardField(id: cardID, keyPath: \.constantValue, defaultValue: ""),
                                onOutputPortPositionChanged: { point in
                                    outputPortPointOverrides[.dynamic(cardID)] = viewToCanvas(point: point)
                                },
                                onOutputPortDragChanged: { value in
                                    beginOrUpdateConnectionDrag(
                                        anchor: .source(.dynamic(cardID)),
                                        dragValue: value,
                                        cardSize: cardSize
                                    )
                                },
                                onOutputPortDragEnded: { value in
                                    endConnectionDrag(
                                        anchor: .source(.dynamic(cardID)),
                                        dragValue: value,
                                        cardSize: cardSize
                                    )
                                }
                            )
                            .frame(width: constantCardSize().width, height: constantCardSize().height)
                            .position(dynamicCardValue(id: cardID, keyPath: \.position, defaultValue: card.position))
                            .gesture(dynamicCardDragGesture(cardID: cardID), including: .gesture)
                            .onTapGesture { handleCardTap(.dynamic(cardID)) }
                        } else if card.type == .session {
                            SessionDeckNodeCard(
                                title: dynamicCardTitle(card.type),
                                deckID: dynamicCardValue(id: cardID, keyPath: \.deckID, defaultValue: card.deckID),
                                selectionStyle: selectionStyle(for: .dynamic(cardID)),
                                isRunning: dynamicCardValue(id: cardID, keyPath: \.sessionRunStartedAt, defaultValue: nil) != nil,
                                runStartedAt: dynamicCardValue(id: cardID, keyPath: \.sessionRunStartedAt, defaultValue: nil),
                                lastRunDuration: dynamicCardValue(id: cardID, keyPath: \.sessionLastRunDuration, defaultValue: nil),
                                timeoutOption: $sessionTimeoutOption,
                                customTimeoutSeconds: $sessionCustomTimeoutSeconds,
                                messageValue: bindingForDynamicCardField(id: cardID, keyPath: \.sessionMessage, defaultValue: ""),
                                schemaValue: bindingForDynamicCardField(id: cardID, keyPath: \.sessionSchema, defaultValue: ""),
                                promptValue: bindingForDynamicCardField(id: cardID, keyPath: \.sessionPrompt, defaultValue: ""),
                                isMessageConnected: hasIncomingConnection(to: .dynamic(cardID, port: .input)),
                                isSchemaConnected: hasIncomingConnection(to: .dynamic(cardID, port: .schema)),
                                isPromptConnected: hasIncomingConnection(to: .dynamic(cardID, port: .prompt)),
                                onInputPortPositionChanged: { inputPort, point in
                                    inputPortPointOverrides[ConnectionTarget.dynamic(cardID, port: inputPort)] = viewToCanvas(point: point)
                                },
                                onOutputPortPositionChanged: { point in
                                    outputPortPointOverrides[.dynamic(cardID)] = viewToCanvas(point: point)
                                },
                                onInputPortDragChanged: { inputPort, value in
                                    beginOrUpdateInputPortConnectionDrag(
                                        target: .dynamic(cardID, port: inputPort),
                                        dragValue: value,
                                        cardSize: cardSize
                                    )
                                },
                                onInputPortDragEnded: { inputPort, value in
                                    endInputPortConnectionDrag(
                                        target: .dynamic(cardID, port: inputPort),
                                        dragValue: value,
                                        cardSize: cardSize
                                    )
                                },
                                onOutputPortDragChanged: { value in
                                    beginOrUpdateConnectionDrag(
                                        anchor: .source(.dynamic(cardID)),
                                        dragValue: value,
                                        cardSize: cardSize
                                    )
                                },
                                onOutputPortDragEnded: { value in
                                    endConnectionDrag(
                                        anchor: .source(.dynamic(cardID)),
                                        dragValue: value,
                                        cardSize: cardSize
                                    )
                                }
                            )
                            .frame(width: sessionCardSize.width, height: sessionCardSize.height)
                            .position(dynamicCardValue(id: cardID, keyPath: \.position, defaultValue: card.position))
                            .gesture(dynamicCardDragGesture(cardID: cardID), including: .gesture)
                            .onTapGesture { handleCardTap(.dynamic(cardID)) }
                        } else if card.type == .schema {
                            InputPayloadCard(
                                title: dynamicCardTitle(card.type),
                                deckID: dynamicCardValue(id: cardID, keyPath: \.deckID, defaultValue: card.deckID),
                                selectionStyle: selectionStyle(for: .dynamic(cardID)),
                                fields: $schemaFieldDefinitions,
                                onLoadJSON: importSchemaJSONFromPanel,
                                showInputPort: false,
                                showOutputPort: true,
                                style: .schema,
                                headerSymbolNames: ["curlybraces.square"],
                                useSchemaModelerLayout: true,
                                inputPortTint: .teal,
                                outputPortTint: .teal,
                                outputPortLabel: "schema",
                                onOutputPortPositionChanged: { point in
                                    outputPortPointOverrides[.dynamic(cardID)] = viewToCanvas(point: point)
                                },
                                onOutputPortDragChanged: { value in
                                    beginOrUpdateConnectionDrag(
                                        anchor: .source(.dynamic(cardID)),
                                        dragValue: value,
                                        cardSize: cardSize
                                    )
                                },
                                onOutputPortDragEnded: { value in
                                    endConnectionDrag(
                                        anchor: .source(.dynamic(cardID)),
                                        dragValue: value,
                                        cardSize: cardSize
                                    )
                                }
                            )
                            .frame(width: schemaCardSize.width, height: schemaCardSize.height)
                            .position(dynamicCardValue(id: cardID, keyPath: \.position, defaultValue: card.position))
                            .gesture(dynamicCardDragGesture(cardID: cardID), including: .gesture)
                            .onTapGesture { handleCardTap(.dynamic(cardID)) }
                        } else {
                            let inputPorts: [ConnectionInputPort] = card.type == .merge ? mergeInputPorts(for: cardID) : [.default]
                            let dynamicCardSize: CGSize = card.type == .merge ? mergeCardSize(for: cardID) : cardSize
                            DeckNodeCard(
                                style: dynamicCardStyle(card.type),
                                title: dynamicCardTitle(card.type),
                                deckID: dynamicCardValue(id: cardID, keyPath: \.deckID, defaultValue: card.deckID),
                                content: dynamicCardContent(card),
                                selectionStyle: selectionStyle(for: .dynamic(cardID)),
                                showInputPort: true,
                                showOutputPort: true,
                                inputPortTint: .teal,
                                outputPortTint: .teal,
                                outputPortLabel: dynamicOutputPortLabel(card.type),
                                inputPorts: inputPorts,
                                onInputPortPositionChanged: { inputPort, point in
                                    inputPortPointOverrides[ConnectionTarget.dynamic(cardID, port: inputPort)] = viewToCanvas(point: point)
                                },
                                onOutputPortPositionChanged: { point in
                                    outputPortPointOverrides[.dynamic(cardID)] = viewToCanvas(point: point)
                                },
                                onInputPortDragChanged: { inputPort, value in
                                    beginOrUpdateInputPortConnectionDrag(
                                        target: .dynamic(cardID, port: inputPort),
                                        dragValue: value,
                                        cardSize: cardSize
                                    )
                                },
                                onInputPortDragEnded: { inputPort, value in
                                    endInputPortConnectionDrag(
                                        target: .dynamic(cardID, port: inputPort),
                                        dragValue: value,
                                        cardSize: cardSize
                                    )
                                },
                                onOutputPortDragChanged: { value in
                                    beginOrUpdateConnectionDrag(
                                        anchor: .source(.dynamic(cardID)),
                                        dragValue: value,
                                        cardSize: cardSize
                                    )
                                },
                                onOutputPortDragEnded: { value in
                                    endConnectionDrag(
                                        anchor: .source(.dynamic(cardID)),
                                        dragValue: value,
                                        cardSize: cardSize
                                    )
                                }
                            )
                            .frame(width: dynamicCardSize.width, height: dynamicCardSize.height)
                            .position(dynamicCardValue(id: cardID, keyPath: \.position, defaultValue: card.position))
                            .gesture(dynamicCardDragGesture(cardID: cardID), including: .gesture)
                            .onTapGesture { handleCardTap(.dynamic(cardID)) }
                        }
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
            .contextMenu {
                Menu("New Card") {
                    Button("Schema Card") {
                        addStandaloneCard(type: .schema, at: playmatCenterCanvasPoint())
                    }
                    Button("Session Card") {
                        addStandaloneCard(type: .session, at: playmatCenterCanvasPoint())
                    }
                    Button("Router Card") {
                        addStandaloneCard(type: .router, at: playmatCenterCanvasPoint())
                    }
                    Button("Merge Card") {
                        addStandaloneCard(type: .merge, at: playmatCenterCanvasPoint())
                    }
                    Button("Constant Card") {
                        addStandaloneCard(type: .constant, at: playmatCenterCanvasPoint())
                    }
                }
            }
            .onAppear {
                initializeCardLayoutIfNeeded(in: geo.size)
                playmatSize = geo.size
            }
            .onChange(of: geo.size) { _, newSize in
                initializeCardLayoutIfNeeded(in: newSize)
                playmatSize = newSize
            }
            .onChange(of: payloadFieldDefinitions.count) { oldCount, newCount in
                adjustInputCardCenterForHeightChange(oldFieldCount: oldCount, newFieldCount: newCount)
            }
            .onChange(of: schemaFieldDefinitions.count) { oldCount, newCount in
                adjustSchemaCardCenterForHeightChange(oldFieldCount: oldCount, newFieldCount: newCount)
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
        .frame(width: 350)
    }

    private var handToolTabBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                handActionButton(symbol: "stop.fill", title: "stop", action: stopPipeline, isDisabled: !isPipelineRunning)
                handActionButton(symbol: "play.fill", title: "run", action: runPipeline, isDisabled: isPipelineRunning)
                handActionButton(symbol: "trash", title: "delete", action: deleteSelectedCards)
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

    private func handActionButton(
        symbol: String,
        title: String,
        action: @escaping () -> Void,
        isDisabled: Bool = false
    ) -> some View {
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
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.35 : 1.0)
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

            if let constantIndex = selectedConstantCardIndex {
                Text("Constant Card の出力オブジェクトを編集します。")
                    .foregroundStyle(.secondary)
                TextField("label", text: $dynamicCards[constantIndex].constantName)
                    .textFieldStyle(.roundedBorder)
                HStack(spacing: 8) {
                    Text("type")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    PayloadValueTypeMenu(selection: Binding(
                        get: { dynamicCards[constantIndex].constantPayloadType },
                        set: { dynamicCards[constantIndex].constantPayloadType = $0 }
                    ))
                    .frame(width: 170)
                }
                TextField("value", text: $dynamicCards[constantIndex].constantValue, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                let key = dynamicCards[constantIndex].constantName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "value"
                    : dynamicCards[constantIndex].constantName
                let previewObject: [String: Any] = [
                    key: convertPayloadValue(
                        type: dynamicCards[constantIndex].constantPayloadType,
                        rawText: dynamicCards[constantIndex].constantValue
                    )
                ]
                Text("Output Preview")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                RichJSONViewer(title: "Constant JSON", jsonText: prettifiedJSONString(from: previewObject) ?? "{}")
            } else {
                switch selectedNode {
                case .fm:
                Picker("Session Type", selection: $fmDeckKindDraft) {
                    Text("Schema").tag(Deck.DeckKind.schema)
                    Text("Structure").tag(Deck.DeckKind.structured)
                }
                .pickerStyle(.segmented)
                TextField("Session Card Name", text: $fmNameDraft)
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
                Text("Input Card はプレイマット左で object ペイロードの入力ソースを扱います。")
                    .foregroundStyle(.secondary)
                Text("現在の入力")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(effectivePrompt.isEmpty ? "(empty)" : effectivePrompt)
                RichJSONViewer(title: "Input Payload JSON", jsonText: payloadPreviewJSON)

                case .schema:
                Text("Schema Card は Session Card の schema ポート専用です。")
                    .foregroundStyle(.secondary)
                RichJSONViewer(title: "Schema JSON", jsonText: payloadSchemaJSON)

                case .router:
                Text("Router Card は接続された Schema のプロパティを分配します。")
                    .foregroundStyle(.secondary)
                Text("Route In に Session を接続すると、Schema の各プロパティが out として表示されます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if routerOutputLabelsForConnectedSchema().isEmpty {
                    Text("Schema 接続が見つかりません。")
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
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var selectedConstantCardIndex: Int? {
        guard let primary = selectedCards.first else { return nil }
        guard case .dynamic(let id) = primary else { return nil }
        guard let index = dynamicCards.firstIndex(where: { $0.id == id }) else { return nil }
        return dynamicCards[index].type == .constant ? index : nil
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
        let candidateTypes = availableCardTypesForPendingConnection()
        return VStack(alignment: .leading, spacing: 2) {
            Text("New Card")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.top, 8)
                .padding(.bottom, 4)

            ForEach(candidateTypes, id: \.rawValue) { cardType in
                Button(dynamicCardTitle(cardType)) {
                    createCardFromPendingConnection(type: cardType)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            }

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
        return "session_main"
    }

    private func hasIncomingConnection(to target: ConnectionTarget) -> Bool {
        dynamicConnections.contains {
            $0.target.source == target.source &&
            $0.target.normalizedPort == target.normalizedPort
        }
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
        case .schema:
            return payloadSchemaJSON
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
                "routeIn": "session.result",
                "outputs": routerOutputLabelsForConnectedSchema()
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
        importFieldsFromPanel(
            panelTitle: "Load Payload JSON",
            failureTitle: "Payload Import Failed"
        ) { importedFields in
            payloadFieldDefinitions = importedFields
        }
    }

    private func importSchemaJSONFromPanel() {
        importFieldsFromPanel(
            panelTitle: "Load Schema JSON",
            failureTitle: "Schema Import Failed"
        ) { importedFields in
            schemaFieldDefinitions = importedFields
        }
    }

    private func importFieldsFromPanel(
        panelTitle: String,
        failureTitle: String,
        apply: ([PayloadFieldDefinition]) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.title = panelTitle

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let object = try JSONSerialization.jsonObject(with: data, options: [])
            guard let dict = object as? [String: Any] else {
                throw PayloadImportError.topLevelNotObject
            }
            let imported = dict.keys.sorted().map { key in
                PayloadFieldDefinition(
                    name: key,
                    type: inferPayloadValueType(from: dict[key] ?? NSNull()),
                    defaultValue: stringifyPayloadDefaultValue(dict[key] ?? NSNull())
                )
            }
            apply(imported)
        } catch {
            showAlert(title: failureTitle, message: error.localizedDescription)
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
        for field in schemaFieldDefinitions {
            let key = field.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }

            var descriptor: [String: Any] = [
                "type": field.type.jsonSchemaType
            ]
            if let itemType = field.type.arrayItemJSONSchemaType {
                descriptor["items"] = ["type": itemType]
            }
            descriptor["default"] = convertPayloadDefaultValue(field)
            let trimmedDescription = field.description.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedDescription.isEmpty {
                descriptor["description"] = trimmedDescription
            }
            properties[key] = descriptor
            if field.isRequired {
                required.append(key)
            }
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
        case .array, .arrayString, .arrayNumber, .arrayBoolean, .arrayObject, .arrayNull:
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
        deletedFixedNodes = []
        fmNameDraft = "Session Card"
        fmDeckKindDraft = .schema
        fmPromptDraft = ""
        fmNotesDraft = ""
        sessionMessageDraft = ""
        sessionSchemaDraft = ""
        outputViewerMode = .jsonForm
        outputRawJSON = defaultOutputJSON(for: .schema)
        currentProjectURL = nil
        playmatScale = 1.0
        playmatScaleBase = 1.0
        playmatOffset = .zero
        playmatPanBase = .zero
        inputCardPosition = CGPoint(x: 170, y: 340)
        schemaCardPosition = CGPoint(x: 380, y: 340)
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
        pipelineTask?.cancel()
        pipelineTask = nil
        isPipelineRunning = false
        pipelineTimedOut = false
        sessionRunStartedAt = nil
        sessionLastRunDuration = nil
        sessionTimeoutOption = .untilContextWindowExhausted
        sessionCustomTimeoutSeconds = "30"
        payloadFieldDefinitions = makeDefaultPayloadFields()
        schemaFieldDefinitions = makeDefaultPayloadFields()
    }

    private func currentProjectPayload() -> FMDeckProjectPayload {
        let deletedNodes = allFixedNodes.filter { deletedFixedNodes.contains($0) }
        return FMDeckProjectPayload(
            schemaVersion: 1,
            decks: store.decks,
            selectedNode: selectedNode.rawValue,
            fmNameDraft: fmNameDraft,
            fmDeckKindDraft: fmDeckKindDraft.rawValue,
            fmPromptDraft: fmPromptDraft,
            fmNotesDraft: fmNotesDraft,
            sessionMessageDraft: sessionMessageDraft,
            sessionSchemaDraft: sessionSchemaDraft,
            sessionTimeoutOption: sessionTimeoutOption.rawValue,
            sessionCustomTimeoutSeconds: sessionCustomTimeoutSeconds,
            routingMode: routingMode.rawValue,
            routingJSONPath: routingJSONPath,
            inputCardX: inputCardPosition.x,
            inputCardY: inputCardPosition.y,
            schemaCardX: schemaCardPosition.x,
            schemaCardY: schemaCardPosition.y,
            sessionCardX: sessionCardPosition.x,
            sessionCardY: sessionCardPosition.y,
            routerCardX: routerCardPosition.x,
            routerCardY: routerCardPosition.y,
            outputCardX: outputCardPosition.x,
            outputCardY: outputCardPosition.y,
            deletedFixedNodes: deletedNodes,
            dynamicCards: dynamicCards,
            dynamicConnections: dynamicConnections,
            outputViewerMode: outputViewerMode.rawValue,
            outputRawJSON: outputRawJSON,
            payloadFieldDefinitions: payloadFieldDefinitions,
            schemaFieldDefinitions: schemaFieldDefinitions
        )
    }

    private func applyProjectPayload(_ payload: FMDeckProjectPayload) {
        store.decks = payload.decks
        selectedNode = NodeKind(rawValue: payload.selectedNode) ?? .fm
        selectedCards = [.fixed(selectedNode)]
        deletedFixedNodes = Set(payload.deletedFixedNodes)
        fmNameDraft = payload.fmNameDraft
        fmDeckKindDraft = Deck.DeckKind(rawValue: payload.fmDeckKindDraft) ?? .schema
        fmPromptDraft = payload.fmPromptDraft
        fmNotesDraft = payload.fmNotesDraft
        sessionMessageDraft = payload.sessionMessageDraft
        sessionSchemaDraft = payload.sessionSchemaDraft
        sessionTimeoutOption = SessionTimeoutOption(rawValue: payload.sessionTimeoutOption) ?? .untilContextWindowExhausted
        sessionCustomTimeoutSeconds = payload.sessionCustomTimeoutSeconds
        routingMode = RoutingMode(rawValue: payload.routingMode) ?? .full
        routingJSONPath = payload.routingJSONPath
        inputCardPosition = CGPoint(x: payload.inputCardX, y: payload.inputCardY)
        schemaCardPosition = CGPoint(x: payload.schemaCardX, y: payload.schemaCardY)
        sessionCardPosition = CGPoint(x: payload.sessionCardX, y: payload.sessionCardY)
        routerCardPosition = CGPoint(x: payload.routerCardX, y: payload.routerCardY)
        outputCardPosition = CGPoint(x: payload.outputCardX, y: payload.outputCardY)
        dynamicCards = payload.dynamicCards
        dynamicConnections = payload.dynamicConnections
        outputViewerMode = OutputViewerMode(rawValue: payload.outputViewerMode) ?? .jsonForm
        outputRawJSON = payload.outputRawJSON
        payloadFieldDefinitions = payload.payloadFieldDefinitions
        schemaFieldDefinitions = payload.schemaFieldDefinitions
        migrateDynamicSessionTargetPorts()
        refreshAllMergeInputCounts()
        normalizeSelectedCards()
    }

    private func migrateDynamicSessionTargetPorts() {
        for index in dynamicConnections.indices {
            let target = dynamicConnections[index].target
            guard case .dynamic(let id) = target.source else { continue }
            guard target.port == .default else { continue }
            guard dynamicCards.first(where: { $0.id == id })?.type == .session else { continue }
            dynamicConnections[index].target.port = .input
        }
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
        schemaCardPosition = CGPoint(x: size.width * 0.28, y: centerY)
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
        case .schema:
            return schemaCardPosition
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
        case .schema:
            schemaCardPosition = point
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

    private func isFixedCardVisible(_ node: NodeKind) -> Bool {
        !deletedFixedNodes.contains(node)
    }

    private func cardExists(_ card: CardSelection) -> Bool {
        switch card {
        case .fixed(let node):
            return isFixedCardVisible(node)
        case .dynamic(let id):
            return dynamicCards.contains(where: { $0.id == id })
        }
    }

    private func fallbackSelection() -> CardSelection? {
        if isFixedCardVisible(.fm) {
            return .fixed(.fm)
        }
        if let firstVisibleFixed = allFixedNodes.first(where: isFixedCardVisible) {
            return .fixed(firstVisibleFixed)
        }
        if let firstDynamic = dynamicCards.first {
            return .dynamic(firstDynamic.id)
        }
        return nil
    }

    private func normalizeSelectedCards() {
        selectedCards = selectedCards.filter(cardExists)
        if selectedCards.isEmpty, let fallback = fallbackSelection() {
            selectedCards = [fallback]
        }
        syncSelectedNodeFromPrimarySelection()
    }

    private func dynamicCardValue<T>(id: UUID, keyPath: KeyPath<DynamicCard, T>, defaultValue: T) -> T {
        dynamicCards.first(where: { $0.id == id })?[keyPath: keyPath] ?? defaultValue
    }

    private func bindingForDynamicCardField<T>(
        id: UUID,
        keyPath: WritableKeyPath<DynamicCard, T>,
        defaultValue: T
    ) -> Binding<T> {
        Binding(
            get: {
                dynamicCards.first(where: { $0.id == id })?[keyPath: keyPath] ?? defaultValue
            },
            set: { newValue in
                guard let index = dynamicCards.firstIndex(where: { $0.id == id }) else { return }
                dynamicCards[index][keyPath: keyPath] = newValue
            }
        )
    }

    private func bindingForDynamicCardConstantPayloadType(id: UUID) -> Binding<PayloadValueType> {
        Binding(
            get: {
                dynamicCards.first(where: { $0.id == id })?.constantPayloadType ?? .string
            },
            set: { newValue in
                guard let index = dynamicCards.firstIndex(where: { $0.id == id }) else { return }
                dynamicCards[index].constantPayloadType = newValue
            }
        )
    }

    private func mergeInputPorts(for cardID: UUID) -> [ConnectionInputPort] {
        let count = max(2, dynamicCards.first(where: { $0.id == cardID })?.mergeInputCount ?? 2)
        return (0..<count).map { .merge($0) }
    }

    private func refreshMergeInputCount(for cardID: UUID) {
        guard let index = dynamicCards.firstIndex(where: { $0.id == cardID }) else { return }
        guard dynamicCards[index].type == .merge else { return }
        let connectedIndices = dynamicConnections.compactMap { connection -> Int? in
            guard connection.target.source == .dynamic(cardID) else { return nil }
            if connection.target.port == .default {
                return 0
            }
            let port = connection.target.normalizedPort
            if case .merge(let inputIndex) = port {
                return inputIndex
            }
            return nil
        }
        let highestConnected = connectedIndices.max() ?? -1
        let desiredCount = max(2, highestConnected + 2)
        dynamicCards[index].mergeInputCount = desiredCount
    }

    private func refreshAllMergeInputCounts() {
        for card in dynamicCards where card.type == .merge {
            refreshMergeInputCount(for: card.id)
        }
    }

    private func handleCardTap(_ card: CardSelection) {
        if isMultiSelectModifierPressed() {
            if let index = selectedCards.firstIndex(of: card) {
                selectedCards.remove(at: index)
            } else {
                selectedCards.append(card)
            }
            normalizeSelectedCards()
        } else {
            selectSingleCard(card)
        }
    }

    private func selectSingleCard(_ card: CardSelection) {
        selectedCards = [card]
        normalizeSelectedCards()
    }

    private func syncSelectedNodeFromPrimarySelection() {
        guard let primary = selectedCards.first else { return }
        switch primary {
        case .fixed(let node):
            selectedNode = node
        case .dynamic(let id):
            guard let card = dynamicCards.first(where: { $0.id == id }) else { return }
            switch card.type {
            case .schema:
                selectedNode = .schema
            case .session:
                selectedNode = .fm
            case .router:
                selectedNode = .router
            case .merge:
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

    private func deleteSelectedCards() {
        let targetDynamicIDs = Set(
            selectedCards.compactMap { selection -> UUID? in
                guard case .dynamic(let id) = selection else { return nil }
                return id
            }
        )
        let targetFixedNodes = Set(
            selectedCards.compactMap { selection -> NodeKind? in
                guard case .fixed(let node) = selection else { return nil }
                return node
            }
        )
        guard !targetDynamicIDs.isEmpty || !targetFixedNodes.isEmpty else { return }

        if !targetFixedNodes.isEmpty {
            deletedFixedNodes.formUnion(targetFixedNodes)
        }

        dynamicCards.removeAll { targetDynamicIDs.contains($0.id) }
        dynamicConnections.removeAll { connection in
            if case .dynamic(let sourceID) = connection.source, targetDynamicIDs.contains(sourceID) {
                return true
            }
            if case .fixed(let sourceNode) = connection.source, targetFixedNodes.contains(sourceNode) {
                return true
            }
            if case .dynamic(let targetID) = connection.target.source, targetDynamicIDs.contains(targetID) {
                return true
            }
            if case .fixed(let targetNode) = connection.target.source, targetFixedNodes.contains(targetNode) {
                return true
            }
            return false
        }
        refreshAllMergeInputCounts()

        inputPortPointOverrides = inputPortPointOverrides.filter { key, _ in
            if case .dynamic(let id) = key.source {
                return !targetDynamicIDs.contains(id)
            }
            if case .fixed(let node) = key.source {
                return !targetFixedNodes.contains(node)
            }
            return true
        }
        outputPortPointOverrides = outputPortPointOverrides.filter { key, _ in
            if case .dynamic(let id) = key {
                return !targetDynamicIDs.contains(id)
            }
            if case .fixed(let node) = key {
                return !targetFixedNodes.contains(node)
            }
            return true
        }

        if let pending = pendingConnection {
            let shouldDropPending: Bool = {
                switch pending.anchor {
                case .source(.dynamic(let id)):
                    return targetDynamicIDs.contains(id)
                case .source(.fixed(let node)):
                    return targetFixedNodes.contains(node)
                case .target(let target):
                    if case .dynamic(let id) = target.source {
                        return targetDynamicIDs.contains(id)
                    }
                    if case .fixed(let node) = target.source {
                        return targetFixedNodes.contains(node)
                    }
                    return false
                }
            }()
            if shouldDropPending {
                dismissPendingConnectionMenu()
            }
        }

        normalizeSelectedCards()
    }

    private func dynamicCardStyle(_ type: DynamicCardType) -> DeckNodeCardStyle {
        switch type {
        case .schema:
            return .schema
        case .session:
            return .session
        case .router:
            return .router
        case .merge:
            return .merge
        case .constant:
            return .constant
        }
    }

    private func dynamicCardTitle(_ type: DynamicCardType) -> String {
        switch type {
        case .schema:
            return "Schema Card"
        case .session:
            return "Session Card"
        case .router:
            return "Router Card"
        case .merge:
            return "Merge Card"
        case .constant:
            return "Constant Card"
        }
    }

    private func dynamicCardContent(_ card: DynamicCard) -> String {
        switch card.type {
        case .schema:
            return "schema blueprint"
        case .session:
            return "dynamic session"
        case .router:
            return "dynamic router"
        case .merge:
            return "merge objects"
        case .constant:
            return "\(card.constantName): \(card.constantType) = \(card.constantValue.isEmpty ? "\"\"" : card.constantValue)"
        }
    }

    private func dynamicOutputPortLabel(_ type: DynamicCardType) -> String {
        switch type {
        case .schema:
            return "schema"
        case .session:
            return "result"
        case .router:
            return "result"
        case .merge:
            return "object"
        case .constant:
            return "value"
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
            let result = connect(
                source: resolved.source,
                target: resolved.target,
                replacingTarget: pendingConnection.detachedTarget
            )
            dismissPendingConnectionMenu()
            if result == .cycleRejected {
                showAlert(title: "循環ネットワークを作ろうとしています", message: "")
            }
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
            connectionPickerVisible = true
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
        let allSelections: [CardSelection] =
            allFixedNodes.filter(isFixedCardVisible).map { .fixed($0) } + dynamicCards.map { .dynamic($0.id) }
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
            guard isFixedCardVisible(node) else { return nil }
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
            if node == .schema {
                return schemaCardSizeForFieldCount(schemaFieldDefinitions.count)
            }
            if node == .fm {
                return sessionCardSize()
            }
            if node == .router {
                return routerCardSize()
            }
            return CGSize(width: 250, height: 184)
        case .dynamic(let id):
            if let dynamicType = dynamicCards.first(where: { $0.id == id })?.type {
                if dynamicType == .constant {
                    return constantCardSize()
                }
                if dynamicType == .session {
                    return sessionCardSize()
                }
                if dynamicType == .merge {
                    return mergeCardSize(for: id)
                }
            }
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
    }

    private func createCardFromPendingConnection(type: DynamicCardType) {
        guard let pendingConnection else { return }
        let card = DynamicCard(type: type, position: pendingConnection.current)
        var configuredCard = card
        if type == .constant {
            switch pendingConnection.anchor {
            case .target(let target):
                if target.normalizedPort == .prompt {
                    configuredCard.constantName = "prompt"
                    configuredCard.constantPayloadType = .string
                } else {
                    configuredCard.constantName = "value"
                }
            case .source:
                configuredCard.constantName = "value"
            }
        }
        dynamicCards.append(configuredCard)
        switch pendingConnection.anchor {
        case .source(let source):
            _ = connect(source: source, target: .dynamic(configuredCard.id))
        case .target(let target):
            _ = connect(source: .dynamic(configuredCard.id), target: target, replacingTarget: pendingConnection.detachedTarget)
        }
        refreshAllMergeInputCounts()
        dismissPendingConnectionMenu()
    }

    private func availableCardTypesForPendingConnection() -> [DynamicCardType] {
        guard let pendingConnection else { return [.schema, .session, .router, .merge, .constant] }
        switch pendingConnection.anchor {
        case .source:
            return [.schema, .session, .router, .merge, .constant]
        case .target(let target):
            switch target.normalizedPort {
            case .prompt:
                return [.constant]
            case .schema:
                return [.schema]
            case .default, .input:
                return [.schema, .session, .router, .merge, .constant]
            case .merge:
                return [.schema, .session, .router, .merge, .constant]
            }
        }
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

    @discardableResult
    private func connect(
        source: ConnectionSource,
        target: ConnectionTarget,
        replacingTarget: ConnectionTarget? = nil
    ) -> ConnectResult {
        guard isConnectionAllowed(source: source, target: target) else { return .noChange }
        guard hasInputPort(target) else { return .noChange }
        guard hasOutputPort(source) else { return .noChange }
        guard source != target.source else { return .cycleRejected }

        if let replacingTarget,
           replacingTarget == target,
           dynamicConnections.contains(where: { $0.source == source && $0.target == target }) {
            return .noChange
        }
        if replacingTarget == nil,
           dynamicConnections.contains(where: { $0.source == source && $0.target == target }) {
            return .noChange
        }

        if wouldCreateCycle(source: source, target: target, replacingTarget: replacingTarget) {
            return .cycleRejected
        }

        if let replacingTarget, replacingTarget != target {
            removeConnection(to: replacingTarget)
        }
        removeConnection(to: target)
        dynamicConnections.append(DynamicConnection(source: source, target: target))
        if case .dynamic(let id) = target.source {
            refreshMergeInputCount(for: id)
        }
        return .connected
    }

    private func isConnectionAllowed(source: ConnectionSource, target: ConnectionTarget) -> Bool {
        if isSessionSchemaTarget(target) {
            return isSchemaSource(source)
        }
        if isSchemaSource(source) {
            return false
        }
        return true
    }

    private func isSchemaSource(_ source: ConnectionSource) -> Bool {
        if source == .fixed(.schema) {
            return true
        }
        if case .dynamic(let id) = source,
           dynamicCards.first(where: { $0.id == id })?.type == .schema {
            return true
        }
        return false
    }

    private func isSessionSchemaTarget(_ target: ConnectionTarget) -> Bool {
        if target == .fixed(.fm, port: .schema) {
            return true
        }
        if case .dynamic(let id) = target.source,
           target.normalizedPort == .schema,
           dynamicCards.first(where: { $0.id == id })?.type == .session {
            return true
        }
        return false
    }

    private func wouldCreateCycle(
        source: ConnectionSource,
        target: ConnectionTarget,
        replacingTarget: ConnectionTarget?
    ) -> Bool {
        var projectedConnections = dynamicConnections
        if let replacingTarget {
            projectedConnections.removeAll { $0.target == replacingTarget }
        }
        projectedConnections.removeAll { $0.target == target }
        projectedConnections.append(DynamicConnection(source: source, target: target))

        var adjacency: [ConnectionSource: [ConnectionSource]] = [:]
        var nodes = Set(allConnectionSources())
        for edge in projectedConnections {
            adjacency[edge.source, default: []].append(edge.target.source)
            nodes.insert(edge.source)
            nodes.insert(edge.target.source)
        }

        enum VisitState {
            case visiting
            case visited
        }
        var states: [ConnectionSource: VisitState] = [:]

        func hasCycle(from node: ConnectionSource) -> Bool {
            if let state = states[node] {
                return state == .visiting
            }
            states[node] = .visiting
            for next in adjacency[node, default: []] {
                if hasCycle(from: next) {
                    return true
                }
            }
            states[node] = .visited
            return false
        }

        for node in nodes {
            if states[node] == nil, hasCycle(from: node) {
                return true
            }
        }
        return false
    }

    private func removeConnection(to target: ConnectionTarget) {
        dynamicConnections.removeAll { $0.target == target }
        if case .dynamic(let id) = target.source {
            refreshMergeInputCount(for: id)
        }
    }

    private func shouldRenderConnection(_ connection: DynamicConnection) -> Bool {
        guard hasOutputPort(connection.source), hasInputPort(connection.target) else { return false }
        guard isConnectionAllowed(source: connection.source, target: connection.target) else { return false }
        guard let pendingConnection else { return true }
        if let detachedTarget = pendingConnection.detachedTarget {
            return connection.target != detachedTarget
        }
        return true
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
        allFixedNodes.filter(isFixedCardVisible).map { .fixed($0) } + dynamicCards.map { .dynamic($0.id) }
    }

    private func inputTargets(for source: ConnectionSource) -> [ConnectionTarget] {
        switch source {
        case .fixed(.fm):
            return [
                ConnectionTarget(source: source, port: .input),
                ConnectionTarget(source: source, port: .schema),
                ConnectionTarget(source: source, port: .prompt)
            ]
        case .dynamic(let id):
            guard let card = dynamicCards.first(where: { $0.id == id }) else { return [] }
            if card.type == .session {
                return [
                    ConnectionTarget(source: source, port: .input),
                    ConnectionTarget(source: source, port: .schema),
                    ConnectionTarget(source: source, port: .prompt)
                ]
            }
            if card.type == .merge {
                return mergeInputPorts(for: id).map { ConnectionTarget(source: source, port: $0) }
            }
            guard hasInputPort(ConnectionTarget(source: source, port: .default)) else { return [] }
            return [ConnectionTarget(source: source, port: .default)]
        default:
            guard hasInputPort(ConnectionTarget(source: source, port: .default)) else { return [] }
            return [ConnectionTarget(source: source, port: .default)]
        }
    }

    private func normalizedDynamicInputPort(_ port: ConnectionInputPort, for card: DynamicCard) -> ConnectionInputPort {
        if card.type == .merge, port == .default {
            return .merge(0)
        }
        return port
    }

    private func hasInputPort(_ target: ConnectionTarget) -> Bool {
        let normalizedPort = target.normalizedPort
        switch target.source {
        case .fixed(let node):
            guard isFixedCardVisible(node) else { return false }
            if case .fixed(.fm) = target.source {
                return [.input, .schema, .prompt].contains(normalizedPort)
            }
            if node == .schema {
                return false
            }
            return normalizedPort == .default
        case .dynamic(let id):
            guard let card = dynamicCards.first(where: { $0.id == id }) else { return false }
            let port = normalizedDynamicInputPort(normalizedPort, for: card)
            switch card.type {
            case .schema:
                return false
            case .constant:
                return false
            case .session:
                return [.default, .input, .schema, .prompt].contains(port)
            case .router:
                return port == .input || port == .default
            case .merge:
                if case .merge(let index) = port {
                    return index >= 0 && index < max(2, card.mergeInputCount)
                }
                return false
            }
        }
    }

    private func hasOutputPort(_ source: ConnectionSource) -> Bool {
        switch source {
        case .fixed(let node):
            return isFixedCardVisible(node)
        case .dynamic(let id):
            return dynamicCards.contains(where: { $0.id == id })
        }
    }

    private func outputType(for source: ConnectionSource) -> PayloadValueType? {
        switch source {
        case .fixed:
            return .object
        case .dynamic(let id):
            guard let card = dynamicCards.first(where: { $0.id == id }) else { return nil }
            switch card.type {
            case .constant:
                return card.constantPayloadType
            case .schema, .session, .router, .merge:
                return .object
            }
        }
    }

    private func expectedInputType(for target: ConnectionTarget) -> PayloadValueType? {
        switch target.source {
        case .fixed(let node):
            if node == .fm {
                switch target.normalizedPort {
                case .prompt:
                    return .string
                case .input, .schema, .default:
                    return .object
                case .merge:
                    return .object
                }
            }
            if node == .schema {
                return nil
            }
            return .object
        case .dynamic(let id):
            guard let card = dynamicCards.first(where: { $0.id == id }) else { return nil }
            let port = normalizedDynamicInputPort(target.normalizedPort, for: card)
            switch card.type {
            case .schema:
                return nil
            case .constant:
                return nil
            case .session:
                switch port {
                case .prompt:
                    return .string
                case .input, .schema, .default:
                    return .object
                case .merge:
                    return .object
                }
            case .router, .merge:
                return .object
            }
        }
    }

    private func connectionHasTypeMismatch(_ connection: DynamicConnection) -> Bool {
        guard let sourceType = outputType(for: connection.source),
              let targetType = expectedInputType(for: connection.target) else {
            return false
        }
        return sourceType != targetType
    }

    private func connectionStrokeColor(_ connection: DynamicConnection, isTypeMismatch: Bool) -> Color {
        if isTypeMismatch {
            return .red.opacity(0.92)
        }
        if isSchemaFlow(connection) {
            return .teal.opacity(0.82)
        }
        return .blue.opacity(0.82)
    }

    private func isSchemaFlow(_ connection: DynamicConnection) -> Bool {
        if isSchemaSource(connection.source) {
            return true
        }
        if connection.target == .fixed(.fm, port: .schema) {
            return true
        }
        if case .dynamic(let id) = connection.target.source,
           connection.target.normalizedPort == .schema,
           dynamicCards.first(where: { $0.id == id })?.type == .session {
            return true
        }
        return false
    }

    private func cardCenter(for source: ConnectionSource) -> CGPoint? {
        switch source {
        case .fixed(let node):
            guard isFixedCardVisible(node) else { return nil }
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
            if node == .schema {
                return schemaCardSizeForFieldCount(schemaFieldDefinitions.count)
            }
            if node == .fm {
                return sessionCardSize()
            }
            if node == .router {
                return routerCardSize()
            }
            return defaultCardSize
        case .dynamic(let id):
            guard let card = dynamicCards.first(where: { $0.id == id }) else { return nil }
            if card.type == .constant {
                return constantCardSize()
            }
            if card.type == .schema {
                return schemaCardSizeForFieldCount(schemaFieldDefinitions.count)
            }
            if card.type == .session {
                return sessionCardSize()
            }
            if card.type == .merge {
                return mergeCardSize(for: id)
            }
            return defaultCardSize
        }
    }

    private func portPoint(for source: ConnectionSource, side: CardPortSide, cardSize: CGSize) -> CGPoint? {
        if side == .output, let override = outputPortPointOverrides[source] {
            return override
        }
        guard let center = cardCenter(for: source) else { return nil }
        guard let resolvedCardSize = connectionCardSize(for: source, defaultCardSize: cardSize) else { return nil }
        switch side {
        case .input:
            return CGPoint(x: center.x - resolvedCardSize.width * 0.5, y: center.y)
        case .output:
            let y = outputPortY(for: source, center: center, cardSize: resolvedCardSize)
            return CGPoint(x: center.x + resolvedCardSize.width * 0.5, y: y)
        }
    }

    private func outputPortY(for source: ConnectionSource, center: CGPoint, cardSize: CGSize) -> CGFloat {
        if isRouterSource(source) {
            return center.y
        }
        let topInset: CGFloat = 51
        return center.y - (cardSize.height * 0.5) + topInset
    }

    private func isRouterSource(_ source: ConnectionSource) -> Bool {
        switch source {
        case .fixed(let node):
            return node == .router
        case .dynamic(let id):
            return dynamicCards.first(where: { $0.id == id })?.type == .router
        }
    }

    private func inputPortPoint(for target: ConnectionTarget, cardSize: CGSize) -> CGPoint? {
        guard hasInputPort(target) else { return nil }
        let normalizedTarget = ConnectionTarget(source: target.source, port: target.normalizedPort)
        if let override = inputPortPointOverrides[normalizedTarget] {
            return override
        }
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
        if case .dynamic(let id) = target.source,
           dynamicCards.first(where: { $0.id == id })?.type == .session {
            let resolvedPort: ConnectionInputPort = normalizedPort == .default ? .input : normalizedPort
            let orderedPorts: [ConnectionInputPort] = [.input, .schema, .prompt]
            guard let index = orderedPorts.firstIndex(of: resolvedPort) else { return nil }
            let spacing: CGFloat = 24
            let offset = (CGFloat(index) - 1) * spacing
            return CGPoint(x: base.x, y: base.y + offset)
        }
        if case .dynamic(let id) = target.source,
           let card = dynamicCards.first(where: { $0.id == id }),
           card.type == .merge {
            let resolvedPort = normalizedDynamicInputPort(normalizedPort, for: card)
            let inputPorts = mergeInputPorts(for: id)
            guard let index = inputPorts.firstIndex(of: resolvedPort) else { return nil }
            let spacing: CGFloat = 24
            let centerIndex = CGFloat(inputPorts.count - 1) * 0.5
            let offset = (CGFloat(index) - centerIndex) * spacing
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

    private func sessionCardSize() -> CGSize {
        CGSize(width: 250, height: 250)
    }

    private func constantCardSize() -> CGSize {
        CGSize(width: inputCardSizeForFieldCount(payloadFieldDefinitions.count).width, height: 184)
    }

    private func schemaOutputLabels() -> [String] {
        let labels = schemaFieldDefinitions.map { field in
            let trimmed = field.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "(unnamed)" : trimmed
        }
        return labels
    }

    private func routerOutputLabelsForConnectedSchema() -> [String] {
        let routerInputs = dynamicConnections.filter { $0.target == .fixed(.router) }.map(\.source)
        guard !routerInputs.isEmpty else { return [] }

        for source in routerInputs {
            if sessionSourceHasSchemaConnection(source) {
                return schemaOutputLabels()
            }
        }
        return []
    }

    private func sessionSourceHasSchemaConnection(_ source: ConnectionSource) -> Bool {
        switch source {
        case .fixed(.fm):
            return dynamicConnections.contains { $0.target == .fixed(.fm, port: .schema) }
        case .dynamic(let id):
            guard dynamicCards.first(where: { $0.id == id })?.type == .session else { return false }
            return dynamicConnections.contains { $0.target == .dynamic(id, port: .schema) }
        default:
            return false
        }
    }

    private func routerCardSize() -> CGSize {
        let extraRows = routerOutputLabelsForConnectedSchema().count
        let height = 128 + (CGFloat(extraRows) * 22)
        return CGSize(width: 250, height: min(height, 340))
    }

    private func mergeCardSize(for cardID: UUID) -> CGSize {
        let inputCount = mergeInputPorts(for: cardID).count
        let height = 128 + (CGFloat(inputCount) * 22)
        return CGSize(width: 250, height: min(max(height, 184), 360))
    }

    private func adjustInputCardCenterForHeightChange(oldFieldCount: Int, newFieldCount: Int) {
        let oldHeight = inputCardSizeForFieldCount(oldFieldCount).height
        let newHeight = inputCardSizeForFieldCount(newFieldCount).height
        let topEdgeY = inputCardPosition.y - (oldHeight * 0.5)
        inputCardPosition.y = topEdgeY + (newHeight * 0.5)
    }

    private func adjustSchemaCardCenterForHeightChange(oldFieldCount: Int, newFieldCount: Int) {
        let oldHeight = schemaCardSizeForFieldCount(oldFieldCount).height
        let newHeight = schemaCardSizeForFieldCount(newFieldCount).height
        let topEdgeY = schemaCardPosition.y - (oldHeight * 0.5)
        schemaCardPosition.y = topEdgeY + (newHeight * 0.5)
    }

    private func schemaCardSizeForFieldCount(_ count: Int) -> CGSize {
        let width: CGFloat = 500
        let rowCount = max(count, 1)
        let headerHeight: CGFloat = 44
        let toolbarHeight: CGFloat = 30
        let rowHeight: CGFloat = 62
        let addRowHeight: CGFloat = 30
        let paddingsAndGaps: CGFloat = 30
        let height = headerHeight + toolbarHeight + (CGFloat(rowCount) * rowHeight) + addRowHeight + paddingsAndGaps
        return CGSize(width: width, height: min(max(height, 170), 720))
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
        pipelineTimedOut = false
        pipelineTask?.cancel()
    }

    private func runPipeline() {
        pipelineTask?.cancel()
        isPipelineRunning = true
        pipelineTimedOut = false
        sessionRunStartedAt = nil
        sessionLastRunDuration = nil
        for index in dynamicCards.indices where dynamicCards[index].type == .session {
            dynamicCards[index].sessionRunStartedAt = nil
            dynamicCards[index].sessionLastRunDuration = nil
        }
        let timeoutSeconds = effectiveSessionTimeoutSeconds()
        pipelineTask = Task { @MainActor in
            let timeoutTask: Task<Void, Never>? = timeoutSeconds.map { seconds in
                Task { @MainActor in
                    let nanos = UInt64(max(0.1, seconds) * 1_000_000_000)
                    try? await Task.sleep(nanoseconds: nanos)
                    guard isPipelineRunning else { return }
                    pipelineTimedOut = true
                    pipelineTask?.cancel()
                }
            }
            do {
                deckIOMessages.append(DeckIOMessage(node: .fm, role: .assistant, text: "running Foundation Models..."))
                let result = try await executePipelineRun()
                outputRawJSON = result.outputJSON
                deckIOMessages.append(DeckIOMessage(node: .fm, role: .assistant, text: result.summary))
            } catch is CancellationError {
                if pipelineTimedOut, let timeoutSeconds {
                    let text = "session timed out (\(Int(timeoutSeconds.rounded()))s)"
                    deckIOMessages.append(DeckIOMessage(node: .fm, role: .assistant, text: text))
                } else {
                    deckIOMessages.append(DeckIOMessage(node: .fm, role: .assistant, text: "run cancelled"))
                }
            } catch {
                let message = "run failed: \(error.localizedDescription)"
                deckIOMessages.append(DeckIOMessage(node: .fm, role: .assistant, text: message))
                showAlert(title: "Run Failed", message: error.localizedDescription)
            }
            timeoutTask?.cancel()
            isPipelineRunning = false
            pipelineTimedOut = false
            pipelineTask = nil
        }
    }

    private func effectiveSessionTimeoutSeconds() -> TimeInterval? {
        switch sessionTimeoutOption {
        case .untilContextWindowExhausted:
            return nil
        case .seconds10:
            return 10
        case .seconds20:
            return 20
        case .custom:
            let raw = sessionCustomTimeoutSeconds.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let value = TimeInterval(raw), value > 0 else { return 20 }
            return min(value, 600)
        }
    }

    private func sendDeckIOInput() {
        let text = deckIOInputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        deckIOMessages.append(DeckIOMessage(node: deckIONode, role: .user, text: text))
        deckIOMessages.append(DeckIOMessage(node: deckIONode, role: .assistant, text: "[prototype] queued to \(deckIONode.label)"))
        deckIOInputText = ""
    }

    @MainActor
    private func executePipelineRun() async throws -> (outputJSON: String, summary: String) {
        let model = SystemLanguageModel.default
        guard model.isAvailable else {
            throw PipelineRunError.modelUnavailable(reason: describeModelAvailability(model.availability))
        }

        var fixedSessionResult: [String: Any]? = nil
        var dynamicSessionResults: [UUID: [String: Any]] = [:]
        let chainRunCount = try await executeSessionChainDuringRun(
            model: model,
            fixedSessionResult: &fixedSessionResult,
            dynamicSessionResults: &dynamicSessionResults
        )
        let outputSource = incomingSource(for: .fixed(.output)) ?? .fixed(.fm)
        guard let finalObject = try await resolveRuntimeObjectDuringRun(
            from: outputSource,
            model: model,
            fixedSessionResult: &fixedSessionResult,
            dynamicSessionResults: &dynamicSessionResults
        ) else {
            throw PipelineRunError.outputEncodingFailed
        }
        guard let outputJSON = prettifiedJSONString(from: finalObject) else {
            throw PipelineRunError.outputEncodingFailed
        }
        return (outputJSON, "run completed (\(chainRunCount) session\(chainRunCount == 1 ? "" : "s"))")
    }

    private func markDynamicSessionRunStarted(_ id: UUID, at startedAt: Date) {
        guard let index = dynamicCards.firstIndex(where: { $0.id == id }) else { return }
        dynamicCards[index].sessionRunStartedAt = startedAt
        dynamicCards[index].sessionLastRunDuration = nil
    }

    private func markDynamicSessionRunFinished(_ id: UUID, startedAt: Date) {
        guard let index = dynamicCards.firstIndex(where: { $0.id == id }) else { return }
        dynamicCards[index].sessionRunStartedAt = nil
        dynamicCards[index].sessionLastRunDuration = Date().timeIntervalSince(startedAt)
    }

    private func markFixedSessionRunStarted(at startedAt: Date) {
        sessionRunStartedAt = startedAt
        sessionLastRunDuration = nil
    }

    private func markFixedSessionRunFinished(startedAt: Date) {
        sessionRunStartedAt = nil
        sessionLastRunDuration = Date().timeIntervalSince(startedAt)
    }

    @MainActor
    private func executeSessionChainDuringRun(
        model: SystemLanguageModel,
        fixedSessionResult: inout [String: Any]?,
        dynamicSessionResults: inout [UUID: [String: Any]]
    ) async throws -> Int {
        var visited: Set<ConnectionSource> = []
        var runCount = 0
        try await runSessionChainNodeDuringRun(
            source: .fixed(.fm),
            model: model,
            fixedSessionResult: &fixedSessionResult,
            dynamicSessionResults: &dynamicSessionResults,
            visited: &visited,
            runCount: &runCount
        )
        return runCount
    }

    @MainActor
    private func runSessionChainNodeDuringRun(
        source: ConnectionSource,
        model: SystemLanguageModel,
        fixedSessionResult: inout [String: Any]?,
        dynamicSessionResults: inout [UUID: [String: Any]],
        visited: inout Set<ConnectionSource>,
        runCount: inout Int
    ) async throws {
        guard visited.insert(source).inserted else { return }
        guard isSessionSource(source) else { return }
        guard hasSessionInputConnection(for: source) else { return }

        guard try await resolveRuntimeObjectDuringRun(
            from: source,
            model: model,
            fixedSessionResult: &fixedSessionResult,
            dynamicSessionResults: &dynamicSessionResults
        ) != nil else { return }
        runCount += 1

        for downstream in downstreamSessionSources(from: source) {
            try await runSessionChainNodeDuringRun(
                source: downstream,
                model: model,
                fixedSessionResult: &fixedSessionResult,
                dynamicSessionResults: &dynamicSessionResults,
                visited: &visited,
                runCount: &runCount
            )
        }
    }

    private func downstreamSessionSources(from source: ConnectionSource) -> [ConnectionSource] {
        var seen: Set<UUID> = []
        var targets: [ConnectionSource] = []
        for connection in dynamicConnections where connection.source == source {
            guard case .dynamic(let id) = connection.target.source else { continue }
            guard dynamicCards.first(where: { $0.id == id })?.type == .session else { continue }
            guard seen.insert(id).inserted else { continue }
            targets.append(.dynamic(id))
        }
        return targets
    }

    private func isSessionSource(_ source: ConnectionSource) -> Bool {
        switch source {
        case .fixed(let node):
            return node == .fm
        case .dynamic(let id):
            return dynamicCards.first(where: { $0.id == id })?.type == .session
        }
    }

    private func hasSessionInputConnection(for source: ConnectionSource) -> Bool {
        incomingSource(for: ConnectionTarget(source: source, port: .input)) != nil
            || incomingSource(for: ConnectionTarget(source: source, port: .default)) != nil
    }

    private func runSession(
        model: SystemLanguageModel,
        promptText: String,
        messageText: String,
        schema: GenerationSchema?
    ) async throws -> [String: Any] {
        let session = LanguageModelSession(
            model: model,
            instructions: promptText.isEmpty ? nil : promptText
        )
        if let schema {
            let response = try await session.respond(to: messageText, schema: schema)
            let jsonText = response.content.jsonString
            return parseTopLevelJSONObject(from: jsonText) ?? ["message": jsonText]
        }
        let response = try await session.respond(to: messageText)
        return ["message": response.content]
    }

    @MainActor
    private func resolveSessionPromptTextDuringRun(
        targetSource: ConnectionSource,
        fallbackText: String,
        model: SystemLanguageModel,
        fixedSessionResult: inout [String: Any]?,
        dynamicSessionResults: inout [UUID: [String: Any]]
    ) async throws -> String {
        if let source = incomingSource(for: ConnectionTarget(source: targetSource, port: .prompt)),
           let text = try await resolveTextInputDuringRun(
            from: source,
            preferredKeys: ["prompt", "text"],
            model: model,
            fixedSessionResult: &fixedSessionResult,
            dynamicSessionResults: &dynamicSessionResults
           ) {
            return text
        }
        return fallbackText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @MainActor
    private func resolveSessionMessageTextDuringRun(
        targetSource: ConnectionSource,
        fallbackText: String,
        model: SystemLanguageModel,
        fixedSessionResult: inout [String: Any]?,
        dynamicSessionResults: inout [UUID: [String: Any]]
    ) async throws -> String {
        if let source = incomingSource(for: ConnectionTarget(source: targetSource, port: .input)),
           let text = try await resolveTextInputDuringRun(
            from: source,
            preferredKeys: ["message", "userMessage", "text", "input"],
            model: model,
            fixedSessionResult: &fixedSessionResult,
            dynamicSessionResults: &dynamicSessionResults
           ) {
            return text
        }
        let fallback = fallbackText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !fallback.isEmpty {
            return fallback
        }
        if case .fixed(.fm) = targetSource {
            let payload = payloadJSONObject()
            if let preferred = payload["userMessage"] as? String,
               !preferred.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return preferred
            }
            return prettifiedJSONString(from: payload) ?? ""
        }
        return ""
    }

    @MainActor
    private func resolveTextInputDuringRun(
        from source: ConnectionSource,
        preferredKeys: [String],
        model: SystemLanguageModel,
        fixedSessionResult: inout [String: Any]?,
        dynamicSessionResults: inout [UUID: [String: Any]]
    ) async throws -> String? {
        guard let object = try await resolveRuntimeObjectDuringRun(
            from: source,
            model: model,
            fixedSessionResult: &fixedSessionResult,
            dynamicSessionResults: &dynamicSessionResults
        ) else { return nil }
        for key in preferredKeys {
            if let value = object[key] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        if object.count == 1, let only = object.values.first as? String {
            let trimmed = only.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return prettifiedJSONString(from: object)
    }

    private func sessionGenerationSchemaIfConnected(for targetSource: ConnectionSource) throws -> GenerationSchema? {
        guard incomingSource(for: ConnectionTarget(source: targetSource, port: .schema)) != nil else { return nil }
        return try makeGenerationSchema(from: schemaFieldDefinitions)
    }

    @MainActor
    private func resolveRuntimeObjectDuringRun(
        from source: ConnectionSource,
        model: SystemLanguageModel,
        fixedSessionResult: inout [String: Any]?,
        dynamicSessionResults: inout [UUID: [String: Any]],
        depth: Int = 0
    ) async throws -> [String: Any]? {
        guard depth < 24 else { return nil }

        switch source {
        case .fixed(let node):
            switch node {
            case .input:
                return payloadJSONObject()
            case .schema:
                return payloadSchemaJSONObject()
            case .fm:
                if let cached = fixedSessionResult {
                    return cached
                }
                guard hasSessionInputConnection(for: .fixed(.fm)) else { return nil }
                let startedAt = Date()
                markFixedSessionRunStarted(at: startedAt)
                defer {
                    markFixedSessionRunFinished(startedAt: startedAt)
                }
                let promptText = try await resolveSessionPromptTextDuringRun(
                    targetSource: .fixed(.fm),
                    fallbackText: fmPromptDraft,
                    model: model,
                    fixedSessionResult: &fixedSessionResult,
                    dynamicSessionResults: &dynamicSessionResults
                )
                let messageText = try await resolveSessionMessageTextDuringRun(
                    targetSource: .fixed(.fm),
                    fallbackText: sessionMessageDraft,
                    model: model,
                    fixedSessionResult: &fixedSessionResult,
                    dynamicSessionResults: &dynamicSessionResults
                )
                if messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    throw PipelineRunError.missingMessage
                }
                let schema = try sessionGenerationSchemaIfConnected(for: .fixed(.fm))
                let result = try await runSession(
                    model: model,
                    promptText: promptText,
                    messageText: messageText,
                    schema: schema
                )
                fixedSessionResult = result
                return result
            case .router:
                let upstream = incomingSource(for: .fixed(.router))
                let input = if let upstream {
                    try await resolveRuntimeObjectDuringRun(
                        from: upstream,
                        model: model,
                        fixedSessionResult: &fixedSessionResult,
                        dynamicSessionResults: &dynamicSessionResults,
                        depth: depth + 1
                    )
                } else {
                    try await resolveRuntimeObjectDuringRun(
                        from: .fixed(.fm),
                        model: model,
                        fixedSessionResult: &fixedSessionResult,
                        dynamicSessionResults: &dynamicSessionResults,
                        depth: depth + 1
                    )
                }
                guard let input else { return nil }
                return applyRouterOutputs(to: input)
            case .output:
                return parseTopLevelJSONObject(from: outputRawJSON)
            }
        case .dynamic(let id):
            guard let card = dynamicCards.first(where: { $0.id == id }) else { return nil }
            switch card.type {
            case .schema:
                return payloadSchemaJSONObject()
            case .constant:
                let key = card.constantName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "value" : card.constantName
                return [key: convertPayloadValue(type: card.constantPayloadType, rawText: card.constantValue)]
            case .session:
                if let cached = dynamicSessionResults[id] {
                    return cached
                }
                guard hasSessionInputConnection(for: .dynamic(id)) else { return nil }
                let startedAt = Date()
                markDynamicSessionRunStarted(id, at: startedAt)
                defer {
                    markDynamicSessionRunFinished(id, startedAt: startedAt)
                }
                let promptText = try await resolveSessionPromptTextDuringRun(
                    targetSource: .dynamic(id),
                    fallbackText: card.sessionPrompt,
                    model: model,
                    fixedSessionResult: &fixedSessionResult,
                    dynamicSessionResults: &dynamicSessionResults
                )
                let messageText = try await resolveSessionMessageTextDuringRun(
                    targetSource: .dynamic(id),
                    fallbackText: card.sessionMessage,
                    model: model,
                    fixedSessionResult: &fixedSessionResult,
                    dynamicSessionResults: &dynamicSessionResults
                )
                if messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    throw PipelineRunError.missingMessage
                }
                let schema = try sessionGenerationSchemaIfConnected(for: .dynamic(id))
                let result = try await runSession(
                    model: model,
                    promptText: promptText,
                    messageText: messageText,
                    schema: schema
                )
                dynamicSessionResults[id] = result
                return result
            case .router:
                let upstream = incomingSource(for: .dynamic(id))
                let input = if let upstream {
                    try await resolveRuntimeObjectDuringRun(
                        from: upstream,
                        model: model,
                        fixedSessionResult: &fixedSessionResult,
                        dynamicSessionResults: &dynamicSessionResults,
                        depth: depth + 1
                    )
                } else {
                    try await resolveRuntimeObjectDuringRun(
                        from: .fixed(.fm),
                        model: model,
                        fixedSessionResult: &fixedSessionResult,
                        dynamicSessionResults: &dynamicSessionResults,
                        depth: depth + 1
                    )
                }
                guard let input else { return nil }
                return applyRouterOutputs(to: input)
            case .merge:
                var merged: [String: Any] = [:]
                let sources = mergeInputsForCard(id)
                for upstream in sources {
                    if let object = try await resolveRuntimeObjectDuringRun(
                        from: upstream,
                        model: model,
                        fixedSessionResult: &fixedSessionResult,
                        dynamicSessionResults: &dynamicSessionResults,
                        depth: depth + 1
                    ) {
                        for (key, value) in object {
                            merged[key] = value
                        }
                    }
                }
                return merged
            }
        }
    }

    private func mergeInputsForCard(_ cardID: UUID) -> [ConnectionSource] {
        let ports = mergeInputPorts(for: cardID)
        var result: [ConnectionSource] = []
        for (index, port) in ports.enumerated() {
            if let source = incomingSource(for: .dynamic(cardID, port: port)) {
                result.append(source)
                continue
            }
            if index == 0, let fallback = incomingSource(for: .dynamic(cardID, port: .default)) {
                result.append(fallback)
            }
        }
        return result
    }

    private func makeGenerationSchema(from fields: [PayloadFieldDefinition]) throws -> GenerationSchema {
        let properties = fields.compactMap(generationSchemaProperty(from:))
        return GenerationSchema(type: GeneratedContent.self, properties: properties)
    }

    private func generationSchemaProperty(from field: PayloadFieldDefinition) -> GenerationSchema.Property? {
        let key = field.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }
        let description = field.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : field.description

        switch field.type {
        case .string:
            return field.isRequired
                ? GenerationSchema.Property(name: key, description: description, type: String.self)
                : GenerationSchema.Property(name: key, description: description, type: String?.self)
        case .number:
            return field.isRequired
                ? GenerationSchema.Property(name: key, description: description, type: Double.self)
                : GenerationSchema.Property(name: key, description: description, type: Double?.self)
        case .boolean:
            return field.isRequired
                ? GenerationSchema.Property(name: key, description: description, type: Bool.self)
                : GenerationSchema.Property(name: key, description: description, type: Bool?.self)
        case .array:
            return field.isRequired
                ? GenerationSchema.Property(name: key, description: description, type: [GeneratedContent].self)
                : GenerationSchema.Property(name: key, description: description, type: [GeneratedContent]?.self)
        case .arrayString:
            return field.isRequired
                ? GenerationSchema.Property(name: key, description: description, type: [String].self)
                : GenerationSchema.Property(name: key, description: description, type: [String]?.self)
        case .arrayNumber:
            return field.isRequired
                ? GenerationSchema.Property(name: key, description: description, type: [Double].self)
                : GenerationSchema.Property(name: key, description: description, type: [Double]?.self)
        case .arrayBoolean:
            return field.isRequired
                ? GenerationSchema.Property(name: key, description: description, type: [Bool].self)
                : GenerationSchema.Property(name: key, description: description, type: [Bool]?.self)
        case .arrayObject, .arrayNull:
            return field.isRequired
                ? GenerationSchema.Property(name: key, description: description, type: [GeneratedContent].self)
                : GenerationSchema.Property(name: key, description: description, type: [GeneratedContent]?.self)
        case .object, .null:
            return field.isRequired
                ? GenerationSchema.Property(name: key, description: description, type: GeneratedContent.self)
                : GenerationSchema.Property(name: key, description: description, type: GeneratedContent?.self)
        }
    }

    private func incomingSource(for target: ConnectionTarget) -> ConnectionSource? {
        let normalized = ConnectionTarget(source: target.source, port: target.normalizedPort)
        return dynamicConnections.first {
            $0.target.source == normalized.source && $0.target.normalizedPort == normalized.normalizedPort
        }?.source
    }

    private func resolveRuntimeObject(
        from source: ConnectionSource,
        sessionResult: [String: Any]?,
        depth: Int = 0
    ) -> [String: Any]? {
        guard depth < 16 else { return nil }
        switch source {
        case .fixed(let node):
            switch node {
            case .input:
                return payloadJSONObject()
            case .schema:
                return payloadSchemaJSONObject()
            case .fm:
                return sessionResult
            case .router:
                let upstream = incomingSource(for: .fixed(.router))
                let input = upstream.flatMap { resolveRuntimeObject(from: $0, sessionResult: sessionResult, depth: depth + 1) } ?? sessionResult
                guard let input else { return nil }
                return applyRouterOutputs(to: input)
            case .output:
                return parseTopLevelJSONObject(from: outputRawJSON)
            }
        case .dynamic(let id):
            guard let card = dynamicCards.first(where: { $0.id == id }) else { return nil }
            switch card.type {
            case .schema:
                return payloadSchemaJSONObject()
            case .constant:
                let key = card.constantName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "value" : card.constantName
                return [key: convertPayloadValue(type: card.constantPayloadType, rawText: card.constantValue)]
            case .session:
                return sessionResult
            case .router:
                let upstream = incomingSource(for: .dynamic(id))
                let input = upstream.flatMap { resolveRuntimeObject(from: $0, sessionResult: sessionResult, depth: depth + 1) } ?? sessionResult
                guard let input else { return nil }
                return applyRouterOutputs(to: input)
            case .merge:
                var merged: [String: Any] = [:]
                for upstream in mergeInputsForCard(id) {
                    if let object = resolveRuntimeObject(from: upstream, sessionResult: sessionResult, depth: depth + 1) {
                        for (key, value) in object {
                            merged[key] = value
                        }
                    }
                }
                return merged
            }
        }
    }

    private func applyRouterOutputs(to object: [String: Any]) -> [String: Any] {
        let labels = routerOutputLabelsForConnectedSchema()
        guard !labels.isEmpty else { return object }
        var result: [String: Any] = [:]
        for label in labels {
            if let value = object[label] {
                result[label] = value
            }
        }
        return result.isEmpty ? object : result
    }

    private func convertPayloadValue(type: PayloadValueType, rawText: String) -> Any {
        let temp = PayloadFieldDefinition(name: "tmp", type: type, defaultValue: rawText)
        return convertPayloadDefaultValue(temp)
    }

    private func describeModelAvailability(_ availability: SystemLanguageModel.Availability) -> String {
        switch availability {
        case .available:
            return "available"
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                return "device not eligible"
            case .appleIntelligenceNotEnabled:
                return "Apple Intelligence is not enabled"
            case .modelNotReady:
                return "model is not ready"
            @unknown default:
                return "unknown reason"
            }
        }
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
    case arrayString
    case arrayNumber
    case arrayBoolean
    case arrayObject
    case arrayNull
    case null

    static var menuCases: [PayloadValueType] {
        [
            .string,
            .number,
            .boolean,
            .object,
            .null,
            .array,
            .arrayString,
            .arrayNumber,
            .arrayBoolean,
            .arrayObject,
            .arrayNull
        ]
    }

    var label: String {
        switch self {
        case .string: return "string"
        case .number: return "number"
        case .boolean: return "boolean"
        case .object: return "object"
        case .null: return "null"
        case .array: return "array<any>"
        case .arrayString: return "array<string>"
        case .arrayNumber: return "array<number>"
        case .arrayBoolean: return "array<boolean>"
        case .arrayObject: return "array<object>"
        case .arrayNull: return "array<null>"
        }
    }

    var jsonSchemaType: String {
        switch self {
        case .string: return "string"
        case .number: return "number"
        case .boolean: return "boolean"
        case .object: return "object"
        case .null: return "null"
        case .array, .arrayString, .arrayNumber, .arrayBoolean, .arrayObject, .arrayNull:
            return "array"
        }
    }

    var arrayItemJSONSchemaType: String? {
        switch self {
        case .arrayString: return "string"
        case .arrayNumber: return "number"
        case .arrayBoolean: return "boolean"
        case .arrayObject: return "object"
        case .arrayNull: return "null"
        default: return nil
        }
    }

    var isArrayLike: Bool {
        switch self {
        case .array, .arrayString, .arrayNumber, .arrayBoolean, .arrayObject, .arrayNull:
            return true
        default:
            return false
        }
    }
}

private struct PayloadFieldDefinition: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var type: PayloadValueType
    var defaultValue: String
    var isRequired: Bool
    var description: String

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case type
        case defaultValue
        case isRequired
        case description
    }

    init(
        id: UUID = UUID(),
        name: String,
        type: PayloadValueType,
        defaultValue: String,
        isRequired: Bool = true,
        description: String = ""
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.defaultValue = defaultValue
        self.isRequired = isRequired
        self.description = description
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        type = try container.decodeIfPresent(PayloadValueType.self, forKey: .type) ?? .string
        defaultValue = try container.decodeIfPresent(String.self, forKey: .defaultValue) ?? ""
        isRequired = try container.decodeIfPresent(Bool.self, forKey: .isRequired) ?? true
        description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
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
        DynamicConnection(source: .fixed(.schema), target: .fixed(.fm, port: .schema)),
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

private enum PipelineRunError: LocalizedError {
    case modelUnavailable(reason: String)
    case missingMessage
    case outputEncodingFailed
    case timeout(seconds: TimeInterval)

    var errorDescription: String? {
        switch self {
        case .modelUnavailable(let reason):
            return "Foundation Models unavailable: \(reason)"
        case .missingMessage:
            return "Session message is empty."
        case .outputEncodingFailed:
            return "Failed to encode pipeline output JSON."
        case .timeout(let seconds):
            return "Session timed out after \(Int(seconds.rounded())) seconds."
        }
    }
}

private enum SessionTimeoutOption: String, CaseIterable, Codable {
    case untilContextWindowExhausted
    case seconds10
    case seconds20
    case custom

    var label: String {
        switch self {
        case .untilContextWindowExhausted:
            return "Wait until context window is exhausted"
        case .seconds10:
            return "10 seconds"
        case .seconds20:
            return "20 seconds"
        case .custom:
            return "Custom seconds"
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
    case schema
    case session
    case router
    case merge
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
    var mergeInputCount: Int
    var sessionMessage: String
    var sessionSchema: String
    var sessionPrompt: String
    var sessionRunStartedAt: Date?
    var sessionLastRunDuration: TimeInterval?

    enum CodingKeys: String, CodingKey {
        case id
        case type
        case positionX
        case positionY
        case deckID
        case constantName
        case constantType
        case constantValue
        case mergeInputCount
        case sessionMessage
        case sessionSchema
        case sessionPrompt
    }

    init(id: UUID = UUID(), type: DynamicCardType, position: CGPoint) {
        self.id = id
        self.type = type
        self.positionX = position.x
        self.positionY = position.y
        self.deckID = "\(type.rawValue)_\(id.uuidString.lowercased().prefix(6))"
        self.constantName = "prompt"
        self.constantType = "string"
        self.constantValue = ""
        self.mergeInputCount = 2
        self.sessionMessage = ""
        self.sessionSchema = ""
        self.sessionPrompt = ""
        self.sessionRunStartedAt = nil
        self.sessionLastRunDuration = nil
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        type = try container.decodeIfPresent(DynamicCardType.self, forKey: .type) ?? .session
        positionX = try container.decodeIfPresent(Double.self, forKey: .positionX) ?? 0
        positionY = try container.decodeIfPresent(Double.self, forKey: .positionY) ?? 0
        deckID = try container.decodeIfPresent(String.self, forKey: .deckID) ?? "\(type.rawValue)_\(id.uuidString.lowercased().prefix(6))"
        constantName = try container.decodeIfPresent(String.self, forKey: .constantName) ?? "prompt"
        constantType = try container.decodeIfPresent(String.self, forKey: .constantType) ?? PayloadValueType.string.rawValue
        constantValue = try container.decodeIfPresent(String.self, forKey: .constantValue) ?? ""
        mergeInputCount = max(2, try container.decodeIfPresent(Int.self, forKey: .mergeInputCount) ?? 2)
        sessionMessage = try container.decodeIfPresent(String.self, forKey: .sessionMessage) ?? ""
        sessionSchema = try container.decodeIfPresent(String.self, forKey: .sessionSchema) ?? ""
        sessionPrompt = try container.decodeIfPresent(String.self, forKey: .sessionPrompt) ?? ""
        sessionRunStartedAt = nil
        sessionLastRunDuration = nil
    }

    var position: CGPoint {
        get { CGPoint(x: positionX, y: positionY) }
        set {
            positionX = newValue.x
            positionY = newValue.y
        }
    }

    var constantPayloadType: PayloadValueType {
        get { PayloadValueType(rawValue: constantType) ?? .string }
        set { constantType = newValue.rawValue }
    }
}

private enum ConnectionSource: Codable, Hashable {
    case fixed(NodeKind)
    case dynamic(UUID)
}

private enum ConnectionInputPort: Codable, Hashable {
    case `default`
    case input
    case schema
    case prompt
    case merge(Int)

    var label: String {
        switch self {
        case .default:
            return "input"
        case .input:
            return "message"
        case .schema:
            return "schema"
        case .prompt:
            return "prompt"
        case .merge(let index):
            return "object \(index + 1)"
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "default":
            self = .default
        case "input":
            self = .input
        case "schema":
            self = .schema
        case "prompt":
            self = .prompt
        default:
            if raw.hasPrefix("merge:"),
               let index = Int(raw.dropFirst("merge:".count)) {
                self = .merge(max(0, index))
            } else {
                self = .default
            }
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        let raw: String = {
            switch self {
            case .default:
                return "default"
            case .input:
                return "input"
            case .schema:
                return "schema"
            case .prompt:
                return "prompt"
            case .merge(let index):
                return "merge:\(index)"
            }
        }()
        try container.encode(raw)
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

private enum ConnectResult {
    case connected
    case noChange
    case cycleRejected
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
    var sessionMessageDraft: String
    var sessionSchemaDraft: String
    var sessionTimeoutOption: String
    var sessionCustomTimeoutSeconds: String
    var routingMode: String
    var routingJSONPath: String
    var inputCardX: Double
    var inputCardY: Double
    var schemaCardX: Double
    var schemaCardY: Double
    var sessionCardX: Double
    var sessionCardY: Double
    var routerCardX: Double
    var routerCardY: Double
    var outputCardX: Double
    var outputCardY: Double
    var deletedFixedNodes: [NodeKind]
    var dynamicCards: [DynamicCard]
    var dynamicConnections: [DynamicConnection]
    var outputViewerMode: String
    var outputRawJSON: String
    var payloadFieldDefinitions: [PayloadFieldDefinition]
    var schemaFieldDefinitions: [PayloadFieldDefinition]

    enum CodingKeys: String, CodingKey {
        case schemaVersion
        case decks
        case selectedNode
        case fmNameDraft
        case fmDeckKindDraft
        case fmPromptDraft
        case fmNotesDraft
        case sessionMessageDraft
        case sessionSchemaDraft
        case sessionTimeoutOption
        case sessionCustomTimeoutSeconds
        case routingMode
        case routingJSONPath
        case inputCardX
        case inputCardY
        case schemaCardX
        case schemaCardY
        case sessionCardX
        case sessionCardY
        case routerCardX
        case routerCardY
        case outputCardX
        case outputCardY
        case deletedFixedNodes
        case dynamicCards
        case dynamicConnections
        case outputViewerMode
        case outputRawJSON
        case payloadFieldDefinitions
        case schemaFieldDefinitions
    }

    init(
        schemaVersion: Int,
        decks: [Deck],
        selectedNode: String,
        fmNameDraft: String,
        fmDeckKindDraft: String,
        fmPromptDraft: String,
        fmNotesDraft: String,
        sessionMessageDraft: String,
        sessionSchemaDraft: String,
        sessionTimeoutOption: String,
        sessionCustomTimeoutSeconds: String,
        routingMode: String,
        routingJSONPath: String,
        inputCardX: Double,
        inputCardY: Double,
        schemaCardX: Double,
        schemaCardY: Double,
        sessionCardX: Double,
        sessionCardY: Double,
        routerCardX: Double,
        routerCardY: Double,
        outputCardX: Double,
        outputCardY: Double,
        deletedFixedNodes: [NodeKind],
        dynamicCards: [DynamicCard],
        dynamicConnections: [DynamicConnection],
        outputViewerMode: String,
        outputRawJSON: String,
        payloadFieldDefinitions: [PayloadFieldDefinition],
        schemaFieldDefinitions: [PayloadFieldDefinition]
    ) {
        self.schemaVersion = schemaVersion
        self.decks = decks
        self.selectedNode = selectedNode
        self.fmNameDraft = fmNameDraft
        self.fmDeckKindDraft = fmDeckKindDraft
        self.fmPromptDraft = fmPromptDraft
        self.fmNotesDraft = fmNotesDraft
        self.sessionMessageDraft = sessionMessageDraft
        self.sessionSchemaDraft = sessionSchemaDraft
        self.sessionTimeoutOption = sessionTimeoutOption
        self.sessionCustomTimeoutSeconds = sessionCustomTimeoutSeconds
        self.routingMode = routingMode
        self.routingJSONPath = routingJSONPath
        self.inputCardX = inputCardX
        self.inputCardY = inputCardY
        self.schemaCardX = schemaCardX
        self.schemaCardY = schemaCardY
        self.sessionCardX = sessionCardX
        self.sessionCardY = sessionCardY
        self.routerCardX = routerCardX
        self.routerCardY = routerCardY
        self.outputCardX = outputCardX
        self.outputCardY = outputCardY
        self.deletedFixedNodes = deletedFixedNodes
        self.dynamicCards = dynamicCards
        self.dynamicConnections = dynamicConnections
        self.outputViewerMode = outputViewerMode
        self.outputRawJSON = outputRawJSON
        self.payloadFieldDefinitions = payloadFieldDefinitions
        self.schemaFieldDefinitions = schemaFieldDefinitions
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
        sessionMessageDraft = try container.decodeIfPresent(String.self, forKey: .sessionMessageDraft) ?? ""
        sessionSchemaDraft = try container.decodeIfPresent(String.self, forKey: .sessionSchemaDraft) ?? ""
        sessionTimeoutOption = try container.decodeIfPresent(String.self, forKey: .sessionTimeoutOption) ?? SessionTimeoutOption.untilContextWindowExhausted.rawValue
        sessionCustomTimeoutSeconds = try container.decodeIfPresent(String.self, forKey: .sessionCustomTimeoutSeconds) ?? "30"
        routingMode = try container.decodeIfPresent(String.self, forKey: .routingMode) ?? "full"
        routingJSONPath = try container.decodeIfPresent(String.self, forKey: .routingJSONPath) ?? "$"
        inputCardX = try container.decodeIfPresent(Double.self, forKey: .inputCardX) ?? 170
        inputCardY = try container.decodeIfPresent(Double.self, forKey: .inputCardY) ?? 340
        schemaCardX = try container.decodeIfPresent(Double.self, forKey: .schemaCardX) ?? 380
        schemaCardY = try container.decodeIfPresent(Double.self, forKey: .schemaCardY) ?? 340
        sessionCardX = try container.decodeIfPresent(Double.self, forKey: .sessionCardX) ?? 560
        sessionCardY = try container.decodeIfPresent(Double.self, forKey: .sessionCardY) ?? 340
        routerCardX = try container.decodeIfPresent(Double.self, forKey: .routerCardX) ?? 760
        routerCardY = try container.decodeIfPresent(Double.self, forKey: .routerCardY) ?? 340
        outputCardX = try container.decodeIfPresent(Double.self, forKey: .outputCardX) ?? 950
        outputCardY = try container.decodeIfPresent(Double.self, forKey: .outputCardY) ?? 340
        deletedFixedNodes = try container.decodeIfPresent([NodeKind].self, forKey: .deletedFixedNodes) ?? []
        dynamicCards = try container.decodeIfPresent([DynamicCard].self, forKey: .dynamicCards) ?? []
        dynamicConnections = try container.decodeIfPresent([DynamicConnection].self, forKey: .dynamicConnections) ?? []
        outputViewerMode = try container.decodeIfPresent(String.self, forKey: .outputViewerMode) ?? "jsonForm"
        outputRawJSON = try container.decodeIfPresent(String.self, forKey: .outputRawJSON) ?? "{}"
        payloadFieldDefinitions = try container.decodeIfPresent([PayloadFieldDefinition].self, forKey: .payloadFieldDefinitions) ?? makeDefaultPayloadFields()
        schemaFieldDefinitions = try container.decodeIfPresent([PayloadFieldDefinition].self, forKey: .schemaFieldDefinitions) ?? makeDefaultPayloadFields()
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
    case schema
    case fm
    case router
    case output

    var id: String { rawValue }

    var label: String {
        switch self {
        case .input: return "Input Card"
        case .schema: return "Schema Card"
        case .fm: return "Session Card"
        case .router: return "Router Card"
        case .output: return "Output Card"
        }
    }

    func deckIDPreview(using deck: Deck?) -> String {
        switch self {
        case .input:
            return "input_seed"
        case .schema:
            return "schema_main"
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
    var style: DeckNodeCardStyle = .input
    var headerSymbolNames: [String] = ["swift", "iphone.and.arrow.right.inward"]
    var useSchemaModelerLayout: Bool = false
    var inputPortTint: Color = .blue
    var outputPortTint: Color = .mint
    var outputPortLabel: String = "object"
    var onInputPortPositionChanged: ((CGPoint) -> Void)? = nil
    var onOutputPortPositionChanged: ((CGPoint) -> Void)? = nil
    var onInputPortDragChanged: ((DragGesture.Value) -> Void)? = nil
    var onInputPortDragEnded: ((DragGesture.Value) -> Void)? = nil
    var onOutputPortDragChanged: ((DragGesture.Value) -> Void)? = nil
    var onOutputPortDragEnded: ((DragGesture.Value) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: -3) {
                    ForEach(headerSymbolNames, id: \.self) { symbolName in
                        Image(systemName: symbolName)
                            .font(.system(size: symbolName == "swift" ? 15.6 : 13, weight: .semibold))
                    }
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

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(deckID)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach($fields) { $field in
                            let errorMessage = validationMessage(for: field)
                            if useSchemaModelerLayout {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 4) {
                                        TextField("property", text: $field.name)
                                            .textFieldStyle(.roundedBorder)
                                            .font(.system(size: formFontSize))
                                            .frame(width: nameColumnWidth, alignment: .leading)
                                        PayloadValueTypeMenu(selection: $field.type)
                                        .frame(width: typeColumnWidth)
                                        .font(.system(size: formFontSize))
                                        TextField("initial value", text: $field.defaultValue)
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
                                    HStack(spacing: 8) {
                                        Toggle("required", isOn: $field.isRequired)
                                            .toggleStyle(.checkbox)
                                            .font(.system(size: formFontSize))
                                            .fixedSize()
                                        TextField(
                                            "",
                                            text: $field.description,
                                            prompt: Text("input description")
                                        )
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(size: formFontSize))
                                    }
                                }
                            } else {
                                HStack(spacing: 4) {
                                    TextField("name", text: $field.name)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(size: formFontSize))
                                        .frame(width: nameColumnWidth, alignment: .leading)
                                    PayloadValueTypeMenu(selection: $field.type)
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
                    }
                    .padding(.trailing, 4)
                }
                .frame(maxHeight: min(CGFloat(max(fields.count, 1)) * (useSchemaModelerLayout ? 62 : 34) + 8, 260))

                HStack {
                    Button {
                        addField()
                    } label: {
                        Label("Add", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button {
                        onLoadJSON()
                    } label: {
                        Label("Load", systemImage: "document.badge.arrow.up.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Spacer()
                }
            }
            .padding(10)
        }
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(selectionStyle.borderColor, lineWidth: selectionStyle.borderWidth)
        )
        .overlay(alignment: .leading) {
            if showInputPort {
                CardPortView(kind: .input, tint: inputPortTint)
                    .background(
                        PortPositionReader { point in
                            onInputPortPositionChanged?(point)
                        }
                    )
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
        .overlay(alignment: .topTrailing) {
            if showOutputPort {
                HStack(spacing: 6) {
                    Text(outputPortLabel)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                    CardPortView(kind: .output, tint: outputPortTint)
                        .background(
                            PortPositionReader { point in
                                onOutputPortPositionChanged?(point)
                            }
                        )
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
                .padding(.top, 44)
                .offset(x: 7)
            }
        }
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
        case .array, .arrayString, .arrayNumber, .arrayBoolean, .arrayObject, .arrayNull:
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

private struct SessionDeckNodeCard: View {
    let title: String
    let deckID: String
    let selectionStyle: CardSelectionStyle
    let isRunning: Bool
    let runStartedAt: Date?
    let lastRunDuration: TimeInterval?
    @Binding var timeoutOption: SessionTimeoutOption
    @Binding var customTimeoutSeconds: String
    @Binding var messageValue: String
    @Binding var schemaValue: String
    @Binding var promptValue: String
    let isMessageConnected: Bool
    let isSchemaConnected: Bool
    let isPromptConnected: Bool
    var onInputPortPositionChanged: ((ConnectionInputPort, CGPoint) -> Void)? = nil
    var onOutputPortPositionChanged: ((CGPoint) -> Void)? = nil
    var onInputPortDragChanged: ((ConnectionInputPort, DragGesture.Value) -> Void)? = nil
    var onInputPortDragEnded: ((ConnectionInputPort, DragGesture.Value) -> Void)? = nil
    var onOutputPortDragChanged: ((DragGesture.Value) -> Void)? = nil
    var onOutputPortDragEnded: ((DragGesture.Value) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "apple.intelligence")
                    .font(.system(size: 13, weight: .semibold))
                Text(title)
                    .font(.headline)
                    .bold()
                    .lineLimit(1)
                Spacer()
            }
            .foregroundStyle(DeckNodeCardStyle.session.headerForeground)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(DeckNodeCardStyle.session.headerBackground)

            VStack(alignment: .leading, spacing: 10) {
                Text(deckID)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Divider()
                sessionInputRow(port: .input, label: "message", value: $messageValue, isConnected: isMessageConnected, placeholder: "fixed message")
                sessionInputRow(port: .schema, label: "schema", value: $schemaValue, isConnected: isSchemaConnected, placeholder: "fixed schema")
                sessionInputRow(port: .prompt, label: "prompt", value: $promptValue, isConnected: isPromptConnected, placeholder: "fixed prompt")
                Divider()
                timeoutMenuView
                sessionDurationView
                Spacer(minLength: 0)
            }
            .padding(12)
        }
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(selectionStyle.borderColor, lineWidth: selectionStyle.borderWidth)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(isRunning ? Color.green.opacity(0.95) : Color.clear, lineWidth: 2)
        )
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 6) {
                Text("result")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                CardPortView(kind: .output, tint: .teal)
                    .background(
                        PortPositionReader { point in
                            onOutputPortPositionChanged?(point)
                        }
                    )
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
            .padding(.top, 44)
            .offset(x: 7)
        }
        .shadow(color: .black.opacity(0.08), radius: 10, x: 0, y: 5)
    }

    private var timeoutMenuView: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("timeout")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Picker("Timeout", selection: $timeoutOption) {
                    ForEach(SessionTimeoutOption.allCases, id: \.self) { option in
                        Text(option.label).tag(option)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .font(.system(size: 11))
            }
            if timeoutOption == .custom {
                HStack(spacing: 6) {
                    Text("custom seconds")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                    TextField("seconds", text: $customTimeoutSeconds)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(width: 76)
                }
            }
        }
    }

    @ViewBuilder
    private var sessionDurationView: some View {
        if isRunning, let runStartedAt {
            TimelineView(.periodic(from: runStartedAt, by: 0.1)) { context in
                Text("duration: \(formatDuration(context.date.timeIntervalSince(runStartedAt)))")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.green)
            }
        } else if let lastRunDuration {
            Text("duration: \(formatDuration(lastRunDuration))")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
        } else {
            Text("duration: -")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    private func formatDuration(_ value: TimeInterval) -> String {
        let safe = max(0, value)
        return String(format: "%.1fs", safe)
    }

    private func inputPortTint(for port: ConnectionInputPort) -> Color {
        switch port {
        case .input:
            return .blue
        case .schema:
            return .teal
        case .prompt:
            return .blue
        case .default:
            return .teal
        case .merge:
            return .blue
        }
    }

    @ViewBuilder
    private func sessionInputRow(
        port: ConnectionInputPort,
        label: String,
        value: Binding<String>,
        isConnected: Bool,
        placeholder: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                CardPortView(kind: .input, tint: inputPortTint(for: port))
                    .background(
                        PortPositionReader { point in
                            onInputPortPositionChanged?(port, point)
                        }
                    )
                    .offset(x: -19)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named(playmatCoordinateSpaceName))
                            .onChanged { dragValue in
                                onInputPortDragChanged?(port, dragValue)
                            }
                            .onEnded { dragValue in
                                onInputPortDragEnded?(port, dragValue)
                            }
                    )
                Text(label)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            if !isConnected {
                TextField(placeholder, text: value)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
            }
        }
    }
}

private struct RouterDeckNodeCard: View {
    let title: String
    let selectionStyle: CardSelectionStyle
    let outputLabels: [String]
    var onInputPortDragChanged: ((DragGesture.Value) -> Void)? = nil
    var onInputPortDragEnded: ((DragGesture.Value) -> Void)? = nil
    var onOutputPortDragChanged: ((DragGesture.Value) -> Void)? = nil
    var onOutputPortDragEnded: ((DragGesture.Value) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 13, weight: .semibold))
                Text(title)
                    .font(.headline)
                    .bold()
                    .lineLimit(1)
                Spacer()
            }
            .foregroundStyle(DeckNodeCardStyle.router.headerForeground)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(DeckNodeCardStyle.router.headerBackground)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("route in")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                Divider()
                Text("output")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(outputLabels.enumerated()), id: \.offset) { _, label in
                        HStack(spacing: 6) {
                            Text(label)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                    }
                }
                if outputLabels.isEmpty {
                    Text("(schema outputs)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
        }
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(selectionStyle.borderColor, lineWidth: selectionStyle.borderWidth)
        )
        .overlay(alignment: .leading) {
            CardPortView(kind: .input, tint: .teal)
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
        .overlay(alignment: .trailing) {
            VStack(alignment: .trailing, spacing: 8) {
                ForEach(Array(outputLabels.enumerated()), id: \.offset) { _, _ in
                    CardPortView(kind: .output, tint: .blue)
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
            .offset(x: 7)
            .padding(.top, 78)
        }
        .shadow(color: .black.opacity(0.08), radius: 10, x: 0, y: 5)
    }
}

private struct ConstantDeckNodeCard: View {
    let title: String
    let deckID: String
    let selectionStyle: CardSelectionStyle
    @Binding var label: String
    @Binding var valueType: PayloadValueType
    @Binding var value: String
    var onOutputPortPositionChanged: ((CGPoint) -> Void)? = nil
    var onOutputPortDragChanged: ((DragGesture.Value) -> Void)? = nil
    var onOutputPortDragEnded: ((DragGesture.Value) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "character")
                    .font(.system(size: 13, weight: .semibold))
                Text(title)
                    .font(.headline)
                    .bold()
                    .lineLimit(1)
                Spacer()
            }
            .foregroundStyle(DeckNodeCardStyle.constant.headerForeground)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(DeckNodeCardStyle.constant.headerBackground)

            VStack(alignment: .leading, spacing: 8) {
                Text(deckID)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Divider()
                HStack(spacing: 4) {
                    TextField("label", text: $label)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                        .frame(width: 72, alignment: .leading)
                    PayloadValueTypeMenu(selection: $valueType)
                    .frame(width: 120)
                    .font(.system(size: 11))
                    TextField("value", text: $value)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
        }
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(selectionStyle.borderColor, lineWidth: selectionStyle.borderWidth)
        )
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 6) {
                Text("value")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                CardPortView(kind: .output, tint: .blue)
                    .background(
                        PortPositionReader { point in
                            onOutputPortPositionChanged?(point)
                        }
                    )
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
            .padding(.top, 44)
            .offset(x: 7)
        }
        .shadow(color: .black.opacity(0.08), radius: 10, x: 0, y: 5)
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
    var inputPortTint: Color = .blue
    var outputPortTint: Color = .mint
    var outputPortLabel: String = "response"
    var inputPorts: [ConnectionInputPort] = [.default]
    var onInputPortPositionChanged: ((ConnectionInputPort, CGPoint) -> Void)? = nil
    var onOutputPortPositionChanged: ((CGPoint) -> Void)? = nil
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
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(selectionStyle.borderColor, lineWidth: selectionStyle.borderWidth)
        )
        .overlay(alignment: .leading) {
            if showInputPort {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(inputPorts, id: \.self) { inputPort in
                        HStack(spacing: 6) {
                            CardPortView(kind: .input, tint: inputPortTint)
                                .background(
                                    PortPositionReader { point in
                                        onInputPortPositionChanged?(inputPort, point)
                                    }
                                )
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
        .overlay(alignment: .topTrailing) {
            if showOutputPort {
                HStack(spacing: 6) {
                    Text(outputPortLabel)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                    CardPortView(kind: .output, tint: outputPortTint)
                        .background(
                            PortPositionReader { point in
                                onOutputPortPositionChanged?(point)
                            }
                        )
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
                .padding(.top, 44)
                .offset(x: 7)
            }
        }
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
    case schema
    case session
    case output
    case router
    case merge
    case constant

    var symbolNames: [String] {
        switch self {
        case .input:
            return ["swift", "iphone.and.arrow.right.inward"]
        case .schema:
            return ["curlybraces.square"]
        case .session:
            return ["apple.intelligence"]
        case .output:
            return ["iphone.and.arrow.right.outward", "swift"]
        case .router:
            return ["arrow.triangle.branch"]
        case .merge:
            return ["arrow.trianglehead.merge"]
        case .constant:
            return ["character"]
        }
    }

    private var baseColor: Color {
        switch self {
        case .input:
            return .green
        case .schema:
            return .teal
        case .session:
            return .blue
        case .output:
            return .indigo
        case .router:
            return .orange
        case .merge:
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
    var tint: Color? = nil

    var resolvedTint: Color {
        if let tint {
            return tint
        }
        switch kind {
        case .input: return .blue
        case .output: return .mint
        }
    }

    var body: some View {
        Circle()
            .fill(resolvedTint)
            .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: 1))
            .frame(width: 14, height: 14)
            .shadow(color: .black.opacity(0.2), radius: 3, x: 0, y: 1)
    }
}

private struct PayloadValueTypeMenu: View {
    @Binding var selection: PayloadValueType

    var body: some View {
        Picker(selection: $selection) {
            ForEach(PayloadValueType.menuCases, id: \.self) { type in
                Text(type.label).tag(type)
            }
        } label: {
            EmptyView()
        }
        .pickerStyle(.menu)
        .labelsHidden()
    }
}

private struct PortPositionReader: View {
    let onChange: (CGPoint) -> Void

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .named(playmatCoordinateSpaceName))
            let center = CGPoint(x: frame.midX, y: frame.midY)
            Color.clear
                .allowsHitTesting(false)
                .onAppear {
                    onChange(center)
                }
                .onChange(of: center) { _, newValue in
                    onChange(newValue)
                }
        }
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
    var startSide: CardPortSide = .output

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: start)

        let controlOffset = abs(end.x - start.x) * 0.35
        let c1X = startSide == .input ? start.x - controlOffset : start.x + controlOffset
        let c2X = startSide == .input ? end.x + controlOffset : end.x - controlOffset
        let c1 = CGPoint(x: c1X, y: start.y)
        let c2 = CGPoint(x: c2X, y: end.y)
        path.addCurve(to: end, control1: c1, control2: c2)
        return path
    }
}

private struct EdgeTypeMismatchBadge: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10, weight: .semibold))
            Text("type differs")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.red.opacity(0.92))
        .clipShape(Capsule())
    }
}
