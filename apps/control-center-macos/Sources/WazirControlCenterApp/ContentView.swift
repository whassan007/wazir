import SwiftUI
import WazirControlCenterCore

struct ContentView: View {
    @Bindable var store: ControlCenterStore
    @State private var showConfigSheet = false

    var body: some View {
        VStack(spacing: 0) {
            StatusHeaderBar(store: store, showConfigSheet: $showConfigSheet)
            Divider()
            NavigationSplitView {
                VStack(spacing: 0) {
                    List(ControlCenterStore.NavigationItem.allCases, selection: $store.selectedNavigationItem) { item in
                        NavigationLink(value: item) {
                            Label(item.title, systemImage: item.systemImage)
                        }
                    }
                    .navigationSplitViewColumnWidth(min: 190, ideal: 210)

                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            store.discoverFleet()
                        } label: {
                            HStack {
                                if store.isDiscovering {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                }
                                Text(store.isDiscovering ? "Discovering..." : "Discover Fleet")
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.isDiscovering || store.connectionState.isBusy)

                        if let msg = store.discoveryStatusMessage {
                            Text(msg)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .padding(12)
                }
                .navigationTitle("Wazir Control Center")
            } detail: {
                Group {
                    switch store.selectedNavigationItem {
                    case .overview:
                        OverviewView(store: store)
                    case .fleet:
                        FleetView(store: store)
                    case .models:
                        ModelsView(store: store)
                    case .endpoints:
                        EndpointsView(store: store)
                    case .runs:
                        RunsView(store: store)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .sheet(isPresented: $showConfigSheet) {
            ControlPlaneConfigSheet(store: store, isPresented: $showConfigSheet)
        }
    }
}

private struct StatusHeaderBar: View {
    @Bindable var store: ControlCenterStore
    @Binding var showConfigSheet: Bool

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Circle()
                    .fill(store.connectionState.color)
                    .frame(width: 9, height: 9)
                Text(store.connectionState.label)
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(store.connectionState.color.opacity(0.14), in: Capsule())

            Text(store.apiBaseURL)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if let version = store.backendVersion {
                Text("v\(version)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let role = store.authRole, let source = store.credentialSource {
                Text("\(role.rawValue) (\(source.rawValue))")
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }

            Spacer()

            if let lastOK = store.lastSuccessfulRequestAt {
                Text("Last OK: \(lastOK.formatted(date: .omitted, time: .standard))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Text("Build \(store.appBuildIdentifier)")
                .font(.caption2.monospaced())
                .foregroundStyle(.tertiary)

            if store.connectionState.isBusy || store.isDiscovering || store.isRunningInference {
                Button("Cancel") {
                    store.cancelActiveRequests()
                }
                .controlSize(.small)
            }

            Button("Retry") {
                store.retry()
            }
            .controlSize(.small)

            Button("Endpoint...") {
                showConfigSheet = true
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

private struct ControlPlaneConfigSheet: View {
    @Bindable var store: ControlCenterStore
    @Binding var isPresented: Bool
    @State private var urlInput = ""
    @State private var allowRemote = false
    @State private var remoteToken = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Configure Control Plane Endpoint")
                .font(.headline)

            TextField("API Base URL (e.g. http://127.0.0.1:4800)", text: $urlInput)
                .textFieldStyle(.roundedBorder)

            Toggle("Allow authorized remote control plane (HTTPS)", isOn: $allowRemote)

            if allowRemote {
                SecureField("Remote Operator Token (stored in Keychain)", text: $remoteToken)
                    .textFieldStyle(.roundedBorder)
            }

            HStack {
                Button("Reset to Local") {
                    urlInput = ControlPlaneConfiguration.defaultLocalBaseURLString
                    allowRemote = false
                    remoteToken = ""
                }
                Spacer()
                Button("Cancel") { isPresented = false }
                Button("Apply") {
                    let target = urlInput
                    let remote = allowRemote
                    let token = remoteToken.isEmpty ? nil : remoteToken
                    isPresented = false
                    Task {
                        await store.updateControlPlane(urlString: target, allowRemote: remote, remoteToken: token)
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear {
            urlInput = store.apiBaseURL.replacingOccurrences(of: ControlPlaneConfiguration.controlCenterPathPrefix, with: "")
        }
    }
}

struct OverviewView: View {
    @Bindable var store: ControlCenterStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Overview")
                    .font(.largeTitle.bold())

                if let detail = store.connectionState.detailMessage {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(store.connectionState.color)
                        Text(detail)
                            .font(.callout)
                        Spacer()
                        Button("Retry") { store.retry() }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(12)
                    .background(store.connectionState.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                }

                if let err = store.lastActionError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                switch store.overviewState {
                case .idle, .loading:
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading overview from \(store.apiBaseURL)...")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                case .failed(let msg):
                    ContentUnavailableView("Overview Unavailable", systemImage: "wifi.exclamationmark", description: Text(msg))
                case .loaded:
                    if let ov = store.overview {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], spacing: 12) {
                            MetricCard(title: "Machines", primary: "\(ov.machines.online)/\(ov.machines.total)", subtitle: "Online (\(ov.machines.degraded) degraded, \(ov.machines.offline) offline)")
                            MetricCard(title: "Models", primary: "\(ov.models.total)", subtitle: "\(ov.models.loaded) loaded, \(ov.models.executing) executing")
                            MetricCard(title: "Endpoints", primary: "\(ov.endpoints.healthy)/\(ov.endpoints.total)", subtitle: "Healthy (\(ov.endpoints.degraded) degraded)")
                            MetricCard(title: "Runs", primary: "\(ov.runs.total)", subtitle: "\(ov.runs.completed) completed, \(ov.runs.failed) failed, \(ov.runs.active) active")
                        }
                    }
                }

                if let stats = store.analyticsStats {
                    GroupBox("Analytics Summary") {
                        HStack(spacing: 24) {
                            Label("\(stats.count) samples", systemImage: "chart.bar")
                            Label(String(format: "%.0f%% pass", stats.passRate * 100), systemImage: "checkmark.seal")
                            Label(String(format: "%.1f tok/s avg", stats.avgTps), systemImage: "speedometer")
                            Label(String(format: "p95 %.0f ms", stats.p95Ms), systemImage: "clock")
                        }
                        .font(.callout)
                        .padding(6)
                    }
                }

                GroupBox("Live SSE Events (\(store.liveEvents.count))") {
                    if store.liveEvents.isEmpty {
                        Text("Listening for control-center events...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(8)
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(store.liveEvents.prefix(8).enumerated()), id: \.offset) { _, evt in
                                HStack {
                                    Text(evt.event)
                                        .font(.caption.monospaced().bold())
                                    Text(evt.data)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .padding(6)
                    }
                }
            }
            .padding(20)
        }
    }
}

private struct MetricCard: View {
    let title: String
    let primary: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline).foregroundStyle(.secondary)
            Text(primary).font(.title.bold())
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct FleetView: View {
    @Bindable var store: ControlCenterStore

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Fleet (\(store.machines.count))").font(.title2.bold())
                    Spacer()
                    if case .loading = store.fleetState { ProgressView().controlSize(.small) }
                }
                .padding([.top, .horizontal])

                if case .failed(let msg) = store.fleetState {
                    ContentUnavailableView("Fleet Unavailable", systemImage: "network.slash", description: Text(msg))
                } else {
                    List(store.machines) { m in
                        Button {
                            Task { await store.inspectMachine(id: m.id) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(m.name).font(.headline)
                                    Text("\(m.platform)/\(m.arch) · \(m.address ?? "-") · \(m.source)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(m.status)
                                    .font(.caption.bold())
                                    .foregroundStyle(m.status == "online" ? .green : .orange)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if let detail = store.selectedMachineDetail {
                VStack(alignment: .leading, spacing: 8) {
                    Text(detail.name).font(.headline)
                    Text("ID: \(detail.id)").font(.caption.monospaced())
                    Text("Status: \(detail.status)")
                    Text("Platform: \(detail.platform) / \(detail.arch)")
                    if let addr = detail.address { Text("Address: \(addr)") }
                    Text("Last Seen: \(detail.lastSeenAt.formatted())").font(.caption)
                    Spacer()
                }
                .padding()
                .frame(minWidth: 260)
            }
        }
    }
}

struct ModelsView: View {
    @Bindable var store: ControlCenterStore
    @State private var query = ""

    private var filteredModels: [ModelInstanceDTO] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return store.models }
        return store.models.filter {
            $0.modelId.lowercased().contains(q) || $0.machineId.lowercased().contains(q) || $0.runtime.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Models (\(filteredModels.count))").font(.title2.bold())
                Spacer()
                TextField("Filter models...", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 240)
            }
            .padding([.top, .horizontal])

            if case .failed(let msg) = store.modelsState {
                ContentUnavailableView("Models Unavailable", systemImage: "brain", description: Text(msg))
            } else {
                List(filteredModels) { model in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.modelId).font(.headline)
                            Text("\(model.machineId) · \(model.runtime) · \(model.compatibility)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(model.state)
                            .font(.caption.bold())
                            .foregroundStyle(model.state == "loaded" ? .green : .secondary)
                    }
                }
            }
        }
    }
}

struct EndpointsView: View {
    @Bindable var store: ControlCenterStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Endpoints (\(store.endpoints.count))")
                .font(.title2.bold())
                .padding([.top, .horizontal])

            if case .failed(let msg) = store.endpointsState {
                ContentUnavailableView("Endpoints Unavailable", systemImage: "link", description: Text(msg))
            } else {
                List(store.endpoints) { ep in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(ep.runtime.uppercased()) · \(ep.url)")
                                .font(.headline)
                            Text("Machine: \(ep.machineId) · Health: \(ep.healthLevel) · Latency: \(ep.latencyMs.map { String(format: "%.0f ms", $0) } ?? "-")")
                                .font(.caption).foregroundStyle(.secondary)
                            if let err = ep.error {
                                Text(err).font(.caption2).foregroundStyle(.red)
                            }
                        }
                        Spacer()
                        Button("Test") {
                            Task { await store.testEndpoint(id: ep.id) }
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
    }
}

struct RunsView: View {
    @Bindable var store: ControlCenterStore
    @State private var objective = ""
    @State private var selectedMachineId: String = ""
    @State private var selectedModelId: String = ""

    private var onlineMachines: [MachineDTO] {
        store.machines.filter { $0.status == "online" }
    }

    private var selectableModels: [ModelInstanceDTO] {
        store.models.filter { !$0.modelId.lowercased().contains("embed") }
    }

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 10) {
                GroupBox("Live Inference Runner") {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Enter prompt / objective...", text: $objective)
                            .textFieldStyle(.roundedBorder)

                        HStack {
                            Picker("Machine", selection: $selectedMachineId) {
                                Text("Auto").tag("")
                                ForEach(onlineMachines) { m in
                                    Text(m.name).tag(m.id)
                                }
                            }
                            .frame(maxWidth: 220)

                            Picker("Model", selection: $selectedModelId) {
                                Text("Auto").tag("")
                                ForEach(selectableModels.prefix(40)) { m in
                                    Text("\(m.modelId) (\(m.machineId))").tag(m.modelId)
                                }
                            }

                            Spacer()

                            Button(store.isRunningInference ? "Running..." : "Run Inference") {
                                store.executeInference(
                                    objective: objective,
                                    machineId: selectedMachineId.isEmpty ? nil : selectedMachineId,
                                    modelId: selectedModelId.isEmpty ? nil : selectedModelId,
                                    endpointId: nil
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(store.isRunningInference || objective.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    .padding(6)
                }
                .padding([.top, .horizontal])

                Text("Runs (\(store.runs.count))")
                    .font(.headline)
                    .padding(.horizontal)

                if case .failed(let msg) = store.runsState {
                    ContentUnavailableView("Runs Unavailable", systemImage: "play.circle", description: Text(msg))
                } else {
                    List(store.runs) { run in
                        Button {
                            Task { await store.inspectRun(id: run.id) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(run.objective)
                                        .font(.headline)
                                        .lineLimit(1)
                                    Text("\(run.id) · \(run.authority) · \(run.machineId ?? "-") · \(run.modelId ?? "-")")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(run.status)
                                    .font(.caption.bold())
                                    .foregroundStyle(run.status == "completed" ? .green : (run.status == "failed" ? .red : .orange))
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if let detail = store.selectedRunDetail {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(detail.run.id).font(.headline.monospaced())
                        Text("Status: \(detail.run.status) · Authority: \(detail.run.authority)")
                        if let duration = detail.run.durationMs {
                            Text(String(format: "Duration: %.0f ms · TPS: %.1f", duration, detail.run.tps ?? 0))
                                .font(.caption)
                        }
                        if let output = detail.run.output {
                            GroupBox("Output") {
                                Text(output).font(.body.monospaced()).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        if let err = detail.run.error {
                            Text("Error: \(err)").foregroundStyle(.red).font(.caption)
                        }
                        GroupBox("Stages (\(detail.stages.count))") {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(detail.stages) { st in
                                    Text("\(st.stageIndex + 1). \(st.label) [\(st.status)] — \(st.detail ?? "")")
                                        .font(.caption)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding()
                }
                .frame(minWidth: 300)
            }
        }
    }
}
