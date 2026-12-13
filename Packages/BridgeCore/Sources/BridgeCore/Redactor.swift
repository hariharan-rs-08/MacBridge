import Foundation

/// Removes what a diagnostics file must not carry (docs 6.10, 6.12): pairing
/// links (they hold a one-time code), keys and pins, and full addresses.
/// Keeps enough to debug: an address's last part, a pin's first characters.
public enum Redactor {
    public static func redact(_ text: String) -> String {
        var result = text
        // Pairing links, whole.
        result = replace(#"macbridge://[^\s"']+"#, in: result) { _ in "[pairing link]" }
        // IPv4: keep the last octet.
        result = replace(#"\b(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})\b"#, in: result) { groups in "x.x.x.\(groups[4])" }
        // IPv6 (and hardware addresses): keep the last group and a zone.
        // Needs "::" or at least three colons, so times like 10:00:01 stay.
        result = replace(#"(?<![0-9A-Za-z:])[0-9A-Fa-f]{0,4}(?::[0-9A-Fa-f]{0,4}){2,7}(%[A-Za-z0-9]+)?(?![0-9A-Za-z:])"#, in: result) { groups in
            let whole = groups[0]
            let address = whole.split(separator: "%", maxSplits: 1).first.map(String.init) ?? whole
            guard address.contains("::") || address.filter({ $0 == ":" }).count >= 3 else { return whole }
            let zone = groups.count > 1 ? groups[1] : ""
            let last = address.split(separator: ":").last.map(String.init) ?? ""
            return "x::\(last)\(zone)"
        }
        // SPKI pins and other base64url digests (43 characters): first 6 only.
        result = replace(#"\b([A-Za-z0-9_-]{6})[A-Za-z0-9_-]{37}\b"#, in: result) { groups in "\(groups[1])…" }
        // Long hex strings (fingerprints, keys): first 8 only.
        result = replace(#"\b([0-9a-fA-F]{8})[0-9a-fA-F]{24,}\b"#, in: result) { groups in "\(groups[1])…" }
        return result
    }

    private static func replace(_ pattern: String, in text: String, with make: ([String]) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        var output = ""
        var last = text.startIndex
        let range = NSRange(text.startIndex..., in: text)
        for match in regex.matches(in: text, range: range) {
            guard let whole = Range(match.range, in: text) else { continue }
            output += text[last..<whole.lowerBound]
            let groups = (0..<match.numberOfRanges).map { index -> String in
                Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
            }
            output += make(groups)
            last = whole.upperBound
        }
        output += text[last...]
        return output
    }
}
