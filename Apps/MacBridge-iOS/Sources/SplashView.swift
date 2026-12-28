import BridgeDesign
import CompanionRenderer
import SwiftUI

/// The animated splash (design: Splash, SplashStoryboard). It starts as the
/// plain colour of the static launch screen, builds the Two Spans bridge (road,
/// piers, water, name), then the view moves through the Mac's wide arch into
/// the app. One shot, about 2 s. With Reduce Motion it shows the finished
/// logo and crossfades.
///
/// It is drawn in the design's 1024-unit icon space: 1024 units span the
/// screen width up to 560 pt, centred on (512, 560).
struct SplashView: View {
    /// When the arch opens (1.45 s): the app behind it starts to settle.
    /// `animated` is false with Reduce Motion.
    var onReveal: (_ animated: Bool) -> Void = { _ in }
    /// When the splash has gone; remove the view.
    var onFinished: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var start: Date?

    var body: some View {
        TimelineView(.animation) { timeline in
            let elapsed = start.map { timeline.date.timeIntervalSince($0) } ?? 0
            let palette = colorScheme == .dark ? SplashPalette.dark : SplashPalette.light
            if reduceMotion {
                SplashArtwork(time: SplashTiming.complete, palette: palette)
                    .opacity(SplashTiming.reducedOpacity(at: elapsed))
            } else {
                SplashArtwork(time: elapsed, palette: palette)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            start = .now
            if reduceMotion {
                onReveal(false)
                try? await Task.sleep(for: .seconds(SplashTiming.reducedEnd))
            } else {
                try? await Task.sleep(for: .seconds(SplashTiming.reveal))
                onReveal(true)
                try? await Task.sleep(for: .seconds(SplashTiming.end - SplashTiming.reveal))
            }
            onFinished()
        }
    }
}

/// One frame of the splash at `time` seconds.
struct SplashArtwork: View {
    var time: TimeInterval
    var palette: SplashPalette

    var body: some View {
        Canvas(rendersAsynchronously: false) { context, size in
            SplashRenderer(time: time, palette: palette).draw(in: &context, size: size)
        }
        .clipped()
    }
}

struct SplashPalette {
    var launch: Color
    var skyTop: Color
    var skyBottom: Color
    var bridgeTop: Color
    var bridgeBottom: Color
    var waterTop: Color
    var waterBottom: Color

    /// Values from the Splash board (`light` and `night`).
    static let light = SplashPalette(
        launch: Color(hex: 0x137587), skyTop: Color(hex: 0x1C8FA3), skyBottom: Color(hex: 0x083B47),
        bridgeTop: Color(hex: 0xFFFFFF), bridgeBottom: Color(hex: 0xDDF3F5),
        waterTop: Color(hex: 0x6CCBD6), waterBottom: Color(hex: 0x0F5F6E))
    static let dark = SplashPalette(
        launch: Color(hex: 0x0F2830), skyTop: Color(hex: 0x173C47), skyBottom: Color(hex: 0x050F13),
        bridgeTop: Color(hex: 0xDDF4F6), bridgeBottom: Color(hex: 0x9AD3DA),
        waterTop: Color(hex: 0x3F9FAE), waterBottom: Color(hex: 0x0E3E49))
}

/// The storyboard's timings, in seconds (Splash board keyframes, 4.4 s loop).
enum SplashTiming {
    /// The cover goes, the arch opens and the zoom starts.
    static let reveal: TimeInterval = 1.45
    /// The zoom ends and the splash is gone.
    static let end: TimeInterval = 2.05
    /// A moment where every part is built and the name shows.
    static let complete: TimeInterval = 1.3
    /// Reduce Motion: hold the finished logo, then crossfade.
    static let reducedHold: TimeInterval = 0.9
    static let reducedEnd: TimeInterval = 1.25

    static func reducedOpacity(at time: TimeInterval) -> Double {
        1 - clamp((time - reducedHold) / (reducedEnd - reducedHold))
    }

    /// Eased progress of a step that runs from `start` for `duration`,
    /// with the design's cubic-bezier(.22, 1, .36, 1).
    static func eased(_ time: TimeInterval, from start: TimeInterval, for duration: TimeInterval) -> Double {
        easeOut(clamp((time - start) / duration))
    }

    static func linear(_ time: TimeInterval, from start: TimeInterval, for duration: TimeInterval) -> Double {
        clamp((time - start) / duration)
    }

    /// The zoom through the arch, sampled every 55 ms from the design's keyframes.
    private static let zoomSamples: [Double] = [1, 1.011, 1.088, 1.330, 1.965, 3.742, 7.124, 10.528, 12.866, 13.853, 14]

    static func zoom(_ time: TimeInterval) -> Double {
        let position = linear(time, from: reveal, for: 0.55) * Double(zoomSamples.count - 1)
        let index = min(Int(position), zoomSamples.count - 2)
        let fraction = position - Double(index)
        return zoomSamples[index] + (zoomSamples[index + 1] - zoomSamples[index]) * fraction
    }

    static func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }

    /// cubic-bezier(.22, 1, .36, 1), solved for x with Newton's method and bisection.
    static func easeOut(_ x: Double) -> Double {
        let (x1, y1, x2, y2) = (0.22, 1.0, 0.36, 1.0)
        func bezier(_ t: Double, _ a: Double, _ b: Double) -> Double {
            let u = 1 - t
            return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
        }
        func slope(_ t: Double, _ a: Double, _ b: Double) -> Double {
            let u = 1 - t
            return 3 * u * u * a + 6 * u * t * (b - a) + 3 * t * t * (1 - b)
        }
        guard x > 0 else { return 0 }
        guard x < 1 else { return 1 }
        var t = x
        for _ in 0..<8 {
            let error = bezier(t, x1, x2) - x
            if abs(error) < 1e-6 { return bezier(t, y1, y2) }
            let d = slope(t, x1, x2)
            if abs(d) < 1e-6 { break }
            t -= error / d
        }
        var low = 0.0, high = 1.0
        t = x
        for _ in 0..<30 {
            let value = bezier(t, x1, x2)
            if abs(value - x) < 1e-6 { break }
            if value < x { low = t } else { high = t }
            t = (low + high) / 2
        }
        return bezier(t, y1, y2)
    }
}

/// Draws the Splash board's SVG in the 1024-unit space.
private struct SplashRenderer {
    var time: TimeInterval
    var palette: SplashPalette

    func draw(in context: inout GraphicsContext, size: CGSize) {
        let t = time
        guard t < SplashTiming.end - 0.04, size.width > 0, size.height > 0 else { return }

        // 1024 units span the width up to 560 pt; in landscape, shrink so the
        // name (to y 1095) still fits below the centre (560).
        let width = min(size.width, 560, max(size.height / 2 - 12, 40) * 1024 / 535)
        let k = width / 1024
        let visible = CGRect(x: 512 - size.width / (2 * k), y: 560 - size.height / (2 * k),
                             width: size.width / k, height: size.height / k)

        var ctx = context
        ctx.translateBy(x: size.width / 2, y: size.height / 2)
        ctx.scaleBy(x: k, y: k)
        ctx.translateBy(x: -512, y: -560)

        // Everything zooms about the wide arch (389, 600).
        let zoom = SplashTiming.zoom(t)
        ctx.translateBy(x: 389, y: 600)
        ctx.scaleBy(x: zoom, y: zoom)
        ctx.translateBy(x: -389, y: -600)

        let everywhere = CGRect(x: -3000, y: -3000, width: 7000, height: 7000)
        let sky = GraphicsContext.Shading.linearGradient(
            Gradient(colors: [palette.skyTop, palette.skyBottom]),
            startPoint: CGPoint(x: 0, y: visible.minY), endPoint: CGPoint(x: 0, y: visible.maxY))
        let bridge = GraphicsContext.Shading.linearGradient(
            Gradient(colors: [palette.bridgeTop, palette.bridgeBottom]),
            startPoint: CGPoint(x: 0, y: 300), endPoint: CGPoint(x: 0, y: 820))

        // Sky, with the opening under the wide arch cut out (the app shows there).
        var skyPath = Path(everywhere)
        skyPath.addPath(Self.pane)
        ctx.fill(skyPath, with: sky, style: FillStyle(eoFill: true))

        // The pane: sky inside the arch, fading once the cover goes.
        var pane = ctx
        pane.opacity = 1 - SplashTiming.linear(t, from: SplashTiming.reveal, for: 0.15)
        pane.fill(Self.pane, with: sky)

        // The cover: the launch colour, then the sky fading in over it.
        if t < SplashTiming.reveal {
            ctx.fill(Path(everywhere), with: .color(palette.launch))
            var gradient = ctx
            gradient.opacity = SplashTiming.eased(t, from: 0, for: 0.3)
            gradient.fill(Path(everywhere), with: sky)
        }

        // Piers drop from under the road.
        var piers = ctx
        piers.clip(to: Path(CGRect(x: -3000, y: 404, width: 7000, height: 3000)))
        piers.translateBy(x: 0, y: -420 * (1 - SplashTiming.eased(t, from: 0.38, for: 0.4)))
        piers.fill(Self.piers, with: bridge)

        // The road crosses from left to right.
        let road = SplashTiming.eased(t, from: 0.1, for: 0.42)
        if road > 0 {
            let roadRect = CGRect(x: visible.minX - 10, y: 300, width: (visible.width + 20) * road, height: 112)
            ctx.fill(Path(roadRect), with: bridge)
        }

        // Water rises, with a bright edge.
        var water = ctx
        water.translateBy(x: 0, y: 1000 * (1 - SplashTiming.eased(t, from: 0.6, for: 0.42)))
        water.fill(Path(CGRect(x: -3000, y: 700, width: 7000, height: 3300)), with: .linearGradient(
            Gradient(colors: [palette.waterTop.opacity(0.5), palette.waterBottom.opacity(0.82)]),
            startPoint: CGPoint(x: 0, y: 700), endPoint: CGPoint(x: 0, y: visible.maxY)))
        water.fill(Path(CGRect(x: -3000, y: 698, width: 7000, height: 5)), with: .color(.white.opacity(0.75)))

        // The name rises in, then fades as the view moves through the arch.
        let nameIn = SplashTiming.eased(t, from: 0.9, for: 0.3)
        let nameOpacity = nameIn * (1 - SplashTiming.linear(t, from: SplashTiming.reveal, for: 0.13))
        if nameOpacity > 0 {
            var name = ctx
            name.opacity = nameOpacity
            name.translateBy(x: 248.8, y: 1070 + 24 * (1 - nameIn))
            name.fill(Self.wordmark, with: .color(.white))
        }
    }

    /// The opening under the wide arch, down to the water line.
    static let pane: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 221, y: 702))
        path.addLine(to: CGPoint(x: 221, y: 623))
        path.addRelativeArc(center: CGPoint(x: 389, y: 623), radius: 168, startAngle: .degrees(180), delta: .degrees(180))
        path.addLine(to: CGPoint(x: 557, y: 702))
        path.closeSubpath()
        return path
    }()

    /// Piers and the deck below the road, with both openings.
    static let piers: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 120, y: 400))
        path.addLine(to: CGPoint(x: 120, y: 820))
        path.addLine(to: CGPoint(x: 224, y: 820))
        path.addLine(to: CGPoint(x: 224, y: 623))
        path.addRelativeArc(center: CGPoint(x: 389, y: 623), radius: 165, startAngle: .degrees(180), delta: .degrees(180))
        path.addLine(to: CGPoint(x: 554, y: 820))
        path.addLine(to: CGPoint(x: 658, y: 820))
        path.addLine(to: CGPoint(x: 658, y: 529))
        path.addRelativeArc(center: CGPoint(x: 729, y: 529), radius: 71, startAngle: .degrees(180), delta: .degrees(180))
        path.addLine(to: CGPoint(x: 800, y: 820))
        path.addLine(to: CGPoint(x: 904, y: 820))
        path.addLine(to: CGPoint(x: 904, y: 400))
        path.closeSubpath()
        return path
    }()

    /// "MacBridge" in the wordmark's outlines, baseline at y 0.
    static let wordmark = SVGPath.parse(wordmarkData)

    private static let wordmarkData = """
        M7.62 0V-75.66H28.03L42.4 -36.61Q43.16 -34.43 44.1 -31Q45.04 -27.57 46.03 -23.61Q47.02 -19.65 47.91 -15.87Q48.8 -12.09 49.41 -9.19H46.67Q47.28 -12.04 48.17 -15.77Q49.05 -19.5 50.04 -23.49Q51.04 -27.47 51.97 -30.93Q52.91 -34.38 53.62 -36.61L67.84 -75.66H88.31V0H74.8V-38.19Q74.8 -40.62 74.85 -44.08Q74.9 -47.53 75 -51.49Q75.11 -55.45 75.21 -59.49Q75.31 -63.53 75.31 -67.18H76.27Q75.26 -63.17 74.06 -58.98Q72.87 -54.79 71.7 -50.86Q70.54 -46.92 69.49 -43.62Q68.45 -40.32 67.69 -38.19L53.73 0H42.2L28.03 -38.19Q27.27 -40.32 26.23 -43.54Q25.19 -46.77 23.99 -50.68Q22.8 -54.59 21.61 -58.83Q20.41 -63.07 19.25 -67.18H20.36Q20.41 -63.78 20.52 -59.79Q20.62 -55.81 20.69 -51.8Q20.77 -47.79 20.85 -44.26Q20.92 -40.73 20.92 -38.19V0Z
        M116.49 1.17Q111.11 1.17 106.79 -0.79Q102.47 -2.74 99.99 -6.55Q97.5 -10.36 97.5 -15.95Q97.5 -20.77 99.3 -23.92Q101.1 -27.07 104.17 -28.95Q107.25 -30.82 111.11 -31.79Q114.97 -32.75 119.13 -33.16Q124.06 -33.72 127.15 -34.12Q130.25 -34.53 131.7 -35.45Q133.15 -36.36 133.15 -38.29V-38.54Q133.15 -41.34 132.03 -43.29Q130.91 -45.25 128.7 -46.29Q126.49 -47.33 123.24 -47.33Q119.94 -47.33 117.53 -46.31Q115.12 -45.3 113.59 -43.67Q112.07 -42.05 111.36 -40.17L99.12 -42.66Q100.8 -47.68 104.3 -50.96Q107.81 -54.23 112.66 -55.86Q117.5 -57.48 123.19 -57.48Q127.2 -57.48 131.29 -56.54Q135.38 -55.61 138.78 -53.37Q142.18 -51.14 144.27 -47.38Q146.35 -43.62 146.35 -37.93V0H133.7V-7.82H133.2Q131.93 -5.43 129.72 -3.38Q127.51 -1.32 124.23 -0.08Q120.96 1.17 116.49 1.17Z
        M119.89 -8.63Q124 -8.63 126.98 -10.26Q129.95 -11.88 131.6 -14.55Q133.25 -17.21 133.25 -20.36V-27.07Q132.59 -26.56 131.04 -26.1Q129.49 -25.64 127.59 -25.29Q125.68 -24.93 123.83 -24.68Q121.97 -24.43 120.7 -24.27Q117.76 -23.87 115.37 -22.95Q112.99 -22.04 111.64 -20.39Q110.29 -18.74 110.29 -16.1Q110.29 -13.66 111.54 -12.01Q112.78 -10.36 114.94 -9.5Q117.1 -8.63 119.89 -8.63Z
        M182.71 1.17Q174.43 1.17 168.33 -2.51Q162.24 -6.2 158.91 -12.77Q155.59 -19.35 155.59 -28.08Q155.59 -36.92 158.91 -43.54Q162.24 -50.17 168.33 -53.83Q174.43 -57.48 182.71 -57.48Q187.43 -57.48 191.49 -56.27Q195.55 -55.05 198.75 -52.74Q201.95 -50.43 204.11 -47.12Q206.27 -43.82 207.18 -39.66L194.84 -37.07Q194.28 -39.25 193.24 -41.06Q192.2 -42.86 190.68 -44.13Q189.15 -45.4 187.17 -46.08Q185.19 -46.77 182.81 -46.77Q178.19 -46.77 175.14 -44.31Q172.09 -41.84 170.57 -37.65Q169.05 -33.46 169.05 -28.13Q169.05 -22.9 170.57 -18.69Q172.09 -14.47 175.14 -12.01Q178.19 -9.55 182.81 -9.55Q185.24 -9.55 187.25 -10.26Q189.26 -10.97 190.8 -12.29Q192.35 -13.61 193.42 -15.49Q194.49 -17.37 194.99 -19.65L207.33 -17.06Q206.42 -12.8 204.26 -9.45Q202.1 -6.09 198.88 -3.73Q195.65 -1.37 191.57 -0.1Q187.48 1.17 182.71 1.17Z
        M216.98 0V-75.66H245.93Q254.1 -75.66 259.53 -73.07Q264.97 -70.48 267.66 -66.07Q270.35 -61.65 270.35 -56.01Q270.35 -51.39 268.57 -48.12Q266.8 -44.84 263.83 -42.81Q260.85 -40.78 257.15 -39.91V-39.15Q261.16 -38.95 264.87 -36.71Q268.57 -34.48 270.93 -30.42Q273.3 -26.36 273.3 -20.62Q273.3 -14.73 270.45 -10.05Q267.61 -5.38 261.9 -2.69Q256.18 0 247.5 0Z
        M230.54 -11.32H245.37Q252.88 -11.32 256.21 -14.22Q259.53 -17.11 259.53 -21.63Q259.53 -25.04 257.86 -27.75Q256.18 -30.47 253.11 -32.04Q250.04 -33.62 245.82 -33.62H230.54Z
        M230.54 -43.42H244.2Q247.8 -43.42 250.65 -44.74Q253.49 -46.06 255.14 -48.5Q256.79 -50.93 256.79 -54.29Q256.79 -58.7 253.69 -61.55Q250.6 -64.39 244.5 -64.39H230.54Z
        M282.64 0V-56.77H295.43V-47.28H296.04Q297.57 -52.2 301.38 -54.87Q305.18 -57.54 310.06 -57.54Q311.18 -57.54 312.55 -57.43Q313.92 -57.33 314.88 -57.18V-45.04Q314.07 -45.3 312.24 -45.5Q310.41 -45.7 308.64 -45.7Q304.98 -45.7 302.06 -44.13Q299.14 -42.55 297.49 -39.79Q295.84 -37.02 295.84 -33.41V0Z
        M321.63 0V-56.77H334.84V0Z
        M328.24 -64.8Q325.09 -64.8 322.83 -66.93Q320.57 -69.06 320.57 -72.01Q320.57 -75.05 322.83 -77.16Q325.09 -79.27 328.24 -79.27Q331.44 -79.27 333.69 -77.16Q335.95 -75.05 335.95 -72.06Q335.95 -69.06 333.69 -66.93Q331.44 -64.8 328.24 -64.8Z
        M367.49 1.02Q360.78 1.02 355.48 -2.41Q350.17 -5.84 347.12 -12.39Q344.08 -18.94 344.08 -28.29Q344.08 -37.73 347.2 -44.26Q350.32 -50.78 355.63 -54.13Q360.94 -57.48 367.44 -57.48Q372.51 -57.48 375.74 -55.78Q378.96 -54.08 380.87 -51.75Q382.77 -49.41 383.74 -47.38H384.3V-75.66H397.5V0H384.55V-8.99H383.74Q382.72 -6.96 380.77 -4.62Q378.81 -2.29 375.61 -0.63Q372.41 1.02 367.49 1.02Z
        M371.09 -9.85Q375.41 -9.85 378.4 -12.16Q381.4 -14.47 382.98 -18.64Q384.55 -22.8 384.55 -28.34Q384.55 -33.87 383 -37.96Q381.45 -42.05 378.43 -44.33Q375.41 -46.62 371.09 -46.62Q366.62 -46.62 363.63 -44.26Q360.63 -41.89 359.11 -37.76Q357.58 -33.62 357.58 -28.34Q357.58 -23.05 359.11 -18.87Q360.63 -14.68 363.65 -12.26Q366.67 -9.85 371.09 -9.85Z
        M433.65 22.45Q426.85 22.45 421.79 20.72Q416.74 18.99 413.52 16.02Q410.29 13.05 408.87 9.29L420.04 5.28Q420.96 6.86 422.56 8.53Q424.16 10.21 426.82 11.3Q429.49 12.39 433.6 12.39Q439.75 12.39 443.45 9.52Q447.16 6.65 447.16 0.56V-10.16H446.04Q445.08 -8.12 443.2 -5.97Q441.32 -3.81 438.15 -2.34Q434.97 -0.86 430.05 -0.86Q423.55 -0.86 418.24 -3.94Q412.93 -7.01 409.81 -13.15Q406.69 -19.3 406.69 -28.54Q406.69 -37.88 409.84 -44.33Q412.98 -50.78 418.29 -54.13Q423.6 -57.48 430.15 -57.48Q435.18 -57.48 438.43 -55.81Q441.68 -54.13 443.61 -51.77Q445.53 -49.41 446.55 -47.38H447.26V-56.77H460.21V0.15Q460.21 7.72 456.76 12.67Q453.3 17.62 447.31 20.03Q441.32 22.45 433.65 22.45Z
        M433.75 -11.27Q438.07 -11.27 441.07 -13.33Q444.06 -15.39 445.64 -19.3Q447.21 -23.21 447.21 -28.64Q447.21 -34.02 445.66 -38.06Q444.11 -42.1 441.12 -44.36Q438.12 -46.62 433.75 -46.62Q429.28 -46.62 426.26 -44.26Q423.24 -41.89 421.72 -37.86Q420.19 -33.82 420.19 -28.64Q420.19 -23.41 421.74 -19.5Q423.29 -15.59 426.31 -13.43Q429.34 -11.27 433.75 -11.27Z
        M497.02 1.17Q488.44 1.17 482.27 -2.44Q476.1 -6.04 472.78 -12.59Q469.45 -19.14 469.45 -28.03Q469.45 -36.82 472.73 -43.42Q476 -50.02 482.02 -53.75Q488.04 -57.48 496.16 -57.48Q501.34 -57.48 506.04 -55.81Q510.74 -54.13 514.37 -50.63Q518 -47.12 520.05 -41.72Q522.11 -36.31 522.11 -28.84V-24.68H475.7V-33.67H515.56L509.36 -31.03Q509.36 -35.8 507.89 -39.43Q506.42 -43.06 503.5 -45.09Q500.58 -47.12 496.21 -47.12Q491.84 -47.12 488.8 -45.07Q485.75 -43.01 484.15 -39.58Q482.55 -36.16 482.55 -31.94V-25.75Q482.55 -20.36 484.38 -16.66Q486.21 -12.95 489.51 -11.07Q492.81 -9.19 497.18 -9.19Q500.07 -9.19 502.43 -10.03Q504.79 -10.87 506.52 -12.52Q508.25 -14.17 509.11 -16.55L521.25 -14.07Q519.88 -9.5 516.57 -6.07Q513.27 -2.64 508.32 -0.74Q503.37 1.17 497.02 1.17Z
        """
}

/// A small reader for absolute SVG path data (M, L, H, V, Q, C, Z).
enum SVGPath {
    static func parse(_ data: String) -> Path {
        var path = Path()
        var tokens: [Substring] = []
        var index = data.startIndex
        while index < data.endIndex {
            let character = data[index]
            if character.isLetter {
                tokens.append(data[index...index])
                index = data.index(after: index)
            } else if character == "-" || character == "." || character.isNumber {
                var end = data.index(after: index)
                var seenDot = character == "."
                while end < data.endIndex {
                    let next = data[end]
                    if next.isNumber { end = data.index(after: end); continue }
                    if next == ".", !seenDot { seenDot = true; end = data.index(after: end); continue }
                    break
                }
                tokens.append(data[index..<end])
                index = end
            } else {
                index = data.index(after: index)
            }
        }

        var position = 0
        var command: Character = "M"
        var current = CGPoint.zero
        func number() -> CGFloat {
            defer { position += 1 }
            return position < tokens.count ? CGFloat(Double(tokens[position]) ?? 0) : 0
        }
        func point() -> CGPoint { CGPoint(x: number(), y: number()) }

        while position < tokens.count {
            if let first = tokens[position].first, first.isLetter {
                command = first
                position += 1
                if command == "Z" || command == "z" {
                    path.closeSubpath()
                    continue
                }
            }
            switch command {
            case "M":
                current = point()
                path.move(to: current)
                command = "L"
            case "L":
                current = point()
                path.addLine(to: current)
            case "H":
                current.x = number()
                path.addLine(to: current)
            case "V":
                current.y = number()
                path.addLine(to: current)
            case "Q":
                let control = point()
                current = point()
                path.addQuadCurve(to: current, control: control)
            case "C":
                let control1 = point(), control2 = point()
                current = point()
                path.addCurve(to: current, control1: control1, control2: control2)
            default:
                position += 1
            }
        }
        return path
    }
}

#Preview("Animated") {
    SplashView()
}

#Preview("Storyboard") {
    HStack(spacing: 8) {
        ForEach([0.0, 0.19, 0.52, 0.74, 1.25, 1.7], id: \.self) { time in
            SplashArtwork(time: time, palette: .light)
                .background(.white)
                .frame(width: 130, height: 281)
                .clipShape(.rect(cornerRadius: 12))
        }
    }
    .padding()
}

#Preview("Dark, iPad") {
    SplashArtwork(time: 1.25, palette: .dark)
        .frame(width: 590, height: 410)
}
