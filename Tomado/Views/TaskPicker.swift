import SwiftUI

/// 検索しながらタスクを選ぶ一覧。よく使うものを上に出す
struct TaskPicker: View {
    let tasks: [TodoTask]  // 階層順の未完了タスク
    let currentId: String?
    let selected: [String]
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
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField(String(localized: "picker.search"), text: $query)
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .onSubmit { if isSearching, let first = found.first { pick(first) } }
            }
            .padding(6)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !isSearching, !suggestions.isEmpty {
                        ForEach(suggestions) { row($0, section: "s", isIndented: false) }
                        Divider().padding(.vertical, 4)
                    }
                    ForEach(found) { row($0, section: "a", isIndented: !isSearching) }
                    if found.isEmpty {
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
        let isSelected = selected.contains(task.id)
        let rowId = section + task.id
        // 字下げで親が分からないところでは、親の名前を添える
        let parent = isIndented ? nil : task.parentId.flatMap { id in tasks.first { $0.id == id }?.title }
        return Button { pick(task) } label: {
            HStack(spacing: 4) {
                Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).opacity(isSelected ? 1 : 0).frame(width: 12)
                if isIndented { Color.clear.frame(width: CGFloat(task.indentLevel) * 12, height: 1) }
                Text(task.title).lineLimit(1)
                if let parent { Text(parent).font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1) }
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
