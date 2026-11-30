import SwiftUI

/// A pulsing orb that reflects conversation activity (listening / speaking).
struct OrbView: View {
    var active: Bool
    @State private var pulse = false

    var body: some View {
        ZStack {
            // Glow halo
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color.purple.opacity(active ? 0.5 : 0.15), Color.clear],
                        center: .center,
                        radius: 90
                    )
                )
                .frame(width: 240, height: 240)
                .blur(radius: active ? 30 : 10)
                .animation(.easeInOut(duration: 0.6), value: active)

            // Core orb
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color.purple.opacity(active ? 0.95 : 0.4), Color.indigo.opacity(active ? 0.7 : 0.25)],
                        center: .center,
                        radius: 60
                    )
                )
                .frame(width: 130, height: 130)
                .shadow(color: Color.purple.opacity(active ? 0.8 : 0.3), radius: active ? 25 : 8, x: 0, y: 0)
                .scaleEffect(pulse ? 1.06 : 1.0)
                .animation(.easeInOut(duration: 0.4).repeatForever(autoreverses: true), value: pulse)

            // Inner highlight
            Circle()
                .fill(Color.white.opacity(active ? 0.25 : 0.08))
                .frame(width: 60, height: 60)
                .offset(x: -14, y: -16)
        }
        .onAppear {
            pulse = active
        }
        .onChange(of: active) { _, newValue in
            pulse = newValue
        }
    }
}

/// Scrollable conversation transcript.
struct TranscriptView: View {
    let lines: [TranscriptLine]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 10) {
                    ForEach(lines) { line in
                        TranscriptBubble(line: line)
                            .id(line.id)
                    }
                }
                .padding(.horizontal, 4)
            }
            .onChange(of: lines.count) { _, _ in
                if let last = lines.last {
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A single transcript bubble (user or model).
struct TranscriptBubble: View {
    let line: TranscriptLine

    var body: some View {
        HStack(alignment: .top) {
            if line.role == .model {
                Spacer()
            }
            Text(line.text)
                .font(.body)
                .foregroundStyle(line.role == .model ? Color(white: 0.95) : Color.purple.opacity(0.9))
                .background(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(line.role == .model ? Color(white: 0.12) : Color.purple.opacity(0.18))
                )
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            if line.role == .user {
                Spacer()
            }
        }
    }
}

/// Sheet for selecting a voice model to download and load.
struct ModelPickerView: View {
    let models: [ModelInfo]
    @Binding var selection: String?

    var body: some View {
        VStack(spacing: 16) {
            Text("Select a Voice Model")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 10) {
                    ForEach(models) { model in
                        Button(action: { selection = model.id }) {
                            HStack(spacing: 12) {
                                VStack(alignment: leading, spacing: 4) {
                                    Text(model.label)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.white)
                                    Text("\(model.sizeGb) GB · \(model.description)")
                                        .font(.caption)
                                        .foregroundStyle(Color(white: 0.5))
                                        .lineLimit(2)
                                }
                                Spacer()
                                if model.id == selection {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.purple)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(model.id == selection ? Color.purple.opacity(0.25) : Color(white: 0.08))
                            )
                        }
                    }
                }
            }
            Text("Models are downloaded from Hugging Face on first load and cached locally.")
                .font(.caption)
                .foregroundStyle(Color(white: 0.45))
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding()
    }
}
