import FleetCore
import SwiftUI

struct HuggingFaceAndUnslothView: View {
    @Environment(FleetStore.self) private var store
    @State private var selectedTab: Int = 0
    @State private var searchQuery: String = ""
    @State private var models: [HFHubModelInfo] = UnslothIntegrationEngine.curatedCatalog + HuggingFaceHubService.defaultHFHighlights
    @State private var isSearching = false
    @State private var selectedHostID: String = "dgx"
    @State private var selectedRuntime: RuntimeKind = .ollama
    @State private var selectedQuant: String = "UD-Q4_K_XL"
    @State private var hfTokenInput: String = ""
    @State private var authStatus: HuggingFaceAuthStatus = HuggingFaceHubService.discoverAuthStatus()
    @State private var cachedRepos: [String] = HuggingFaceHubService.localCachedRepos()
    @State private var trainingSpec = UnslothTrainingJobSpec()
    @State private var statusBanner: String?

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            if let statusBanner {
                Banner(kind: .info, text: statusBanner)
                Divider()
            }
            Picker("Section", selection: $selectedTab) {
                Text("Hugging Face Hub").tag(0)
                Text("Unsloth Dynamic 2.0 GGUF").tag(1)
                Text("Unsloth Fine-Tuning Studio").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(12)

            switch selectedTab {
            case 0: hfHubTab
            case 1: unslothCatalogTab
            default: unslothStudioTab
            }
        }
        .navigationTitle("Hugging Face & Unsloth Hub")
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "shippingbox.and.arrow.backward.fill")
                .font(.title2).foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 2) {
                Text("Hugging Face & Unsloth Integration").font(.headline)
                Text("Search HF Hub, deploy Unsloth Dynamic 2.0 GGUFs across your fleet, or generate QLoRA fine-tuning jobs.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Chip(
                text: authStatus.isAuthenticated ? "HF Auth: \(authStatus.maskedToken ?? "OK")" : "HF Auth: Not Set",
                color: authStatus.isAuthenticated ? .green : .orange
            )
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var deployTargetBar: some View {
        HStack(spacing: 10) {
            Picker("Target Machine", selection: $selectedHostID) {
                ForEach(store.orderedHosts, id: \.0.id) { cfg, _ in
                    Text("\(cfg.name) (\(cfg.id))").tag(cfg.id)
                }
            }
            .frame(width: 220)
            Picker("Runtime", selection: $selectedRuntime) {
                ForEach([RuntimeKind.ollama, .lmstudio, .mlx, .llamacpp], id: \.self) { rt in
                    Text(rt.displayName).tag(rt)
                }
            }
            .frame(width: 150)
            Picker("Quant", selection: $selectedQuant) {
                ForEach(UnslothIntegrationEngine.dynamicQuants, id: \.self) { q in
                    Text(q).tag(q)
                }
            }
            .frame(width: 140)
            Spacer()
        }
        .padding(.horizontal, 16)
    }

    private var hfHubTab: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                TextField("Search Hugging Face Hub (e.g. qwen3, unsloth, mlx-community)…", text: $searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { runSearch() }
                Button(isSearching ? "Searching…" : "Search Hub") { runSearch() }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSearching)
            }
            .padding(.horizontal, 16)

            deployTargetBar

            List(models) { model in
                modelRow(model)
            }

            HStack(spacing: 10) {
                SecureField("Paste HF_TOKEN to save to ~/.cache/huggingface/token…", text: $hfTokenInput)
                    .textFieldStyle(.roundedBorder)
                Button("Save HF Token") {
                    do {
                        try HuggingFaceHubService.saveToken(hfTokenInput)
                        hfTokenInput = ""
                        authStatus = HuggingFaceHubService.discoverAuthStatus()
                        statusBanner = "Saved Hugging Face token to ~/.cache/huggingface/token"
                    } catch {
                        statusBanner = error.localizedDescription
                    }
                }
                .disabled(hfTokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Text("Local HF Cache: \(cachedRepos.count) repos")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(12)
            .background(.bar)
        }
    }

    private var unslothCatalogTab: some View {
        VStack(spacing: 10) {
            deployTargetBar
            List(UnslothIntegrationEngine.curatedCatalog) { model in
                modelRow(model)
            }
        }
    }

    private func modelRow(_ model: HFHubModelInfo) -> some View {
        let hostMem = store.config.host(id: selectedHostID)?.memoryGB
        let fits = model.fitsHost(memoryGB: hostMem)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(model.id).font(.callout.monospaced().weight(.semibold))
                    if model.isUnsloth { Chip(text: "Unsloth", color: .green) }
                    Chip(text: String(format: "~%.0f GB", model.estimatedGB), color: fits ? .blue : .orange)
                    if !fits { Chip(text: "May exceed RAM", color: .red) }
                }
                if !model.summary.isEmpty {
                    Text(model.summary).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Auto-Deploy to \(selectedHostID)") {
                let cmd = HuggingFaceHubService.buildDeployCommand(
                    repoID: model.id,
                    quant: selectedQuant,
                    hostID: selectedHostID,
                    runtime: selectedRuntime,
                    live: true
                )
                store.commandText = cmd
                store.submitCommand()
                statusBanner = "Dispatched: \(cmd)"
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.vertical, 4)
    }

    private var unslothStudioTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Form {
                    Section("Unsloth QLoRA / LoRA Training Job") {
                        TextField("Base Model (HF or Unsloth ID)", text: $trainingSpec.baseModel)
                        TextField("Dataset (HF ID or local JSONL)", text: $trainingSpec.datasetPathOrHFID)
                        Picker("Target Training Host", selection: $trainingSpec.targetHostID) {
                            ForEach(store.orderedHosts, id: \.0.id) { cfg, _ in
                                Text("\(cfg.name) (\(cfg.id))").tag(cfg.id)
                            }
                        }
                        Stepper("LoRA Rank: \(trainingSpec.loraRank)", value: $trainingSpec.loraRank, in: 8...128, step: 8)
                        Stepper("Max Steps: \(trainingSpec.maxSteps)", value: $trainingSpec.maxSteps, in: 20...2000, step: 20)
                        Toggle("Use 4-bit QLoRA", isOn: $trainingSpec.use4BitQLoRA)
                        TextField("GGUF Export Quant", text: $trainingSpec.exportQuantMethod)
                        TextField("Register in Ollama As", text: $trainingSpec.registerInOllamaModelName)
                    }
                }
                .formStyle(.grouped)
                .frame(height: 310)

                HStack(spacing: 10) {
                    Button("Save Training Script to Project Repo") {
                        do {
                            let path = try UnslothIntegrationEngine.exportScriptToProject(
                                trainingSpec, projectPath: store.projectFolderPath
                            )
                            statusBanner = "Saved Unsloth script to \(path)"
                        } catch {
                            statusBanner = "Export failed: \(error.localizedDescription)"
                        }
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Copy Script") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(
                            UnslothIntegrationEngine.generateTrainingScript(trainingSpec), forType: .string
                        )
                        statusBanner = "Copied Unsloth training script to clipboard"
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal, 16)

                Text(UnslothIntegrationEngine.generateTrainingScript(trainingSpec))
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 16)
            }
        }
    }

    private func runSearch() {
        isSearching = true
        let q = searchQuery
        Task {
            let results = await HuggingFaceHubService.searchModels(query: q)
            await MainActor.run {
                models = results
                isSearching = false
            }
        }
    }
}
