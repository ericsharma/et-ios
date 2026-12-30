import ETCore
import CryptoKit
import Network
import SwiftUI
import WebKit

/// ⋯ → Browser (PLAN-lan L4): the home LAN's web pages (`http://seerr.local`,
/// …) through a machine's etd, from anywhere. A web view per machine with
/// its own cookies; its traffic goes through `LanProxy`.
struct BrowserScreen: View {
    let session: SessionController
    let done: () -> Void
    @State private var browser: LanBrowser
    @FocusState private var editing: Bool
    @Environment(\.scenePhase) private var scenePhase

    init(session: SessionController, done: @escaping () -> Void) {
        self.session = session
        self.done = done
        _browser = State(initialValue: LanBrowser(hosts: { session.directHosts() }, waiting: { session.unconnectedMachines() },
                                                  log: { session.log.add($0) }))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if browser.current != nil {
                    addressBar
                    if let problem = browser.problem {
                        Text(problem)
                            .font(.caption).foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.bottom, 6)
                    }
                    Divider()
                }
                content
            }
            .navigationTitle(browser.pageTitle ?? "Browser")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done", action: done) }
                if browser.machines.count > 1 {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            ForEach(browser.machines) { machine in
                                Button(machine.name) { browser.select(machine) }
                            }
                        } label: {
                            Label(browser.current?.name ?? "Machine", systemImage: "desktopcomputer")
                        }
                    }
                }
                if browser.current != nil {
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button("Back", systemImage: "chevron.backward") { browser.webView?.goBack() }
                            .disabled(!browser.canGoBack || browser.showingPages)
                        Button("Forward", systemImage: "chevron.forward") { browser.webView?.goForward() }
                            .disabled(!browser.canGoForward || browser.showingPages)
                        Spacer()
                        Button("Pages", systemImage: "list.bullet") { browser.showingPages.toggle() }
                            .disabled(!browser.hasPage)
                        Button(browser.isLoading ? "Stop" : "Reload", systemImage: browser.isLoading ? "xmark" : "arrow.clockwise") {
                            if browser.isLoading { browser.webView?.stopLoading() } else { browser.reload() }
                        }
                        .disabled(!browser.hasPage)
                    }
                }
            }
        }
        .task {
            // A port of an agent's machine, opened on this iPhone (Board #452).
            if let page = session.browserPage {
                session.browserPage = nil
                browser.openLocal(page.url, machine: page.machine)
            }
            await browser.load()
        }
        .onDisappear { browser.close() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { browser.wentToBackground() }
            if phase == .active { browser.resume() }
        }
        .onChange(of: browser.pageURL) { _, url in
            if !editing { browser.address = url }
        }
    }

    private var addressBar: some View {
        HStack(spacing: 8) {
            TextField("seerr.local, 192.168.0.51:8080, …", text: $browser.address)
                .textFieldStyle(.roundedBorder)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($editing)
                .onSubmit { browser.open(browser.address) }
            if browser.isLoading {
                ProgressView()
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    @ViewBuilder private var content: some View {
        if browser.machines.isEmpty, session.localPorts.open.isEmpty {
            ContentUnavailableView {
                if browser.loading {
                    Label { Text("Asking the machines…") } icon: { ProgressView() }
                } else {
                    Label("No LAN pages", systemImage: "globe")
                }
            } description: {
                if !browser.loading {
                    Text("No machine offers LAN pages. On a machine at home, set etd's forward list and bookmarks (services.etd.forward).")
                }
                Text(browser.report.map { "\($0.name): \($0.status)" }.joined(separator: "\n"))
                    .font(.footnote)
            } actions: {
                if !browser.loading {
                    Button("Try again") { Task { await browser.load() } }
                }
            }
        } else {
            ZStack {
                if let webView = browser.webView {
                    WebViewHost(webView: webView).id(ObjectIdentifier(webView))
                }
                if browser.showingPages {
                    pages
                }
            }
        }
    }

    private var pages: some View {
        List {
            // Ports of agents' machines open on this iPhone (Board #452).
            if !session.localPorts.open.isEmpty {
                Section {
                    ForEach(session.localPorts.open) { item in
                        HStack {
                            Button {
                                editing = false
                                browser.openLocal(LocalLink.onDevice(item.url, local: item.port) ?? item.url, machine: item.machine)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Port \(item.port) of \(item.machine)").foregroundStyle(.primary)
                                    Text("\(item.session) · until \(item.until.formatted(date: .omitted, time: .shortened))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button("Close", role: .destructive) {
                                Task { await session.localPorts.close(item, host: session.directHosts()[item.machine]) }
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                } header: {
                    Text("Open on this iPhone")
                } footer: {
                    Text("Each closes when its session ends, or after an hour.")
                }
            }
            Section {
                ForEach(browser.current?.pages ?? []) { page in
                    Button {
                        editing = false
                        browser.open(page.url)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(page.name).foregroundStyle(.primary)
                            Text(page.url).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("On \(browser.current?.name ?? "")'s network")
            } footer: {
                if !browser.unanswered.isEmpty {
                    Text("Not answering: \(browser.unanswered.joined(separator: ", "))")
                }
            }
        }
    }
}

/// The browser's state: which machines offer LAN pages, the chosen one's
/// proxy and web view.
@MainActor @Observable
final class LanBrowser {
    struct Machine: Identifiable {
        let name: String
        let host: IrohHost
        let pages: [LanPage]
        var id: String { name }
    }

    /// Machines with LAN pages, by name, and the one a local port was
    /// opened on (Board #452).
    private(set) var machines: [Machine] = []
    /// The machine of a port opened on this device: it stays in `machines`.
    @ObservationIgnored private var localMachine: String?
    private(set) var unanswered: [String] = []
    /// Every machine of the network and what it said ("16 pages", "no
    /// pages", an error, "connecting…").
    private(set) var report: [(name: String, status: String)] = []
    private(set) var loading = false
    private(set) var current: Machine?
    private(set) var webView: WKWebView?
    /// The bookmark list over the page.
    var showingPages = true
    /// The address field's text.
    var address = ""
    /// The page's URL, as the web view reports it.
    private(set) var pageURL = ""
    private(set) var pageTitle: String?
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var isLoading = false
    private(set) var problem: String?
    var hasPage: Bool { webView?.url != nil }

    @ObservationIgnored private let hosts: @MainActor () -> [String: IrohHost]
    @ObservationIgnored private let waiting: @MainActor () -> [String: String]
    @ObservationIgnored private let log: @MainActor (String) -> Void
    @ObservationIgnored private var proxy: LanProxy?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var navigation: NavigationRelay?
    @ObservationIgnored private var inBackground = false
    /// The last reason the proxy gave for a page it couldn't open.
    @ObservationIgnored private var proxyProblem: String?

    init(hosts: @escaping @MainActor () -> [String: IrohHost], waiting: @escaping @MainActor () -> [String: String],
         log: @escaping @MainActor (String) -> Void) {
        self.hosts = hosts
        self.waiting = waiting
        self.log = log
    }

    /// Asks every machine for its LAN pages; picks the first that has some.
    /// While none has any and some are still connecting (right after the
    /// app starts), asks again every 3 s, for up to 30 s.
    func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        for _ in 0..<10 {
            await ask()
            guard machines.isEmpty, !waiting().isEmpty else { break }
            try? await Task.sleep(for: .seconds(3))
            if Task.isCancelled { break }
        }
    }

    private func ask() async {
        var found: [Machine] = []
        var failed: [String] = []
        var said: [String: String] = waiting()
        // One task per machine, awaited in turn; no task group (build
        // 202612171627 crashed in a task group's offer while asking).
        let calls = hosts().map { name, host in (name, host, Task { try await host.lanBookmarks() }) }
        for (name, host, call) in calls {
            switch await call.result {
            case .success(let pages) where !pages.isEmpty:
                found.append(Machine(name: name, host: host, pages: pages))
                said[name] = "\(pages.count) pages"
            case .success:
                said[name] = "no pages"
            case .failure(let error):
                failed.append(name)
                said[name] = error.localizedDescription
                log("Browser: \(name): \(error.localizedDescription)")
            }
        }
        if let local = localMachine, !found.contains(where: { $0.name == local }), let host = hosts()[local] {
            found.append(Machine(name: local, host: host, pages: []))
        }
        machines = found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        unanswered = failed.sorted()
        report = said.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }.map { ($0.key, $0.value) }
        log("Browser: " + report.map { "\($0.name) \($0.status)" }.joined(separator: "; "))
        if current == nil || !machines.contains(where: { $0.name == current?.name }), let first = machines.first {
            select(first)
        }
    }

    /// A port of `name` opened on this device (Board #452): that machine,
    /// and the page at once. Its proxy sends `localhost` there through etd.
    func openLocal(_ url: URL, machine name: String) {
        guard let host = hosts()[name] else {
            problem = "\(name) is not connected"
            return
        }
        localMachine = name
        let machine = machines.first { $0.name == name } ?? Machine(name: name, host: host, pages: [])
        if !machines.contains(where: { $0.name == name }) { machines.append(machine) }
        problem = nil
        showingPages = false
        address = url.absoluteString
        if current?.name == name, webView != nil {
            webView?.load(URLRequest(url: url))
            return
        }
        close()
        current = machine
        Task { await start(machine, then: url) }
    }

    func select(_ machine: Machine) {
        guard machine.name != current?.name || webView == nil else { return }
        close()
        current = machine
        showingPages = true
        address = ""
        pageURL = ""
        Task { await start(machine, then: nil) }
    }

    /// Opens what was typed or tapped: a scheme is added if missing, and a
    /// bare name (`seerr`) becomes `seerr.local`.
    func open(_ text: String) {
        guard let url = Self.url(from: text) else {
            problem = "Not an address: \(text)"
            return
        }
        problem = nil
        proxyProblem = nil
        showingPages = false
        address = url.absoluteString
        webView?.load(URLRequest(url: url))
    }

    func reload() {
        problem = nil
        webView?.reload()
    }

    func wentToBackground() {
        inBackground = true
    }

    /// Back in the foreground: iOS may have closed the proxy's socket while
    /// the app was suspended (its state can still say ready), so start
    /// again on the same page.
    func resume() {
        let wasAway = inBackground
        inBackground = false
        guard let current, let proxy, wasAway || !proxy.isListening else { return }
        let page = webView?.url
        log("Browser: back from the background; restarting the proxy")
        close()
        self.current = current
        Task { await start(current, then: page) }
    }

    func close() {
        proxy?.stop()
        proxy = nil
        observations = []
        webView?.stopLoading()
        webView = nil
        navigation = nil
    }

    private func start(_ machine: Machine, then page: URL?) async {
        let name = machine.name
        let hosts = hosts
        let log = log
        do {
            // The machine's connection at the time of each request: the app
            // reconnects (after the background, after a network change) and
            // a connection taken earlier would be closed by then.
            // A connection the app has just closed (it reconnects after the
            // background) answers `closed`: wait for the new one, try once more.
            let proxy = try LanProxy(open: { lanHost, port in
                guard let host = await MainActor.run(body: { hosts()[name] }) else { throw NotConnected(machine: name) }
                do {
                    return try await host.connectLan(lanHost, port: port)
                } catch HostError.closed(let why) {
                    await log("Browser: \(name): \(why); waiting for the new connection")
                    for _ in 0..<10 {
                        try await Task.sleep(for: .milliseconds(500))
                        if let fresh = await MainActor.run(body: { hosts()[name] }), fresh !== host {
                            return try await fresh.connectLan(lanHost, port: port)
                        }
                    }
                    throw HostError.closed(why)
                }
            }, log: { line in Task { @MainActor in log(line) } },
               failed: { [weak self] why in Task { @MainActor in self?.proxyProblem = why } })
            let port = try await proxy.start()
            guard current?.name == machine.name else { proxy.stop(); return }
            self.proxy = proxy
            webView = makeWebView(machine: machine.name, port: port, login: proxy.login)
            log("Browser: \(machine.name) through 127.0.0.1:\(port)")
            if let page {
                showingPages = false
                webView?.load(URLRequest(url: page))
            }
        } catch {
            problem = "The in-app proxy didn't start: \(error.localizedDescription)"
        }
    }

    private func makeWebView(machine: String, port: UInt16, login: ProxyLogin) -> WKWebView {
        let store = WKWebsiteDataStore(forIdentifier: Self.storeID(machine))
        if let port = NWEndpoint.Port(rawValue: port) {
            let proxy = ProxyConfiguration(httpCONNECTProxy: .hostPort(host: .ipv4(.loopback), port: port))
            proxy.applyCredential(username: login.user, password: login.password)
            store.proxyConfigurations = [proxy]
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.allowsBackForwardNavigationGestures = true
        // The proxy's reason beats WebKit's "The network connection was lost".
        let relay = NavigationRelay { [weak self] error in
            guard let self else { return }
            if let error {
                problem = proxyProblem ?? error
            } else {
                problem = nil
                proxyProblem = nil
            }
        }
        web.navigationDelegate = relay
        navigation = relay
        observations = [
            web.observe(\.url) { [weak self] web, _ in MainActor.assumeIsolated { self?.pageURL = web.url?.absoluteString ?? "" } },
            web.observe(\.title) { [weak self] web, _ in MainActor.assumeIsolated { self?.pageTitle = web.title.flatMap { $0.isEmpty ? nil : $0 } } },
            web.observe(\.canGoBack) { [weak self] web, _ in MainActor.assumeIsolated { self?.canGoBack = web.canGoBack } },
            web.observe(\.canGoForward) { [weak self] web, _ in MainActor.assumeIsolated { self?.canGoForward = web.canGoForward } },
            web.observe(\.isLoading) { [weak self] web, _ in MainActor.assumeIsolated { self?.isLoading = web.isLoading } },
        ]
        return web
    }

    /// One cookie store per machine, the same across launches.
    static func storeID(_ machine: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data("lan-browser:\(machine)".utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    static func url(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard var parts = URLComponents(string: trimmed.contains("://") ? trimmed : "http://" + trimmed),
              let host = parts.host, !host.isEmpty else { return nil }
        let isAddress = host.contains(":") || host.allSatisfy { $0.isNumber || $0 == "." }
        if !host.contains("."), !isAddress, host != "localhost" {
            parts.host = host + ".local"
        }
        return parts.url
    }
}

private struct NotConnected: LocalizedError {
    let machine: String
    var errorDescription: String? { "E.T. is not connected to \(machine) right now." }
}

/// The web view's load errors, for the line under the address bar; nil
/// once a page arrives.
private final class NavigationRelay: NSObject, WKNavigationDelegate {
    let failed: @MainActor (String?) -> Void

    init(failed: @escaping @MainActor (String?) -> Void) {
        self.failed = failed
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        report(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        report(error)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        failed(nil)
    }

    private func report(_ error: any Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        failed(error.localizedDescription)
    }
}

private struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ webView: WKWebView, context: Context) {}
}
