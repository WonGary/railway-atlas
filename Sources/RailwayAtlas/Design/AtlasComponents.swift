import SwiftUI

/// Shared measures for the minimal interface: one type scale, one spacing scale,
/// and help text that stays out of the way until asked for.
enum AtlasMetrics {
    /// Spacing steps (points, before UI scale). Use these instead of ad-hoc paddings.
    static let xs = 4.0, s = 8.0, m = 12.0, l = 16.0, xl = 24.0
    /// Content column width for forms; wider windows centre the column.
    static let formWidth = 720.0
}

/// A small “?” that shows an explanation on hover (Mac) or tap (all platforms).
/// Long captions belong here, not in the form.
struct HelpBubble: View {
    let text: String
    @State private var shown = false
    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: "questionmark.circle").imageScale(.medium)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help(text)
        .accessibilityLabel("说明")
        .accessibilityHint(text)
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 300, alignment: .leading)
                .padding(AtlasMetrics.l)
                #if os(iOS)
                .presentationCompactAdaptation(.popover)
                #endif
        }
    }
}

/// A titled group with even spacing: the unit every settings and editor page is built from.
struct AtlasSection<Content: View, Accessory: View>: View {
    let title: String
    var help: String? = nil
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasMetrics.m) {
            HStack(spacing: AtlasMetrics.s) {
                Capsule().fill(Color.railwayAccent).frame(width:3,height:14)
                    .accessibilityHidden(true)
                Text(title).atlasFont(.headline)
                if let help { HelpBubble(text: help) }
                Spacer(minLength: 0)
                accessory()
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .atlasPadding(AtlasMetrics.l)
        .background(.quaternary.opacity(0.18), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius:14,style:.continuous)
            .strokeBorder(.primary.opacity(0.08),lineWidth:0.75).allowsHitTesting(false))
    }
}

extension AtlasSection where Accessory == EmptyView {
    init(_ title: String, help: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title; self.help = help; self.accessory = { EmptyView() }; self.content = content
    }
}
