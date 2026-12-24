import SwiftUI

extension Color {
    private static func adaptive(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    static let detail = adaptive(light: 0x555963, dark: 0xb9c0ca)
    static let signal = adaptive(light: 0x157449, dark: 0x5edaa5)
    static let sound = adaptive(light: 0x145fcc, dark: 0x70b5ff)
}

// The mirrored earpieces keep their charging indicators under the correct ear.
struct EarbudPair: View {
    var batteries = Batteries()
    var previous: BatteryReports = [:]
    var showCharge = false
    var size: CGFloat = 106

    var body: some View {
        let status = BatteryStatus(live: batteries, previous: previous)
        VStack(spacing: 6) {
            HStack(alignment: .top, spacing: size * 0.13) {
                earpiece(isLeft: true, charge: batteries.left)
                earpiece(isLeft: false, charge: batteries.right)
            }
            if showCharge {
                BatteryReading(label: "Case", charge: batteries.chargingCase)
                BatteryDetails(status: status, alignment: .center)
                    .multilineTextAlignment(.center)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel("Earbud and case batteries")
        .accessibilityValue(status.description(at: .now))
        .accessibilityHidden(!showCharge)
    }

    private func earpiece(isLeft: Bool, charge: Battery) -> some View {
        VStack(spacing: size < 80 ? 8 : 12) {
            EarbudIllustration()
                .scaleEffect(x: isLeft ? 1 : -1, y: 1)
                .aspectRatio(110 / 145, contentMode: .fit)
                .frame(width: size)
                .accessibilityHidden(true)

            if showCharge {
                BatteryReading(label: isLeft ? "L" : "R", charge: charge)
            }
        }
    }
}

struct BatteryDetails: View {
    let status: BatteryStatus
    var alignment: HorizontalAlignment = .leading

    var body: some View {
        let readings = status.lastReadings(at: .now)
        if status.charging != nil || !readings.isEmpty {
            VStack(alignment: alignment, spacing: 3) {
                if let charging = status.charging {
                    Text(charging).fontWeight(.medium).foregroundStyle(Color.signal)
                }
                ForEach(readings, id: \.self) { text in
                    Text(text).foregroundStyle(Color.detail).monospacedDigit()
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct BatteryReading: View {
    let label: String
    let charge: Battery
    var showIcon = true
    @AppStorage("earbudWarningLevel") private var budThreshold = 20
    @AppStorage("caseWarningLevel") private var caseThreshold = 20
    private var threshold: Int { label == "Case" && caseThreshold != 0 ? caseThreshold : budThreshold }

    var body: some View {
        HStack(spacing: showIcon ? 5 : 3) {
            Text(label).fontWeight(.medium).foregroundStyle(.secondary)
            if charge.charging {
                Image(systemName: "bolt.fill").font(.caption).foregroundStyle(Color.signal)
            }
            if let level = charge.level {
                if showIcon && !charge.charging {
                    Image(systemName: "battery.\(Int((Double(level) / 25).rounded()) * 25)percent")
                        .foregroundStyle(level <= threshold ? Color.orange : Color.signal)
                }
                Text("\(level)%").monospacedDigit()
            } else {
                Text("—").foregroundStyle(.secondary)
            }
        }
    }
}

struct BatteryStrip: View {
    let batteries: Batteries
    var previous: BatteryReports = [:]
    var body: some View {
        let status = BatteryStatus(live: batteries, previous: previous)
        VStack(alignment: .leading, spacing: 3) {
            if let battery = batteries.headphones {
                HeadphoneBatteryLabel(battery: battery)
            } else if batteries != Batteries() || previous[.headphones] == nil {
                ViewThatFits(in: .horizontal) {
                    readings(spacing: 8).font(.callout)
                    readings(spacing: 6).font(.caption)
                }
                .lineLimit(1)
            }
            BatteryDetails(status: status)
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.description(at: .now))
    }

    private func readings(spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            BatteryReading(label: "L", charge: batteries.left, showIcon: false)
            BatteryReading(label: "R", charge: batteries.right, showIcon: false)
            BatteryReading(label: "Case", charge: batteries.chargingCase, showIcon: false)
        }
        .fixedSize()
    }
}

// Draw the ear tip, molded shell and two perforated microphone grilles as vectors.
private struct EarbudIllustration: View {
    @Environment(\.colorScheme) private var appearance

    var body: some View {
        Canvas { context, size in
            let scale = size.width / 110
            context.scaleBy(x: scale, y: scale)
            let shadow = Path(ellipseIn: CGRect(x: 21, y: 133, width: 68, height: 5))
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 5 * scale))
                layer.fill(shadow, with: .color(.black.opacity(appearance == .dark ? 0.68 : 0.23)))
            }
            context.translateBy(x: 53, y: 63)
            context.rotate(by: .degrees(-18))

            func gray(_ level: Double) -> Color { Color(white: level) }
            func finish(_ levels: [Double], from: CGPoint, to: CGPoint) -> GraphicsContext.Shading {
                .linearGradient(Gradient(colors: levels.map(gray)), startPoint: from, endPoint: to)
            }
            func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: x, y: y, width: w, height: h))
            }

            // Memory foam tip, behind the body.
            context.drawLayer { tip in
                tip.translateBy(x: 25, y: 17)
                tip.rotate(by: .degrees(38))
                let foam = Path(roundedRect: CGRect(x: -16, y: -19, width: 34, height: 45), cornerRadius: 14)
                tip.fill(foam, with: finish([0.10, 0.32, 0.19, 0.05], from: .init(x: -5, y: -20), to: .init(x: 9, y: 25)))
                tip.fill(oval(13, -7, 5, 19), with: .color(gray(0.07)))
            }
            let shell = Path(roundedRect: CGRect(x: -37, y: -52, width: 75, height: 110),
                             cornerSize: .init(width: 37, height: 39), style: .continuous)
            context.fill(shell, with: finish([0.58, 0.29, 0.21, 0.10, 0.03], from: .init(x: -15, y: -52), to: .init(x: 0, y: 58)))
            context.stroke(shell, with: .color(.white.opacity(0.20)), lineWidth: 0.6)
            let face = Path(roundedRect: CGRect(x: -37, y: -52, width: 68, height: 105),
                            cornerSize: .init(width: 34, height: 36), style: .continuous)
            context.fill(face, with: .radialGradient(Gradient(colors: [gray(0.38), gray(0.23), gray(0.10)]),
                                                       center: .init(x: -24, y: -30), startRadius: 0, endRadius: 87))
            context.drawLayer { sheen in
                sheen.clip(to: face)
                sheen.fill(face, with: .linearGradient(Gradient(colors: [.black.opacity(0.6), .clear, .clear, .black.opacity(0.65)]),
                                                        startPoint: .init(x: -38, y: 0), endPoint: .init(x: 32, y: 0)))
                sheen.stroke(face, with: finish([0.75, 0.30, 0.13, 0.04], from: .init(x: 0, y: -52), to: .init(x: 0, y: 53)), lineWidth: 2)
            }
            for y: CGFloat in [-39, 40] {
                let rim = oval(-14, y - 7.5, 21, 15)
                context.fill(rim, with: finish([0.03, 0.50], from: .init(x: 0, y: y - 6), to: .init(x: 0, y: y + 7)))
                let mesh = oval(-13, y - 6.5, 19, 13)
                context.fill(mesh, with: .color(gray(0.12)))
                context.drawLayer { grille in
                    grille.clip(to: mesh)
                    for row in -4...4 {
                        for col in -6...6 {
                            let x = CGFloat(col) * 1.75 - 4 + (row.isMultiple(of: 2) ? 0.8 : 0)
                            grille.fill(oval(x, y + CGFloat(row) * 1.7, 1.1, 1.1), with: .color(.black))
                        }
                    }
                }
            }
            let slit = Path(roundedRect: CGRect(x: 22, y: -8, width: 1.5, height: 16), cornerRadius: 0.75)
            context.fill(slit, with: finish([0.39, 0.78, 0.43], from: .init(x: 22, y: -8), to: .init(x: 22, y: 8)))
        }
    }
}
