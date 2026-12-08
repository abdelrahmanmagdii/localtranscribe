import SwiftUI

struct PermissionNoticeView: View {
    @EnvironmentObject private var permissions: PermissionManager

    var body: some View {
        if permissions.microphoneStatus != .granted || permissions.screenAudioStatus != .granted {
            VStack(alignment: .leading, spacing: 10) {
                Text("Permissions")
                    .font(.headline)
                permissionRow(
                    title: "Microphone",
                    status: permissions.microphoneStatus,
                    request: {
                        Task {
                            await permissions.requestMicrophoneAccess()
                        }
                    },
                    openSettings: permissions.openMicrophoneSettings
                )
                permissionRow(
                    title: "System audio",
                    status: permissions.screenAudioStatus,
                    request: permissions.requestScreenAudioAccess,
                    openSettings: permissions.openScreenRecordingSettings
                )
                if permissions.screenAudioStatus != .granted {
                    Text("macOS can require an app restart after Screen Recording access is granted.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
            .padding([.horizontal, .top])
        }
    }

    private func permissionRow(
        title: String,
        status: CapturePermissionStatus,
        request: @escaping () -> Void,
        openSettings: @escaping () -> Void
    ) -> some View {
        HStack {
            Label(title, systemImage: status == .granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(status == .granted ? .green : .orange)
            Spacer()
            if status != .granted {
                Button("Request", action: request)
                Button("Settings", action: openSettings)
            }
        }
        .font(.caption)
    }
}
