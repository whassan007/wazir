import SwiftUI
import WazirControlCenterCore

struct OverviewStudioView: View {
    let store: ControlCenterStore
    
    var body: some View {
        List {
            Section("Machines") {
                HStack {
                    Text("Total")
                    Spacer()
                    Text("\(store.overview?.machines.total ?? 0)")
                }
            }
            
            Section("Models") {
                HStack {
                    Text("Total")
                    Spacer()
                    Text("\(store.overview?.models.total ?? 0)")
                }
            }
            
            Section("Endpoints") {
                HStack {
                    Text("Total")
                    Spacer()
                    Text("\(store.overview?.endpoints.total ?? 0)")
                }
            }
            
            Section("Runs") {
                HStack {
                    Text("Total")
                    Spacer()
                    Text("\(store.overview?.runs.total ?? 0)")
                }
            }
        }
        .navigationTitle("Overview")
    }
}

struct FleetTableView: View {
    let store: ControlCenterStore
    
    var body: some View {
        List(store.machines) { machine in
                HStack {
                    Text(machine.name)
                    Spacer()
                    Text(machine.status)
                }
                .onTapGesture {
                    store.inspect(title: machine.name, value: machine)
                }
            }
        .navigationTitle("Fleet")
    }
}

struct ModelsMatrixView: View {
    let store: ControlCenterStore
    
    var body: some View {
        List(store.models) { model in
                HStack {
                    Text(model.modelId)
                    Spacer()
                    Text(model.state)
                }
            }
        .navigationTitle("Models")
    }
}

struct EndpointsView: View {
    let store: ControlCenterStore
    
    var body: some View {
        List {
            ForEach(store.endpoints) { endpoint in
                HStack {
                    VStack(alignment: .leading) {
                        Text(endpoint.id)
                        Text(endpoint.url)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button("Test") {
                        Task {
                            await store.testEndpoint(id: endpoint.id)
                        }
                    }
                }
            }
        }
        .navigationTitle("Endpoints")
    }
}

struct RunsListView: View {
    let store: ControlCenterStore
    
    var body: some View {
        List(store.runs, id: \.id) { (run: RunDTO) in
                HStack {
                    VStack(alignment: .leading) {
                        Text(run.id)
                        Text(run.pattern)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Text(run.status)
                }
                .onTapGesture {
                    Task {
                        await store.loadRunReplay(id: run.id)
                    }
                }
            }
        .navigationTitle("Runs")
    }
}

struct OptimizationLabView: View {
    let store: ControlCenterStore
    
    var body: some View {
        List {
            ForEach(store.recommendations) { recommendation in
                HStack {
                    VStack(alignment: .leading) {
                        Text(recommendation.title)
                        Text(recommendation.category)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Text("\(recommendation.estimatedImprovement)%")
                }
            }
        }
        .navigationTitle("Optimization Lab")
    }
}

struct AiAnalystView: View {
    @Bindable var store: ControlCenterStore
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextField("Ask...", text: $store.analystQuestion)
                .textFieldStyle(RoundedBorderTextFieldStyle())
            
            Button("Ask") {
                Task {
                    await store.askAnalyst()
                }
            }
            
            if let answer = store.analystAnswer {
                Text(answer.summary)
                    .padding()
                    .background(Color.gray.opacity(0.1))
                    .cornerRadius(8)
            }
        }
        .padding()
        .navigationTitle("AI Analyst")
    }
}
