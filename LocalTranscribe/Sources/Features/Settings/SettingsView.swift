import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        Form {
            Section("Transcription") {
                Picker("Whisper model", selection: $appState.whisperModel) {
                    ForEach(WhisperModelChoice.allCases) { choice in
                        Text(choice.displayName).tag(choice.rawValue)
                    }
                }
                HStack {
                    Label(appState.whisperModelStatusMessage, systemImage: appState.isWhisperModelAvailable ? "checkmark.circle.fill" : "exclamationmark.circle")
                        .foregroundStyle(appState.isWhisperModelAvailable ? .green : .orange)
                    Spacer()
                    if appState.isWhisperModelDownloadInProgress {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Button("Download Model") {
                        appState.downloadWhisperModel()
                    }
                    .disabled(appState.isWhisperModelAvailable || appState.isWhisperModelDownloadInProgress)
                }
                Text("The first download uses the Argmax Hugging Face repository. Later transcription runs use the local cache.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Summarization") {
                TextField("LLM endpoint", text: $appState.llmEndpoint)
                TextField("LLM model", text: $appState.llmModel)
                Toggle("Summarize after each meeting", isOn: $appState.autoSummarize)
                Text("Only loopback endpoints are accepted. The default is Ollama on localhost.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
        .frame(width: 560)
        .task {
            appState.refreshWhisperModelStatus()
        }
        .onChange(of: appState.whisperModel) {
            saveSettings()
        }
        .onChange(of: appState.llmEndpoint) {
            saveSettings()
        }
        .onChange(of: appState.llmModel) {
            saveSettings()
        }
        .onChange(of: appState.autoSummarize) {
            saveSettings()
        }
    }

    private func saveSettings() {
        Task {
            await appState.saveSettings()
        }
    }
}
