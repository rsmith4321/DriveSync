import SwiftUI

struct GoogleDriveSetupGuide: View {
    var onContinue: (() -> Void)? = nil

    private enum Setup: String, CaseIterable, Identifiable {
        case personal = "Personal Setup"
        case manual = "Existing Project or Workspace"
        var id: Self { self }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var setup = Setup.personal

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Google Drive Setup").font(.title2.weight(.semibold))
                Text("Create Google OAuth credentials once, then use them to sign in from ShootCal Backup.")
                    .foregroundStyle(.secondary)
                Picker("Setup method", selection: $setup) {
                    ForEach(Setup.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.top, 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)

            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if setup == .personal { personalSteps } else { manualSteps }
                    step(setup == .personal ? 3 : 6, "Sign in from ShootCal Backup",
                         "Open Connections → Connect Google Drive. Choose the downloaded client JSON or enter the Client ID and Client secret. Keep the file and secret private. Select the Drive access you need, then click Sign In with Google and complete consent in your browser.")
                    step(setup == .personal ? 4 : 7, "Check your connection",
                         "Confirm the connection appears under Connections. In a folder pair, select that connection and click Browse next to Folder in Drive. Limited access can start with an empty list. Create a new backup folder there, then run Compare to check the pair before backing up.")
                    troubleshooting
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            Divider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                if let onContinue {
                    Button("Connect Google Drive…") {
                        onContinue()
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(16)
        }
        .frame(width: 640, height: 650)
    }

    private var personalSteps: some View {
        VStack(alignment: .leading, spacing: 18) {
            step(1, "Create a Desktop app client in Personal mode",
                 "Use this setup for one Google Account. Sign in with the account whose Drive you want to use. Select an existing Personal project or create one, choose Desktop app, and continue. Download the client JSON or copy the Client ID and Client secret while Google shows them. Personal mode is tied to the account that created it and has no publishing step.",
                 linkTitle: "Open Personal Mode Setup", url: "https://console.cloud.google.com/auth/overview/personal")
            step(2, "Enable the Google Drive API",
                 "Select the same Cloud project at the top of the console. Click Enable if the API is off. If the page says Manage, the API is already enabled.",
                 linkTitle: "Open Google Drive API", url: "https://console.cloud.google.com/apis/library/drive.googleapis.com")
        }
    }

    private var manualSteps: some View {
        VStack(alignment: .leading, spacing: 18) {
            step(1, "Choose a Google Cloud project",
                 "Select an existing project you manage or create one named ShootCal Backup. Keep the same project selected throughout setup.",
                 linkTitle: "Open Google Cloud Projects", url: "https://console.cloud.google.com/cloud-resource-manager")
            link("Create a Cloud Project", "https://console.cloud.google.com/projectcreate")
                .padding(.leading, 32)
            step(2, "Enable the Google Drive API",
                 "Select your project and click Enable. If the page says Manage, the API is already enabled.",
                 linkTitle: "Open Google Drive API", url: "https://console.cloud.google.com/apis/library/drive.googleapis.com")
            step(3, "Set up Branding and Audience",
                 "In Google Auth Platform, click Get Started if needed. Enter an app name, support email, and contact email. Use Internal only for an eligible Workspace organization and an account in that organization. For External Testing, add the backup account under Audience → Test users.",
                 linkTitle: "Open Google Auth Platform Branding", url: "https://console.cloud.google.com/auth/branding")
            link("Open Audience", "https://console.cloud.google.com/auth/audience")
                .padding(.leading, 32)
            step(4, "Choose and declare the Drive scope",
                 "In Data Access, choose Add or Remove Scopes and add the scope matching the access you select in ShootCal Backup. Choose Limited for a fresh backup folder created in ShootCal Backup. Full allows browsing existing folders and comparing existing files. Google classifies full Drive access as restricted.",
                 linkTitle: "Open Data Access", url: "https://console.cloud.google.com/auth/scopes")
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("Limited") { Text("https://www.googleapis.com/auth/drive.file") }
                LabeledContent("Full") { Text("https://www.googleapis.com/auth/drive") }
            }
            .font(.system(.caption, design: .monospaced))
            .textSelection(.enabled)
            .padding(.leading, 32)
            step(5, "Create and save a Desktop app client",
                 "Open Clients → Create client, select Desktop app, enter a name, then click Create. Download the client JSON or copy the Client ID and Client secret while Google shows them.",
                 linkTitle: "Open OAuth Clients", url: "https://console.cloud.google.com/auth/clients")
        }
    }

    private var troubleshooting: some View {
        DisclosureGroup("Google sign-in troubleshooting") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Access denied or blocked").fontWeight(.semibold)
                Text("Use the creator’s account for Personal mode and a listed test user for External Testing. An External client can display an unverified app warning. Check the account and project before consenting. Workspace restrictions may require an administrator to allow the OAuth client or its scopes.")
                Text("Sign-in expires after seven days").fontWeight(.semibold)
                Text("External Testing grants for Drive expire after seven days. For scheduled backups, use a Personal project or choose Publish app for an eligible External project under Audience, then sign in again. Google may request branding details, such as a homepage and privacy policy, or scope verification.")
                Text("Folders are missing").fontWeight(.semibold)
                Text("Check which account signed in and whether you selected limited access. To work with an existing Drive folder, connect with full access. Then check the connection selected for the folder pair.")
                link("Google Auth Platform Help", "https://support.google.com/cloud/answer/15544987")
                link("Google Drive Access Scopes", "https://developers.google.com/workspace/drive/api/guides/api-specific-auth")
                link("rclone Google Drive Setup", "https://rclone.org/drive/#making-your-own-client-id")
            }
            .font(.callout)
            .padding(.top, 8)
        }
    }

    private func step(_ number: Int, _ title: String, _ detail: String,
                      linkTitle: String? = nil, url: String? = nil) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number).")
                .fontWeight(.semibold)
                .frame(width: 22, alignment: .leading)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                if let linkTitle, let url { link(linkTitle, url) }
            }
        }
    }

    private func link(_ title: String, _ url: String) -> some View {
        Link(title, destination: URL(string: url)!).font(.callout)
    }
}
