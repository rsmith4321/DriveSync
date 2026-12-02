import SwiftUI

struct FolderDialogHeading: View {
    let title: String
    let detail: String
    let symbol: String
    let tone: IconTone

    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: symbol, tone: tone, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.weight(.semibold))
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(detail)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary)
    }
}
