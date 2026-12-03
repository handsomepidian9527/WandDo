import Foundation
import Network
import Observation
import WandDoCore

struct DiscoveredMac: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let endpoint: NWEndpoint
}

/// 用 `NWBrowser` 探索 `_wanddo._tcp`（含 AWDL / USB-C 等 peer-to-peer 介面）。
@MainActor
@Observable
final class MacBrowser {
    enum State: Equatable {
        case idle
        case searching
        /// 使用者拒絕了「本地網路」權限。
        case localNetworkDenied
        case failed(String)
    }

    private(set) var macs: [DiscoveredMac] = []
    private(set) var state: State = .idle

    /// 探索結果變動時呼叫（用來觸發自動重連）。
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: WandDoConstants.bonjourServiceType, domain: nil), using: parameters)

        browser.stateUpdateHandler = { [weak self] newState in
            MainActor.assumeIsolated { self?.handle(newState) }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.handle(results) }
        }
        self.browser = browser
        state = .searching
        browser.start(queue: .main)
    }

    func stop() {
        browser?.cancel()
        browser = nil
        macs = []
        state = .idle
    }

    /// 重新開始探索（例如使用者剛到系統設定開啟了本地網路權限）。
    func restart() {
        stop()
        start()
    }

    private func handle(_ newState: NWBrowser.State) {
        switch newState {
        case .ready:
            state = .searching
        case .waiting(let error), .failed(let error):
            // -65570 = kDNSServiceErr_PolicyDenied：本地網路權限被拒絕。
            if case .dns(let code) = error, code == -65570 {
                state = .localNetworkDenied
            } else {
                state = .failed(error.localizedDescription)
            }
        case .cancelled:
            state = .idle
        default:
            break
        }
    }

    private func handle(_ results: Set<NWBrowser.Result>) {
        // 同一台 Mac 會在多個介面（Wi-Fi、AWDL…）各出現一次，以名稱去重。
        var byName: [String: DiscoveredMac] = [:]
        for result in results {
            guard case .service(let name, _, _, _) = result.endpoint, byName[name] == nil else { continue }
            byName[name] = DiscoveredMac(name: name, endpoint: result.endpoint)
        }
        macs = byName.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        onChange?()
    }
}
