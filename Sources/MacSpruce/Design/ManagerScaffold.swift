import SwiftUI

/// Gabarit commun « Gestionnaire » : en-tête (titre, recherche, tri, sélection), catégories à gauche, liste, barre d'action en bas.
struct ManagerScaffold<Side: View, Content: View, Menus: View>: View {
    let title: String
    let subtitle: String
    @Binding var search: String
    let palette: Palette
    let summary: String
    var footnote: String = ""
    let actionTitle: String
    let actionEnabled: Bool
    let action: () -> Void
    @ViewBuilder var menus: () -> Menus
    @ViewBuilder var side: () -> Side
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(Typo.hero(30)).foregroundStyle(.white)
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
                }
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.7))
                    TextField("Rechercher", text: $search).textFieldStyle(.plain).foregroundStyle(.white).frame(width: 150)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Capsule().fill(.white.opacity(0.14)))
                menus()
            }
            .padding(.horizontal, 28).padding(.top, 6).padding(.bottom, 14)

            HStack(alignment: .top, spacing: 16) {
                ScrollView { VStack(alignment: .leading, spacing: 4) { side() }.padding(.vertical, 2) }
                    .frame(width: 230)
                content()
            }
            .padding(.horizontal, 28)

            HStack(spacing: 18) {
                Text(summary).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                if !footnote.isEmpty {
                    Text(footnote).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).lineLimit(2).frame(maxWidth: 380, alignment: .trailing)
                }
                PrimaryOrbButton(title: actionTitle, palette: palette, enabled: actionEnabled, action: action).scaleEffect(0.78)
            }
            .padding(.horizontal, 36).padding(.vertical, 4)
            .background(.black.opacity(0.12))
        }
    }
}

/// Ligne de catégorie du panneau de gauche.
struct ManagerSideRow: View {
    let title: String
    let detail: String
    let selected: Bool
    var icon: String? = nil
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let icon { Image(systemName: icon).frame(width: 22).opacity(0.9) }
                Text(title).font(.system(size: 13, weight: selected ? .semibold : .medium)).lineLimit(1)
                Spacer(minLength: 6)
                Text(detail).font(.system(size: 12)).monospacedDigit().opacity(0.75)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(selected ? 0.2 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
