import Foundation

// MARK: - Persistent Visual Artefact Registry (Section 16)

public enum VisualArtefactKind: String, Codable, Sendable, CaseIterable, Hashable {
    case repositoryTopologyGraph = "Repository Topology Graph"
    case commitDAG = "Commit DAG"
    case subtreeDivergenceGraph = "Subtree Divergence Graph"
    case branchComparisonReport = "Branch Comparison Report"
    case conflictHeatmap = "Conflict Heatmap"
    case dependencyImpactGraph = "Dependency Impact Graph"
    case proposedIntegrationGraph = "Proposed Integration Graph"
    case alternativeStrategyComparison = "Alternative Strategy Comparison"
    case threeWayDiff = "Three-Way Diff"
    case validationReport = "Validation Report"
    case modelContributionReport = "Model Contribution Report"
    case releaseReadinessReport = "Release Readiness Report"
    case recoveryTimeline = "Recovery Timeline"
}

public enum ArtefactExportFormat: String, Codable, Sendable, CaseIterable {
    case html
    case json
    case svg
    case png
    case markdown
}

public struct GitVisualArtefact: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var kind: VisualArtefactKind
    public var title: String
    public var repoIDs: [String]
    public var sourceRevisionSHAs: [String]
    public var targetRevisionSHA: String
    public var executionRunID: UUID?
    public var createdAt: Date
    public var provenance: String
    public var generationMethod: String
    public var schemaVersion: String
    public var validationStatus: CheckExecutionStatus
    public var jsonPayload: String
    public var svgMarkup: String?
    public var markdownBody: String

    public init(
        id: UUID = UUID(),
        kind: VisualArtefactKind,
        title: String,
        repoIDs: [String],
        sourceRevisionSHAs: [String],
        targetRevisionSHA: String,
        executionRunID: UUID? = nil,
        createdAt: Date = Date(),
        provenance: String = "Fleet Git Operations",
        generationMethod: String = "deterministic",
        schemaVersion: String = "1.0.0",
        validationStatus: CheckExecutionStatus = .passed,
        jsonPayload: String,
        svgMarkup: String? = nil,
        markdownBody: String
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.repoIDs = repoIDs
        self.sourceRevisionSHAs = sourceRevisionSHAs
        self.targetRevisionSHA = targetRevisionSHA
        self.executionRunID = executionRunID
        self.createdAt = createdAt
        self.provenance = provenance
        self.generationMethod = generationMethod
        self.schemaVersion = schemaVersion
        self.validationStatus = validationStatus
        self.jsonPayload = jsonPayload
        self.svgMarkup = svgMarkup
        self.markdownBody = markdownBody
    }
}

public actor VisualArtefactRegistry {
    private var artefacts: [UUID: GitVisualArtefact] = [:]
    private let storage: FleetStorage?

    public init(storage: FleetStorage? = nil) {
        self.storage = storage
    }

    public func register(_ artefact: GitVisualArtefact) {
        artefacts[artefact.id] = artefact
        try? storage?.save(artefact, namespace: "git_visual_artefacts", id: artefact.id.uuidString)
    }

    public func all() -> [GitVisualArtefact] {
        if let disk = try? storage?.loadAll(GitVisualArtefact.self, namespace: "git_visual_artefacts"), !disk.isEmpty {
            for a in disk where artefacts[a.id] == nil { artefacts[a.id] = a }
        }
        return artefacts.values.sorted { $0.createdAt > $1.createdAt }
    }

    public func export(_ artefact: GitVisualArtefact, format: ArtefactExportFormat, to directoryURL: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let slug = artefact.kind.rawValue.lowercased().replacingOccurrences(of: " ", with: "-")
        let shortID = artefact.id.uuidString.prefix(8)

        switch format {
        case .json:
            let url = directoryURL.appendingPathComponent("\(slug)-\(shortID).json")
            let data = try JSONEncoder().encode(artefact)
            try data.write(to: url, options: .atomic)
            return url
        case .markdown:
            let url = directoryURL.appendingPathComponent("\(slug)-\(shortID).md")
            try Data(artefact.markdownBody.utf8).write(to: url, options: .atomic)
            return url
        case .svg:
            let url = directoryURL.appendingPathComponent("\(slug)-\(shortID).svg")
            let svg = artefact.svgMarkup ?? defaultSVG(title: artefact.title, subtitle: "\(artefact.kind.rawValue) · \(artefact.validationStatus.rawValue)")
            try Data(svg.utf8).write(to: url, options: .atomic)
            return url
        case .html:
            let url = directoryURL.appendingPathComponent("\(slug)-\(shortID).html")
            let html = """
            <!doctype html><html><head><meta charset="utf-8"><title>\(artefact.title)</title></head>
            <body style="font-family:system-ui;background:#0d1117;color:#e6edf3;padding:24px;">
            <h1>\(artefact.title)</h1>
            <p>Kind: \(artefact.kind.rawValue) | Schema: \(artefact.schemaVersion) | Status: \(artefact.validationStatus.rawValue)</p>
            \(artefact.svgMarkup ?? "")
            <pre style="background:#161b22;padding:16px;border-radius:8px;overflow:auto;">\(artefact.markdownBody)</pre>
            </body></html>
            """
            try Data(html.utf8).write(to: url, options: .atomic)
            return url
        case .png:
            // Minimal valid 1x1 PNG fallback when CoreGraphics/AppKit rasterizer is not linked into FleetCore
            let url = directoryURL.appendingPathComponent("\(slug)-\(shortID).png")
            let pngBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="
            if let data = Data(base64Encoded: pngBase64) {
                try data.write(to: url, options: .atomic)
            }
            return url
        }
    }

    public func renderTopologySVG(snapshot: RepositoryTopologySnapshot) -> String {
        let width = 880
        let height = max(240, 80 + snapshot.nodes.count * 44)
        var lines: [String] = [
            "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(width)\" height=\"\(height)\" viewBox=\"0 0 \(width) \(height)\" style=\"background:#0d1117;border-radius:10px;\">"
        ]
        var coords: [String: (x: Int, y: Int)] = [:]
        for (idx, n) in snapshot.nodes.enumerated() {
            let col = idx % 3
            let row = idx / 3
            coords[n.id] = (60 + col * 280, 50 + row * 72)
        }
        for e in snapshot.edges {
            if let a = coords[e.sourceID], let b = coords[e.targetID] {
                let dash = e.isProposed ? " stroke-dasharray=\"6,4\"" : ""
                let stroke = e.isProposed ? "#a371f7" : "#388bfd"
                lines.append("<line x1=\"\(a.x + 110)\" y1=\"\(a.y + 18)\" x2=\"\(b.x + 110)\" y2=\"\(b.y + 18)\" stroke=\"\(stroke)\" stroke-width=\"1.6\"\(dash)/>")
            }
        }
        for n in snapshot.nodes {
            guard let p = coords[n.id] else { continue }
            let fill = n.isProtected ? "#1f3a2e" : "#161b22"
            let stroke = n.isProtected ? "#3fb950" : "#30363d"
            lines.append("<rect x=\"\(p.x)\" y=\"\(p.y)\" width=\"220\" height=\"38\" rx=\"8\" fill=\"\(fill)\" stroke=\"\(stroke)\"/>")
            lines.append("<text x=\"\(p.x + 10)\" y=\"\(p.y + 17)\" fill=\"#e6edf3\" font-family=\"monospace\" font-size=\"12\">\(escapeXML(n.label))</text>")
            lines.append("<text x=\"\(p.x + 10)\" y=\"\(p.y + 31)\" fill=\"#8b949e\" font-family=\"sans-serif\" font-size=\"10\">\(escapeXML(n.subtitle))</text>")
        }
        lines.append("</svg>")
        return lines.joined(separator: "\n")
    }

    private func defaultSVG(title: String, subtitle: String) -> String {
        """
        <svg xmlns="http://www.w3.org/2000/svg" width="640" height="120" viewBox="0 0 640 120" style="background:#0d1117;border-radius:8px;">
          <rect x="12" y="12" width="616" height="96" rx="8" fill="#161b22" stroke="#30363d"/>
          <text x="28" y="52" fill="#e6edf3" font-family="sans-serif" font-size="16" font-weight="600">\(escapeXML(title))</text>
          <text x="28" y="78" fill="#8b949e" font-family="monospace" font-size="12">\(escapeXML(subtitle))</text>
        </svg>
        """
    }

    private func escapeXML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
