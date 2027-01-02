import SwiftUI

/// Settings → Spotify: the same steps as docs/spotify.md.
struct SpotifyPage: View {
  @EnvironmentObject private var model: PreferencesModel
  @ObservedObject var account = SpotifyAccount.shared
  @State private var copied = false
  private let field = TextSetting(.spotifyClientID, \.spotifyClientID)

  var body: some View {
    if Addons.own.contains(where: { $0.hasSpotify }) {
      Section { Row(.spotify) { Text("Through an add-on of yours").quiet() } } footer: { Note(Self.use) }
    } else {
      Section {
        Row(.spotifyGuide) {
          HStack {
            Button("Open Guide") { Self.open("https://github.com/\(Home.repository)/blob/main/docs/spotify.md") }
            Button("Open Spotify’s Dashboard") { Self.open("https://developer.spotify.com/dashboard") }
          }.buttonStyle(SmallButton())
        }
        Row(.spotifyRedirect) {
          HStack {
            Text(SpotifyAccount.redirect).font(.callout.monospaced()).textSelection(.enabled).fixedSize()
            Button(copied ? "Copied" : "Copy") {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(SpotifyAccount.redirect, forType: .string)
              copied = true
            }.buttonStyle(SmallButton()).accessibilityLabel("Copy the Redirect URI")
          }
        }
        Entry(.spotifyClientID, \.spotifyClientID, prompt: "32 letters and digits", width: 300)
      } header: {
        Text("Your app at Spotify")
      } footer: {
        Note("Spotify wants everyone to use an app of their own, and its owner to have Premium.")
      }
      Section {
        Row(.spotify) {
          HStack {
            Text(status).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            button.buttonStyle(SmallButton())
          }
        }
      } footer: {
        Note((account.state == .waiting ? "Your browser says INVALID_CLIENT? Then the Client ID or the Redirect URI isn’t the same at Spotify.\n" : "") + Self.use
          + " The sign-in stays in this Mac’s Keychain. Spotify ends it after six months; then connect again.")
      }.onAppear { account.look() }
    }
  }
  private static let use = "Type sp and a space in the launcher for your playlists, or sp and a few words to search. ↩ plays, ⌘↩ adds to the queue, ⌥↩ adds to a playlist."
  private static func open(_ address: String) { NSWorkspace.shared.open(URL(string: address)!) }
  private var status: String {
    switch account.state {
    case .off: "Not connected"
    case .waiting: "Waiting for your browser…"
    case .connected: "Connected"
    case .failed(let why): why
    }
  }
  @ViewBuilder private var button: some View {
    switch account.state {
    case .connected: Button("Disconnect") { account.disconnect() }
    case .waiting: Button("Cancel") { account.cancel() }
    case .off, .failed:
      Button("Connect…") {
        model.commitAll()  // the Client ID may only just have been pasted
        if model.refusals[Setting.spotifyClientID.id] == nil { account.signIn() }
      }.disabled(model.text(field).trimmingCharacters(in: .whitespaces).isEmpty)
    }
  }
}
