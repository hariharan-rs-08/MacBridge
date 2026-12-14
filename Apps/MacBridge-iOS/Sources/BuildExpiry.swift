import Foundation
import SwiftUI

/// Development builds stop working when their provisioning profile expires
/// (decision log: installs from Xcode or devicectl). The app warns 14 days
/// before, with how to renew.
enum BuildExpiry {
    /// From `embedded.mobileprovision` (a signed plist); nil in the simulator.
    static let date: Date? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8)),
              start.lowerBound < end.upperBound,
              let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any]
        else { return nil }
        return plist["ExpirationDate"] as? Date
    }()

    static func daysLeft(now: Date = Date()) -> Int? {
        date.map { Int(floor($0.timeIntervalSince(now) / 86_400)) }
    }

    static var warning: String? {
        guard let days = daysLeft(), days <= 14 else { return nil }
        return days < 0
            ? "This build has expired. Reinstall it from your Mac (scripts/install-ios.sh)."
            : "This build stops working in \(days) day\(days == 1 ? "" : "s"). Reinstall it from your Mac (scripts/install-ios.sh) to renew."
    }
}

struct BuildExpiryBanner: View {
    var body: some View {
        if let warning = BuildExpiry.warning {
            Label(warning, systemImage: "clock.badge.exclamationmark")
                .font(.callout)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}
