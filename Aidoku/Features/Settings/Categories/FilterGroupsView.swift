//
//  FilterGroupsView.swift
//  Aidoku
//
//  Created by Skitty on 2/25/26.
//

import SwiftUI

struct FilterGroupsView: View {
    @State private var groups: [FilterGroup]

    @State private var editingGroupTitle: EditingGroupTitle?
    @State private var showCreateSheet = false
    @State private var showRenameFailedAlert = false
    @State private var updatingList = false

    struct EditingGroupTitle: Identifiable {
        var id: String { value}
        let value: String
    }

    private enum SheetID: String {
        case create
    }

    @Namespace private var transitionNamespace

    init() {
        let groups = CoreDataManager.shared.getFilterGroups(context: CoreDataManager.shared.context)
        self._groups = State(initialValue: groups)
    }

    var body: some View {
        List {
            ForEach(groups.indices, id: \.self) { index in
                let group = groups[index]
                HStack {
                    Text(group.title)
                    Spacer()
                    Button {
                        editingGroupTitle = .init(value: group.title)
                    } label: {
                        Image(systemName: "pencil.circle")
                            .scaleEffect(1.2)
                    }
                    .buttonStyle(.borderless)
                    .padding(.trailing, 6)
                }
                .contextMenu {
                    Button {
                        editingGroupTitle = .init(value: group.title)
                    } label: {
                        Label(NSLocalizedString("EDIT"), systemImage: "pencil")
                    }
                    Button(role: .destructive) {
                        onDelete(at: IndexSet(integer: index))
                    } label: {
                        Label(NSLocalizedString("DELETE"), systemImage: "trash")
                    }
                }
            }
            .onDelete(perform: onDelete)
            .onMove(perform: onMove)
        }
        .disabled(updatingList)
        .animation(.default, value: groups)
        .environment(\.editMode, Binding.constant(.active))
        .navigationTitle(NSLocalizedString("FILTER_GROUPS"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showCreateSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .matchedTransitionSourcePlease(id: SheetID.create, in: transitionNamespace)
            }
        }
        .sheet(isPresented: $showCreateSheet) {
            FilterGroupCreateView()
                .navigationTransitionZoom(sourceID: SheetID.create, in: transitionNamespace)
        }
        .sheet(item: $editingGroupTitle) { editingGroupTitle in
            FilterGroupCreateView(editingGroupTitle: editingGroupTitle.value)
        }
        .alert(NSLocalizedString("RENAME_CATEGORY_FAIL"), isPresented: $showRenameFailedAlert) {
            Button(NSLocalizedString("OK"), role: .cancel) {}
        } message: {
            Text(NSLocalizedString("RENAME_CATEGORY_FAIL_INFO"))
        }
        .onReceive(NotificationCenter.default.publisher(for: .updateCategories)) { _ in
            groups = CoreDataManager.shared.getFilterGroups(context: CoreDataManager.shared.context)
        }
    }

    func onDelete(at offsets: IndexSet) {
        updateList(.delete(offsets))
    }

    func onMove(from source: IndexSet, to destination: Int) {
        updateList(.move(source: source, destination: destination))
    }

    func updateList(_ mutation: CategoryListMutation) {
        guard !updatingList else { return }
        updatingList = true
        let snapshotGroups = groups
        let snapshot = snapshotGroups.map(\.title)
        Task { @MainActor in
            defer { updatingList = false }
            guard let saved = await CoreDataManager.shared.updateCategoryList(
                snapshotTitles: snapshot, group: true, mutation: mutation
            ) else { return }
            let byTitle = Dictionary(uniqueKeysWithValues: snapshotGroups.map { ($0.title, $0) })
            let removed = Set(snapshot).subtracting(saved)
            if !removed.isEmpty {
                AppSettings.library.lockedCategories.set(
                    AppSettings.library.lockedCategories.get().filter { !removed.contains($0) }
                )
            }
            groups = saved.compactMap { byTitle[$0] }
            NotificationCenter.default.post(name: .updateCategories, object: nil)
        }
    }
}

extension FilterGroupsView {
    func renameGroup(title: String, newTitle: String) {
        if newTitle.lowercased() == "none" || self.groups.map({ $0.title }).contains(newTitle) || newTitle.isEmpty {
            showRenameFailedAlert = true
        } else {
            Task {
                let newGroups: [FilterGroup]? = await CoreDataManager.shared.container.performBackgroundTask { context in
                    let success = CoreDataManager.shared.renameCategory(title: title, newTitle: newTitle, context: context)
                    guard success else { return nil }
                    do {
                        try context.save()
                        return CoreDataManager.shared.getFilterGroups(context: context)
                    } catch {
                        LogManager.logger.error("FilterGroupsView.renameGroup(title: \(title), newTitle: \(newTitle)): \(error)")
                        return nil
                    }
                }
                if let newGroups {
                    groups = newGroups
                    NotificationCenter.default.post(name: .updateCategories, object: nil)
                } else {
                    showRenameFailedAlert = true
                }
            }
        }
    }
}
