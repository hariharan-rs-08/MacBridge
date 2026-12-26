import Foundation

/// The icons a page can have (design PageEditor, D10Symbols): 70 SF Symbols
/// in five groups. Apple has no public list of every symbol, so the app
/// ships this chosen one; adding an icon is one line.
public enum PageSymbols {
    public struct Icon: Sendable, Hashable, Identifiable {
        /// The SF Symbol name, saved with the page.
        public let symbol: String
        /// The name shown under the tile ("Icon: Chart") and read by VoiceOver.
        public let name: String
        /// Plain words search also looks at ("graph stats report").
        public let words: String
        public var id: String { symbol }

        /// Search: the name, the symbol name and the words, ignoring case.
        public func matches(_ query: String) -> Bool {
            let query = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !query.isEmpty else { return true }
            return "\(name) \(symbol) \(words)".lowercased().contains(query)
        }
    }

    public struct Group: Sendable, Identifiable {
        public let title: String
        public let icons: [Icon]
        public var id: String { title }
    }

    public static let groups: [Group] = [
        Group(title: "Everyday", icons: [
            Icon(symbol: "square.grid.2x2", name: "Grid", words: "page default widgets"),
            Icon(symbol: "waveform.path.ecg", name: "Activity", words: "pulse health monitor"),
            Icon(symbol: "chart.bar", name: "Chart", words: "graph stats report"),
            Icon(symbol: "gauge.with.needle", name: "Gauge", words: "speed performance"),
            Icon(symbol: "slider.horizontal.3", name: "Sliders", words: "controls settings"),
            Icon(symbol: "list.bullet", name: "List", words: "tasks todo"),
            Icon(symbol: "star", name: "Star", words: "favourite favorite"),
            Icon(symbol: "heart", name: "Heart", words: "love health"),
            Icon(symbol: "house", name: "House", words: "home"),
            Icon(symbol: "clock", name: "Clock", words: "time"),
            Icon(symbol: "calendar", name: "Calendar", words: "date schedule"),
            Icon(symbol: "bell", name: "Bell", words: "alerts reminder"),
            Icon(symbol: "bolt", name: "Bolt", words: "power automation energy"),
            Icon(symbol: "flag", name: "Flag", words: "goal"),
            Icon(symbol: "tag", name: "Tag", words: "label"),
            Icon(symbol: "link", name: "Link", words: "web"),
        ]),
        Group(title: "Mac and devices", icons: [
            Icon(symbol: "desktopcomputer", name: "Desktop Mac", words: "computer"),
            Icon(symbol: "display", name: "Display", words: "screen monitor"),
            Icon(symbol: "keyboard", name: "Keyboard", words: "type"),
            Icon(symbol: "printer", name: "Printer", words: "paper"),
            Icon(symbol: "server.rack", name: "Server", words: "rack host"),
            Icon(symbol: "cpu", name: "Processor", words: "chip"),
            Icon(symbol: "memorychip", name: "Memory", words: "ram chip"),
            Icon(symbol: "internaldrive", name: "Disk", words: "storage drive"),
            Icon(symbol: "battery.100percent", name: "Battery", words: "power"),
            Icon(symbol: "wifi", name: "Wi-Fi", words: "network wireless"),
            Icon(symbol: "cable.connector", name: "Cable", words: "usb"),
            Icon(symbol: "globe", name: "Globe", words: "internet web browser"),
        ]),
        Group(title: "Media", icons: [
            Icon(symbol: "music.note", name: "Music", words: "song audio"),
            Icon(symbol: "headphones", name: "Headphones", words: "audio listen"),
            Icon(symbol: "hifispeaker", name: "Speaker", words: "audio sound"),
            Icon(symbol: "speaker.wave.2", name: "Volume", words: "sound audio"),
            Icon(symbol: "mic", name: "Microphone", words: "record voice audio"),
            Icon(symbol: "radio", name: "Radio", words: "listen"),
            Icon(symbol: "tv", name: "TV", words: "screen watch"),
            Icon(symbol: "film", name: "Film", words: "video movie"),
            Icon(symbol: "camera", name: "Camera", words: "photo"),
            Icon(symbol: "photo", name: "Photo", words: "picture image"),
            Icon(symbol: "book", name: "Book", words: "read"),
            Icon(symbol: "gamecontroller", name: "Games", words: "play controller"),
        ]),
        Group(title: "Work", icons: [
            Icon(symbol: "hammer", name: "Hammer", words: "build developer xcode"),
            Icon(symbol: "terminal", name: "Terminal", words: "code developer shell"),
            Icon(symbol: "arrow.triangle.branch", name: "Branch", words: "git code repository"),
            Icon(symbol: "ladybug", name: "Bug", words: "test debug code"),
            Icon(symbol: "wrench.adjustable", name: "Wrench", words: "tools fix"),
            Icon(symbol: "shippingbox", name: "Package", words: "release delivery"),
            Icon(symbol: "folder", name: "Folder", words: "files"),
            Icon(symbol: "doc.text", name: "Document", words: "file paper writing"),
            Icon(symbol: "envelope", name: "Mail", words: "email message"),
            Icon(symbol: "briefcase", name: "Briefcase", words: "work office business"),
            Icon(symbol: "pencil", name: "Pencil", words: "write edit"),
            Icon(symbol: "paintbrush", name: "Paintbrush", words: "design art"),
        ]),
        Group(title: "Home and life", icons: [
            Icon(symbol: "lightbulb", name: "Light bulb", words: "idea lights"),
            Icon(symbol: "lock", name: "Lock", words: "security private"),
            Icon(symbol: "key", name: "Key", words: "security password"),
            Icon(symbol: "bed.double", name: "Bed", words: "sleep night"),
            Icon(symbol: "cup.and.saucer", name: "Cup", words: "coffee tea break"),
            Icon(symbol: "sun.max", name: "Sun", words: "day morning weather"),
            Icon(symbol: "moon", name: "Moon", words: "night focus sleep"),
            Icon(symbol: "cloud", name: "Cloud", words: "weather"),
            Icon(symbol: "drop", name: "Drop", words: "water"),
            Icon(symbol: "flame", name: "Flame", words: "fire hot"),
            Icon(symbol: "leaf", name: "Leaf", words: "nature garden plant"),
            Icon(symbol: "pawprint", name: "Paw", words: "pet dog cat"),
            Icon(symbol: "figure.run", name: "Running", words: "exercise sport fitness"),
            Icon(symbol: "car", name: "Car", words: "drive travel"),
            Icon(symbol: "airplane", name: "Airplane", words: "travel trip flight"),
            Icon(symbol: "cart", name: "Cart", words: "shopping"),
            Icon(symbol: "gift", name: "Gift", words: "present birthday"),
            Icon(symbol: "graduationcap", name: "Graduation cap", words: "school study learn"),
        ]),
    ]

    public static let all: [Icon] = groups.flatMap(\.icons)

    /// The groups with only the icons that match, empty groups left out.
    public static func search(_ query: String) -> [Group] {
        groups.compactMap { group in
            let icons = group.icons.filter { $0.matches(query) }
            return icons.isEmpty ? nil : Group(title: group.title, icons: icons)
        }
    }

    /// The icon for a symbol name, if it is in the list.
    public static func icon(for symbol: String) -> Icon? {
        all.first { $0.symbol == symbol }
    }
}
