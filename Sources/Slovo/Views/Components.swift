import SlovoCore
import SwiftUI

struct PillSegmentedControl<Option: Identifiable & Equatable>: View {
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String
    var fontSize: CGFloat = 12
    var horizontalPadding: CGFloat = 10
    var verticalPadding: CGFloat = 5

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = (selection == option)
                Button {
                    selection = option
                } label: {
                    Text(label(option))
                        .font(.system(size: fontSize, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color.white : .secondary)
                        .padding(.horizontal, horizontalPadding)
                        .padding(.vertical, verticalPadding)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(isSelected ? Color.accentColor : Color.clear)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct DiacriticAccentBar: View {
    let characters: [String]
    let onInsert: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(characters, id: \.self) { ch in
                    Button {
                        onInsert(ch)
                    } label: {
                        Text(ch)
                            .font(.system(size: 12, weight: .medium))
                            .frame(minWidth: 23, minHeight: 23)
                            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct TagPickerBar: View {
    @Binding var selectedTags: [String]
    @Binding var customInput: String
    let existingTags: [String]

    static func mergedTags(selected: [String], pendingInput: String) -> [String] {
        WordCard.normalizeTags(selected + WordCard.parseTagsInput(pendingInput))
    }

    private var availableTags: [String] {
        WordCard.normalizeTags(existingTags + WordCard.suggestedTags)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(availableTags, id: \.self) { tag in
                        let isSelected = selectedTags.contains(tag)
                        Button {
                            toggle(tag)
                        } label: {
                            Text("#\(tag)")
                                .font(.caption2.weight(isSelected ? .semibold : .medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    isSelected ? Color.accentColor : Color.primary.opacity(0.065),
                                    in: Capsule()
                                )
                                .foregroundStyle(isSelected ? Color.white : .secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "tag")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                TextField("Свій тег (через кому, напр. bakery, B1)...", text: $customInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .onSubmit {
                        commitPendingInput()
                    }
                if !customInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("Додати") {
                        commitPendingInput()
                    }
                    .font(.caption2.weight(.semibold))
                    .buttonStyle(.link)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7))
        }
    }

    private func toggle(_ tag: String) {
        if let idx = selectedTags.firstIndex(of: tag) {
            selectedTags.remove(at: idx)
        } else {
            selectedTags.append(tag)
        }
    }

    private func commitPendingInput() {
        let merged = Self.mergedTags(selected: selectedTags, pendingInput: customInput)
        selectedTags = merged
        customInput = ""
    }
}

struct TagFilterMenu: View {
    let allTags: [String]
    @Binding var selectedTag: String?

    var body: some View {
        if !allTags.isEmpty || selectedTag != nil {
            Menu {
                Button("Усі теги") {
                    selectedTag = nil
                }
                if !allTags.isEmpty {
                    Divider()
                    ForEach(allTags, id: \.self) { tag in
                        Button("#\(tag)") {
                            selectedTag = tag
                        }
                    }
                }
            } label: {
                Label(selectedTag.map { "#\($0)" } ?? "Тег", systemImage: "tag")
                    .font(.caption)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }
}
