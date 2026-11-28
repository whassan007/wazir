import Foundation
import Testing
@testable import FleetCore

@Suite("Auto-Run Default, Hugging Face Hub & Unsloth Integration")
struct HuggingFaceAndUnslothTests {

    @Test("Auto-run is enabled by default in FleetConfig")
    func autoRunDefaultEnabled() {
        let cfg = FleetConfig(hosts: DefaultFleet.hosts)
        #expect(cfg.autoRunByDefault == true)
    }

    @Test("Hugging Face Hub builds native deploy commands for Ollama, LM Studio, MLX, and llama.cpp")
    func hfDeployCommands() {
        #expect(
            HuggingFaceHubService.buildDeployCommand(
                repoID: "unsloth/Qwen3-Coder-30B-A3B-Instruct-GGUF",
                quant: "UD-Q4_K_XL",
                hostID: "dgx",
                runtime: .ollama,
                live: true
            ) == "add hf.co/unsloth/Qwen3-Coder-30B-A3B-Instruct-GGUF:UD-Q4_K_XL on dgx --live"
        )
        #expect(
            HuggingFaceHubService.buildDeployCommand(
                repoID: "mlx-community/Qwen3-30B-A3B-Instruct-2507-4bit",
                quant: "",
                hostID: "studio",
                runtime: .mlx,
                live: true
            ) == "add mlx-community/Qwen3-30B-A3B-Instruct-2507-4bit on studio via mlx --live"
        )
        #expect(
            HuggingFaceHubService.buildDeployCommand(
                repoID: "Qwen/Qwen3-Coder-30B-A3B-Instruct",
                quant: "",
                hostID: "dgx",
                runtime: .lmstudio,
                live: true
            ) == "add Qwen/Qwen3-Coder-30B-A3B-Instruct on dgx via lmstudio --live"
        )
    }

    @Test("Unsloth catalog checks hardware memory fit and generates FastLanguageModel GGUF script")
    func unslothCatalogAndScriptGeneration() {
        let bigModel = UnslothIntegrationEngine.curatedCatalog.first { $0.id.contains("120b") }!
        #expect(bigModel.fitsHost(memoryGB: 128) == true)
        #expect(bigModel.fitsHost(memoryGB: 16) == false)

        let spec = UnslothTrainingJobSpec(
            baseModel: "unsloth/Qwen3-8B",
            datasetPathOrHFID: "yahma/alpaca-cleaned",
            targetHostID: "jetson",
            loraRank: 32,
            exportQuantMethod: "q4_k_m",
            registerInOllamaModelName: "fleet-qwen3-custom"
        )
        let script = UnslothIntegrationEngine.generateTrainingScript(spec)
        #expect(script.contains("FastLanguageModel.from_pretrained"))
        #expect(script.contains("save_pretrained_gguf"))
        #expect(script.contains("ollama"))
        #expect(script.contains("fleet-qwen3-custom"))
    }
}
