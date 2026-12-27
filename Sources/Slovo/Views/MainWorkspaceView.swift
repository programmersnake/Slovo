import SlovoCore
import SwiftUI

struct MainWorkspaceView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var store: WordStore
    @ObservedObject var speech: SpeechService

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 215)

            Divider()

            VStack(spacing: 0) {
                if let loadError = store.lastLoadError {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(loadError)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                        Spacer()
                        Button {
                            store.dismissLoadError()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.orange.opacity(0.14))
                    Divider()
                }

                ZStack {
                    Color(nsColor: .windowBackgroundColor)

                    switch coordinator.selectedMainTab {
                    case .study:
                        StudySessionView(
                            store: store,
                            speech: speech,
                            coordinator: coordinator,
                            isCompact: false
                        )
                    case .games:
                        GamesArcadeView(store: store, speech: speech)
                    case .dictionary:
                        DictionaryListView(store: store, speech: speech)
                    case .stats:
                        StatsDashboardView(store: store)
                    case .settings:
                        SettingsView(store: store)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 820, minHeight: 560)
    }

    private var sidebar: some View {
        ZStack {
            SidebarVisualEffectView()

            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(MainTab.allCases) { tab in
                        sidebarRow(for: tab)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 14)

                Spacer()

                Divider()
                HStack {
                    Image(systemName: "keyboard")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("Швидке додавання:")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(store.settings.hotKeyPreset.shortLabel)
                        .font(.caption2.monospaced().bold())
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
        }
    }

    private func sidebarRow(for tab: MainTab) -> some View {
        let isSelected = (coordinator.selectedMainTab == tab)
        return Button {
            coordinator.selectedMainTab = tab
        } label: {
            HStack(spacing: 9) {
                Image(systemName: tab.icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                    .frame(width: 18)

                Text(tab.rawValue)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .lineLimit(1)

                Spacer()

                if tab == .study && store.dueCount() > 0 {
                    Text("\(store.dueCount())")
                        .font(.caption2.bold().monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            isSelected ? Color.white.opacity(0.26) : Color.accentColor.opacity(0.18),
                            in: Capsule()
                        )
                        .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                } else if tab == .dictionary && !store.cards.isEmpty {
                    Text("\(store.cards.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isSelected ? Color.accentColor : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
