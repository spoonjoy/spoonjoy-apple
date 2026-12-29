import SwiftUI

// Throwaway for spoonjoy-apple#869: a window with the same controls, by name, as Spoonjoy's sign-in and Sign Out, so the
// script that presses them can be rehearsed on a Mac that can't build Spoonjoy. It signs in to nothing.
let sessionFile = URL(fileURLWithPath: ProcessInfo.processInfo.environment["STANDIN_SESSION"] ?? "/tmp/standin-session.json")
func save(_ signedIn: Bool) {
    try? Data((signedIn ? #"{"clientID":"x","session":{}}"# : #"{"clientID":"x"}"#).utf8).write(to: sessionFile, options: .atomic)
}

@main struct Standin: App {
    @State private var signedIn = ((try? String(contentsOf: sessionFile, encoding: .utf8)) ?? "").contains("\"session\"")
    @State private var settings = false
    @State private var asking = false
    @State private var name = ""
    @State private var word = ""
    var body: some Scene {
        WindowGroup {
            VStack(spacing: 20) {
                if !signedIn {
                    TextField("Email or username", text: $name).accessibilityIdentifier("native sign-in email or username")
                    SecureField("Password", text: $word).accessibilityIdentifier("native sign-in password")
                    Button("Sign in") { signedIn = name == "quokka-user" && word == "quokka-pass"; save(signedIn) }
                        .accessibilityIdentifier("native password sign-in")
                    Text("typed \(name.count) and \(word.count)")
                } else if settings {
                    Button("Sign Out") { asking = true }.accessibilityIdentifier("settings.signout")
                } else {
                    Text("Signed in, Step output")
                }
            }
            .padding(40).frame(minWidth: 600, minHeight: 400)
            .confirmationDialog("Sign out?", isPresented: $asking) {
                Button("Sign Out", role: .destructive) { save(false); signedIn = false; settings = false }
            }
        }
        .commands { CommandGroup(replacing: .appSettings) { Button("Settings…") { settings = true }.keyboardShortcut(",") } }
    }
}
