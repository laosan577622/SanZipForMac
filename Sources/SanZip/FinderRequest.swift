import AppKit

// Compiled into both the app and the sandboxed Finder extension. A launch URL
// identifies a private, single-use pasteboard. It never supplies paths or actions.
enum FinderCommand: String, Codable, Sendable {
    case compose, append, zip, sevenZip
    case extractCurrent, extract, extractTo, preview, verify, hash
}

struct FinderRequest: Codable, Sendable {
    let command: FinderCommand
    let urls: [URL]
    private let created: Date

    init(_ command: FinderCommand, urls: [URL]) {
        self.command = command
        self.urls = urls
        created = Date()
    }

    static let scheme = "sanzip-finder"
    private static let type = NSPasteboard.PasteboardType("xyz.577622.SanZip.finder-request")
    private static let lifetime: TimeInterval = 60

    private var valid: Bool {
        abs(created.timeIntervalSinceNow) < Self.lifetime && !urls.isEmpty &&
            urls.allSatisfy { $0.isFileURL && ($0.host ?? "").isEmpty && $0.path.hasPrefix("/") }
    }

    @MainActor private static func board(for token: UUID) -> NSPasteboard {
        NSPasteboard(name: .init(type.rawValue + "." + token.uuidString))
    }

    @MainActor func prepare() -> URL? {
        let token = UUID()
        guard valid, let data = try? JSONEncoder().encode(self),
              let url = URL(string: "\(Self.scheme)://menu/\(token.uuidString)") else { return nil }
        let board = Self.board(for: token)
        guard board.setData(data, forType: Self.type) else {
            board.releaseGlobally()
            return nil
        }
        // Clean up if the application was launched but never handled the event.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.lifetime))
            board.releaseGlobally()
        }
        return url
    }

    @MainActor static func consume(_ url: URL) -> Self? {
        guard let token = UUID(uuidString: url.lastPathComponent),
              url.absoluteString == "\(scheme)://menu/\(token.uuidString)" else { return nil }
        let board = board(for: token)
        defer { board.releaseGlobally() }
        guard let data = board.data(forType: type),
              let request = try? JSONDecoder().decode(Self.self, from: data), request.valid else { return nil }
        return request
    }
}
