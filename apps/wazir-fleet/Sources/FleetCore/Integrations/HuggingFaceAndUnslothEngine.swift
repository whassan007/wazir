import Foundation

// MARK: - Hugging Face Hub Integration

public struct HFHubModelInfo: Codable, Sendable, Equatable, Identifiable, Hashable {
    public var id: String          // e.g. "unsloth/Qwen3-Coder-30B-A3B-Instruct-GGUF"
    public var author: String
    public var tags: [String]
    public var downloads: Int
    public var likes: Int
    public var estimatedGB: Double
    public var defaultQuant: String
    public var isUnsloth: Bool
    public var summary: String

    public init(
        id: String,
        author: String? = nil,
        tags: [String] = [],
        downloads: Int = 0,
        likes: Int = 0,
        estimatedGB: Double = 8.0,
        defaultQuant: String = "Q4_K_M",
        isUnsloth: Bool? = nil,
        summary: String = ""
    ) {
        self.id = id
        self.author = author ?? String(id.split(separator: "/").first ?? "")
        self.tags = tags
        self.downloads = downloads
        self.likes = likes
        self.estimatedGB = estimatedGB
        self.defaultQuant = defaultQuant
        self.isUnsloth = isUnsloth ?? id.lowercased().hasPrefix("unsloth/")
        self.summary = summary
    }

    public func fitsHost(memoryGB: Int?) -> Bool {
        guard let mem = memoryGB, mem > 0 else { return true }
        return estimatedGB <= Double(mem) * 0.72
    }
}

public struct HuggingFaceAuthStatus: Sendable, Equatable {
    public var isAuthenticated: Bool
    public var tokenSource: String?
    public var maskedToken: String?
}

public enum HuggingFaceHubService {
    public static func discoverAuthStatus() -> HuggingFaceAuthStatus {
        if let env = ProcessInfo.processInfo.environment["HF_TOKEN"], !env.isEmpty {
            return HuggingFaceAuthStatus(isAuthenticated: true, tokenSource: "HF_TOKEN", maskedToken: mask(env))
        }
        let candidates = [
            NSHomeDirectory() + "/.cache/huggingface/token",
            NSHomeDirectory() + "/.huggingface/token"
        ]
        for path in candidates {
            if let raw = try? String(contentsOfFile: path, encoding: .utf8) {
                let tok = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !tok.isEmpty {
                    return HuggingFaceAuthStatus(isAuthenticated: true, tokenSource: path, maskedToken: mask(tok))
                }
            }
        }
        return HuggingFaceAuthStatus(isAuthenticated: false, tokenSource: nil, maskedToken: nil)
    }

    public static func saveToken(_ token: String) throws {
        let clean = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw FleetError("Token cannot be empty") }
        let dir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".cache/huggingface", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("token")
        try clean.write(to: file, atomically: true, encoding: .utf8)
    }

    private static func mask(_ tok: String) -> String {
        guard tok.count > 8 else { return "••••" }
        return String(tok.prefix(5)) + "••••" + String(tok.suffix(4))
    }

    public static func localCachedRepos() -> [String] {
        let hubDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".cache/huggingface/hub")
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: hubDir.path) else { return [] }
        return items
            .filter { $0.hasPrefix("models--") }
            .map { $0.replacingOccurrences(of: "models--", with: "").replacingOccurrences(of: "--", with: "/") }
            .sorted()
    }

    public static func buildDeployCommand(
        repoID: String,
        quant: String,
        hostID: String,
        runtime: RuntimeKind,
        live: Bool = true
    ) -> String {
        let liveFlag = live ? " --live" : ""
        switch runtime {
        case .ollama:
            let suffix = quant.isEmpty ? "" : ":\(quant)"
            return "add hf.co/\(repoID)\(suffix) on \(hostID)\(liveFlag)"
        case .lmstudio:
            return "add \(repoID) on \(hostID) via lmstudio\(liveFlag)"
        case .mlx:
            return "add \(repoID) on \(hostID) via mlx\(liveFlag)"
        case .llamacpp:
            let suffix = quant.isEmpty ? "" : ":\(quant)"
            return "add \(repoID)\(suffix) on \(hostID) via llamacpp\(liveFlag)"
        case .vllm, .openaiCompatible:
            return "add \(repoID) on \(hostID) via \(runtime.rawValue)\(liveFlag)"
        }
    }

    public static func searchModels(query: String, limit: Int = 20) async -> [HFHubModelInfo] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let curated = UnslothIntegrationEngine.curatedCatalog + defaultHFHighlights
        guard !q.isEmpty else { return curated }

        let encoded = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q
        if let url = URL(string: "https://huggingface.co/api/models?search=\(encoded)&limit=\(limit)&sort=downloads&direction=-1") {
            var req = URLRequest(url: url)
            req.timeoutInterval = 6
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
               let decoded = try? JSONDecoder().decode([HFAPIModel].self, from: data), !decoded.isEmpty {
                return decoded.map { m in
                    HFHubModelInfo(
                        id: m.id,
                        author: m.author,
                        tags: m.tags ?? [],
                        downloads: m.downloads ?? 0,
                        likes: m.likes ?? 0,
                        estimatedGB: estimateGB(fromName: m.id),
                        defaultQuant: "Q4_K_M",
                        summary: (m.tags ?? []).prefix(4).joined(separator: " · ")
                    )
                }
            }
        }
        return curated.filter {
            $0.id.localizedCaseInsensitiveContains(q) || $0.summary.localizedCaseInsensitiveContains(q)
        }
    }

    private struct HFAPIModel: Decodable {
        var id: String
        var author: String?
        var tags: [String]?
        var downloads: Int?
        var likes: Int?
    }

    public static func estimateGB(fromName name: String) -> Double {
        let l = name.lowercased()
        if l.contains("120b") { return 65 }
        if l.contains("70b") || l.contains("72b") { return 42 }
        if l.contains("35b") || l.contains("32b") || l.contains("30b") { return 20 }
        if l.contains("27b") || l.contains("26b") || l.contains("24b") || l.contains("20b") { return 15 }
        if l.contains("14b") || l.contains("13b") { return 9 }
        if l.contains("7b") || l.contains("8b") || l.contains("9b") { return 5.5 }
        if l.contains("4b") || l.contains("3b") { return 2.8 }
        return 8.0
    }

    public static let defaultHFHighlights: [HFHubModelInfo] = [
        HFHubModelInfo(id: "mlx-community/Qwen3-30B-A3B-Instruct-2507-4bit", tags: ["mlx", "coding", "apple-silicon"], downloads: 145000, likes: 420, estimatedGB: 17, defaultQuant: "4bit", summary: "Apple Silicon MLX 30B-A3B MoE coder"),
        HFHubModelInfo(id: "Qwen/Qwen3-Coder-30B-A3B-Instruct", tags: ["coding", "qwen3"], downloads: 220000, likes: 890, estimatedGB: 19, defaultQuant: "Q4_K_M", summary: "Flagship Qwen3 MoE coding model"),
        HFHubModelInfo(id: "Qwen/Qwen2.5-VL-72B-Instruct", tags: ["vision", "multimodal"], downloads: 98000, likes: 510, estimatedGB: 44, defaultQuant: "Q4_K_M", summary: "High-res vision-language model for DGX Spark")
    ]
}

// MARK: - Unsloth Integration

public struct UnslothTrainingJobSpec: Codable, Sendable, Equatable {
    public var baseModel: String
    public var datasetPathOrHFID: String
    public var targetHostID: String
    public var loraRank: Int
    public var loraAlpha: Int
    public var maxSeqLength: Int
    public var maxSteps: Int
    public var learningRate: Double
    public var use4BitQLoRA: Bool
    public var exportQuantMethod: String
    public var registerInOllamaModelName: String
    public var pushToHFRepo: String

    public init(
        baseModel: String = "unsloth/Qwen3-8B",
        datasetPathOrHFID: String = "yahma/alpaca-cleaned",
        targetHostID: String = "dgx",
        loraRank: Int = 16,
        loraAlpha: Int = 16,
        maxSeqLength: Int = 4096,
        maxSteps: Int = 100,
        learningRate: Double = 2e-4,
        use4BitQLoRA: Bool = true,
        exportQuantMethod: String = "q4_k_m",
        registerInOllamaModelName: String = "fleet-unsloth-custom",
        pushToHFRepo: String = ""
    ) {
        self.baseModel = baseModel
        self.datasetPathOrHFID = datasetPathOrHFID
        self.targetHostID = targetHostID
        self.loraRank = loraRank
        self.loraAlpha = loraAlpha
        self.maxSeqLength = maxSeqLength
        self.maxSteps = maxSteps
        self.learningRate = learningRate
        self.use4BitQLoRA = use4BitQLoRA
        self.exportQuantMethod = exportQuantMethod
        self.registerInOllamaModelName = registerInOllamaModelName
        self.pushToHFRepo = pushToHFRepo
    }
}

public enum UnslothIntegrationEngine {
    public static let dynamicQuants = ["UD-Q4_K_XL", "Q4_K_M", "Q5_K_M", "Q8_0"]

    public static let curatedCatalog: [HFHubModelInfo] = [
        HFHubModelInfo(id: "unsloth/Qwen3-Coder-30B-A3B-Instruct-GGUF", tags: ["unsloth", "dynamic-2.0", "gguf", "coding"], downloads: 310000, likes: 1200, estimatedGB: 19, defaultQuant: "UD-Q4_K_XL", summary: "Unsloth Dynamic 2.0 GGUF · MoE Coder (DGX / Jetson / RTX)"),
        HFHubModelInfo(id: "unsloth/Qwen3.6-35B-A3B-GGUF", tags: ["unsloth", "dynamic-2.0", "gguf", "reasoning"], downloads: 280000, likes: 980, estimatedGB: 21, defaultQuant: "UD-Q4_K_XL", summary: "Unsloth Dynamic 2.0 GGUF · Long-Context & Reasoning"),
        HFHubModelInfo(id: "unsloth/gpt-oss-120b-GGUF", tags: ["unsloth", "dynamic-2.0", "gguf"], downloads: 190000, likes: 840, estimatedGB: 65, defaultQuant: "UD-Q4_K_XL", summary: "Unsloth Dynamic 2.0 GGUF · 120B Frontier Local (DGX / Jetson 128GB)"),
        HFHubModelInfo(id: "unsloth/gpt-oss-20b-GGUF", tags: ["unsloth", "dynamic-2.0", "gguf"], downloads: 165000, likes: 620, estimatedGB: 13, defaultQuant: "Q4_K_M", summary: "Unsloth Dynamic 2.0 GGUF · Fast 20B (RTX / Studio / Jetson)"),
        HFHubModelInfo(id: "unsloth/Llama-3.3-70B-Instruct-GGUF", tags: ["unsloth", "gguf"], downloads: 420000, likes: 1540, estimatedGB: 42, defaultQuant: "Q4_K_M", summary: "Unsloth 70B Instruct GGUF (DGX / Jetson / GB10)"),
        HFHubModelInfo(id: "unsloth/DeepSeek-R1-Distill-Qwen-32B-GGUF", tags: ["unsloth", "reasoning", "gguf"], downloads: 390000, likes: 1310, estimatedGB: 20, defaultQuant: "Q4_K_M", summary: "Unsloth DeepSeek-R1 32B Reasoning GGUF"),
        HFHubModelInfo(id: "unsloth/Qwen3-8B-GGUF", tags: ["unsloth", "dynamic-2.0", "gguf"], downloads: 510000, likes: 1100, estimatedGB: 5.5, defaultQuant: "UD-Q4_K_XL", summary: "Unsloth Dynamic 2.0 8B · Fits MacBook Pro 16GB & Legion")
    ]

    public static func generateTrainingScript(_ spec: UnslothTrainingJobSpec) -> String {
        let pushLine = spec.pushToHFRepo.isEmpty
            ? "# Set pushToHFRepo to upload to Hugging Face Hub"
            : "model.push_to_hub_gguf(\"\(spec.pushToHFRepo)\", tokenizer, quantization_method=\"\(spec.exportQuantMethod)\")"
        let ollamaName = spec.registerInOllamaModelName.isEmpty ? "fleet-unsloth-custom" : spec.registerInOllamaModelName

        return """
        #!/usr/bin/env python3
        \"\"\"Generated by Fleet Unsloth Integration Studio
        Target Host: \(spec.targetHostID)
        Base Model:  \(spec.baseModel)
        Dataset:     \(spec.datasetPathOrHFID)
        \"\"\"
        import subprocess
        from datasets import load_dataset
        from unsloth import FastLanguageModel
        from trl import SFTTrainer
        from transformers import TrainingArguments

        model, tokenizer = FastLanguageModel.from_pretrained(
            model_name="\(spec.baseModel)",
            max_seq_length=\(spec.maxSeqLength),
            dtype=None,
            load_in_4bit=\(spec.use4BitQLoRA ? "True" : "False"),
        )

        model = FastLanguageModel.get_peft_model(
            model,
            r=\(spec.loraRank),
            target_modules=["q_proj", "k_proj", "v_proj", "o_proj", "gate_proj", "up_proj", "down_proj"],
            lora_alpha=\(spec.loraAlpha),
            lora_dropout=0,
            bias="none",
            use_gradient_checkpointing="unsloth",
        )

        dataset = load_dataset("\(spec.datasetPathOrHFID)", split="train")

        trainer = SFTTrainer(
            model=model,
            tokenizer=tokenizer,
            train_dataset=dataset,
            max_seq_length=\(spec.maxSeqLength),
            args=TrainingArguments(
                per_device_train_batch_size=2,
                gradient_accumulation_steps=4,
                max_steps=\(spec.maxSteps),
                learning_rate=\(spec.learningRate),
                fp16=False,
                bf16=True,
                logging_steps=10,
                output_dir="outputs_unsloth",
            ),
        )
        trainer.train()

        # Export directly to GGUF for Ollama / LM Studio / llama.cpp
        model.save_pretrained_gguf("outputs_gguf", tokenizer, quantization_method="\(spec.exportQuantMethod)")
        \(pushLine)

        with open("outputs_gguf/Modelfile", "w") as f:
            f.write("FROM ./unsloth.\(spec.exportQuantMethod.uppercased()).gguf\\n")

        subprocess.run(["ollama", "create", "\(ollamaName)", "-f", "outputs_gguf/Modelfile"], check=False)
        print("Unsloth training, GGUF export, and Ollama registration complete: \(ollamaName)")
        """
    }

    public static func exportScriptToProject(_ spec: UnslothTrainingJobSpec, projectPath: String) throws -> String {
        let scriptsDir = URL(fileURLWithPath: projectPath).appendingPathComponent("scripts", isDirectory: true)
        try FileManager.default.createDirectory(at: scriptsDir, withIntermediateDirectories: true)
        let slug = spec.registerInOllamaModelName.isEmpty ? "custom" : spec.registerInOllamaModelName
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        let fileURL = scriptsDir.appendingPathComponent("unsloth_finetune_\(slug).py")
        try generateTrainingScript(spec).write(to: fileURL, atomically: true, encoding: .utf8)
        return fileURL.path
    }
}
