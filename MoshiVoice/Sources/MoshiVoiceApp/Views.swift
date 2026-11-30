import SwiftUI

/// A pulsing orb that reflects conversation activity (listening / speaking).
struct OrbView: View {
    var active: Bool
    @State private var pulse = false
    
    var body: some View {
        ZStack {
            Circle()
                .fill(active ? Color.purple : Color.gray)
                .frame(width: 80, height: 80)
                .shadow(color: active ? .purple.opacity(0.5) : .black.opacity(0.3), radius: 15)
                .scaleEffect(pulse ? 1.1 : 1.0)
            Circle()
                .strokeBorder(active ? Color.purple.opacity(0.7) : Color.gray.opacity(0.7), lineWidth: 3)
                .frame(width: 80, height: 80)
            if active {
                Spacer()
                    .frame(width: 20, height: 20)
            }
        }
        .onAppear {
            withAnimation(Animation.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}

/// Transcript view with scrolling support.
struct TranscriptView: View {
    @EnvironmentObject var connection: Connection
    @State private var transcriptHeight: CGFloat = 0
    let maxLines: Int = 20
    
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(connection.transcript) { item in
                        TranscriptBubble(item: item)
                            .id(item.id)
                    }
                    .id("bottom")
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 12)
            }
            .frame(maxHeight: .infinity)
            .onChange(of: connection.transcript.count) { _ in
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }
}

/// Individual transcript bubble with role-based styling.
struct TranscriptBubble: View {
    let item: TranscriptLine
    
    var body: some View {
        HStack {
            if item.role == "user" {
                Spacer(minLength: 0)
            }
            
            VStack(alignment: item.role == "user" ? .trailing : .leading, spacing: 4) {
                Text(item.role.uppercased())
                    .font(.caption2)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                
                Text(item.text)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(nil)
            }
            .frame(maxWidth: item.role == "user" ? nil : 280, alignment: item.role == "user" ? .trailing : .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(item.role == "user" ? Color.indigo.opacity(0.15) : Color.secondary.opacity(0.1))
            .cornerRadius(12)
            
            if item.role == "user" {
                Spacer(minLength: 0)
            }
        }
    }
}

/// Model picker sheet view.
struct ModelPickerView: View {
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var connection: Connection
    @State private var selectedModelId: String?
    
    var body: some View {
        VStack(spacing: 20) {
            Text("Select Model")
                .font(.title)
                .fontWeight(.bold)
                .foregroundStyle(.white)
            
            LazyVGrid(columns: [
                GridItem(.flexible()),
                GridItem(.flexible())
            ], spacing: 16) {
                ForEach(Array(connection.models.enumerated()), id: \.element.id) { index, model in
                    Button(action: {
                        dismiss()
                        connection.selectedModelId = model.id
                    }) {
                        ModelCellView(model: model, isSelected: connection.selectedModelId == model.id)
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
            }
        }
        .frame(width: 400, height: 350)
    }
}

struct ModelCellView: View {
    let model: ModelInfo
    let isSelected: Bool
    
    var body: some View {
        HStack {
            Text(model.name)
                .font(.headline)
                .foregroundStyle(.white)
            
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        }
    }
}

/// Detached model picker for external presentation.
struct ModelPickerViewExternal: View {
    let models: [ModelInfo]
    let onSelect: (String) -> Void
    
    @State private var selectedModel: String?
    
    var body: some View {
        VStack(spacing: 20) {
            Text("Select Model")
                .font(.title)
                .fontWeight(.bold)
                .foregroundStyle(.white)
            
            LazyVGrid(columns: [
                GridItem(.flexible()),
                GridItem(.flexible())
            ], spacing: 16) {
                ForEach(Array(models.enumerated()), id: \.element.id) { index, model in
                    Button(action: {
                        onSelect(model.id)
                    }) {
                        ModelCellView(model: model, isSelected: selectedModel == model.id)
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
            }
        }
        .frame(width: 400, height: 350)
    }
}
