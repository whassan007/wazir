import FleetCore
import SwiftUI

/// Native SwiftUI `.contextMenu` modifier backed by `ContextMenuProvider` and `ContextActionPolicy`,
/// with automatic confirmation dialogs for destructive/consequential actions and non-silent error feedback.
struct FleetContextualMenuModifier: ViewModifier {
    @Environment(FleetStore.self) private var store
    let context: ContextActionContext
    let liveStateProvider: (@Sendable () -> ContextObjectRuntimeState)?
    let onAction: (ContextActionDescriptor) async -> ContextActionDispatchResult?

    @State private var pendingConfirmationAction: ContextActionDescriptor?
    @State private var actionErrorMessage: String?

    func body(content: Content) -> some View {
        let actions = ContextMenuProvider.menu(for: context)
        let grouped = Dictionary(grouping: actions, by: \.group)
        let orderedGroups: [ContextActionGroup] = [.primary, .inspect, .modify, .navigate, .export, .destructive]

        content
            .contextMenu {
                ForEach(orderedGroups, id: \.rawValue) { group in
                    if let items = grouped[group], !items.isEmpty {
                        if group != .primary && orderedGroups.prefix(while: { $0 != group }).contains(where: { !(grouped[$0]?.isEmpty ?? true) }) {
                            Divider()
                        }
                        ForEach(items) { item in
                            Button(role: item.isDestructive ? .destructive : nil) {
                                trigger(item)
                            } label: {
                                if let shortcut = item.keyboardShortcut {
                                    Label("\(item.title)  \(shortcut)", systemImage: item.systemImage)
                                } else {
                                    Label(item.title, systemImage: item.systemImage)
                                }
                            }
                            .disabled(!item.isEnabled)
                            .help(item.disabledReason ?? item.title)
                        }
                    }
                }
            }
            .confirmationDialog(
                pendingConfirmationAction?.title ?? "Confirm Action",
                isPresented: Binding(
                    get: { pendingConfirmationAction != nil },
                    set: { if !$0 { pendingConfirmationAction = nil } }
                ),
                presenting: pendingConfirmationAction
            ) { action in
                Button(action.title, role: action.isDestructive ? .destructive : nil) {
                    let act = action
                    pendingConfirmationAction = nil
                    execute(act, confirmed: true)
                }
                Button("Cancel", role: .cancel) {
                    pendingConfirmationAction = nil
                }
            } message: { action in
                Text(action.confirmationMessage ?? "Proceed with '\(action.title)' on '\(context.objectDisplayName)'?")
            }
            .alert(
                "Contextual Action Unavailable",
                isPresented: Binding(
                    get: { actionErrorMessage != nil },
                    set: { if !$0 { actionErrorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) { actionErrorMessage = nil }
            } message: {
                Text(actionErrorMessage ?? "")
            }
    }

    private func trigger(_ item: ContextActionDescriptor) {
        if ContextActionPolicy.requiresConfirmation(item) {
            pendingConfirmationAction = item
        } else {
            execute(item, confirmed: false)
        }
    }

    private func execute(_ item: ContextActionDescriptor, confirmed: Bool) {
        let liveState = liveStateProvider?() ?? context.objectState
        Task {
            do {
                try ContextActionValidator.validate(
                    action: item,
                    context: context,
                    activeProjectID: context.projectID,
                    activeRepositoryID: context.repositoryID,
                    liveObjectState: liveState,
                    userConfirmed: confirmed
                )
                if let res = await onAction(item), !res.succeeded {
                    await MainActor.run {
                        actionErrorMessage = "Context action '\(item.title)' failed: \(res.message)"
                    }
                }
            } catch {
                await MainActor.run {
                    actionErrorMessage = error.localizedDescription
                }
            }
        }
    }
}

/// Accessible overflow menu (`...`) exposing the exact same contextual actions for keyboard/VoiceOver users.
struct FleetOverflowActionMenu: View {
    let context: ContextActionContext
    let onAction: (ContextActionDescriptor) -> Void

    var body: some View {
        let actions = ContextMenuProvider.menu(for: context)
        Menu {
            ForEach(actions) { item in
                Button(role: item.isDestructive ? .destructive : nil) {
                    onAction(item)
                } label: {
                    Label(item.title, systemImage: item.systemImage)
                }
                .disabled(!item.isEnabled)
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Actions for \(context.objectDisplayName)")
    }
}

extension View {
    func fleetContextMenu(
        context: ContextActionContext,
        liveStateProvider: (@Sendable () -> ContextObjectRuntimeState)? = nil,
        onAction: @escaping (ContextActionDescriptor) async -> ContextActionDispatchResult?
    ) -> some View {
        modifier(FleetContextualMenuModifier(context: context, liveStateProvider: liveStateProvider, onAction: onAction))
    }
}
