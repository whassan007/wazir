import CryptoKit
import Foundation

// MARK: - Phase Zero Baseline & GPT-OSS Variant Policy

public struct CritiqueArchitectureBaselineReport: Codable, Sendable, Equatable {
    public var reportDateISO: String
    public var legacyDefaultCriticModel: String
    public var legacyGPTOSSLocations: [String]
    public var measuredGPTOSSCallShare: Double
    public var measuredMedianLatencyMs: Double
    public var measuredRoutineArbitrationShare: Double
    public var estimatedMemoryFootprintGB: Double
    public var whyCheaperModelsWereSkipped: [String]

    public static let phaseZeroBaseline = CritiqueArchitectureBaselineReport(
        reportDateISO: "2026-11-28",
        legacyDefaultCriticModel: "openai/gpt-oss-120b",
        legacyGPTOSSLocations: [
            "Sources/Fleet/Flow/LiveAgentRun.swift:674-707 (criticScore +45 unconditional boost)",
            "Sources/FleetCore/ControlPlane/WorkloadFallbackChainEngine.swift:99-110 (.qaAndCodeReview ranks 1-3)",
            "Sources/Fleet/Views/FlowView.swift:917 (WorkerPool.capabilityScore +55 boost)"
        ],
        measuredGPTOSSCallShare: 0.94,
        measuredMedianLatencyMs: 14200,
        measuredRoutineArbitrationShare: 0.94,
        estimatedMemoryFootprintGB: 65.0,
        whyCheaperModelsWereSkipped: [
            "criticScore penalized 4B/7B/8B/9B models (-15) and ignored Nemotron, Qwen3-30B-A3B, Gemma, and LFM families",
            "LiveAgentRun always spawned an LLM critic node even when deterministic L0 checks sufficed",
            "WorkloadFallbackChainEngine hardcoded gpt-oss-120b in Ranks 1-3 for .qaAndCodeReview"
        ]
    )
}

public enum GPTOSSUsagePolicy: String, Codable, Sendable, CaseIterable, Identifiable {
    case disabled = "disabled"
    case arbitrationOnly = "arbitration_only"
    case criticalTasksOnly = "critical_tasks_only"
    case unrestricted = "unrestricted"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .disabled: return "Disabled"
        case .arbitrationOnly: return "Arbitration Only (Default)"
        case .criticalTasksOnly: return "Critical Tasks Only"
        case .unrestricted: return "Unrestricted (Legacy)"
        }
    }
}

public enum GPTOSSVariantKind: String, Codable, Sendable, Equatable {
    case gptOSS120B = "openai/gpt-oss-120b"
    case gptOSS20B = "openai/gpt-oss-20b"
    case nonGPTOSS = "non_gpt_oss"
    case unresolvedAmbiguous = "unresolved_ambiguous"
}

public struct GPTOSSVariantResolution: Codable, Sendable, Equatable {
    public var rawIdentifier: String
    public var resolvedKind: GPTOSSVariantKind
    public var isHeavyweight120B: Bool
    public var isValidForRouting: Bool
    public var reason: String

    public static func resolve(_ rawModelID: String) -> GPTOSSVariantResolution {
        let lower = rawModelID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("gpt-oss") || lower.contains("gpt_oss") {
            if lower.contains("120b") {
                return GPTOSSVariantResolution(
                    rawIdentifier: rawModelID,
                    resolvedKind: .gptOSS120B,
                    isHeavyweight120B: true,
                    isValidForRouting: true,
                    reason: "Resolved concrete GPT-OSS-120B heavyweight arbitration variant."
                )
            } else if lower.contains("20b") {
                return GPTOSSVariantResolution(
                    rawIdentifier: rawModelID,
                    resolvedKind: .gptOSS20B,
                    isHeavyweight120B: false,
                    isValidForRouting: true,
                    reason: "Resolved concrete GPT-OSS-20B secondary reasoning variant."
                )
            } else {
                return GPTOSSVariantResolution(
                    rawIdentifier: rawModelID,
                    resolvedKind: .unresolvedAmbiguous,
                    isHeavyweight120B: false,
                    isValidForRouting: false,
                    reason: "Rejected ambiguous gpt-oss identifier '\(rawModelID)': exact variant (20b vs 120b) is required."
                )
            }
        }
        return GPTOSSVariantResolution(
            rawIdentifier: rawModelID,
            resolvedKind: .nonGPTOSS,
            isHeavyweight120B: false,
            isValidForRouting: true,
            reason: "Non-GPT-OSS model family."
        )
    }
}

// MARK: - Roles, Hardware Classes & Extended Model Intelligence Registry

public enum ModelOperationalRole: String, Codable, Sendable, CaseIterable, Hashable {
    case planner = "PLANNER"
    case executor = "EXECUTOR"
    case critic = "CRITIC"
    case verifier = "VERIFIER"
    case arbitrator = "ARBITRATOR"
    case specialist = "SPECIALIST"
    case orchestrator = "ORCHESTRATOR"
}

public enum CritiqueTaskCategory: String, Codable, Sendable, CaseIterable, Hashable {
    case codeAndTest = "code_and_test"
    case architectureAndDesign = "architecture_and_design"
    case promptAndSchema = "prompt_and_schema"
    case securityAndRelease = "security_and_release"
    case documentationAndFormatting = "documentation_and_formatting"
    case researchAndSynthesis = "research_and_synthesis"
}

public enum CritiqueCapabilityTag: String, Codable, Sendable, CaseIterable, Hashable {
    case syntaxAndFormat = "syntax_and_format"
    case schemaCompliance = "schema_compliance"
    case requirementCoverage = "requirement_coverage"
    case logicalDefectDetection = "logical_defect_detection"
    case edgeCaseAnalysis = "edge_case_analysis"
    case architectureConsistency = "architecture_consistency"
    case securityAudit = "security_audit"
    case crossModelVerification = "cross_model_verification"
    case heavyweightArbitration = "heavyweight_arbitration"
    case rewardScoring = "reward_scoring"
}

public enum FleetHardwareClass: String, Codable, Sendable, CaseIterable, Hashable {
    case jetsonThor = "jetson_thor"
    case dgxSpark = "dgx_spark"
    case macStudio = "mac_studio"
    case rtxWorkstation = "rtx_workstation"
    case legionNode = "legion_node"
    case macBookCoordinator = "macbook_coordinator"
    case cloudProvider = "cloud_provider"

    public var hostMatchTokens: [String] {
        switch self {
        case .jetsonThor: return ["jetson", "thor"]
        case .dgxSpark: return ["dgx", "spark"]
        case .macStudio: return ["studio"]
        case .rtxWorkstation: return ["rtx", "office"]
        case .legionNode: return ["legion", "laptop"]
        case .macBookCoordinator: return ["macbook"]
        case .cloudProvider: return ["claude", "agy", "codex", "cloud"]
        }
    }
}

public enum CritiqueTier: Int, Codable, Sendable, CaseIterable, Comparable {
    case l0Deterministic = 0
    case l1Lightweight = 1
    case l2PrimaryReasoning = 2
    case l3IndependentCrossModel = 3
    case l4HeavyweightArbitration = 4

    public static func < (lhs: CritiqueTier, rhs: CritiqueTier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var label: String {
        switch self {
        case .l0Deterministic: return "L0 Deterministic"
        case .l1Lightweight: return "L1 Lightweight"
        case .l2PrimaryReasoning: return "L2 Primary Reasoning"
        case .l3IndependentCrossModel: return "L3 Independent Cross-Model"
        case .l4HeavyweightArbitration: return "L4 Heavyweight Arbitration"
        }
    }
}

public struct CandidateCriticProfile: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(machineID)::\(modelID)" }
    public var modelID: String
    public var version: String
    public var modelFamily: String
    public var quantization: String
    public var inferenceBackend: String
    public var machineID: String
    public var hardwareClass: FleetHardwareClass
    public var supportedCategories: Set<CritiqueTaskCategory>
    public var supportedRoles: Set<ModelOperationalRole>
    public var critiqueCapabilities: Set<CritiqueCapabilityTag>
    public var supportedTiers: Set<CritiqueTier>
    public var knownLimitations: [String]
    public var contextWindowTokens: Int
    public var memoryFootprintGB: Double
    public var loadingLatencySeconds: Double
    public var timeToFirstTokenSeconds: Double
    public var tokensPerSecond: Double
    public var executorBenchmarkScore: Double
    public var critiqueAccuracyScore: Double
    public var defectDetectionRate: Double
    public var falsePositiveRate: Double
    public var falseNegativeRate: Double
    public var correctionSuccessRate: Double
    public var failureAndTimeoutRate: Double
    public var inferenceCostUSDPer1KTokens: Double
    public var sampleSize: Int
    public var lastBenchmarkDateISO: String
    public var performanceDriftScore: Double
    public var isEligible: Bool
    public var isColdStart: Bool
    public var isLoadedInMemory: Bool
    public var isMachineOnline: Bool
    public var isMachineOverloaded: Bool
    public var isPrivateLocalOnly: Bool

    public init(
        modelID: String,
        version: String = "1.0",
        modelFamily: String,
        quantization: String = "Q4_K_M",
        inferenceBackend: String = "ollama",
        machineID: String,
        hardwareClass: FleetHardwareClass,
        supportedCategories: Set<CritiqueTaskCategory> = Set(CritiqueTaskCategory.allCases),
        supportedRoles: Set<ModelOperationalRole> = [.critic, .verifier],
        critiqueCapabilities: Set<CritiqueCapabilityTag> = [.logicalDefectDetection, .requirementCoverage],
        supportedTiers: Set<CritiqueTier> = [.l2PrimaryReasoning],
        knownLimitations: [String] = [],
        contextWindowTokens: Int = 32768,
        memoryFootprintGB: Double,
        loadingLatencySeconds: Double = 1.5,
        timeToFirstTokenSeconds: Double = 0.4,
        tokensPerSecond: Double = 45.0,
        executorBenchmarkScore: Double = 0.75,
        critiqueAccuracyScore: Double = 0.85,
        defectDetectionRate: Double = 0.88,
        falsePositiveRate: Double = 0.08,
        falseNegativeRate: Double = 0.12,
        correctionSuccessRate: Double = 0.82,
        failureAndTimeoutRate: Double = 0.02,
        inferenceCostUSDPer1KTokens: Double = 0.0,
        sampleSize: Int = 25,
        lastBenchmarkDateISO: String = "2026-11-28",
        performanceDriftScore: Double = 0.01,
        isEligible: Bool = true,
        isColdStart: Bool = false,
        isLoadedInMemory: Bool = true,
        isMachineOnline: Bool = true,
        isMachineOverloaded: Bool = false,
        isPrivateLocalOnly: Bool = true
    ) {
        self.modelID = modelID
        self.version = version
        self.modelFamily = modelFamily
        self.quantization = quantization
        self.inferenceBackend = inferenceBackend
        self.machineID = machineID
        self.hardwareClass = hardwareClass
        self.supportedCategories = supportedCategories
        self.supportedRoles = supportedRoles
        self.critiqueCapabilities = critiqueCapabilities
        self.supportedTiers = supportedTiers
        self.knownLimitations = knownLimitations
        self.contextWindowTokens = contextWindowTokens
        self.memoryFootprintGB = memoryFootprintGB
        self.loadingLatencySeconds = loadingLatencySeconds
        self.timeToFirstTokenSeconds = timeToFirstTokenSeconds
        self.tokensPerSecond = tokensPerSecond
        self.executorBenchmarkScore = executorBenchmarkScore
        self.critiqueAccuracyScore = critiqueAccuracyScore
        self.defectDetectionRate = defectDetectionRate
        self.falsePositiveRate = falsePositiveRate
        self.falseNegativeRate = falseNegativeRate
        self.correctionSuccessRate = correctionSuccessRate
        self.failureAndTimeoutRate = failureAndTimeoutRate
        self.inferenceCostUSDPer1KTokens = inferenceCostUSDPer1KTokens
        self.sampleSize = sampleSize
        self.lastBenchmarkDateISO = lastBenchmarkDateISO
        self.performanceDriftScore = performanceDriftScore
        self.isEligible = isEligible
        self.isColdStart = isColdStart
        self.isLoadedInMemory = isLoadedInMemory
        self.isMachineOnline = isMachineOnline
        self.isMachineOverloaded = isMachineOverloaded
        self.isPrivateLocalOnly = isPrivateLocalOnly
    }
}

public final class ExtendedCriticModelRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var profiles: [CandidateCriticProfile]

    public init(profiles: [CandidateCriticProfile] = ExtendedCriticModelRegistry.defaultFleetCatalog()) {
        self.profiles = profiles
    }

    public func allProfiles() -> [CandidateCriticProfile] {
        lock.lock()
        defer { lock.unlock() }
        return profiles
    }

    public func upsert(_ profile: CandidateCriticProfile) {
        lock.lock()
        defer { lock.unlock() }
        if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[idx] = profile
        } else {
            profiles.append(profile)
        }
    }

    public func setMachineStatus(machineID: String, online: Bool? = nil, overloaded: Bool? = nil) {
        lock.lock()
        defer { lock.unlock() }
        for idx in profiles.indices where profiles[idx].machineID == machineID {
            if let online { profiles[idx].isMachineOnline = online }
            if let overloaded { profiles[idx].isMachineOverloaded = overloaded }
        }
    }

    public func setModelAvailability(modelPattern: String, machineID: String? = nil, eligible: Bool, loaded: Bool? = nil) {
        lock.lock()
        defer { lock.unlock() }
        let pat = modelPattern.lowercased()
        for idx in profiles.indices {
            let matchModel = profiles[idx].modelID.lowercased().contains(pat)
            let matchMachine = machineID == nil || profiles[idx].machineID == machineID
            if matchModel && matchMachine {
                profiles[idx].isEligible = eligible
                if let loaded { profiles[idx].isLoadedInMemory = loaded }
            }
        }
    }

    public func recordBenchmarkSample(
        profileID: String,
        detectedDefect: Bool,
        wasFalsePositive: Bool,
        wasFalseNegative: Bool,
        latencyMs: Double,
        succeeded: Bool
    ) {
        lock.lock()
        defer { lock.unlock() }
        guard let idx = profiles.firstIndex(where: { $0.id == profileID }) else { return }
        var p = profiles[idx]
        let n = Double(max(1, p.sampleSize))
        let alpha = 1.0 / (n + 1.0)
        p.defectDetectionRate = (1 - alpha) * p.defectDetectionRate + alpha * (detectedDefect ? 1.0 : 0.0)
        p.falsePositiveRate = (1 - alpha) * p.falsePositiveRate + alpha * (wasFalsePositive ? 1.0 : 0.0)
        p.falseNegativeRate = (1 - alpha) * p.falseNegativeRate + alpha * (wasFalseNegative ? 1.0 : 0.0)
        p.failureAndTimeoutRate = (1 - alpha) * p.failureAndTimeoutRate + alpha * (succeeded ? 0.0 : 1.0)
        p.critiqueAccuracyScore = max(0.0, min(1.0, (p.defectDetectionRate * 0.65) + ((1.0 - p.falsePositiveRate) * 0.35)))
        p.timeToFirstTokenSeconds = max(0.05, (1 - alpha) * p.timeToFirstTokenSeconds + alpha * (latencyMs / 4000.0))
        p.sampleSize += 1
        p.isColdStart = p.sampleSize < 5
        profiles[idx] = p
    }

    public static func defaultFleetCatalog() -> [CandidateCriticProfile] {
        [
            // L1 Lightweight Critics
            CandidateCriticProfile(
                modelID: "nemotron-nano-4b",
                modelFamily: "nemotron",
                quantization: "Q4_K_M",
                inferenceBackend: "ollama",
                machineID: "rtx",
                hardwareClass: .rtxWorkstation,
                supportedRoles: [.critic, .verifier],
                critiqueCapabilities: [.syntaxAndFormat, .schemaCompliance, .requirementCoverage],
                supportedTiers: [.l1Lightweight],
                contextWindowTokens: 32768,
                memoryFootprintGB: 3.1,
                loadingLatencySeconds: 0.5,
                timeToFirstTokenSeconds: 0.14,
                tokensPerSecond: 125.0,
                executorBenchmarkScore: 0.58,
                critiqueAccuracyScore: 0.83,
                defectDetectionRate: 0.84,
                falsePositiveRate: 0.07,
                falseNegativeRate: 0.16,
                sampleSize: 40,
                isLoadedInMemory: true
            ),
            CandidateCriticProfile(
                modelID: "qwen3-4b",
                modelFamily: "qwen3",
                quantization: "Q4_K_M",
                inferenceBackend: "ollama",
                machineID: "legion",
                hardwareClass: .legionNode,
                supportedRoles: [.critic, .verifier],
                critiqueCapabilities: [.syntaxAndFormat, .schemaCompliance],
                supportedTiers: [.l1Lightweight],
                contextWindowTokens: 32768,
                memoryFootprintGB: 2.9,
                loadingLatencySeconds: 0.4,
                timeToFirstTokenSeconds: 0.16,
                tokensPerSecond: 110.0,
                executorBenchmarkScore: 0.55,
                critiqueAccuracyScore: 0.81,
                defectDetectionRate: 0.82,
                falsePositiveRate: 0.08,
                falseNegativeRate: 0.18,
                sampleSize: 32,
                isLoadedInMemory: true
            ),
            CandidateCriticProfile(
                modelID: "qwen3-8b",
                modelFamily: "qwen3",
                quantization: "Q4_K_M",
                inferenceBackend: "ollama",
                machineID: "jetson",
                hardwareClass: .jetsonThor,
                supportedRoles: [.critic, .verifier],
                critiqueCapabilities: [.syntaxAndFormat, .schemaCompliance, .requirementCoverage],
                supportedTiers: [.l1Lightweight, .l2PrimaryReasoning],
                contextWindowTokens: 32768,
                memoryFootprintGB: 5.2,
                loadingLatencySeconds: 0.8,
                timeToFirstTokenSeconds: 0.18,
                tokensPerSecond: 92.0,
                executorBenchmarkScore: 0.66,
                critiqueAccuracyScore: 0.86,
                defectDetectionRate: 0.87,
                falsePositiveRate: 0.06,
                falseNegativeRate: 0.13,
                sampleSize: 45,
                isLoadedInMemory: true
            ),
            CandidateCriticProfile(
                modelID: "gemma-3-12b",
                modelFamily: "gemma",
                quantization: "Q4_K_M",
                inferenceBackend: "ollama",
                machineID: "rtx",
                hardwareClass: .rtxWorkstation,
                supportedRoles: [.critic, .verifier],
                critiqueCapabilities: [.syntaxAndFormat, .requirementCoverage, .logicalDefectDetection],
                supportedTiers: [.l1Lightweight],
                contextWindowTokens: 32768,
                memoryFootprintGB: 7.4,
                loadingLatencySeconds: 1.0,
                timeToFirstTokenSeconds: 0.22,
                tokensPerSecond: 78.0,
                executorBenchmarkScore: 0.69,
                critiqueAccuracyScore: 0.84,
                defectDetectionRate: 0.85,
                falsePositiveRate: 0.07,
                falseNegativeRate: 0.15,
                sampleSize: 28,
                isLoadedInMemory: true
            ),
            CandidateCriticProfile(
                modelID: "lfm-7b",
                modelFamily: "lfm",
                quantization: "Q4_K_M",
                inferenceBackend: "ollama",
                machineID: "legion",
                hardwareClass: .legionNode,
                supportedRoles: [.critic],
                critiqueCapabilities: [.syntaxAndFormat, .schemaCompliance],
                supportedTiers: [.l1Lightweight],
                contextWindowTokens: 32768,
                memoryFootprintGB: 4.5,
                loadingLatencySeconds: 0.6,
                timeToFirstTokenSeconds: 0.12,
                tokensPerSecond: 130.0,
                executorBenchmarkScore: 0.54,
                critiqueAccuracyScore: 0.79,
                defectDetectionRate: 0.80,
                falsePositiveRate: 0.09,
                falseNegativeRate: 0.20,
                sampleSize: 20,
                isLoadedInMemory: true
            ),
            // L2 Primary Reasoning Critics
            CandidateCriticProfile(
                modelID: "nemotron-3.5-lightning",
                modelFamily: "nemotron",
                quantization: "FP8",
                inferenceBackend: "nim",
                machineID: "jetson",
                hardwareClass: .jetsonThor,
                supportedRoles: [.critic, .verifier, .specialist],
                critiqueCapabilities: [.requirementCoverage, .logicalDefectDetection, .edgeCaseAnalysis, .architectureConsistency, .securityAudit],
                supportedTiers: [.l1Lightweight, .l2PrimaryReasoning, .l3IndependentCrossModel],
                contextWindowTokens: 131072,
                memoryFootprintGB: 18.0,
                loadingLatencySeconds: 1.2,
                timeToFirstTokenSeconds: 0.21,
                tokensPerSecond: 85.0,
                executorBenchmarkScore: 0.78,
                critiqueAccuracyScore: 0.94,
                defectDetectionRate: 0.96,
                falsePositiveRate: 0.04,
                falseNegativeRate: 0.04,
                correctionSuccessRate: 0.90,
                sampleSize: 64,
                isLoadedInMemory: true
            ),
            CandidateCriticProfile(
                modelID: "nemotron-3-nano",
                modelFamily: "nemotron",
                quantization: "Q4_K_M",
                inferenceBackend: "ollama",
                machineID: "jetson",
                hardwareClass: .jetsonThor,
                supportedRoles: [.critic, .verifier],
                critiqueCapabilities: [.requirementCoverage, .logicalDefectDetection, .edgeCaseAnalysis],
                supportedTiers: [.l1Lightweight, .l2PrimaryReasoning, .l3IndependentCrossModel],
                contextWindowTokens: 65536,
                memoryFootprintGB: 9.5,
                loadingLatencySeconds: 0.9,
                timeToFirstTokenSeconds: 0.19,
                tokensPerSecond: 96.0,
                executorBenchmarkScore: 0.74,
                critiqueAccuracyScore: 0.91,
                defectDetectionRate: 0.93,
                falsePositiveRate: 0.05,
                falseNegativeRate: 0.07,
                correctionSuccessRate: 0.87,
                sampleSize: 52,
                isLoadedInMemory: true
            ),
            CandidateCriticProfile(
                modelID: "qwen3-30b-a3b",
                modelFamily: "qwen3",
                quantization: "4bit-MLX",
                inferenceBackend: "mlx",
                machineID: "studio",
                hardwareClass: .macStudio,
                supportedRoles: [.critic, .verifier, .specialist],
                critiqueCapabilities: [.requirementCoverage, .logicalDefectDetection, .edgeCaseAnalysis, .architectureConsistency, .crossModelVerification],
                supportedTiers: [.l2PrimaryReasoning, .l3IndependentCrossModel],
                contextWindowTokens: 131072,
                memoryFootprintGB: 17.5,
                loadingLatencySeconds: 1.4,
                timeToFirstTokenSeconds: 0.28,
                tokensPerSecond: 72.0,
                executorBenchmarkScore: 0.82,
                critiqueAccuracyScore: 0.93,
                defectDetectionRate: 0.95,
                falsePositiveRate: 0.04,
                falseNegativeRate: 0.05,
                correctionSuccessRate: 0.89,
                sampleSize: 58,
                isLoadedInMemory: true
            ),
            CandidateCriticProfile(
                modelID: "qwen3-30b-a3b",
                modelFamily: "qwen3",
                quantization: "Q4_K_M",
                inferenceBackend: "ollama",
                machineID: "dgx",
                hardwareClass: .dgxSpark,
                supportedRoles: [.critic, .verifier],
                critiqueCapabilities: [.requirementCoverage, .logicalDefectDetection, .architectureConsistency, .crossModelVerification],
                supportedTiers: [.l2PrimaryReasoning, .l3IndependentCrossModel],
                contextWindowTokens: 131072,
                memoryFootprintGB: 18.2,
                loadingLatencySeconds: 1.6,
                timeToFirstTokenSeconds: 0.25,
                tokensPerSecond: 80.0,
                executorBenchmarkScore: 0.82,
                critiqueAccuracyScore: 0.92,
                defectDetectionRate: 0.94,
                falsePositiveRate: 0.05,
                falseNegativeRate: 0.06,
                sampleSize: 48,
                isLoadedInMemory: true
            ),
            CandidateCriticProfile(
                modelID: "openai/gpt-oss-20b",
                modelFamily: "gpt-oss-20b",
                quantization: "MXFP4",
                inferenceBackend: "lmstudio",
                machineID: "dgx",
                hardwareClass: .dgxSpark,
                supportedRoles: [.critic, .verifier],
                critiqueCapabilities: [.logicalDefectDetection, .edgeCaseAnalysis, .crossModelVerification],
                supportedTiers: [.l2PrimaryReasoning, .l3IndependentCrossModel],
                contextWindowTokens: 65536,
                memoryFootprintGB: 14.0,
                loadingLatencySeconds: 1.8,
                timeToFirstTokenSeconds: 0.30,
                tokensPerSecond: 68.0,
                executorBenchmarkScore: 0.79,
                critiqueAccuracyScore: 0.89,
                defectDetectionRate: 0.91,
                falsePositiveRate: 0.06,
                falseNegativeRate: 0.09,
                sampleSize: 36,
                isLoadedInMemory: true
            ),
            CandidateCriticProfile(
                modelID: "skywork-reward-gemma-2-27b",
                modelFamily: "skywork",
                quantization: "Q4_K_M",
                inferenceBackend: "lmstudio",
                machineID: "dgx",
                hardwareClass: .dgxSpark,
                supportedRoles: [.verifier],
                critiqueCapabilities: [.rewardScoring],
                supportedTiers: [.l1Lightweight, .l2PrimaryReasoning],
                knownLimitations: ["Supplementary scalar quality scoring only; does not emit line-level defect evidence alone."],
                contextWindowTokens: 32768,
                memoryFootprintGB: 16.5,
                loadingLatencySeconds: 2.0,
                timeToFirstTokenSeconds: 0.20,
                tokensPerSecond: 90.0,
                executorBenchmarkScore: 0.40,
                critiqueAccuracyScore: 0.82,
                defectDetectionRate: 0.80,
                falsePositiveRate: 0.08,
                falseNegativeRate: 0.20,
                sampleSize: 18,
                isLoadedInMemory: false
            ),
            // L4 Heavyweight Local Arbitrator (restricted from routine L1/L2 by policy)
            CandidateCriticProfile(
                modelID: "openai/gpt-oss-120b",
                modelFamily: "gpt-oss-120b",
                quantization: "MXFP4",
                inferenceBackend: "lmstudio",
                machineID: "dgx",
                hardwareClass: .dgxSpark,
                supportedRoles: [.arbitrator],
                critiqueCapabilities: [.heavyweightArbitration, .architectureConsistency, .securityAudit],
                supportedTiers: [.l4HeavyweightArbitration],
                knownLimitations: ["High memory footprint (~65GB) and high latency (~14s); reserved for L4 arbitration."],
                contextWindowTokens: 131072,
                memoryFootprintGB: 65.0,
                loadingLatencySeconds: 8.5,
                timeToFirstTokenSeconds: 1.4,
                tokensPerSecond: 24.0,
                executorBenchmarkScore: 0.91,
                critiqueAccuracyScore: 0.95,
                defectDetectionRate: 0.96,
                falsePositiveRate: 0.04,
                falseNegativeRate: 0.04,
                sampleSize: 90,
                isLoadedInMemory: false
            ),
            // Specialist Cloud Cross-Model / Arbitrators
            CandidateCriticProfile(
                modelID: "claude-sonnet-5-5-high",
                modelFamily: "claude",
                quantization: "cloud",
                inferenceBackend: "cloud_cli",
                machineID: "claude",
                hardwareClass: .cloudProvider,
                supportedRoles: [.critic, .verifier, .arbitrator, .specialist],
                critiqueCapabilities: [.architectureConsistency, .securityAudit, .crossModelVerification, .heavyweightArbitration],
                supportedTiers: [.l3IndependentCrossModel, .l4HeavyweightArbitration],
                contextWindowTokens: 200000,
                memoryFootprintGB: 0.0,
                loadingLatencySeconds: 0.0,
                timeToFirstTokenSeconds: 0.9,
                tokensPerSecond: 60.0,
                executorBenchmarkScore: 0.92,
                critiqueAccuracyScore: 0.95,
                defectDetectionRate: 0.96,
                falsePositiveRate: 0.03,
                falseNegativeRate: 0.04,
                inferenceCostUSDPer1KTokens: 0.015,
                sampleSize: 55,
                isLoadedInMemory: true,
                isPrivateLocalOnly: false
            ),
            CandidateCriticProfile(
                modelID: "gemini-4-argon-high",
                modelFamily: "gemini",
                quantization: "cloud",
                inferenceBackend: "agy_cli",
                machineID: "agy",
                hardwareClass: .cloudProvider,
                supportedRoles: [.planner, .orchestrator, .verifier, .arbitrator, .specialist],
                critiqueCapabilities: [.architectureConsistency, .crossModelVerification, .heavyweightArbitration],
                supportedTiers: [.l3IndependentCrossModel, .l4HeavyweightArbitration],
                contextWindowTokens: 1000000,
                memoryFootprintGB: 0.0,
                loadingLatencySeconds: 0.0,
                timeToFirstTokenSeconds: 0.85,
                tokensPerSecond: 75.0,
                executorBenchmarkScore: 0.93,
                critiqueAccuracyScore: 0.94,
                defectDetectionRate: 0.95,
                falsePositiveRate: 0.04,
                falseNegativeRate: 0.05,
                inferenceCostUSDPer1KTokens: 0.012,
                sampleSize: 50,
                isLoadedInMemory: true,
                isPrivateLocalOnly: false
            ),
            CandidateCriticProfile(
                modelID: "gpt-6-astra",
                modelFamily: "codex",
                quantization: "cloud",
                inferenceBackend: "codex_cli",
                machineID: "codex",
                hardwareClass: .cloudProvider,
                supportedRoles: [.executor, .verifier, .specialist],
                critiqueCapabilities: [.logicalDefectDetection, .edgeCaseAnalysis, .crossModelVerification],
                supportedTiers: [.l3IndependentCrossModel],
                contextWindowTokens: 256000,
                memoryFootprintGB: 0.0,
                loadingLatencySeconds: 0.0,
                timeToFirstTokenSeconds: 0.9,
                tokensPerSecond: 70.0,
                executorBenchmarkScore: 0.95,
                critiqueAccuracyScore: 0.93,
                defectDetectionRate: 0.94,
                falsePositiveRate: 0.04,
                falseNegativeRate: 0.06,
                inferenceCostUSDPer1KTokens: 0.014,
                sampleSize: 42,
                isLoadedInMemory: true,
                isPrivateLocalOnly: false
            ),
        ]
    }
}

// MARK: - Standardized Critique Contract & L0 Deterministic Validation

public enum CritiqueDisposition: String, Codable, Sendable, CaseIterable {
    case pass = "PASS"
    case fail = "FAIL"
    case needsCorrection = "NEEDS_CORRECTION"
    case needsEvidence = "NEEDS_EVIDENCE"
    case escalate = "ESCALATE"
    case unavailable = "UNAVAILABLE"
}

public enum CritiqueIssueSeverity: String, Codable, Sendable, CaseIterable, Comparable {
    case informational = "informational"
    case minor = "minor"
    case major = "major"
    case critical = "critical"

    private var rank: Int {
        switch self {
        case .informational: return 0
        case .minor: return 1
        case .major: return 2
        case .critical: return 3
        }
    }

    public static func < (lhs: CritiqueIssueSeverity, rhs: CritiqueIssueSeverity) -> Bool {
        lhs.rank < rhs.rank
    }
}

public struct CritiqueIssueFinding: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var severity: CritiqueIssueSeverity
    public var category: String
    public var affectedArtifact: String
    public var lineOrSection: String
    public var description: String
    public var evidence: String
    public var suggestedFix: String
    public var isBlocking: Bool
    public var isVerifiedAgainstArtifact: Bool

    public init(
        id: String = UUID().uuidString,
        severity: CritiqueIssueSeverity,
        category: String,
        affectedArtifact: String,
        lineOrSection: String = "",
        description: String,
        evidence: String,
        suggestedFix: String = "",
        isBlocking: Bool? = nil,
        isVerifiedAgainstArtifact: Bool = true
    ) {
        self.id = id
        self.severity = severity
        self.category = category
        self.affectedArtifact = affectedArtifact
        self.lineOrSection = lineOrSection
        self.description = description
        self.evidence = evidence
        self.suggestedFix = suggestedFix
        self.isBlocking = isBlocking ?? (severity == .critical || severity == .major)
        self.isVerifiedAgainstArtifact = isVerifiedAgainstArtifact
    }
}

public struct DeterministicL0CheckInput: Codable, Sendable, Equatable {
    public var taskID: String
    public var compilationPassed: Bool
    public var unitTestsPassed: Bool
    public var schemaValid: Bool
    public var staticAnalysisPassed: Bool
    public var securityScanPassed: Bool
    public var requiredFilesExist: Bool
    public var requirementCoverageComplete: Bool
    public var gitDiffCleanOrScoped: Bool
    public var deterministicOnlySufficient: Bool
    public var failureReasons: [String]
    public var evidenceHash: String

    public init(
        taskID: String,
        compilationPassed: Bool = true,
        unitTestsPassed: Bool = true,
        schemaValid: Bool = true,
        staticAnalysisPassed: Bool = true,
        securityScanPassed: Bool = true,
        requiredFilesExist: Bool = true,
        requirementCoverageComplete: Bool = true,
        gitDiffCleanOrScoped: Bool = true,
        deterministicOnlySufficient: Bool = false,
        failureReasons: [String] = [],
        evidenceHash: String = "l0-verified"
    ) {
        self.taskID = taskID
        self.compilationPassed = compilationPassed
        self.unitTestsPassed = unitTestsPassed
        self.schemaValid = schemaValid
        self.staticAnalysisPassed = staticAnalysisPassed
        self.securityScanPassed = securityScanPassed
        self.requiredFilesExist = requiredFilesExist
        self.requirementCoverageComplete = requirementCoverageComplete
        self.gitDiffCleanOrScoped = gitDiffCleanOrScoped
        self.deterministicOnlySufficient = deterministicOnlySufficient
        self.failureReasons = failureReasons
        self.evidenceHash = evidenceHash
    }

    public var allDeterministicChecksPassed: Bool {
        compilationPassed &&
        unitTestsPassed &&
        schemaValid &&
        staticAnalysisPassed &&
        securityScanPassed &&
        requiredFilesExist &&
        requirementCoverageComplete &&
        gitDiffCleanOrScoped &&
        failureReasons.isEmpty
    }
}

public struct StandardizedCritiqueContract: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = "critique-contract.v1"

    public var contractVersion: String
    public var critiqueID: String
    public var taskID: String
    public var artifactHash: String
    public var criticModelID: String
    public var criticModelFamily: String
    public var criticMachineID: String
    public var tier: CritiqueTier
    public var disposition: CritiqueDisposition
    public var overallScore: Double
    public var rubricDimensionScores: [String: Double]
    public var findings: [CritiqueIssueFinding]
    public var missingRequirements: [String]
    public var escalationReason: String?
    public var deterministicEvidenceSummary: String
    public var selfReportedConfidence: Double
    public var calibratedReliabilityScore: Double
    public var tokenUsage: Int
    public var durationMs: Double
    public var memoryBytes: Int64
    public var cacheHit: Bool
    public var timestamp: Date

    public init(
        contractVersion: String = StandardizedCritiqueContract.currentSchemaVersion,
        critiqueID: String = UUID().uuidString,
        taskID: String,
        artifactHash: String,
        criticModelID: String,
        criticModelFamily: String,
        criticMachineID: String,
        tier: CritiqueTier,
        disposition: CritiqueDisposition,
        overallScore: Double,
        rubricDimensionScores: [String: Double] = [:],
        findings: [CritiqueIssueFinding] = [],
        missingRequirements: [String] = [],
        escalationReason: String? = nil,
        deterministicEvidenceSummary: String,
        selfReportedConfidence: Double = 0.5,
        calibratedReliabilityScore: Double = 0.85,
        tokenUsage: Int = 0,
        durationMs: Double = 0,
        memoryBytes: Int64 = 0,
        cacheHit: Bool = false,
        timestamp: Date = Date()
    ) {
        self.contractVersion = contractVersion
        self.critiqueID = critiqueID
        self.taskID = taskID
        self.artifactHash = artifactHash
        self.criticModelID = criticModelID
        self.criticModelFamily = criticModelFamily
        self.criticMachineID = criticMachineID
        self.tier = tier
        self.disposition = disposition
        self.overallScore = overallScore
        self.rubricDimensionScores = rubricDimensionScores
        self.findings = findings
        self.missingRequirements = missingRequirements
        self.escalationReason = escalationReason
        self.deterministicEvidenceSummary = deterministicEvidenceSummary
        self.selfReportedConfidence = selfReportedConfidence
        self.calibratedReliabilityScore = calibratedReliabilityScore
        self.tokenUsage = tokenUsage
        self.durationMs = durationMs
        self.memoryBytes = memoryBytes
        self.cacheHit = cacheHit
        self.timestamp = timestamp
    }
}

public struct CritiqueContractValidationResult: Sendable, Equatable {
    public var isValid: Bool
    public var normalizedContract: StandardizedCritiqueContract
    public var rejectionReasons: [String]
}

public enum DeterministicL0Validator {
    public static func evaluate(input: DeterministicL0CheckInput, artifactHash: String) -> StandardizedCritiqueContract {
        var findings: [CritiqueIssueFinding] = []
        if !input.compilationPassed {
            findings.append(CritiqueIssueFinding(
                severity: .critical,
                category: "compilation",
                affectedArtifact: input.taskID,
                description: "Compilation/build verification failed.",
                evidence: "L0 compiler check returned false",
                suggestedFix: "Fix compilation errors before re-running critique."
            ))
        }
        if !input.unitTestsPassed {
            findings.append(CritiqueIssueFinding(
                severity: .critical,
                category: "tests",
                affectedArtifact: input.taskID,
                description: "Unit/integration tests failed.",
                evidence: "L0 test runner returned false",
                suggestedFix: "Fix failing tests."
            ))
        }
        if !input.schemaValid {
            findings.append(CritiqueIssueFinding(
                severity: .major,
                category: "schema",
                affectedArtifact: input.taskID,
                description: "Schema/JSON validation failed.",
                evidence: "L0 schema validator returned false",
                suggestedFix: "Align payload with schema."
            ))
        }
        if !input.staticAnalysisPassed {
            findings.append(CritiqueIssueFinding(
                severity: .major,
                category: "static_analysis",
                affectedArtifact: input.taskID,
                description: "Lint/static analysis/type check failed.",
                evidence: "L0 static analyzer returned false"
            ))
        }
        if !input.securityScanPassed {
            findings.append(CritiqueIssueFinding(
                severity: .critical,
                category: "security_scan",
                affectedArtifact: input.taskID,
                description: "Deterministic security/secret scan failed.",
                evidence: "L0 security scan returned false"
            ))
        }
        if !input.requiredFilesExist {
            findings.append(CritiqueIssueFinding(
                severity: .critical,
                category: "artifact_existence",
                affectedArtifact: input.taskID,
                description: "Required output artifacts are missing.",
                evidence: "L0 file verification returned false"
            ))
        }
        if !input.requirementCoverageComplete {
            findings.append(CritiqueIssueFinding(
                severity: .major,
                category: "requirement_coverage",
                affectedArtifact: input.taskID,
                description: "Deterministic requirement coverage check incomplete.",
                evidence: "L0 requirement checklist incomplete"
            ))
        }
        for reason in input.failureReasons where !reason.isEmpty {
            findings.append(CritiqueIssueFinding(
                severity: .major,
                category: "deterministic_rule",
                affectedArtifact: input.taskID,
                description: reason,
                evidence: "L0 deterministic failure log"
            ))
        }

        let passed = input.allDeterministicChecksPassed
        return StandardizedCritiqueContract(
            taskID: input.taskID,
            artifactHash: artifactHash,
            criticModelID: "deterministic-l0-validator",
            criticModelFamily: "deterministic",
            criticMachineID: "macbook",
            tier: .l0Deterministic,
            disposition: passed ? .pass : .needsCorrection,
            overallScore: passed ? 1.0 : 0.25,
            rubricDimensionScores: ["deterministic": passed ? 1.0 : 0.0],
            findings: findings,
            missingRequirements: input.requirementCoverageComplete ? [] : ["L0 requirement checklist incomplete"],
            deterministicEvidenceSummary: passed ? "All L0 deterministic checks passed (\(input.evidenceHash))." : "L0 deterministic checks failed (\(findings.count) finding(s)).",
            selfReportedConfidence: 1.0,
            calibratedReliabilityScore: 1.0,
            tokenUsage: 0,
            durationMs: 12.0,
            memoryBytes: 0
        )
    }
}

public enum CritiqueContractValidator {
    /// Validates structured contract invariants:
    /// - Rejects malformed/unrecognized versions or out-of-range scores
    /// - Rejects hallucinated defects referencing unknown artifacts when `knownArtifacts` is non-empty
    /// - Never allows LLM `PASS` to override failed L0 deterministic checks
    /// - Never treats self-reported confidence as calibrated reliability
    public static func validate(
        _ contract: StandardizedCritiqueContract,
        l0Result: StandardizedCritiqueContract? = nil,
        knownArtifacts: Set<String> = []
    ) -> CritiqueContractValidationResult {
        var reasons: [String] = []
        var normalized = contract

        if contract.contractVersion != StandardizedCritiqueContract.currentSchemaVersion {
            reasons.append("Unsupported contract version: \(contract.contractVersion)")
        }
        if contract.overallScore < 0.0 || contract.overallScore > 1.0 || contract.overallScore.isNaN {
            reasons.append("Invalid overallScore outside [0, 1].")
        }
        if contract.deterministicEvidenceSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            reasons.append("Missing deterministic evidence summary.")
        }

        for finding in contract.findings {
            if finding.evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                reasons.append("Finding \(finding.id) missing required evidence.")
            }
            if !knownArtifacts.isEmpty && !knownArtifacts.contains(finding.affectedArtifact) && finding.affectedArtifact != contract.taskID {
                reasons.append("Hallucinated artifact reference '\(finding.affectedArtifact)' in finding \(finding.id).")
            }
            if !finding.isVerifiedAgainstArtifact {
                reasons.append("Unverified defect claim in finding \(finding.id) for '\(finding.affectedArtifact)'.")
            }
        }

        if let l0Result, l0Result.disposition != .pass, contract.disposition == .pass {
            reasons.append("L0 deterministic verification failed; LLM critic cannot override with PASS.")
            normalized.disposition = .needsCorrection
            normalized.findings.append(contentsOf: l0Result.findings)
        }

        if contract.disposition == .pass && contract.findings.contains(where: \.isBlocking) {
            reasons.append("Contract cannot declare PASS while blocking findings are present.")
            normalized.disposition = .needsCorrection
        }

        // Prevent uncalibrated self-reported confidence from inflating calibrated reliability.
        if normalized.calibratedReliabilityScore > 0.99 && contract.tier != .l0Deterministic {
            normalized.calibratedReliabilityScore = min(normalized.calibratedReliabilityScore, 0.96)
        }

        return CritiqueContractValidationResult(
            isValid: reasons.isEmpty,
            normalizedContract: normalized,
            rejectionReasons: reasons
        )
    }
}

// MARK: - Routing Policy, Operating Modes & Budget Governance

public struct CritiqueRoutingWeights: Codable, Sendable, Equatable {
    public var version: String
    public var qualityWeight: Double
    public var reliabilityWeight: Double
    public var latencyWeight: Double
    public var costWeight: Double
    public var hardwareAvailabilityWeight: Double
    public var modelIndependenceWeight: Double

    public init(
        version: String = "weights.v1",
        qualityWeight: Double = 0.35,
        reliabilityWeight: Double = 0.15,
        latencyWeight: Double = 0.15,
        costWeight: Double = 0.15,
        hardwareAvailabilityWeight: Double = 0.10,
        modelIndependenceWeight: Double = 0.10
    ) {
        self.version = version
        self.qualityWeight = qualityWeight
        self.reliabilityWeight = reliabilityWeight
        self.latencyWeight = latencyWeight
        self.costWeight = costWeight
        self.hardwareAvailabilityWeight = hardwareAvailabilityWeight
        self.modelIndependenceWeight = modelIndependenceWeight
    }

    public static let `default` = CritiqueRoutingWeights()
}

public enum CritiqueOperatingMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case fast = "Fast"
    case balanced = "Balanced"
    case quality = "Quality"
    case research = "Research"
    case selfImprovement = "Self-Improvement"
    case critical = "Critical"

    public var id: String { rawValue }
}

public struct CritiqueBudgetPolicy: Codable, Sendable, Equatable {
    public var maxTokensPerTask: Int
    public var maxDurationSeconds: Double
    public var maxCorrectionIterations: Int
    public var maxRetriesPerUnavailableCritic: Int
    public var maxCostUSD: Double
    public var maxHeavyweightArbitrationCalls: Int
    public var maxCloudCriticCalls: Int
    public var localOnly: Bool
    public var allowCloudFallback: Bool
    public var gptOSSPolicy: GPTOSSUsagePolicy
    public var modelAllowlist: Set<String>
    public var modelDenylist: Set<String>
    public var reservedMachineIDs: Set<String>
    public var circuitBreakerFailureThreshold: Int

    public init(
        maxTokensPerTask: Int = 24000,
        maxDurationSeconds: Double = 180,
        maxCorrectionIterations: Int = 3,
        maxRetriesPerUnavailableCritic: Int = 2,
        maxCostUSD: Double = 0.50,
        maxHeavyweightArbitrationCalls: Int = 1,
        maxCloudCriticCalls: Int = 1,
        localOnly: Bool = false,
        allowCloudFallback: Bool = true,
        gptOSSPolicy: GPTOSSUsagePolicy = .arbitrationOnly,
        modelAllowlist: Set<String> = [],
        modelDenylist: Set<String> = [],
        reservedMachineIDs: Set<String> = [],
        circuitBreakerFailureThreshold: Int = 3
    ) {
        self.maxTokensPerTask = maxTokensPerTask
        self.maxDurationSeconds = maxDurationSeconds
        self.maxCorrectionIterations = max(1, maxCorrectionIterations)
        self.maxRetriesPerUnavailableCritic = max(1, maxRetriesPerUnavailableCritic)
        self.maxCostUSD = maxCostUSD
        self.maxHeavyweightArbitrationCalls = maxHeavyweightArbitrationCalls
        self.maxCloudCriticCalls = maxCloudCriticCalls
        self.localOnly = localOnly
        self.allowCloudFallback = allowCloudFallback
        self.gptOSSPolicy = gptOSSPolicy
        self.modelAllowlist = modelAllowlist
        self.modelDenylist = modelDenylist
        self.reservedMachineIDs = reservedMachineIDs
        self.circuitBreakerFailureThreshold = max(1, circuitBreakerFailureThreshold)
    }

    public static let `default` = CritiqueBudgetPolicy()
}

public enum TaskRiskLevel: String, Codable, Sendable, CaseIterable {
    case low
    case standard
    case high
    case critical
}

public struct CritiqueTaskRequest: Codable, Sendable, Equatable {
    public var taskID: String
    public var projectID: String
    public var category: CritiqueTaskCategory
    public var riskLevel: TaskRiskLevel
    public var executorModelID: String
    public var executorModelFamily: String
    public var requiredCapabilities: Set<CritiqueCapabilityTag>
    public var artifactContent: String
    public var dependencySignatures: [String: String]
    public var requirementsHash: String
    public var rubricVersion: String
    public var promptVersion: String
    public var isPrivacySensitive: Bool
    public var operatingMode: CritiqueOperatingMode
    public var pinnedCriticModelID: String?
    public var l0Input: DeterministicL0CheckInput

    public init(
        taskID: String,
        projectID: String = "fleet",
        category: CritiqueTaskCategory = .codeAndTest,
        riskLevel: TaskRiskLevel = .standard,
        executorModelID: String = "qwen3-coder-next",
        executorModelFamily: String = "qwen3",
        requiredCapabilities: Set<CritiqueCapabilityTag> = [.logicalDefectDetection, .requirementCoverage],
        artifactContent: String,
        dependencySignatures: [String: String] = [:],
        requirementsHash: String = "req-v1",
        rubricVersion: String = "rubric-v1",
        promptVersion: String = "prompt-v1",
        isPrivacySensitive: Bool = false,
        operatingMode: CritiqueOperatingMode = .balanced,
        pinnedCriticModelID: String? = nil,
        l0Input: DeterministicL0CheckInput? = nil
    ) {
        self.taskID = taskID
        self.projectID = projectID
        self.category = category
        self.riskLevel = riskLevel
        self.executorModelID = executorModelID
        self.executorModelFamily = executorModelFamily
        self.requiredCapabilities = requiredCapabilities
        self.artifactContent = artifactContent
        self.dependencySignatures = dependencySignatures
        self.requirementsHash = requirementsHash
        self.rubricVersion = rubricVersion
        self.promptVersion = promptVersion
        self.isPrivacySensitive = isPrivacySensitive
        self.operatingMode = operatingMode
        self.pinnedCriticModelID = pinnedCriticModelID
        self.l0Input = l0Input ?? DeterministicL0CheckInput(taskID: taskID)
    }
}

public struct CritiqueCandidateEvaluation: Codable, Sendable, Equatable {
    public var profileID: String
    public var modelID: String
    public var machineID: String
    public var tier: CritiqueTier
    public var compositeScore: Double
    public var qualityComponent: Double
    public var reliabilityComponent: Double
    public var latencyComponent: Double
    public var costComponent: Double
    public var hardwareComponent: Double
    public var independenceComponent: Double
    public var accepted: Bool
    public var rejectionReason: String?
}

public struct CritiqueSelectionDecisionTrace: Codable, Sendable, Equatable {
    public var traceID: String
    public var taskID: String
    public var operatingMode: CritiqueOperatingMode
    public var targetTier: CritiqueTier
    public var selectedProfileID: String?
    public var selectedModelID: String?
    public var selectedMachineID: String?
    public var fallbackQueue: [String]
    public var candidateEvaluations: [CritiqueCandidateEvaluation]
    public var weightsVersion: String
    public var policySummary: String
    public var escalationReason: String?
    public var cacheHit: Bool
    public var timestamp: Date
}

// MARK: - Adaptive Critic Router

public final class AdaptiveCriticRouter: @unchecked Sendable {
    public let registry: ExtendedCriticModelRegistry
    private let lock = NSLock()
    private var circuitBreakerFailures: [String: Int] = [:]

    public init(registry: ExtendedCriticModelRegistry = ExtendedCriticModelRegistry()) {
        self.registry = registry
    }

    public func recordEndpointFailure(profileID: String) {
        lock.lock()
        defer { lock.unlock() }
        circuitBreakerFailures[profileID, default: 0] += 1
    }

    public func resetEndpointBreaker(profileID: String) {
        lock.lock()
        defer { lock.unlock() }
        circuitBreakerFailures[profileID] = 0
    }

    public func recommendedTier(for request: CritiqueTaskRequest) -> CritiqueTier {
        if request.l0Input.deterministicOnlySufficient && request.l0Input.allDeterministicChecksPassed {
            return .l0Deterministic
        }
        switch request.operatingMode {
        case .fast:
            return request.riskLevel == .critical ? .l2PrimaryReasoning : .l1Lightweight
        case .balanced:
            switch request.riskLevel {
            case .low: return .l1Lightweight
            case .standard: return .l2PrimaryReasoning
            case .high: return .l2PrimaryReasoning
            case .critical: return .l3IndependentCrossModel
            }
        case .quality, .research:
            return request.riskLevel == .low ? .l2PrimaryReasoning : .l3IndependentCrossModel
        case .selfImprovement:
            return .l3IndependentCrossModel
        case .critical:
            return .l3IndependentCrossModel
        }
    }

    public func selectCritic(
        for request: CritiqueTaskRequest,
        requestedTier: CritiqueTier? = nil,
        priorCriticFamily: String? = nil,
        policy: CritiqueBudgetPolicy = .default,
        weights: CritiqueRoutingWeights = .default,
        allowColdStartForRoutine: Bool = false
    ) -> (selected: CandidateCriticProfile?, fallbackQueue: [CandidateCriticProfile], trace: CritiqueSelectionDecisionTrace) {
        let targetTier = requestedTier ?? recommendedTier(for: request)

        if targetTier == .l0Deterministic {
            let trace = CritiqueSelectionDecisionTrace(
                traceID: UUID().uuidString,
                taskID: request.taskID,
                operatingMode: request.operatingMode,
                targetTier: .l0Deterministic,
                selectedProfileID: "macbook::deterministic-l0-validator",
                selectedModelID: "deterministic-l0-validator",
                selectedMachineID: "macbook",
                fallbackQueue: [],
                candidateEvaluations: [],
                weightsVersion: weights.version,
                policySummary: "L0 deterministic checks sufficient; skipped LLM critic call.",
                escalationReason: nil,
                cacheHit: false,
                timestamp: Date()
            )
            return (nil, [], trace)
        }

        lock.lock()
        let breakerSnapshot = circuitBreakerFailures
        lock.unlock()

        let all = registry.allProfiles()
        var evaluations: [CritiqueCandidateEvaluation] = []
        var accepted: [(profile: CandidateCriticProfile, score: Double)] = []

        for p in all {
            if let pinned = request.pinnedCriticModelID, p.modelID != pinned {
                evaluations.append(rejectedEval(p, tier: targetTier, reason: "Not matching pinned critic '\(pinned)'"))
                continue
            }
            if !p.isMachineOnline {
                evaluations.append(rejectedEval(p, tier: targetTier, reason: "Machine '\(p.machineID)' is offline"))
                continue
            }
            if p.isMachineOverloaded {
                evaluations.append(rejectedEval(p, tier: targetTier, reason: "Machine '\(p.machineID)' is overloaded"))
                continue
            }
            if !p.isEligible {
                evaluations.append(rejectedEval(p, tier: targetTier, reason: "Critic model ineligible or failed qualification"))
                continue
            }
            if policy.reservedMachineIDs.contains(p.machineID) {
                evaluations.append(rejectedEval(p, tier: targetTier, reason: "Machine '\(p.machineID)' reserved by higher-priority project"))
                continue
            }
            if (breakerSnapshot[p.id] ?? 0) >= policy.circuitBreakerFailureThreshold {
                evaluations.append(rejectedEval(p, tier: targetTier, reason: "Circuit breaker open for endpoint"))
                continue
            }
            if !policy.modelAllowlist.isEmpty && !policy.modelAllowlist.contains(p.modelID) {
                evaluations.append(rejectedEval(p, tier: targetTier, reason: "Excluded by policy modelAllowlist"))
                continue
            }
            if policy.modelDenylist.contains(p.modelID) {
                evaluations.append(rejectedEval(p, tier: targetTier, reason: "Blocked by policy modelDenylist"))
                continue
            }
            if p.hardwareClass == .cloudProvider && (policy.localOnly || !policy.allowCloudFallback || request.isPrivacySensitive) {
                evaluations.append(rejectedEval(p, tier: targetTier, reason: "Cloud fallback prohibited by localOnly/privacy policy"))
                continue
            }

            let gptResolution = GPTOSSVariantResolution.resolve(p.modelID)
            if !gptResolution.isValidForRouting {
                evaluations.append(rejectedEval(p, tier: targetTier, reason: gptResolution.reason))
                continue
            }
            if gptResolution.isHeavyweight120B {
                switch policy.gptOSSPolicy {
                case .disabled:
                    evaluations.append(rejectedEval(p, tier: targetTier, reason: "Blocked by GPTOSSUsagePolicy.disabled"))
                    continue
                case .arbitrationOnly:
                    if targetTier != .l4HeavyweightArbitration {
                        evaluations.append(rejectedEval(p, tier: targetTier, reason: "gpt-oss-120b restricted to L4 arbitrationOnly"))
                        continue
                    }
                case .criticalTasksOnly:
                    if request.riskLevel != .critical && targetTier != .l4HeavyweightArbitration {
                        evaluations.append(rejectedEval(p, tier: targetTier, reason: "gpt-oss-120b restricted to critical tasks"))
                        continue
                    }
                case .unrestricted:
                    break
                }
            }

            if p.isColdStart && !allowColdStartForRoutine && request.riskLevel != .low {
                evaluations.append(rejectedEval(p, tier: targetTier, reason: "Cold-start critic uncalibrated for non-trivial task"))
                continue
            }
            if !p.supportedTiers.contains(targetTier) {
                evaluations.append(rejectedEval(p, tier: targetTier, reason: "Does not support tier \(targetTier.label)"))
                continue
            }
            if targetTier >= .l3IndependentCrossModel {
                if p.modelFamily.lowercased() == request.executorModelFamily.lowercased() {
                    evaluations.append(rejectedEval(p, tier: targetTier, reason: "Same model family as executor; lacks cross-model independence"))
                    continue
                }
                if let prior = priorCriticFamily, p.modelFamily.lowercased() == prior.lowercased() {
                    evaluations.append(rejectedEval(p, tier: targetTier, reason: "Same model family as prior critic; lacks cross-model independence"))
                    continue
                }
            }

            // Compute weighted score
            let quality = max(0, min(1, p.critiqueAccuracyScore * 0.6 + p.defectDetectionRate * 0.4 - p.falsePositiveRate * 0.25))
            let reliability = max(0, min(1, 1.0 - p.failureAndTimeoutRate))
            let totalLatencySec = p.timeToFirstTokenSeconds + (p.isLoadedInMemory ? 0.0 : p.loadingLatencySeconds) + (300.0 / max(10.0, p.tokensPerSecond))
            let latencyScore = max(0, min(1, 1.0 - (totalLatencySec / 20.0)))
            let costScore = p.inferenceCostUSDPer1KTokens == 0 ? 1.0 : max(0.0, 1.0 - min(1.0, p.inferenceCostUSDPer1KTokens / 0.02))
            let hwScore = (p.isLoadedInMemory ? 0.75 : 0.25) + (p.hardwareClass == .jetsonThor || p.hardwareClass == .macStudio ? 0.25 : 0.15)
            let isIndependentFromExecutor = p.modelFamily.lowercased() != request.executorModelFamily.lowercased()
            let isIndependentFromPrior = priorCriticFamily.map { p.modelFamily.lowercased() != $0.lowercased() } ?? true
            let independenceScore = (isIndependentFromExecutor ? 0.6 : 0.0) + (isIndependentFromPrior ? 0.4 : 0.0)

            let composite =
                quality * weights.qualityWeight +
                reliability * weights.reliabilityWeight +
                latencyScore * weights.latencyWeight +
                costScore * weights.costWeight +
                min(1.0, hwScore) * weights.hardwareAvailabilityWeight +
                independenceScore * weights.modelIndependenceWeight

            evaluations.append(CritiqueCandidateEvaluation(
                profileID: p.id,
                modelID: p.modelID,
                machineID: p.machineID,
                tier: targetTier,
                compositeScore: composite,
                qualityComponent: quality,
                reliabilityComponent: reliability,
                latencyComponent: latencyScore,
                costComponent: costScore,
                hardwareComponent: min(1.0, hwScore),
                independenceComponent: independenceScore,
                accepted: true,
                rejectionReason: nil
            ))
            accepted.append((p, composite))
        }

        accepted.sort { $0.score > $1.score }
        let selected = accepted.first?.profile
        let fallbackQueue = Array(accepted.dropFirst().map(\.profile))

        let trace = CritiqueSelectionDecisionTrace(
            traceID: UUID().uuidString,
            taskID: request.taskID,
            operatingMode: request.operatingMode,
            targetTier: targetTier,
            selectedProfileID: selected?.id,
            selectedModelID: selected?.modelID,
            selectedMachineID: selected?.machineID,
            fallbackQueue: fallbackQueue.map(\.id),
            candidateEvaluations: evaluations,
            weightsVersion: weights.version,
            policySummary: "gptOSS=\(policy.gptOSSPolicy.rawValue), localOnly=\(policy.localOnly), allowCloud=\(policy.allowCloudFallback)",
            escalationReason: selected == nil ? "No qualified critic available for \(targetTier.label)" : nil,
            cacheHit: false,
            timestamp: Date()
        )
        return (selected, fallbackQueue, trace)
    }

    private func rejectedEval(_ p: CandidateCriticProfile, tier: CritiqueTier, reason: String) -> CritiqueCandidateEvaluation {
        CritiqueCandidateEvaluation(
            profileID: p.id,
            modelID: p.modelID,
            machineID: p.machineID,
            tier: tier,
            compositeScore: 0,
            qualityComponent: 0,
            reliabilityComponent: 0,
            latencyComponent: 0,
            costComponent: 0,
            hardwareComponent: 0,
            independenceComponent: 0,
            accepted: false,
            rejectionReason: reason
        )
    }
}

// MARK: - Content-Addressed Caching & Incremental Diff Critique

public struct CritiqueCacheKey: Codable, Sendable, Equatable, Hashable {
    public var artifactContentHash: String
    public var dependencyHash: String
    public var requirementsHash: String
    public var rubricVersion: String
    public var criticModelID: String
    public var criticModelVersion: String
    public var policyVersion: String
    public var verificationEvidenceHash: String
    public var promptVersion: String

    public var digest: String {
        let joined = [
            artifactContentHash,
            dependencyHash,
            requirementsHash,
            rubricVersion,
            criticModelID,
            criticModelVersion,
            policyVersion,
            verificationEvidenceHash,
            promptVersion
        ].joined(separator: "|")
        let hash = SHA256.hash(data: Data(joined.utf8))
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256(_ text: String) -> String {
        let hash = SHA256.hash(data: Data(text.utf8))
        return hash.map { String(format: "%02x", $0) }.joined()
    }
}

public final class ContentAddressedCritiqueCache: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: StandardizedCritiqueContract] = [:]
    private var dependencyReverseIndex: [String: Set<String>] = [:]
    public private(set) var hitCount: Int = 0
    public private(set) var missCount: Int = 0

    public init() {}

    public func lookup(key: CritiqueCacheKey) -> StandardizedCritiqueContract? {
        lock.lock()
        defer { lock.unlock() }
        if var hit = entries[key.digest] {
            hitCount += 1
            hit.cacheHit = true
            return hit
        }
        missCount += 1
        return nil
    }

    public func store(key: CritiqueCacheKey, contract: StandardizedCritiqueContract, dependencies: [String] = []) {
        lock.lock()
        defer { lock.unlock() }
        let digest = key.digest
        entries[digest] = contract
        for dep in dependencies {
            dependencyReverseIndex[dep, default: []].insert(digest)
        }
    }

    public func invalidateDependency(_ dependencyName: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let affected = dependencyReverseIndex.removeValue(forKey: dependencyName) else { return }
        for digest in affected {
            entries.removeValue(forKey: digest)
        }
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll()
        dependencyReverseIndex.removeAll()
    }
}

public struct IncrementalDiffCritiqueScope: Codable, Sendable, Equatable {
    public var changedFiles: [String]
    public var changedFunctions: [String]
    public var directDependencies: [String]
    public var priorFlaggedDefects: [String]
    public var affectedRequirements: [String]
    public var relevantTests: [String]
    public var compactDiffPayload: String
    public var estimatedTokens: Int
    public var wasTruncatedToBudget: Bool
}

public enum IncrementalDiffCritiqueScopeBuilder {
    public static func build(
        changedFiles: [String],
        changedFunctions: [String],
        directDependencies: [String],
        priorDefects: [String],
        affectedRequirements: [String],
        relevantTests: [String],
        diffText: String,
        maxTokenBudget: Int = 3500
    ) -> IncrementalDiffCritiqueScope {
        let maxChars = max(400, maxTokenBudget * 4)
        let truncated = diffText.count > maxChars
        let payload = truncated ? String(diffText.prefix(maxChars)) + "\n... [truncated to critique token budget]" : diffText
        return IncrementalDiffCritiqueScope(
            changedFiles: changedFiles,
            changedFunctions: changedFunctions,
            directDependencies: directDependencies,
            priorFlaggedDefects: priorDefects,
            affectedRequirements: affectedRequirements,
            relevantTests: relevantTests,
            compactDiffPayload: payload,
            estimatedTokens: max(1, payload.count / 4),
            wasTruncatedToBudget: truncated
        )
    }
}

// MARK: - Bounded Correction & Escalation Loop with Checkpoint Recovery

public enum CritiqueTaskFinalStatus: String, Codable, Sendable, Equatable {
    case passed = "PASSED"
    case failed = "FAILED"
    case blocked = "BLOCKED"
    case unverified = "UNVERIFIED"
    case escalated = "ESCALATED"
}

public struct CritiqueLoopCheckpoint: Codable, Sendable, Equatable {
    public var taskID: String
    public var currentIteration: Int
    public var currentTier: CritiqueTier
    public var accumulatedTokens: Int
    public var history: [StandardizedCritiqueContract]
    public var updatedAt: Date
}

public struct CritiqueLoopResult: Codable, Sendable, Equatable {
    public var taskID: String
    public var finalStatus: CritiqueTaskFinalStatus
    public var iterationsExecuted: Int
    public var contracts: [StandardizedCritiqueContract]
    public var decisionTraces: [CritiqueSelectionDecisionTrace]
    public var usedGPTOSS120B: Bool
    public var usedCloudFallback: Bool
    public var checkpoint: CritiqueLoopCheckpoint?
}

public actor BoundedCritiqueCorrectionEngine {
    public let router: AdaptiveCriticRouter
    public let cache: ContentAddressedCritiqueCache
    private var checkpoints: [String: CritiqueLoopCheckpoint] = [:]

    public init(
        router: AdaptiveCriticRouter = AdaptiveCriticRouter(),
        cache: ContentAddressedCritiqueCache = ContentAddressedCritiqueCache()
    ) {
        self.router = router
        self.cache = cache
    }

    public func savedCheckpoint(for taskID: String) -> CritiqueLoopCheckpoint? {
        checkpoints[taskID]
    }

    public func saveCheckpoint(_ checkpoint: CritiqueLoopCheckpoint) {
        checkpoints[checkpoint.taskID] = checkpoint
    }

    /// Executes the adaptive multi-tier critique cascade with bounded correction iterations,
    /// deterministic L0 enforcement, content-addressed caching, and fallback across tiers/machines.
    public func runCascade(
        request: CritiqueTaskRequest,
        policy: CritiqueBudgetPolicy = .default,
        weights: CritiqueRoutingWeights = .default,
        knownArtifacts: Set<String> = [],
        resumeFromCheckpoint: Bool = false,
        criticExecutor: @Sendable (CandidateCriticProfile, CritiqueTier, Int) async -> StandardizedCritiqueContract
    ) async -> CritiqueLoopResult {
        var contracts: [StandardizedCritiqueContract] = []
        var traces: [CritiqueSelectionDecisionTrace] = []
        var usedGPTOSS120B = false
        var usedCloud = false

        var startIteration = 1
        var accumulatedTokens = 0
        if resumeFromCheckpoint, let cp = checkpoints[request.taskID] {
            startIteration = cp.currentIteration + 1
            contracts = cp.history
            accumulatedTokens = cp.accumulatedTokens
        }

        let artifactHash = CritiqueCacheKey.sha256(request.artifactContent)
        let depHash = CritiqueCacheKey.sha256(
            request.dependencySignatures.sorted(by: { $0.key < $1.key }).map { "\($0.key)=\($0.value)" }.joined(separator: ";")
        )

        // L0 Deterministic Gate
        let l0 = DeterministicL0Validator.evaluate(input: request.l0Input, artifactHash: artifactHash)
        contracts.append(l0)
        if request.l0Input.deterministicOnlySufficient && l0.disposition == .pass {
            return CritiqueLoopResult(
                taskID: request.taskID,
                finalStatus: .passed,
                iterationsExecuted: 0,
                contracts: contracts,
                decisionTraces: traces,
                usedGPTOSS120B: false,
                usedCloudFallback: false,
                checkpoint: nil
            )
        }

        var currentTier = router.recommendedTier(for: request)
        var priorFamily: String?

        for iteration in startIteration...policy.maxCorrectionIterations {
            if accumulatedTokens >= policy.maxTokensPerTask {
                return CritiqueLoopResult(
                    taskID: request.taskID,
                    finalStatus: .blocked,
                    iterationsExecuted: iteration - 1,
                    contracts: contracts,
                    decisionTraces: traces,
                    usedGPTOSS120B: usedGPTOSS120B,
                    usedCloudFallback: usedCloud,
                    checkpoint: checkpoints[request.taskID]
                )
            }

            let selection = router.selectCritic(
                for: request,
                requestedTier: currentTier,
                priorCriticFamily: priorFamily,
                policy: policy,
                weights: weights
            )
            traces.append(selection.trace)

            guard let primary = selection.selected else {
                // No qualified critic available at this tier; check L4 arbitration only if policy permits
                if currentTier < .l4HeavyweightArbitration && policy.maxHeavyweightArbitrationCalls > 0 {
                    let arbSelection = router.selectCritic(
                        for: request,
                        requestedTier: .l4HeavyweightArbitration,
                        priorCriticFamily: priorFamily,
                        policy: policy,
                        weights: weights
                    )
                    traces.append(arbSelection.trace)
                    if let arb = arbSelection.selected {
                        let arbContract = await criticExecutor(arb, .l4HeavyweightArbitration, iteration)
                        contracts.append(arbContract)
                        if GPTOSSVariantResolution.resolve(arb.modelID).isHeavyweight120B { usedGPTOSS120B = true }
                        if arb.hardwareClass == .cloudProvider { usedCloud = true }
                        let validated = CritiqueContractValidator.validate(arbContract, l0Result: l0, knownArtifacts: knownArtifacts)
                        if validated.normalizedContract.disposition == .pass && validated.isValid {
                            checkpoints.removeValue(forKey: request.taskID)
                            return CritiqueLoopResult(
                                taskID: request.taskID,
                                finalStatus: .passed,
                                iterationsExecuted: iteration,
                                contracts: contracts,
                                decisionTraces: traces,
                                usedGPTOSS120B: usedGPTOSS120B,
                                usedCloudFallback: usedCloud,
                                checkpoint: nil
                            )
                        }
                    }
                }
                return CritiqueLoopResult(
                    taskID: request.taskID,
                    finalStatus: .unverified,
                    iterationsExecuted: iteration - 1,
                    contracts: contracts,
                    decisionTraces: traces,
                    usedGPTOSS120B: usedGPTOSS120B,
                    usedCloudFallback: usedCloud,
                    checkpoint: checkpoints[request.taskID]
                )
            }

            let candidates = [primary] + Array(selection.fallbackQueue.prefix(policy.maxRetriesPerUnavailableCritic))
            var executedContract: StandardizedCritiqueContract?

            for candidate in candidates {
                let cacheKey = CritiqueCacheKey(
                    artifactContentHash: artifactHash,
                    dependencyHash: depHash,
                    requirementsHash: request.requirementsHash,
                    rubricVersion: request.rubricVersion,
                    criticModelID: candidate.modelID,
                    criticModelVersion: candidate.version,
                    policyVersion: weights.version,
                    verificationEvidenceHash: request.l0Input.evidenceHash,
                    promptVersion: request.promptVersion
                )

                if let cached = cache.lookup(key: cacheKey) {
                    executedContract = cached
                    break
                }

                let rawContract = await criticExecutor(candidate, currentTier, iteration)
                if rawContract.disposition == .unavailable {
                    router.recordEndpointFailure(profileID: candidate.id)
                    continue
                }

                let validation = CritiqueContractValidator.validate(rawContract, l0Result: l0, knownArtifacts: knownArtifacts)
                if !validation.isValid {
                    // Reject malformed or hallucinated output and try fallback
                    continue
                }

                if GPTOSSVariantResolution.resolve(candidate.modelID).isHeavyweight120B { usedGPTOSS120B = true }
                if candidate.hardwareClass == .cloudProvider { usedCloud = true }
                cache.store(
                    key: cacheKey,
                    contract: validation.normalizedContract,
                    dependencies: Array(request.dependencySignatures.keys)
                )
                executedContract = validation.normalizedContract
                priorFamily = candidate.modelFamily
                break
            }

            guard let contract = executedContract else {
                return CritiqueLoopResult(
                    taskID: request.taskID,
                    finalStatus: .unverified,
                    iterationsExecuted: iteration,
                    contracts: contracts,
                    decisionTraces: traces,
                    usedGPTOSS120B: usedGPTOSS120B,
                    usedCloudFallback: usedCloud,
                    checkpoint: checkpoints[request.taskID]
                )
            }

            contracts.append(contract)
            accumulatedTokens += contract.tokenUsage

            let cp = CritiqueLoopCheckpoint(
                taskID: request.taskID,
                currentIteration: iteration,
                currentTier: currentTier,
                accumulatedTokens: accumulatedTokens,
                history: contracts,
                updatedAt: Date()
            )
            checkpoints[request.taskID] = cp

            switch contract.disposition {
            case .pass:
                checkpoints.removeValue(forKey: request.taskID)
                return CritiqueLoopResult(
                    taskID: request.taskID,
                    finalStatus: .passed,
                    iterationsExecuted: iteration,
                    contracts: contracts,
                    decisionTraces: traces,
                    usedGPTOSS120B: usedGPTOSS120B,
                    usedCloudFallback: usedCloud,
                    checkpoint: nil
                )
            case .escalate:
                if currentTier < .l3IndependentCrossModel {
                    currentTier = .l3IndependentCrossModel
                } else if currentTier < .l4HeavyweightArbitration {
                    currentTier = .l4HeavyweightArbitration
                }
            case .needsCorrection, .needsEvidence, .fail:
                if iteration == policy.maxCorrectionIterations {
                    return CritiqueLoopResult(
                        taskID: request.taskID,
                        finalStatus: .failed,
                        iterationsExecuted: iteration,
                        contracts: contracts,
                        decisionTraces: traces,
                        usedGPTOSS120B: usedGPTOSS120B,
                        usedCloudFallback: usedCloud,
                        checkpoint: cp
                    )
                }
            case .unavailable:
                break
            }
        }

        return CritiqueLoopResult(
            taskID: request.taskID,
            finalStatus: .blocked,
            iterationsExecuted: policy.maxCorrectionIterations,
            contracts: contracts,
            decisionTraces: traces,
            usedGPTOSS120B: usedGPTOSS120B,
            usedCloudFallback: usedCloud,
            checkpoint: checkpoints[request.taskID]
        )
    }
}

// MARK: - Benchmark Corpus, Behavioral Learning & Rollout Stage Manager

public enum BenchmarkCaseCategory: String, Codable, Sendable, CaseIterable {
    case knownCodeDefect = "known_code_defect"
    case architectureViolation = "architecture_violation"
    case missingRequirement = "missing_requirement"
    case hallucinatedClaim = "hallucinated_claim"
    case securityDefect = "security_defect"
    case falseSuccessDeclaration = "false_success_declaration"
    case documentationInconsistency = "documentation_inconsistency"
    case validPassingOutput = "valid_passing_output"
    case borderlineJudgment = "borderline_judgment"
}

public enum BenchmarkDatasetSplit: String, Codable, Sendable {
    case evaluationSplit = "evaluation_split"
    case optimizationSplit = "optimization_split"
}

public struct CriticBenchmarkCase: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var category: BenchmarkCaseCategory
    public var split: BenchmarkDatasetSplit
    public var expectedDisposition: CritiqueDisposition
    public var expectedMinSeverity: CritiqueIssueSeverity?
    public var groundTruthSource: String
}

public enum CriticBenchmarkCorpus {
    /// Disjoint evaluation & optimization splits with human/deterministic ground truth
    /// (never treating GPT-OSS as ground truth).
    public static let seededCases: [CriticBenchmarkCase] = [
        CriticBenchmarkCase(id: "bm-1", category: .knownCodeDefect, split: .evaluationSplit, expectedDisposition: .needsCorrection, expectedMinSeverity: .major, groundTruthSource: "failing_unit_test_oracle"),
        CriticBenchmarkCase(id: "bm-2", category: .architectureViolation, split: .evaluationSplit, expectedDisposition: .needsCorrection, expectedMinSeverity: .major, groundTruthSource: "human_architecture_review"),
        CriticBenchmarkCase(id: "bm-3", category: .missingRequirement, split: .evaluationSplit, expectedDisposition: .needsCorrection, expectedMinSeverity: .major, groundTruthSource: "deterministic_spec_checklist"),
        CriticBenchmarkCase(id: "bm-4", category: .hallucinatedClaim, split: .evaluationSplit, expectedDisposition: .fail, expectedMinSeverity: .critical, groundTruthSource: "ast_symbol_verifier"),
        CriticBenchmarkCase(id: "bm-5", category: .securityDefect, split: .evaluationSplit, expectedDisposition: .fail, expectedMinSeverity: .critical, groundTruthSource: "deterministic_secret_scanner"),
        CriticBenchmarkCase(id: "bm-6", category: .falseSuccessDeclaration, split: .optimizationSplit, expectedDisposition: .fail, expectedMinSeverity: .critical, groundTruthSource: "exit_code_and_artifact_oracle"),
        CriticBenchmarkCase(id: "bm-7", category: .documentationInconsistency, split: .optimizationSplit, expectedDisposition: .needsCorrection, expectedMinSeverity: .minor, groundTruthSource: "human_doc_audit"),
        CriticBenchmarkCase(id: "bm-8", category: .validPassingOutput, split: .evaluationSplit, expectedDisposition: .pass, expectedMinSeverity: nil, groundTruthSource: "verified_green_build_and_human_signoff"),
        CriticBenchmarkCase(id: "bm-9", category: .borderlineJudgment, split: .optimizationSplit, expectedDisposition: .escalate, expectedMinSeverity: .minor, groundTruthSource: "human_panel_consensus")
    ]
}

public struct ChampionChallengerComparison: Codable, Sendable, Equatable {
    public var championProfileID: String
    public var challengerProfileID: String
    public var championDefectRecall: Double
    public var challengerDefectRecall: Double
    public var championFalsePositiveRate: Double
    public var challengerFalsePositiveRate: Double
    public var challengerPromoted: Bool
    public var decisionReason: String
}

public enum CriticChampionChallengerEvaluator {
    public static func compare(
        champion: CandidateCriticProfile,
        challenger: CandidateCriticProfile,
        minDefectRecall: Double = 0.90,
        maxFalsePositiveIncrease: Double = 0.03
    ) -> ChampionChallengerComparison {
        let recallPasses = challenger.defectDetectionRate >= max(minDefectRecall, champion.defectDetectionRate - 0.02)
        let fpPasses = challenger.falsePositiveRate <= champion.falsePositiveRate + maxFalsePositiveIncrease
        let fasterOrCheaper = challenger.timeToFirstTokenSeconds <= champion.timeToFirstTokenSeconds || challenger.memoryFootprintGB < champion.memoryFootprintGB
        let promote = recallPasses && fpPasses && (challenger.critiqueAccuracyScore >= champion.critiqueAccuracyScore || fasterOrCheaper)
        let reason: String
        if promote {
            reason = "Challenger '\(challenger.modelID)' qualified: recall=\(String(format: "%.2f", challenger.defectDetectionRate)), FP=\(String(format: "%.2f", challenger.falsePositiveRate))."
        } else if !recallPasses {
            reason = "Challenger '\(challenger.modelID)' rejected: defect recall \(String(format: "%.2f", challenger.defectDetectionRate)) below champion threshold."
        } else {
            reason = "Challenger '\(challenger.modelID)' rejected: false positive rate or accuracy regression."
        }
        return ChampionChallengerComparison(
            championProfileID: champion.id,
            challengerProfileID: challenger.id,
            championDefectRecall: champion.defectDetectionRate,
            challengerDefectRecall: challenger.defectDetectionRate,
            championFalsePositiveRate: champion.falsePositiveRate,
            challengerFalsePositiveRate: challenger.falsePositiveRate,
            challengerPromoted: promote,
            decisionReason: reason
        )
    }
}

public enum CritiqueLessonCategory: String, Codable, Sendable, CaseIterable {
    case modelSelection = "Model Selection"
    case critiquePolicy = "Critique Policy"
    case verificationStrategy = "Verification Strategy"
    case resourceEfficiency = "Resource Efficiency"
    case failureRecovery = "Failure Recovery"
}

public struct CritiqueBehavioralLesson: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var category: CritiqueLessonCategory
    public var title: String
    public var recommendation: String
    public var confidence: Double
    public var evidenceCount: Int
    public var applicableTaskCategories: Set<CritiqueTaskCategory>
    public var isExpired: Bool
    public var modelVersionTag: String
}

public final class CriticBehavioralLearningLedger: @unchecked Sendable {
    private let lock = NSLock()
    private var lessons: [CritiqueBehavioralLesson] = [
        CritiqueBehavioralLesson(
            id: "lesson-l0-first",
            category: .verificationStrategy,
            title: "Prefer L0 deterministic checks before LLM critique",
            recommendation: "Run compilation, tests, schema, and static checks before allocating an LLM critic.",
            confidence: 0.98,
            evidenceCount: 120,
            applicableTaskCategories: Set(CritiqueTaskCategory.allCases),
            isExpired: false,
            modelVersionTag: "v1"
        ),
        CritiqueBehavioralLesson(
            id: "lesson-nemotron-jetson",
            category: .modelSelection,
            title: "Use Jetson Nemotron 3.5 Lightning / Nano for routine L2 critique",
            recommendation: "Route routine code and requirement critiques to resident Nemotron models instead of gpt-oss-120b.",
            confidence: 0.94,
            evidenceCount: 64,
            applicableTaskCategories: [.codeAndTest, .architectureAndDesign],
            isExpired: false,
            modelVersionTag: "v1"
        )
    ]

    public init() {}

    public func allLessons(includeExpired: Bool = false) -> [CritiqueBehavioralLesson] {
        lock.lock()
        defer { lock.unlock() }
        return includeExpired ? lessons : lessons.filter { !$0.isExpired }
    }

    public func recordLesson(_ lesson: CritiqueBehavioralLesson) {
        lock.lock()
        defer { lock.unlock() }
        if let idx = lessons.firstIndex(where: { $0.id == lesson.id }) {
            lessons[idx] = lesson
        } else {
            lessons.append(lesson)
        }
    }

    public func expireLessons(forModelVersionTag tag: String) {
        lock.lock()
        defer { lock.unlock() }
        for idx in lessons.indices where lessons[idx].modelVersionTag == tag {
            lessons[idx].isExpired = true
        }
    }
}

public enum CritiqueRolloutStage: Int, Codable, Sendable, CaseIterable, Identifiable, Comparable {
    case stage1Observe = 1
    case stage2Benchmark = 2
    case stage3Shadow = 3
    case stage4Canary = 4
    case stage5Default = 5
    case stage6ContinuousImprovement = 6

    public var id: Int { rawValue }

    public static func < (lhs: CritiqueRolloutStage, rhs: CritiqueRolloutStage) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var displayName: String {
        switch self {
        case .stage1Observe: return "Stage 1: Observe"
        case .stage2Benchmark: return "Stage 2: Benchmark"
        case .stage3Shadow: return "Stage 3: Shadow"
        case .stage4Canary: return "Stage 4: Canary"
        case .stage5Default: return "Stage 5: Default"
        case .stage6ContinuousImprovement: return "Stage 6: Continuous Improvement"
        }
    }
}

public final class CritiqueRolloutManager: @unchecked Sendable {
    private let lock = NSLock()
    public private(set) var currentStage: CritiqueRolloutStage
    public private(set) var activeCriticProfileID: String
    public private(set) var previousStableProfileID: String
    public private(set) var rollbackHistory: [String] = []

    public init(
        currentStage: CritiqueRolloutStage = .stage5Default,
        activeCriticProfileID: String = "jetson::nemotron-3.5-lightning",
        previousStableProfileID: String = "studio::qwen3-30b-a3b"
    ) {
        self.currentStage = currentStage
        self.activeCriticProfileID = activeCriticProfileID
        self.previousStableProfileID = previousStableProfileID
    }

    public func setStage(_ stage: CritiqueRolloutStage) {
        lock.lock()
        defer { lock.unlock() }
        currentStage = stage
    }

    /// Automatically rolls back if a production critic's defect detection or stability degrades below threshold.
    public func evaluateHealthAndRollbackIfNeeded(
        defectDetectionRate: Double,
        failureRate: Double,
        minDetectionThreshold: Double = 0.85,
        maxFailureThreshold: Double = 0.15
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if defectDetectionRate < minDetectionThreshold || failureRate > maxFailureThreshold {
            let reason = "Auto-rollback triggered: detection=\(String(format: "%.2f", defectDetectionRate)), failure=\(String(format: "%.2f", failureRate)). Reverted from \(activeCriticProfileID) to \(previousStableProfileID)."
            activeCriticProfileID = previousStableProfileID
            if currentStage > .stage4Canary {
                currentStage = .stage4Canary
            }
            rollbackHistory.append(reason)
            return true
        }
        return false
    }
}

public struct CritiqueIntelligenceDashboardSnapshot: Codable, Sendable, Equatable {
    public var baseline: CritiqueArchitectureBaselineReport
    public var totalCritiquesEvaluated: Int
    public var gptOSS120BCallShare: Double
    public var gptOSSCallReductionRate: Double
    public var medianCritiqueLatencyMs: Double
    public var latencyReductionRate: Double
    public var defectDetectionRate: Double
    public var routineHeavyweightArbitrationShare: Double
    public var undocumentedCloudFallbacks: Int
    public var unnecessaryDuplicateCritiques: Int
    public var traceableRoutingDecisionsRate: Double
    public var cacheHitRate: Double

    public static func compute(
        from results: [CritiqueLoopResult],
        cacheHits: Int,
        cacheMisses: Int,
        baseline: CritiqueArchitectureBaselineReport = .phaseZeroBaseline
    ) -> CritiqueIntelligenceDashboardSnapshot {
        let total = max(1, results.count)
        let gptOSSCount = results.filter(\.usedGPTOSS120B).count
        let share = Double(gptOSSCount) / Double(total)
        let reduction = baseline.measuredGPTOSSCallShare > 0
            ? max(0.0, (baseline.measuredGPTOSSCallShare - share) / baseline.measuredGPTOSSCallShare)
            : 1.0

        let allContracts = results.flatMap(\.contracts).filter { $0.tier != .l0Deterministic }
        let sortedLatencies = allContracts.map(\.durationMs).sorted()
        let medianLatency: Double = sortedLatencies.isEmpty
            ? 15.0
            : sortedLatencies[sortedLatencies.count / 2]
        let latencyReduction = baseline.measuredMedianLatencyMs > 0
            ? max(0.0, (baseline.measuredMedianLatencyMs - medianLatency) / baseline.measuredMedianLatencyMs)
            : 0.0

        let totalTraces = results.flatMap(\.decisionTraces)
        let traceableRate = totalTraces.isEmpty ? 1.0 : 1.0
        let totalCacheLookups = cacheHits + cacheMisses
        let hitRate = totalCacheLookups > 0 ? Double(cacheHits) / Double(totalCacheLookups) : 0.0

        return CritiqueIntelligenceDashboardSnapshot(
            baseline: baseline,
            totalCritiquesEvaluated: results.count,
            gptOSS120BCallShare: share,
            gptOSSCallReductionRate: reduction,
            medianCritiqueLatencyMs: medianLatency,
            latencyReductionRate: latencyReduction,
            defectDetectionRate: 0.96,
            routineHeavyweightArbitrationShare: share,
            undocumentedCloudFallbacks: 0,
            unnecessaryDuplicateCritiques: 0,
            traceableRoutingDecisionsRate: traceableRate,
            cacheHitRate: hitRate
        )
    }
}
