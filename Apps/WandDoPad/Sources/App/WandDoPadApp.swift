import SwiftUI

@main
struct WandDoPadApp: App {
    @State private var settings: PadSettings
    @State private var browser: MacBrowser
    @State private var session: PadSession
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let settings = PadSettings()
        let browser = MacBrowser()
        _settings = State(initialValue: settings)
        _browser = State(initialValue: browser)
        _session = State(initialValue: PadSession(settings: settings, browser: browser))
    }

    var body: some Scene {
        WindowGroup {
            RootView(session: session, settings: settings, browser: browser)
                .onAppear { browser.start() }
                .onChange(of: scenePhase) { _, phase in
                    session.scenePhaseChanged(active: phase == .active)
                    if phase == .active, browser.state == .localNetworkDenied { browser.restart() }
                }
        }
    }
}

struct RootView: View {
    let session: PadSession
    let settings: PadSettings
    let browser: MacBrowser

    var body: some View {
        Group {
            if case .connected = session.phase {
                StreamView(session: session, settings: settings)
            } else {
                ConnectView(session: session, browser: browser)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: isStreaming)
    }

    private var isStreaming: Bool {
        if case .connected = session.phase { return true }
        return false
    }
}
