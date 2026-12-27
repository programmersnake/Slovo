import SlovoCore
import SwiftUI

struct MenuBarPopoverView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var store: WordStore
    @ObservedObject var speech: SpeechService

    var body: some View {
        VStack(spacing: 0) {
            topBar

            Divider()

            if let loadError = store.lastLoadError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.caption)
                    Text(loadError)
                        .font(.caption2)
                        .lineLimit(2)
                    Spacer()
                    Button {
                        store.dismissLoadError()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.bold())
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.14))
                Divider()
            }

            Group {
                switch coordinator.selectedPopoverTab {
                case .add:
                    QuickAddView(
                        store: store,
                        speech: speech,
                        coordinator: coordinator,
                        isFloatingPanel: false
                    )
                case .study:
                    StudySessionView(
                        store: store,
                        speech: speech,
                        coordinator: coordinator,
                        isCompact: true
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            bottomBar
        }
        .frame(width: 400, height: 530)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Image(systemName: "character.book.closed.fill")
                    .foregroundStyle(Color.accentColor)
                Text("Slovo")
                    .font(.system(size: 14, weight: .bold))
            }

            Spacer()

            PillSegmentedControl(
                options: PopoverTab.allCases,
                selection: $coordinator.selectedPopoverTab,
                label: { tab in
                    if tab == .study && store.dueCount() > 0 {
                        return "Вчити (\(store.dueCount()))"
                    }
                    return tab.rawValue
                },
                fontSize: 12,
                horizontalPadding: 11,
                verticalPadding: 4
            )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            Button {
                coordinator.openMainWindow(tab: .dictionary)
            } label: {
                Label("Словник", systemImage: "books.vertical")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)

            Button {
                coordinator.openMainWindow(tab: .games)
            } label: {
                Label("Ігри", systemImage: "gamecontroller")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)

            Spacer()

            Text(store.settings.hotKeyPreset.shortLabel)
                .font(.caption2.monospaced())
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(.secondary)

            Button {
                coordinator.openMainWindow(tab: .settings)
            } label: {
                Image(systemName: "gearshape")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Налаштування")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.025))
    }
}
