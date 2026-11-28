import AppKit
import FleetCore
import SwiftUI

/// Compact project switcher shown at the top of the Simple sidebar.
/// Displays the active project name, target branch, and modified file count,
/// while keeping the full filesystem path in `.help`.
struct ProjectSwitcherView: View {
    @Environment(FleetStore.self) private var store

    private var branchName: String {
        let trimmed = store.selectedTargetBranch.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "main" : trimmed
    }

    private var changedCount: Int {
        store.changedProjectFiles.count
    }

    private var hasActiveProjectPath: Bool {
        !store.projectFolderPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var helpText: String {
        let path = store.projectFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? "Choose a project folder" : path
    }

    private var recentOrDiscoveredProjects: [String] {
        var seen = Set<String>()
        var result: [String] = []

        for path in store.discoveredCodeProjects {
            let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let normalized = Self.normalizedPath(trimmed)
            if seen.insert(normalized).inserted {
                result.append(trimmed)
            }
        }

        let current = store.projectFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !current.isEmpty {
            let normalizedCurrent = Self.normalizedPath(current)
            if seen.insert(normalizedCurrent).inserted {
                result.insert(current, at: 0)
            }
        }

        return result
    }

    var body: some View {
        Menu {
            if !recentOrDiscoveredProjects.isEmpty {
                Section("Projects") {
                    ForEach(recentOrDiscoveredProjects, id: \.self) { path in
                        let name = Self.displayName(for: path)
                        let isCurrent = Self.normalizedPath(path) == Self.normalizedPath(store.projectFolderPath)
                        Button {
                            store.loadProjectFolder(path: path)
                        } label: {
                            Label(name, systemImage: isCurrent ? "checkmark" : "folder")
                        }
                        .help(path)
                        .accessibilityLabel(isCurrent ? "\(name), current project" : "Switch to \(name)")
                    }
                }
                Divider()
            }

            Button {
                store.promptForProjectFolder()
            } label: {
                Label("Open Project Folder…", systemImage: "folder.badge.plus")
            }

            Button {
                store.promptAndLaunchNewInstance()
            } label: {
                Label("Open in Separate Window…", systemImage: "plus.square.on.square")
            }

            Button {
                revealInFinder()
            } label: {
                Label("Reveal in Finder", systemImage: "folder")
            }
            .disabled(!hasActiveProjectPath)
        } label: {
            HStack(spacing: FleetTheme.Spacing.s) {
                Image(systemName: "folder.fill")
                    .font(FleetTheme.Typography.sectionTitle)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(store.activeProjectName)
                        .font(FleetTheme.Typography.cardTitle)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text("\(branchName) · \(changedCount) changed")
                        .font(FleetTheme.Typography.meta)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: FleetTheme.Spacing.xs)

                Image(systemName: "chevron.up.chevron.down")
                    .font(FleetTheme.Typography.meta.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, FleetTheme.Spacing.m)
            .padding(.vertical, FleetTheme.Spacing.s)
            .frame(maxWidth: .infinity, minHeight: 52, idealHeight: 56, maxHeight: 56, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: FleetTheme.Radius.control))
            .overlay(
                RoundedRectangle(cornerRadius: FleetTheme.Radius.control)
                    .strokeBorder(.separator.opacity(0.5))
            )
            .contentShape(RoundedRectangle(cornerRadius: FleetTheme.Radius.control))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .help(helpText)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Project, \(store.activeProjectName), branch \(branchName)")
        .accessibilityValue("\(changedCount) changed")
        .accessibilityHint("Opens project switcher menu")
    }

    private func revealInFinder() {
        let path = store.projectFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
    }

    private static func displayName(for path: String) -> String {
        let name = URL(fileURLWithPath: path).lastPathComponent
        return name.isEmpty ? path : name
    }

    private static func normalizedPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }
}
