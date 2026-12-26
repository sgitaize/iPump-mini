// SPDX-License-Identifier: GPL-3.0-or-later
// Looks of the app ("Design" in Settings › Appearance). `standard` is the plain iOS look and
// must stay exactly as it is. Widgets and Live Activity always use the standard look.
import SwiftUI

enum AppDesign: String, CaseIterable, Identifiable {
    case standard, terminal, retro, neon, paper

    static let key = "appDesign"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: L10n.tr("Standard")
        case .terminal: L10n.tr("Terminal")
        case .retro: L10n.tr("Retro")
        case .neon: L10n.tr("Neon")
        case .paper: L10n.tr("Papier")
        }
    }

    /// The designs have one fixed appearance; only `standard` follows light and dark.
    var colorScheme: ColorScheme? {
        switch self {
        case .standard: nil
        case .terminal, .neon: .dark
        case .retro, .paper: .light
        }
    }

    var fontDesign: Font.Design? {
        switch self {
        case .standard, .neon: nil
        case .terminal: .monospaced
        case .retro: .rounded
        case .paper: .serif
        }
    }

    /// Design of the big numbers.
    var numberDesign: Font.Design { fontDesign ?? .rounded }
    var numberWeight: Font.Weight { self == .retro ? .black : self == .paper ? .regular : .bold }

    var ink: Color {
        switch self {
        case .standard: .primary
        case .terminal: Color(hex: 0xC4FFD0)
        case .retro: Color(hex: 0x4A2C1A)
        case .neon: Color(hex: 0xF4ECFF)
        case .paper: Color(hex: 0x1C1B19)
        }
    }

    var accent: Color? {
        switch self {
        case .standard: nil
        case .terminal: Color(hex: 0x39E66B)
        case .retro: Color(hex: 0x1F7A74)
        case .neon: Color(hex: 0x3CE6F5)
        case .paper: Color(hex: 0x34506B)
        }
    }

    var page: Color {
        switch self {
        case .standard: Color(.systemBackground)
        case .terminal: Color(hex: 0x050B07)
        case .retro: Color(hex: 0xF6E7C8)
        case .neon: Color(hex: 0x150A2E)
        case .paper: Color(hex: 0xF5F2EA)
        }
    }

    var card: Color? {
        switch self {
        case .standard: nil
        case .terminal: Color(hex: 0x0B1710)
        case .retro: Color(hex: 0xFFF8E7)
        case .neon: Color(hex: 0x24124A)
        case .paper: Color(hex: 0xFCFAF5)
        }
    }

    private var border: AnyShapeStyle? {
        switch self {
        case .standard: nil
        case .terminal: AnyShapeStyle(Color(hex: 0x39E66B).opacity(0.45))
        case .retro: AnyShapeStyle(Color(hex: 0x4A2C1A))
        case .neon: AnyShapeStyle(LinearGradient(colors: [Color(hex: 0xFF4FD8), Color(hex: 0x3CE6F5)], startPoint: .topLeading, endPoint: .bottomTrailing))
        case .paper: AnyShapeStyle(Color(hex: 0x1C1B19).opacity(0.25))
        }
    }

    private var borderWidth: CGFloat { self == .retro ? 2 : self == .paper ? 0.7 : 1 }

    func radius(_ standard: CGFloat) -> CGFloat {
        switch self {
        case .standard: standard
        case .terminal, .paper: 2
        case .retro: 16
        case .neon: 18
        }
    }

    /// Glucose below / above the target range. Chosen for contrast on `page`, and clearly apart
    /// from the accents of the design.
    var low: Color {
        switch self {
        case .standard: .red
        case .terminal, .neon: Color(hex: 0xFF5A5A)
        case .retro, .paper: Color(hex: 0xB00020)
        }
    }

    var high: Color {
        switch self {
        case .standard: .orange
        case .terminal, .neon: Color(hex: 0xFFC247)
        case .retro, .paper: Color(hex: 0xA85A00)
        }
    }

    func rangeColor(_ mgdl: Int, low: Int, high: Int) -> Color {
        mgdl < low ? self.low : mgdl > high ? self.high : ink
    }

    @ViewBuilder
    func cardBackground(_ radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: self.radius(radius))
        if let card, let border {
            shape.fill(card).overlay(shape.strokeBorder(border, lineWidth: borderWidth))
        } else {
            shape.fill(.thinMaterial)
        }
    }

    /// Background of a page with the decoration of the design.
    @ViewBuilder
    var pageBackground: some View {
        switch self {
        case .standard: Color.clear
        case .terminal, .paper: page.ignoresSafeArea()
        case .retro:
            page.overlay(alignment: .bottom) {
                VStack(spacing: 0) {
                    ForEach([0xD9A441, 0xD9682B, 0x1F7A74], id: \.self) { Color(hex: $0).frame(height: 9) }
                }
                .padding(.bottom, 26)
                .opacity(0.8)
            }
            .ignoresSafeArea()
        case .neon:
            LinearGradient(colors: [page, Color(hex: 0x2B1055), Color(hex: 0x5A1A6B)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
        }
    }
}

extension Color {
    init(hex: Int) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

private struct AppDesignKey: EnvironmentKey { static let defaultValue = AppDesign.standard }

extension EnvironmentValues {
    var appDesign: AppDesign {
        get { self[AppDesignKey.self] }
        set { self[AppDesignKey.self] = newValue }
    }
}

private struct CardBackground: ViewModifier {
    let radius: CGFloat
    @Environment(\.appDesign) private var design
    func body(content: Content) -> some View { content.foregroundStyle(design.ink).background { design.cardBackground(radius) } }
}

private struct PageBackground: ViewModifier {
    @Environment(\.appDesign) private var design
    func body(content: Content) -> some View {
        // No if/else: switching the design must not rebuild the page and close what is open.
        content.scrollContentBackground(design == .standard ? .automatic : .hidden).background { design.pageBackground }
    }
}

private struct ApplyDesign: ViewModifier {
    let design: AppDesign
    let theme: String
    func body(content: Content) -> some View {
        content
            .environment(\.appDesign, design)
            .fontDesign(design.fontDesign)
            .tint(design.accent)
            .preferredColorScheme(design.colorScheme ?? AppTheme(rawValue: theme)?.colorScheme)
    }
}

/// Text colour of the design. Not set at the root: that would also colour the grey headers and
/// footers of lists in the standard design.
private struct Ink: ViewModifier {
    @Environment(\.appDesign) private var design
    func body(content: Content) -> some View { content.foregroundStyle(design.ink) }
}

extension View {
    func ink() -> some View { modifier(Ink()) }
    func cardStyle(_ radius: CGFloat = 14) -> some View { modifier(CardBackground(radius: radius)) }
    func pageStyle() -> some View { modifier(PageBackground()) }
    func appDesign(_ raw: String, theme: String) -> some View { modifier(ApplyDesign(design: AppDesign(rawValue: raw) ?? .standard, theme: theme)) }
}

/// `List` / `Form` in the colours of the design.
struct DesignList<Content: View>: View {
    @Environment(\.appDesign) private var design
    @ViewBuilder let content: () -> Content
    var body: some View {
        List { Group { content() }.listRowBackground(design.card) }.pageStyle()
    }
}

struct DesignForm<Content: View>: View {
    @Environment(\.appDesign) private var design
    @ViewBuilder let content: () -> Content
    var body: some View {
        Form { Group { content() }.listRowBackground(design.card) }.pageStyle()
    }
}

/// Row of small previews to choose the design from.
struct DesignPicker: View {
    @AppStorage(AppDesign.key, store: Prefs.defaults) private var selected = AppDesign.standard.rawValue

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 14) {
            ForEach(AppDesign.allCases) { d in
                Button { selected = d.rawValue } label: {
                    VStack(spacing: 6) {
                        preview(d)
                        Text(d.title).font(.caption.weight(selected == d.rawValue ? .bold : .regular))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("design.\(d.rawValue)")
                .accessibilityAddTraits(selected == d.rawValue ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
    }

    private func preview(_ d: AppDesign) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: "124").font(.system(size: 26, weight: d.numberWeight, design: d.numberDesign)).foregroundStyle(d.ink)
            HStack(spacing: 4) {
                ForEach([d.low, d.accent ?? .blue, d.high], id: \.self) { c in
                    RoundedRectangle(cornerRadius: d.radius(4) / 4).fill(c).frame(height: 7)
                }
            }
            .padding(6)
            .background { d.cardBackground(6).environment(\.colorScheme, d.colorScheme ?? .light) }
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background { ZStack { d.page; d.pageBackground } }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12)
            .strokeBorder(selected == d.rawValue ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary.opacity(0.4)), lineWidth: selected == d.rawValue ? 3 : 1))
    }
}
