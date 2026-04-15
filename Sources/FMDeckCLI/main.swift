import DeckCore
import Foundation

struct CLI {
    private let storage = DeckStorage()
    private let deckFactory = DeckFactory()
    private let handoffBuilder = TransferDocumentBuilder()

    func run(arguments: [String]) throws {
        guard arguments.count >= 2 else {
            printUsage()
            return
        }

        switch arguments[1] {
        case "chat":
            try runChat(arguments: Array(arguments.dropFirst(2)))
        case "make-deck":
            try makeDeck(arguments: Array(arguments.dropFirst(2)))
        case "connect":
            try connectNodes(arguments: Array(arguments.dropFirst(2)))
        case "handoff":
            try emitHandoff(arguments: Array(arguments.dropFirst(2)))
        default:
            print("Unknown command: \(arguments[1])")
            printUsage()
        }
    }

    private func runChat(arguments: [String]) throws {
        let systemPrompt = value(for: "--system", in: arguments) ?? "You are an FM Deck assistant."
        var session = ChatSession(systemPrompt: systemPrompt)

        print("FM Deck chat. Type ':q' to exit.")
        while true {
            print("you> ", terminator: "")
            guard let input = readLine() else { break }
            if input == ":q" { break }
            session.appendUser(input)

            let response = "[prototype] Received: \(input)"
            session.appendAssistant(response)
            print("ai> \(response)")
        }

        if let savePath = value(for: "--save", in: arguments) {
            let url = URL(fileURLWithPath: savePath)
            try storage.save(session.messages, to: url)
            print("Saved chat log to \(url.path)")
        }
    }

    private func makeDeck(arguments: [String]) throws {
        let title = try requiredValue(for: "--title", in: arguments)
        let prompt = try requiredValue(for: "--prompt", in: arguments)
        let notes = value(for: "--notes", in: arguments) ?? ""
        let guide = value(for: "--guide", in: arguments) ?? "方向性を定義する"
        let format = value(for: "--format", in: arguments) ?? "markdown"
        let output = try requiredValue(for: "--out", in: arguments)

        let deck = deckFactory.makeDeck(
            title: title,
            prompt: prompt,
            notes: notes,
            guidePurpose: guide,
            outputFormat: format
        )

        try storage.save(deck, to: URL(fileURLWithPath: output))
        print("Deck saved: \(output)")
        print("Deck UUID: \(deck.id.uuidString)")
        print("Deck ID: \(deck.deckID)")
    }

    private func connectNodes(arguments: [String]) throws {
        let networkPath = try requiredValue(for: "--network", in: arguments)
        let fromDeckPath = try requiredValue(for: "--from-deck", in: arguments)
        let toDeckPath = try requiredValue(for: "--to-deck", in: arguments)
        let rule = value(for: "--rule", in: arguments) ?? "次デッキへ出力を受け渡す"

        let networkURL = URL(fileURLWithPath: networkPath)
        let network: DeckNetwork
        if FileManager.default.fileExists(atPath: networkURL.path) {
            network = try storage.load(DeckNetwork.self, from: networkURL)
        } else {
            network = DeckNetwork()
        }

        let fromDeck = try storage.load(Deck.self, from: URL(fileURLWithPath: fromDeckPath))
        let toDeck = try storage.load(Deck.self, from: URL(fileURLWithPath: toDeckPath))

        var mutable = network
        let fromNode = DeckNode(deckID: fromDeck.id, label: fromDeck.title)
        let toNode = DeckNode(deckID: toDeck.id, label: toDeck.title)
        mutable.connect(from: fromNode, to: toNode, rule: rule)

        try storage.save(mutable, to: networkURL)
        print("Connected \(fromDeck.title) -> \(toDeck.title)")
        print("Network saved: \(networkPath)")
    }

    private func emitHandoff(arguments: [String]) throws {
        let project = try requiredValue(for: "--project", in: arguments)
        let objective = try requiredValue(for: "--objective", in: arguments)
        let deckPath = try requiredValue(for: "--deck", in: arguments)
        let networkPath = value(for: "--network", in: arguments)
        let target = value(for: "--target", in: arguments) ?? "Codex / Claude Code"
        let out = try requiredValue(for: "--out", in: arguments)

        let deck = try storage.load(Deck.self, from: URL(fileURLWithPath: deckPath))
        let network: DeckNetwork
        if let networkPath {
            network = try storage.load(DeckNetwork.self, from: URL(fileURLWithPath: networkPath))
        } else {
            network = DeckNetwork()
        }

        let document = handoffBuilder.build(
            projectName: project,
            objective: objective,
            deck: deck,
            network: network,
            targetLLM: target
        )

        try document.write(
            to: URL(fileURLWithPath: out),
            atomically: true,
            encoding: .utf8
        )
        print("Handoff document written: \(out)")
    }

    private func value(for key: String, in args: [String]) -> String? {
        guard let i = args.firstIndex(of: key), args.indices.contains(i + 1) else { return nil }
        return args[i + 1]
    }

    private func requiredValue(for key: String, in args: [String]) throws -> String {
        guard let value = value(for: key, in: args) else {
            throw CLIError.missingArgument(key)
        }
        return value
    }

    private func printUsage() {
        print("""
        fmdeck commands:
          chat [--system <text>] [--save <path>]
          make-deck --title <text> --prompt <text> [--notes <text>] [--guide <text>] [--format <text>] --out <path>
          connect --network <path> --from-deck <path> --to-deck <path> [--rule <text>]
          handoff --project <name> --objective <text> --deck <path> [--network <path>] [--target <name>] --out <path>
        """)
    }
}

enum CLIError: Error, LocalizedError {
    case missingArgument(String)

    var errorDescription: String? {
        switch self {
        case .missingArgument(let key):
            return "Missing required argument: \(key)"
        }
    }
}

do {
    try CLI().run(arguments: CommandLine.arguments)
} catch {
    fputs("error: \(error.localizedDescription)\n", stderr)
    exit(1)
}
