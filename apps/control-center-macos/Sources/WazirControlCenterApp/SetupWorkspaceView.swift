import SwiftUI
import WazirControlCenterCore

struct SetupWorkspaceView: View {
    @Bindable var store: ControlCenterStore
    
    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                // Header
                VStack(alignment: .leading, spacing: 8) {
                    Text("Setup & Local AI Providers")
                        .font(.title2)
                        .fontWeight(.semibold)
                    
                    Text("Extract non-secret config from Gemini, Claude, Codex, Ollama, MLX & Wazir, verify endpoints, and save to ~/.wazir/studio-setup.json")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                
                // Action Bar
                HStack(spacing: 12) {
                    Button("Scan Local AI Tools") {
                        Task { await store.extractLocalSetup() }
                    }
                    .disabled(store.isExtractingSetup)
                    
                    Button("Verify All") {
                        Task { await store.verifySetup() }
                    }
                    .disabled(store.isVerifyingSetup)
                    
                    Button("Save Setup") {
                        Task { await store.saveSetup() }
                    }
                    .disabled(store.isSavingSetup)
                    
                    if store.isExtractingSetup || store.isVerifyingSetup || store.isSavingSetup {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                
                if let statusMessage = store.setupStatusMessage {
                    Text(statusMessage)
                        .foregroundColor(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Color.gray.opacity(0.1))
                        .cornerRadius(8)
                }
                
                // Saved Profile Summary
                if let profile = store.setupProfile {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Setup File: \(store.setupFilePath)")
                                .font(.caption)
                            
                            HStack(spacing: 12) {
                                Text("Saved: \(profile.savedAt)")
                                    .font(.caption)
                                
                                if let lastVerifiedAt = profile.lastVerifiedAt {
                                    Text("Verified: \(lastVerifiedAt)")
                                        .font(.caption)
                                }
                            }
                        }
                        
                        Spacer()
                    }
                    .padding(12)
                    .background(Color.gray.opacity(0.1))
                    .cornerRadius(8)
                }
                
                // Providers Grid
                if let providers = store.setupProfile?.providers, !providers.isEmpty {
                    Text("Local AI Providers")
                        .font(.headline)
                    
                    LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 16) {
                        ForEach(providers) { provider in
                            SetupProviderView(provider: provider, store: store)
                        }
                    }
                }
                
                // Fleet Nodes Section
                if let nodes = store.setupProfile?.fleetNodes, !nodes.isEmpty {
                    Text("Fleet Nodes")
                        .font(.headline)
                    
                    ForEach(nodes) { node in
                        SetupFleetNodeView(node: node, store: store)
                    }
                }
            }
            .padding()
        }
        .background(StudioTheme.canvasBg)
    }
}

private struct SetupProviderView: View {
    let provider: SetupProviderEntryDTO
    @Bindable var store: ControlCenterStore
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(provider.name)
                    .font(.headline)
                
                Spacer()
                
                statusBadge
            }
            
            Text(provider.category)
                .font(.caption)
                .foregroundColor(.secondary)
            
            if provider.authConfigured {
                Text("Auth Configured")
                    .font(.caption2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.blue.opacity(0.1))
                    .cornerRadius(4)
            }
            
            if !provider.detectedModels.isEmpty {
                HStack {
                    Text("Models:")
                        .font(.caption)
                    
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(provider.detectedModels.prefix(4), id: \.self) { model in
                                Text(model)
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.gray.opacity(0.1))
                                    .cornerRadius(4)
                            }
                        }
                    }
                }
            }
            
            HStack {
                Text("Latency: \(provider.latencyMs ?? 0)ms")
                    .font(.caption)
                
                Spacer()
                
                Toggle("", isOn: Binding(
                    get: { provider.enabled },
                    set: { _ in store.toggleProvider(id: provider.id) }
                ))
                .labelsHidden()
            }
        }
        .padding(12)
        .background(Color.gray.opacity(0.05))
        .cornerRadius(8)
    }
    
    private var statusBadge: some View {
        switch provider.verificationStatus {
        case "verified":
            Text("Verified")
                .font(.caption2)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.green.opacity(0.1))
                .foregroundColor(.green)
                .cornerRadius(4)
        case "configured":
            Text("Configured")
                .font(.caption2)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.cyan.opacity(0.1))
                .foregroundColor(.cyan)
                .cornerRadius(4)
        case "configured_offline":
            Text("Offline")
                .font(.caption2)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.orange.opacity(0.1))
                .foregroundColor(.orange)
                .cornerRadius(4)
        default:
            Text("Not Found")
                .font(.caption2)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.gray.opacity(0.1))
                .foregroundColor(.gray)
                .cornerRadius(4)
        }
    }
}

private struct SetupFleetNodeView: View {
    let node: SetupFleetNodeEntryDTO
    @Bindable var store: ControlCenterStore
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(node.name)
                    .font(.headline)
                
                Spacer()
                
                statusBadge
            }
            
            Text(node.endpointUrl)
                .font(.caption)
                .foregroundColor(.secondary)
            
            HStack {
                Text("Runtime: \(node.runtime)")
                    .font(.caption)
                
                Text("Models: \(node.models.count)")
                    .font(.caption)
                
                Spacer()
                
                Text("Latency: \(node.latencyMs ?? 0)ms")
                    .font(.caption)
            }
            
            Toggle("", isOn: Binding(
                get: { node.enabled },
                set: { _ in store.toggleFleetNode(id: node.id) }
            ))
            .labelsHidden()
        }
        .padding(12)
        .background(Color.gray.opacity(0.05))
        .cornerRadius(8)
    }
    
    private var statusBadge: some View {
        switch node.verificationStatus {
        case "verified":
            Text("Verified")
                .font(.caption2)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.green.opacity(0.1))
                .foregroundColor(.green)
                .cornerRadius(4)
        case "configured":
            Text("Configured")
                .font(.caption2)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.cyan.opacity(0.1))
                .foregroundColor(.cyan)
                .cornerRadius(4)
        default:
            Text("Not Verified")
                .font(.caption2)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.gray.opacity(0.1))
                .foregroundColor(.gray)
                .cornerRadius(4)
        }
    }
}
