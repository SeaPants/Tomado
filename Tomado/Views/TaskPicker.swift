import SwiftUI

/// 検索しながらタスクを選ぶ一覧。よく使うものを上に出す
struct TaskPicker: View {
    let tasks: [TodoTask]  // 階層順の未完了タスク
    let currentId: String?
    let selected: [String]
    var works: [RegularWork] = []  // いつもの作業
    var onAddWork: () -> Void = {}
    let onPick: (String) -> Void

    @State private var query = ""
    @FocusState private var isFocused: Bool
    @State private var hoveredId: String?

    private static let recentKey = "recentPickedTasks"

    static func remember(_ id: String) {
        let old = UserDefaults.standard.stringArray(forKey: recentKey) ?? []
        UserDefaults.standard.set(Array(([id] + old.filter { $0 != id }).prefix(5)), forKey: recentKey)
    }

    /// 選択中・いまのタスク・最近選んだもの
    private var suggestions: [TodoTask] {
        var ids: [String] = []
        for id in selected + [currentId].compactMap({ $0 }) + (UserDefaults.standard.stringArray(forKey: Self.recentKey) ?? [])
        where !ids.contains(id) { ids.append(id) }
        return ids.compactMap { id in tasks.first { $0.id == id } }.prefix(4).map { $0 }
    }

    static func matches(_ tasks: [TodoTask], query: String) -> [TodoTask] {
        let words = query.split(whereSeparator: \.isWhitespace)
        return tasks.filter { task in words.allSatisfy { task.title.localizedCaseInsensitiveContains($0) } }
    }

    var body: some View {
        let isSearching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        let found = isSearching ? Self.matches(tasks, query: query) : tasks
        let foundWorks = isSearching ? works.filter { $0.name.localizedCaseInsensitiveContains(query.trimmingCharacters(in: .whitespaces)) } : works
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField(String(localized: "picker.search"), text: $query)
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .onSubmit {
                        guard isSearching else { return }
                        if let first = foundWorks.first { onPick(first.id) } else if let first = found.first { pick(first) }
                    }
            }
            .padding(6)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !isSearching, !suggestions.isEmpty {
                        ForEach(suggestions) { row($0, section: "s", isIndented: false) }
                        Divider().padding(.vertical, 4)
                    }
                    if !isSearching || !foundWorks.isEmpty {
                        Text(String(localized: "regular.title"))
                            .font(.system(size: 10, weight: .medium)).foregroundColor(.secondary)
                            .padding(.leading, 20).padding(.bottom, 2)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(foundWorks) { work in
                            button(work.id, isSelected: selected.contains(work.id)) { onPick(work.id) } label: {
                                Text(work.name).lineLimit(1)
                            }
                        }
                        if !isSearching {
                            button("add", isSelected: false, action: onAddWork) {
                                Text(String(localized: "regular.new")).foregroundColor(.secondary)
                            }
                        }
                        Divider().padding(.vertical, 4)
                    }
                    ForEach(found) { row($0, section: "a", isIndented: !isSearching) }
                    if found.isEmpty, foundWorks.isEmpty {
                        Text(String(localized: "picker.none")).foregroundColor(.secondary).padding(6)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 230)
        }
        .font(.system(size: 12))
        .onAppear { DispatchQueue.main.async { isFocused = true } }
    }

    private func pick(_ task: TodoTask) {
        Self.remember(task.id)
        onPick(task.id)
    }

    private func row(_ task: TodoTask, section: String, isIndented: Bool) -> some View {
        // 字下げで親が分からないところでは、親の名前を添える
        let parent = isIndented ? nil : task.parentId.flatMap { id in tasks.first { $0.id == id }?.title }
        return button(section + task.id, isSelected: selected.contains(task.id)) { pick(task) } label: {
            if isIndented { Color.clear.frame(width: CGFloat(task.indentLevel) * 12, height: 1) }
            Text(task.title).lineLimit(1)
            if let parent { Text(parent).font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1) }
        }
    }

    private func button(
        _ rowId: String, isSelected: Bool, action: @escaping () -> Void, @ViewBuilder label: () -> some View
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).opacity(isSelected ? 1 : 0).frame(width: 12)
                label()
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 4)
            .background(Color.accentColor.opacity(hoveredId == rowId ? 0.18 : 0), in: RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredId = $0 ? rowId : (hoveredId == rowId ? nil : hoveredId) }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
