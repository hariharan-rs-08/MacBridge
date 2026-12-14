import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// QR codes in the terminal, using Core Image's built-in generator.
enum TerminalQR {
    enum Style: String { case large, compact }

    /// The QR modules (true = dark), one entry per module, including a quiet
    /// zone of `quiet` light modules on every side (the specification asks for
    /// 4; phone scanners read 2 reliably, and it keeps the code on screen).
    static func matrix(for text: String, correction: String = "L", quiet: Int = 2) -> [[Bool]]? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = correction
        guard let image = filter.outputImage else { return nil }

        // The generator outputs one pixel per module (with its own small margin).
        let width = Int(image.extent.width), height = Int(image.extent.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        CIContext().render(
            image, toBitmap: &pixels, rowBytes: width * 4,
            bounds: image.extent, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        var rows: [[Bool]] = (0..<height).map { y in
            (0..<width).map { x in pixels[(y * width + x) * 4] < 128 }
        }
        // Trim the generator's margin, then add our own quiet zone.
        while rows.first?.allSatisfy({ !$0 }) == true { rows.removeFirst() }
        while rows.last?.allSatisfy({ !$0 }) == true { rows.removeLast() }
        while rows.allSatisfy({ $0.first == false }) { rows = rows.map { Array($0.dropFirst()) } }
        while rows.allSatisfy({ $0.last == false }) { rows = rows.map { Array($0.dropLast()) } }
        let size = rows.count + 2 * quiet
        let blank = [Bool](repeating: false, count: size)
        return [[Bool]](repeating: blank, count: quiet)
            + rows.map { [Bool](repeating: false, count: quiet) + $0 + [Bool](repeating: false, count: quiet) }
            + [[Bool]](repeating: blank, count: quiet)
    }

    /// Colours are 24-bit (true colour), so terminal themes can't turn black
    /// into grey.
    private static let black = "0;0;0", white = "255;255;255"

    /// - `large`: each module is two background-coloured spaces on its own line.
    ///   Nothing is drawn as a glyph, so extra line spacing can't add stripes.
    /// - `compact`: two module rows per line with "▀" (half the height, but
    ///   terminals with extra line spacing show white stripes).
    static func render(_ matrix: [[Bool]], style: Style = .large) -> String {
        var out = ""
        switch style {
        case .large:
            for row in matrix {
                var current: Bool?
                for dark in row {
                    if dark != current {
                        out += "\u{1B}[48;2;\(dark ? black : white)m"
                        current = dark
                    }
                    out += "  "
                }
                out += "\u{1B}[0m\n"
            }
        case .compact:
            var y = 0
            while y < matrix.count {
                let top = matrix[y]
                let bottom = y + 1 < matrix.count ? matrix[y + 1] : [Bool](repeating: false, count: top.count)
                for x in 0..<top.count {
                    out += "\u{1B}[38;2;\(top[x] ? black : white);48;2;\(bottom[x] ? black : white)m▀"
                }
                out += "\u{1B}[0m\n"
                y += 2
            }
        }
        return out
    }

    /// Black-on-white bitmap of the matrix, `scale` pixels per module.
    static func cgImage(_ matrix: [[Bool]], scale: Int = 8) -> CGImage? {
        let size = matrix.count * scale
        var pixels = [UInt8](repeating: 255, count: size * size)
        for (y, row) in matrix.enumerated() {
            for (x, dark) in row.enumerated() where dark {
                for dy in 0..<scale {
                    let start = (y * scale + dy) * size + x * scale
                    for dx in 0..<scale { pixels[start + dx] = 0 }
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: size,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }

    /// Saves the code as a PNG (a fallback that always scans, for example in Preview).
    static func savePNG(_ matrix: [[Bool]], to url: URL) -> Bool {
        guard let image = cgImage(matrix, scale: 12),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination)
    }

    /// Renders the matrix as a bitmap and decodes it with Core Image's QR
    /// detector: proves the terminal output carries the right text.
    static func decode(_ matrix: [[Bool]], scale: Int = 8) -> String? {
        guard let cgImage = cgImage(matrix, scale: scale),
              let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: nil)
        else { return nil }
        let features = detector.features(in: CIImage(cgImage: cgImage))
        return (features.first as? CIQRCodeFeature)?.messageString
    }
}

/// This Mac's private IPv4 addresses, Wi-Fi/Ethernet first, for the QR code.
enum LocalAddresses {
    static func privateIPv4() -> [String] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }

        var found: [(name: String, address: String)] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            let flags = Int32(entry.ifa_flags)
            guard let addr = entry.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0
            else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let address = String(cString: host)
            let name = String(cString: entry.ifa_name)
            if isPrivate(address) { found.append((name, address)) }
        }
        // en0 (usually Wi-Fi or built-in Ethernet) first, then other en*, then the rest.
        func rank(_ name: String) -> Int { name == "en0" ? 0 : name.hasPrefix("en") ? 1 : 2 }
        var seen = Set<String>()
        let ordered = found.sorted { rank($0.name) < rank($1.name) }
            .map(\.address)
            .filter { seen.insert($0).inserted }
        // Link-local (169.254.x.x) only when there is nothing better: it keeps the QR small.
        let routable = ordered.filter { !$0.hasPrefix("169.254.") }
        return routable.isEmpty ? ordered : routable
    }

    static func isPrivate(_ address: String) -> Bool {
        let parts = address.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        return parts[0] == 10
            || (parts[0] == 172 && (16...31).contains(parts[1]))
            || (parts[0] == 192 && parts[1] == 168)
            || (parts[0] == 169 && parts[1] == 254)
            || (parts[0] == 100 && (64...127).contains(parts[1]))
    }
}
