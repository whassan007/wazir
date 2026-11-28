import FleetCore
import SwiftUI

/// Semantic design tokens for the Simple interface. Views must use these instead of raw colors
/// so a status always looks the same everywhere.
enum FleetTheme {
    enum Status: String, CaseIterable {
        case ok, warning, failure, running, simulated, neutral, attention

        var color: Color {
            switch self {
            case .ok: .green
            case .warning: .orange
            case .failure: .red
            case .running: .blue
            case .simulated: .purple
            case .neutral: .secondary
            case .attention: .accentColor
            }
        }

        var systemImage: String {
            switch self {
            case .ok: "checkmark.circle.fill"
            case .warning: "exclamationmark.triangle.fill"
            case .failure: "xmark.octagon.fill"
            case .running: "circle.dotted.circle"
            case .simulated: "theatermasks.fill"
            case .neutral: "circle"
            case .attention: "bell.badge.fill"
            }
        }
    }

    enum Spacing {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let page: CGFloat = 24
    }

    enum Radius {
        static let card: CGFloat = 12
        static let control: CGFloat = 8
    }

    /// Content text is never smaller than `.callout`; `.caption` is reserved for metadata.
    enum Typography {
        static let pageTitle = Font.largeTitle.weight(.bold)
        static let pageSubtitle = Font.title3
        static let sectionTitle = Font.title3.weight(.semibold)
        static let cardTitle = Font.headline
        static let body = Font.body
        static let content = Font.callout
        static let meta = Font.caption
    }
}

extension SafetyMode {
    var themeStatus: FleetTheme.Status {
        switch self {
        case .rehearse: .simulated
        case .askMe: .attention
        case .autopilot: .ok
        }
    }
}

/// The one way to show a status: icon + text + color, never color alone. Accessible by default.
struct StatusBadge: View {
    var text: String
    var status: FleetTheme.Status
    var systemImage: String?

    init(_ text: String, status: FleetTheme.Status, systemImage: String? = nil) {
        self.text = text
        self.status = status
        self.systemImage = systemImage
    }

    var body: some View {
        Label(text, systemImage: systemImage ?? status.systemImage)
            .font(FleetTheme.Typography.meta.weight(.medium))
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(status.color)
            .background(status.color.opacity(0.12), in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
    }
}

/// Standard card surface used across Simple views.
struct FleetCard<Content: View>: View {
    var padding: CGFloat = FleetTheme.Spacing.l
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: FleetTheme.Spacing.s) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: FleetTheme.Radius.card))
            .overlay(RoundedRectangle(cornerRadius: FleetTheme.Radius.card).strokeBorder(.separator.opacity(0.5)))
    }
}

/// Standard page header for a Simple destination.
struct SimplePageHeader<Trailing: View>: View {
    var title: String
    var subtitle: String
    @ViewBuilder var trailing: Trailing

    init(title: String, subtitle: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                Text(title).font(FleetTheme.Typography.pageTitle)
                Text(subtitle).font(FleetTheme.Typography.pageSubtitle).foregroundStyle(.secondary)
            }
            Spacer()
            trailing
        }
        .accessibilityElement(children: .contain)
    }
}

/// Money formatting used everywhere in the Simple UI.
enum FleetFormat {
    static func usd(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(value < 10 ? 2 : 0)))
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let f = DateComponentsFormatter()
        f.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute, .second]
        f.unitsStyle = .abbreviated
        return f.string(from: max(0, seconds)) ?? "0s"
    }
}
