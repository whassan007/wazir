import FleetCore
import SwiftUI

/// Settings tab for the Simple interface: interface mode, global safety mode,
/// mission notifications, and onboarding reset.
struct InterfaceSettingsView: View {
    @Environment(FleetStore.self) private var store
    @AppStorage(InterfaceMode.storageKey) private var interfaceModeRaw = InterfaceMode.defaultMode.rawValue
    @AppStorage("fleet.simple.notificationsEnabled") private var notificationsEnabled = true
    @AppStorage("fleet.simple.onboardingComplete") private var onboardingComplete = false

    private var selectedInterfaceMode: InterfaceMode {
        InterfaceMode(rawValue: interfaceModeRaw) ?? InterfaceMode.defaultMode
    }

    private var interfaceModeBinding: Binding<InterfaceMode> {
        Binding(
            get: { selectedInterfaceMode },
            set: { interfaceModeRaw = $0.rawValue }
        )
    }

    private var safetyModeBinding: Binding<SafetyMode> {
        Binding(
            get: { store.safetyMode },
            set: { store.setSafetyMode($0) }
        )
    }

    var body: some View {
        Form {
            interfaceSection
            safetyModeSection
            notificationsSection
            onboardingSection
        }
        .formStyle(.grouped)
    }

    private var interfaceSection: some View {
        Section("Interface") {
            Picker("Interface", selection: interfaceModeBinding) {
                ForEach(InterfaceMode.allCases) { mode in
                    VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                        Text(mode.title)
                            .font(FleetTheme.Typography.body)
                        Text(mode.explanation)
                            .font(FleetTheme.Typography.meta)
                            .foregroundStyle(.secondary)
                    }
                    .tag(mode)
                    .accessibilityLabel("\(mode.title). \(mode.explanation)")
                }
            }
            .pickerStyle(.radioGroup)
            .accessibilityLabel("Interface")

            Text("You can switch between Simple and Wired at any time (⌥⌘W) without losing missions or project settings.")
                .font(FleetTheme.Typography.meta)
                .foregroundStyle(.secondary)
        }
    }

    private var safetyModeSection: some View {
        Section("Safety Mode") {
            LabeledContent("Active Mode") {
                StatusBadge(
                    store.safetyMode.title,
                    status: store.safetyMode.themeStatus,
                    systemImage: store.safetyMode.systemImage
                )
            }

            Picker("Safety Mode", selection: safetyModeBinding) {
                ForEach(SafetyMode.allCases) { mode in
                    VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                        Label(mode.title, systemImage: mode.systemImage)
                            .font(FleetTheme.Typography.body)
                        Text(mode.explanation)
                            .font(FleetTheme.Typography.meta)
                            .foregroundStyle(.secondary)
                    }
                    .tag(mode)
                    .accessibilityLabel("\(mode.title). \(mode.explanation)")
                }
            }
            .pickerStyle(.radioGroup)
            .accessibilityLabel("Safety Mode")

            Text(store.safetyMode.explanation)
                .font(FleetTheme.Typography.meta)
                .foregroundStyle(.secondary)

            if store.safetyModeIsInconsistent {
                HStack(alignment: .firstTextBaseline, spacing: FleetTheme.Spacing.m) {
                    StatusBadge("Settings disagree", status: .warning)
                    Text("Some underlying execution settings disagree. Pick a safety mode above or align them now.")
                        .font(FleetTheme.Typography.content)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Align Settings") {
                        store.setSafetyMode(store.safetyMode)
                    }
                    .controlSize(.small)
                    .accessibilityLabel("Align settings to \(store.safetyMode.title)")
                }
                .padding(.vertical, FleetTheme.Spacing.xs)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var notificationsSection: some View {
        Section("Notifications") {
            Toggle("Notify when missions finish or need my attention", isOn: $notificationsEnabled)
                .font(FleetTheme.Typography.body)
                .accessibilityLabel("Notify when missions finish or need my attention")
            Text("Send a notification when a mission is ready for review, waiting for approval, or needs a decision.")
                .font(FleetTheme.Typography.meta)
                .foregroundStyle(.secondary)
        }
    }

    private var onboardingSection: some View {
        Section("Onboarding") {
            LabeledContent {
                Button("Show onboarding again") {
                    onboardingComplete = false
                }
                .accessibilityLabel("Show onboarding again")
                .accessibilityHint("Reopens the welcome guide in the Simple interface.")
            } label: {
                VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                    Text("Welcome Guide")
                        .font(FleetTheme.Typography.body)
                    Text("Walk through choosing a project folder, checking your machines, and running a rehearsal mission.")
                        .font(FleetTheme.Typography.meta)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
