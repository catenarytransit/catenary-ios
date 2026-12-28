import SwiftUI

/// A selection-time snapshot of the original GeoJSON attributes, not a new
/// emergency alert or a claim that the cached data is current.
struct EvacuationDetailsScreen: View {
    let details: EvacuationDetails
    @Environment(\.colorScheme) private var colorScheme

    private var titleColor: Color {
        switch details.tone {
        case .order: return colorScheme == .dark ? Color(red: 1, green: 0.55, blue: 0.55) : .red
        case .warning, .advisory: return colorScheme == .dark ? Color(red: 1, green: 0.84, blue: 0.31)
            : Color(red: 0.56, green: 0.39, blue: 0)
        case .lifted: return colorScheme == .dark ? .green : Color(red: 0.13, green: 0.45, blue: 0.17)
        case .neutral: return .primary
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label {
                    Text(details.status)
                        .font(.title2.bold())
                } icon: {
                    Image(systemName: details.tone == .lifted ? "checkmark.circle" : "exclamationmark.triangle")
                }
                .foregroundStyle(titleColor)
                .accessibilityAddTraits(.isHeader)

                if details.fields.isEmpty {
                    Text("No additional details were provided for this evacuation area.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(details.fields, id: \.self) { field in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L10n.key(field.label)).font(.subheadline.weight(.semibold))
                            Text(field.value).font(.body)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Source").font(.subheadline.weight(.semibold))
                    Text(details.source.name)
                    if let url = details.officialURL {
                        Link("View source evacuation information", destination: url)
                    }
                    Link("View cached source data", destination: details.source.feedURL)
                }
                Text("This is a snapshot of the selected map feature. Check local emergency authorities for current evacuation instructions.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .accessibilityIdentifier("evacuation.details")
    }
}
