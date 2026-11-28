import AuthenticationServices
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.webAuthenticationSession) private var webAuth
    @State private var clientIDDraft = ""
    @State private var showSetup = false
    @State private var confirmClear = false

    var body: some View {
        @Bindable var settings = app.settings
        NavigationStack {
            Form {
                account

                Section("Playback") {
                    Picker("Default quality", selection: $settings.quality) {
                        Text("Automatic").tag(0)
                        Text("4K").tag(2160)
                        Text("1440p").tag(1440)
                        Text("1080p").tag(1080)
                        Text("720p").tag(720)
                        Text("480p").tag(480)
                    }
                    Toggle(isOn: $settings.allowAV1) {
                        VStack(alignment: .leading) {
                            Text("Use AV1 for 4K")
                            Text(StreamPlan.supportsAV1 ? "This iPad decodes AV1 in hardware." : "This iPad has no AV1 hardware, so Lumen uses H.264 (up to 1080p).")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Picker("Speed", selection: $settings.speed) {
                        ForEach([0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { s in Text(s == 1 ? "Normal" : "\(String(format: "%g", s))×").tag(s) }
                    }
                    Picker("Double-tap skips", selection: $settings.skipInterval) {
                        Text("5 seconds").tag(5.0)
                        Text("10 seconds").tag(10.0)
                        Text("15 seconds").tag(15.0)
                        Text("30 seconds").tag(30.0)
                    }
                    Toggle("Autoplay next video", isOn: $settings.autoplay)
                    Toggle("Resume where you left off", isOn: $settings.resume)
                    Toggle(isOn: $settings.backgroundPlayback) {
                        VStack(alignment: .leading) {
                            Text("Background playback")
                            Text("Keep listening with the screen off or in other apps.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    Toggle("Skip sponsor segments", isOn: $settings.sponsorBlock)
                    if settings.sponsorBlock {
                        ForEach(SponsorCategory.allCases) { category in
                            Picker(selection: Binding(get: { settings.action(for: category) }, set: { settings.setAction($0, for: category) })) {
                                ForEach(SponsorAction.allCases) { Text($0.title).tag($0) }
                            } label: {
                                HStack(spacing: 10) {
                                    Circle().fill(category.color).frame(width: 10, height: 10)
                                    Text(category.title)
                                }
                            }
                        }
                    }
                } header: {
                    Text("SponsorBlock")
                } footer: {
                    Text("Segments come from the SponsorBlock community. Lumen looks them up by a partial hash, so the server never learns what you watch.")
                }

                Section("Captions") {
                    Toggle("Show captions when available", isOn: $settings.captions)
                    Picker("Language", selection: $settings.captionLanguage) {
                        ForEach(["en", "es", "fr", "de", "it", "pt", "ja", "ko", "zh-Hans", "hi", "ar", "ru", "nl", "sv", "pl", "tr"], id: \.self) { code in
                            Text(Locale.current.localizedString(forLanguageCode: code) ?? code).tag(code)
                        }
                    }
                    VStack(alignment: .leading) {
                        Text("Size")
                        Slider(value: $settings.captionSize, in: 0.75...1.75, step: 0.25)
                        CaptionView(text: "This is how captions look", scale: settings.captionSize)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(.black, in: .rect(cornerRadius: 12))
                    }
                }

                Section("Feeds") {
                    Toggle("Hide Shorts", isOn: $settings.hideShorts)
                    Toggle("Show dislike counts", isOn: $settings.dislikes)
                }

                Section("Appearance") {
                    Toggle("Ambient colors from the video", isOn: $settings.ambient)
                    Picker("Accent", selection: $settings.accent) {
                        ForEach(AccentChoice.allCases) { choice in
                            Label { Text(choice.title) } icon: { Image(systemName: "circle.fill").foregroundStyle(choice.color) }
                                .tag(choice)
                        }
                    }
                }

                Section("Privacy") {
                    Toggle("Pause watch history", isOn: $settings.pauseHistory)
                    Button("Clear watch history", role: .destructive) { confirmClear = true }
                }

                Section {
                    LabeledContent("Ads and promos blocked", value: "\(app.library.adsBlockedTotal)")
                    LabeledContent("Sponsor segments skipped", value: "\(app.library.segmentsSkippedTotal)")
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")
                } header: {
                    Text("About Lumen")
                } footer: {
                    Text("Lumen plays videos with Apple's own player straight from YouTube's servers, so video ads are never loaded. Ad and shopping shelves are removed from every feed. Browsing doesn't use your Google account.")
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Clear all watch history on this iPad?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear history", role: .destructive) { app.library.clearHistory() }
            }
            .sheet(isPresented: $showSetup) { GoogleSetupGuide() }
        }
        .onAppear { clientIDDraft = app.auth.isConfigured ? app.auth.clientID : "" }
    }

    @ViewBuilder private var account: some View {
        let auth = app.auth
        Section {
            if let account = auth.account {
                HStack(spacing: 14) {
                    Avatar(url: account.picture, size: 54, name: account.name)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(account.name).font(.headline)
                        if let email = account.email { Text(email).font(.subheadline).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Button("Sign out", role: .destructive) { app.signOut() }
                        .buttonStyle(.glass)
                }
                .padding(.vertical, 4)
                Button {
                    Task { await app.subscriptions.refresh(force: true) }
                } label: {
                    Label("Sync subscriptions now", systemImage: "arrow.triangle.2.circlepath")
                }
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 14) {
                        Image(systemName: "person.crop.circle.badge.checkmark")
                            .font(.system(size: 36))
                            .foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sign in with Google").font(.headline)
                            Text("Brings your subscriptions, playlists and likes. Your password goes only to Google.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    if auth.isConfigured {
                        Button {
                            Task {
                                await auth.signIn(with: webAuth)
                                await app.signedIn()
                            }
                        } label: {
                            HStack {
                                if auth.isWorking { ProgressView() }
                                Text("Continue with Google").fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                        .disabled(auth.isWorking)
                        .accessibilityIdentifier("google-sign-in")
                    } else {
                        Text("Sign-in needs a free Google Cloud client ID, made once. It takes about five minutes.")
                            .font(.callout)
                        Button { showSetup = true } label: { Label("Show me how", systemImage: "list.number") }
                            .buttonStyle(.glass)
                    }
                    if let error = auth.lastError {
                        Text(error).font(.callout).foregroundStyle(.red)
                    }
                }
                .padding(.vertical, 6)
            }
        } header: {
            Text("Account")
        }

        if !auth.builtInClientID && !auth.isSignedIn {
            Section {
                TextField("1234567890-abc.apps.googleusercontent.com", text: $clientIDDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.callout.monospaced())
                    .onSubmit { auth.clientID = clientIDDraft }
                Button("Save client ID") { auth.clientID = clientIDDraft }
                    .disabled(!clientIDDraft.trimmingCharacters(in: .whitespaces).hasSuffix(".apps.googleusercontent.com"))
            } header: {
                Text("Google client ID")
            } footer: {
                Text("An iOS client ID from Google Cloud. It isn't a secret.")
            }
        }
    }
}

private struct GoogleSetupGuide: View {
    @Environment(\.dismiss) private var dismiss

    private let steps: [(String, String)] = [
        ("Open Google Cloud", "On any device, go to console.cloud.google.com and sign in with the Google account you use for YouTube."),
        ("Make a project", "Create a project. Any name works, for example “Lumen”."),
        ("Turn on the YouTube API", "In APIs & Services → Library, find “YouTube Data API v3” and press Enable."),
        ("Set up the consent screen", "In Google Auth Platform (or OAuth consent screen), choose External, fill in the app name and your email, and add yourself under Audience → Test users. Then press Publish app so sign-in doesn't expire every week; Google will show an “unverified app” warning you can pass because it's your own app."),
        ("Create the client ID", "In Clients (or Credentials → Create credentials → OAuth client ID), pick iOS. For the bundle ID enter io.github.kingbennet800.lumen. Create it."),
        ("Paste it here", "Copy the Client ID (it ends in .apps.googleusercontent.com) and paste it into Settings → Google client ID. Or save it as the GOOGLE_CLIENT_ID variable on the GitHub repo so new builds have it built in."),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .top, spacing: 16) {
                            Text("\(i + 1)")
                                .font(.headline.monospacedDigit())
                                .frame(width: 36, height: 36)
                                .glassEffect(.regular.tint(Color.lumenAccent.opacity(0.5)), in: .circle)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(step.0).font(.headline)
                                Text(step.1).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassEffect(.regular, in: .rect(cornerRadius: 22))
                    }
                    Link(destination: URL(string: "https://console.cloud.google.com/apis/library/youtube.googleapis.com")!) {
                        Label("Open Google Cloud", systemImage: "safari")
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                }
                .padding(24)
            }
            .navigationTitle("Set up Google sign-in")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
