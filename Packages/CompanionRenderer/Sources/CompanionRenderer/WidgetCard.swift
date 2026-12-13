import BridgeProtocol
import SwiftUI

/// One widget as the companion shows it: the definition's tree, its fallback,
/// an "update the app" note, or a rejection notice. Never an error screen.
public struct WidgetCard: View {
    let widget: ValidatedWidget
    let source: any WidgetDataSource

    public init(widget: ValidatedWidget, source: any WidgetDataSource) {
        self.widget = widget
        self.source = source
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(widget.title).font(.headline).accessibilityAddTraits(.isHeader)
            switch widget.status {
            case let .ready(node), let .fallback(node):
                NodeView(node: node, source: source)
            case let .needsUpdate(level):
                Label("Update the iPhone app to show “\(widget.title)” (needs renderer level \(level)).",
                      systemImage: "arrow.down.app")
                    .foregroundStyle(.secondary)
            case let .rejected(reason):
                Label("“\(widget.title)” couldn't be shown", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                Text(reason).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 16))
    }
}
