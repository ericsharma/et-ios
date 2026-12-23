import ETCore
import Foundation
import Observation

/// The owner's projects, for + (docs/PLAN-focus.md §3.5): the git
/// repositories in the home folder of every machine that answers. This device
/// keeps the last answers, so the list is there when the sheet opens.
@MainActor @Observable
final class ProjectStore {
    /// The one used last first.
    private(set) var projects: [Project] = []
    private(set) var loading = false
    /// The order on the screen stays: the owner reads it, or picked a row.
    @ObservationIgnored var hold = false
    /// What each machine answered last.
    @ObservationIgnored private var listings: [String: ProjectListing]
    /// The machine of each project's last start.
    @ObservationIgnored private var started: [String: String]

    private static let listingsKey = "projects.listings"
    private static let startedKey = "projects.started"

    init() {
        let defaults = UserDefaults.standard
        listings = defaults.data(forKey: Self.listingsKey)
            .flatMap { try? JSONDecoder().decode([String: ProjectListing].self, from: $0) } ?? [:]
        started = defaults.dictionary(forKey: Self.startedKey) as? [String: String] ?? [:]
        show([])
    }

    /// Asks the machines again. `known`: every machine of the network;
    /// `uses`: where agents ran.
    func refresh(_ hosts: [String: IrohHost], known: Set<String>, uses: [FolderUse]) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        listings = listings.filter { known.contains($0.key) }
        hold = false
        show(uses)
        let opened = Date()
        await withTaskGroup(of: (String, ProjectListing?).self) { group in
            for (name, host) in hosts {
                group.addTask {
                    let answer = try? await Agents.withTimeout(.seconds(15)) { try await host.run(Projects.script) }
                    return (name, answer.flatMap { Projects.parse($0.output) })
                }
            }
            for await (name, listing) in group {
                guard let listing else { continue }
                listings[name] = listing
                // A slow machine's projects go last: the owner reads the list.
                if Date().timeIntervalSince(opened) > 1.5 { hold = true }
                show(uses)
            }
        }
        hold = true
        UserDefaults.standard.set(try? JSONEncoder().encode(listings), forKey: Self.listingsKey)
    }

    private func show(_ uses: [FolderUse]) {
        let fresh = Projects.list(listings, uses: uses)
        let next = hold ? Projects.keep(projects.map(\.name), in: fresh) : fresh
        if next != projects { projects = next }
    }

    /// Where a new agent works: on the machine of the last start, else where
    /// the project was used last. Nil: no machine that has it answers.
    func place(for project: Project, answering: Set<String>) -> Project.Place? {
        let places = project.places.filter { answering.contains($0.machine) }
        return places.first { $0.machine == started[project.name] } ?? places.first
    }

    func didStart(_ project: Project, on machine: String) {
        started[project.name] = machine
        UserDefaults.standard.set(started, forKey: Self.startedKey)
    }
}
