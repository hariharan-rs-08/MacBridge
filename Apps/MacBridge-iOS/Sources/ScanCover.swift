import BridgeDesign
import CompanionRenderer
import SwiftUI
import UIKit

/// The camera, full screen, with the paste route always there.
struct ScanCover: View {
    let found: (String) -> Void
    @State private var cameraProblem: String?
    @State private var foundCode: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if cameraProblem != nil {
                NoCameraView(paste: found) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            } else {
                scanner
            }
        }
        .overlay(alignment: .topLeading) {
            CloseButton { dismiss() }
                .padding(.leading, Theme.Spacing.margin)
                .padding(.top, Theme.Spacing.tight)
        }
    }

    private var scanner: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            QRScannerView(onCode: codeRead) { problem in
                Log.ui.error("Scanner unavailable: \(problem, privacy: .public)")
                cameraProblem = problem
            }
            .ignoresSafeArea()
            AimFrame()
                .stroke(foundCode == nil ? Color.white : Theme.water,
                        style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .frame(width: 260, height: 260)
                .animation(.easeOut(duration: 0.2), value: foundCode)
                .accessibilityHidden(true)
            VStack {
                Text("Point at the code on your Mac.")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Theme.Spacing.section)
                    .padding(.top, 64)
                Spacer()
                PasteLinkButton(kind: .glass, onLink: found)
                    .padding(.bottom, Theme.Spacing.margin)
            }
        }
        .environment(\.colorScheme, .dark)
        .sensoryFeedback(.impact(weight: .light), trigger: foundCode) { old, new in old == nil && new != nil }
    }

    /// The aim frame turns the water colour, then pairing starts.
    private func codeRead(_ code: String) {
        guard foundCode == nil else { return }
        foundCode = code
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            found(code)
        }
    }
}

/// Four rounded corners of the aim frame.
struct AimFrame: Shape {
    func path(in rect: CGRect) -> Path {
        let arm = rect.width * 0.2, radius = rect.width * 0.1
        let inset = rect.insetBy(dx: 3, dy: 3)
        var path = Path()
        let (minX, minY, maxX, maxY) = (inset.minX, inset.minY, inset.maxX, inset.maxY)
        path.move(to: CGPoint(x: minX, y: minY + arm))
        path.addArc(tangent1End: CGPoint(x: minX, y: minY), tangent2End: CGPoint(x: minX + arm, y: minY), radius: radius)
        path.addLine(to: CGPoint(x: minX + arm, y: minY))
        path.move(to: CGPoint(x: maxX - arm, y: minY))
        path.addArc(tangent1End: CGPoint(x: maxX, y: minY), tangent2End: CGPoint(x: maxX, y: minY + arm), radius: radius)
        path.addLine(to: CGPoint(x: maxX, y: minY + arm))
        path.move(to: CGPoint(x: maxX, y: maxY - arm))
        path.addArc(tangent1End: CGPoint(x: maxX, y: maxY), tangent2End: CGPoint(x: maxX - arm, y: maxY), radius: radius)
        path.addLine(to: CGPoint(x: maxX - arm, y: maxY))
        path.move(to: CGPoint(x: minX + arm, y: maxY))
        path.addArc(tangent1End: CGPoint(x: minX, y: maxY), tangent2End: CGPoint(x: minX, y: maxY - arm), radius: radius)
        path.addLine(to: CGPoint(x: minX, y: maxY - arm))
        return path
    }
}

/// S02 Camera unavailable. Paste leads, because it always works.
struct NoCameraView: View {
    let paste: (String) -> Void
    let openSettings: () -> Void

    var body: some View {
        PairingLayout {
            PairingMessage(symbol: "video.slash",
                           title: Text("Camera isn’t available"),
                           detail: Text("Allow camera access in Settings, or copy the pairing link on your Mac and paste it here."))
        } buttons: {
            PasteLinkButton(kind: .primary, onLink: paste)
            SecondaryButton(title: "Open Settings", action: openSettings)
        }
    }
}

#Preview("No camera") {
    NoCameraView(paste: { _ in }, openSettings: {})
}
