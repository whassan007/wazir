import SwiftUI
import WazirControlCenterCore

struct FleetUniverseCanvasView: View {
    let store: ControlCenterStore
    
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [.init(.flexible()), .init(.flexible()), .init(.flexible())], spacing: 20) {
                ForEach(store.machines) { machine in
                    MachineCardView(machine: machine)
                        .onTapGesture {
                            store.inspect(title: machine.name, value: machine)
                        }
                }
            }
            .padding()
        }
        .toolbar {
            ToolbarItem {
                Button("Discover Fleet") {
                    Task {
                        await store.discoverFleet()
                    }
                }
            }
        }
        .overlay {
            EmptyView()
        }
    }
}

struct MachineCardView: View {
    let machine: MachineDTO
    
    var body: some View {
        VStack(spacing: 12) {
            Text(machine.name)
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.gray.opacity(0.1))
                .cornerRadius(8)
            
            Text(machine.status)
                .font(.caption)
                .foregroundColor(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(Color.gray.opacity(0.1))
                .cornerRadius(6)
        }
        .frame(maxWidth: .infinity)
        .background(Color.white)
        .cornerRadius(8)
        .shadow(radius: 4)
    }
}
