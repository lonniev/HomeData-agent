import Foundation
import HomeDataCore
import HomeDataNostr
import NostrSDK
import Observation

/// Runs the agent: publishes a snapshot every interval and on each accepted
/// wake, to the configured relays only, when this device is the Home's
/// publisher. Otherwise it stands by, reading the Home for the dashboard.
@MainActor @Observable
final class Agent {
    private(set) var npub = ""
    private(set) var lastPublished: Date?
    private(set) var nextPublish: Date?
    /// Every device in the home as of the last snapshot, excluded ones included,
    /// so the dashboard can show and toggle them.
    private(set) var devices: [PlacedDevice] = []
    private(set) var relays: [RelayHealth] = []
    /// Whether the domain lists the agent's NIP-05 for this agent's key; nil until checked or when none is set.
    private(set) var nip05Check: Nip05Check?
    /// Why each relay refused the latest event sent to it.
    private var refused: [String: String] = [:]
    /// How the last snapshot's HomeKit reads went.
    private(set) var reads: ReadTally?
    /// What each relay said about the recent batches of Device Reports, by
    /// relay URL. Like `deviceLogs`, kept in memory only and never published.
    private var relayLogs: [String: ActivityLog<RelayBatch>] = [:]
    /// What recently happened to each device, by device id.
    private(set) var deviceLogs: [String: ActivityLog<DeviceActivity>] = [:]
    private(set) var problem: String?
    /// The Home being published, with its HomeData id; `nil` when none is visible.
    private(set) var currentHome: HomeRef?
    /// The agent installs on the patron's devices, this one included, as they
    /// last announced themselves through iCloud.
    private(set) var agentDevices: [AgentDevice] = []
    /// The device that publishes the current Home (SPEC.md, "One publisher per Home").
    private(set) var publisherID: String?

    var isPublisher: Bool { publisherID == ThisDevice.id }

    /// The devices that see the current Home, for the publisher picker.
    var homeDevices: [AgentDevice] {
        agentDevices.filter { device in currentHome?.id.map(device.homeIDs.contains) ?? false }
            .sorted { $0.name < $1.name }
    }

    /// The publisher's name, for "Standing by, publishing from …".
    var publisherName: String {
        agentDevices.first { $0.id == publisherID }?.name ?? "a device that has not announced itself"
    }

    /// Whether this device may offer "Take over publishing" from a silent publisher.
    var canTakeOver: Bool {
        PublisherElection.canTakeOver(from: publisherID, by: ThisDevice.id, devices: agentDevices,
                                      now: Date(), publishInterval: settings.publishInterval)
    }

    var settings = Settings.load() {
        didSet {
            settings.save()
            for setting in Settings.synced where setting.encoded(settings) != setting.encoded(oldValue) {
                cloud.set(setting.encoded(settings), setting.key)
            }
            if settings.relays != oldValue.relays {
                restart()
                publishProfile()
            } else if settings.agentNip05 != oldValue.agentNip05 {
                publishProfile()
                checkNip05()
            }
            if settings.keepMacAwake != oldValue.keepMacAwake, isPublisher { restart() }
        }
    }

    var publishMinutes: Int {
        get { Int(settings.publishInterval / 60) }
        set { settings.publishInterval = TimeInterval(newValue) * 60 }
    }

    private let home = HomeReader()
    private let cloud = CloudSync()
    /// Where this iPhone or iPad is, used to set the Home's location.
    let locator = AgentLocator()
    /// The current Home's location, synced through iCloud. Settings shows it.
    private(set) var homeLocation: HomeLocation?
    /// A tap on "Set Home location to here" is waiting for a fix.
    private var replaceHomeLocation = false
    /// This device asked for the one automatic capture.
    private var askedForHomeLocation = false

    /// Only an iPhone or iPad locates. The Mac reads the synced Home location.
    static var canLocate: Bool {
        #if targetEnvironment(macCatalyst)
        false
        #else
        true
        #endif
    }
    private var keys: Keys?
    private var link: RelayLink?
    private var running: Task<Void, Never>?
    private var profileTask: Task<Void, Never>?
    private var pendingWakes: [String] = []
    private var publishing = false
    /// What each device was last reported as, so only changes go out.
    private var ledger = ReportLedger()

    private static let resolver = KeyResolver { text in
        try? PublicKey.parse(publicKey: text).toHex()
    }

    init() {
        do {
            let keys = try AgentKey.loadOrCreate()
            self.keys = keys
            npub = try keys.publicKey().toBech32()
        } catch {
            problem = "The agent's key could not be loaded from the Keychain: \(error)"
        }
        home.onHomesChange = { [weak self] in self?.restart() }
        home.onValuesArrived = { [weak self] in self?.showCurrentValues() }
        cloud.onExternalChange = { [weak self] in self?.adoptCloud() }
        locator.onFix = { [weak self] in self?.saveFix() }
        publishProfile()
        checkNip05()
        Task { adoptCloud() }
    }

    /// Takes in the synced settings another device changed, and pushes this
    /// device's own where iCloud has none yet (the first launch after an
    /// update). A default is never pushed, so a new device cannot blank out
    /// what the others set before iCloud has delivered it.
    private func adoptCloud() {
        for setting in Settings.synced {
            if let data = cloud.data(setting.key) {
                if let updated = setting.adopting(data, settings) { settings = updated }
            } else if !setting.isDefault(settings) {
                cloud.set(setting.encoded(settings), setting.key)
            }
        }
        refreshHome()
        loadHomeLocation()
        captureHomeLocationIfUnset()
        if elect() { restart() }
    }

    private func loadHomeLocation() {
        homeLocation = currentHome?.id.flatMap { cloud.homeLocation(home: $0) }
    }

    /// Asks for one fix only while this Home has no location and sharing is on.
    private func captureHomeLocationIfUnset() {
        guard currentHome?.id != nil else { return }
        guard HomeLocationSync.shouldCaptureAutomatically(stored: homeLocation,
                                                          precision: settings.locationPrecision,
                                                          canLocate: Self.canLocate) else { return }
        guard !askedForHomeLocation else { return }
        askedForHomeLocation = true
        locator.requestFix()
    }

    /// Settings › "Set Home location to here", on an iPhone or iPad.
    func setHomeLocationHere() {
        guard Self.canLocate, currentHome?.id != nil else { return }
        replaceHomeLocation = true
        locator.requestFix()
    }

    private func saveFix() {
        guard let id = currentHome?.id, let fix = locator.fix else { return }
        loadHomeLocation()
        let automatic = HomeLocationSync.shouldCaptureAutomatically(stored: homeLocation,
                                                                    precision: settings.locationPrecision,
                                                                    canLocate: Self.canLocate)
        guard replaceHomeLocation || automatic else { return }
        guard let captured = HomeLocationSync.captured(
            lat: fix.location.coordinate.latitude, lon: fix.location.coordinate.longitude,
            place: fix.place, at: Date(), fromDevice: ThisDevice.name,
            precision: settings.locationPrecision == .off ? .city : settings.locationPrecision
        ) else { return }
        replaceHomeLocation = false
        cloud.setHomeLocation(captured, home: id)
        loadHomeLocation()
    }

    /// Makes `deviceID` the current Home's publisher on every device.
    func choosePublisher(_ deviceID: String) {
        guard let id = currentHome?.id else { return }
        cloud.choose(PublisherChoice(deviceID: deviceID, chosenAt: Date()), home: id)
        if elect() { restart() }
    }

    /// Tells the patron's other devices this one is running and which Home it sees.
    private func announce() {
        cloud.announce(AgentDevice(id: ThisDevice.id, name: ThisDevice.name, kind: ThisDevice.kind,
                                   homeIDs: currentHome?.id.map { [$0] } ?? [], lastSeen: Date()))
    }

    /// Re-reads the announcements and the choice and elects the publisher.
    /// Returns whether this device's role changed. Never writes, so another
    /// device's change can never echo back and forth.
    private func elect() -> Bool {
        let wasPublisher = isPublisher
        agentDevices = cloud.agentDevices()
        publisherID = currentHome?.id.flatMap {
            PublisherElection.publisher(ofHome: $0, devices: agentDevices, choice: cloud.publisherChoice(home: $0))
        }
        return isPublisher != wasPublisher
    }

    /// Shows values that arrived after the last snapshot, such as reads that
    /// answered after the read deadline, on the dashboard now. Publishes nothing.
    private func showCurrentValues() {
        guard !devices.isEmpty, let current = home.currentDevices() else { return }
        devices = current
    }

    private func refreshHome() {
        currentHome = home.homeIdentity.map { cloud.home(named: $0.name, homeKitID: $0.homeKitID) }
        loadHomeLocation()
        captureHomeLocationIfUnset()
    }

    /// Adds an owner given as an npub, a hex pubkey, or a NIP-05 alias.
    func addOwner(_ text: String) async throws {
        try await add(text, to: \.owners)
    }

    /// Adds a reader given as an npub, a hex pubkey, or a NIP-05 alias.
    func addReader(_ text: String) async throws {
        try await add(text, to: \.readers)
    }

    private func add(_ text: String, to list: WritableKeyPath<Settings, [KeyEntry]>) async throws {
        let resolved = try await Self.resolver.resolve(text)
        let entry = KeyEntry(npub: try PublicKey.parse(publicKey: resolved.hex).toBech32(), alias: resolved.alias)
        if let index = settings[keyPath: list].firstIndex(where: { $0.npub == entry.npub }) {
            if entry.alias != nil { settings[keyPath: list][index].alias = entry.alias }
        } else {
            settings[keyPath: list].append(entry)
        }
    }

    /// Sets the agent's own NIP-05 identifier, or clears it when `text` is empty.
    /// Only the form is checked; the domain decides whether it points here.
    func setAgentNip05(_ text: String) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            settings.agentNip05 = ""
        } else if let identifier = Nip05Identifier.parse(trimmed) {
            settings.agentNip05 = identifier.display
        } else {
            throw KeyLookupError.malformed(trimmed)
        }
    }

    func addRelay(_ text: String) throws {
        let relay = text.trimmingCharacters(in: .whitespaces)
        _ = try RelayUrl.parse(url: relay)
        if !settings.relays.contains(relay) { settings.relays.append(relay) }
    }

    func setDevice(_ deviceID: String, included: Bool) {
        settings.selection.setDevice(deviceID, included: included)
    }

    func setRoom(_ roomID: String, included: Bool) {
        settings.selection.setRoom(roomID, included: included)
    }

    /// A device's identity as HomeKit exposes it, for its detail sheet.
    func identity(of deviceID: String) async -> DeviceIdentity? {
        await home.identity(of: deviceID)
    }

    /// The homeowner's local On/Off toggle, timed for the device's log. Publishes nothing.
    func setPower(_ on: Bool, of deviceID: String) async throws(ControlFailure) -> Bool? {
        let start = ContinuousClock.now
        func elapsed() -> TimeInterval { (ContinuousClock.now - start) / .seconds(1) }
        do throws(ControlFailure) {
            let result = try await home.setPower(on, of: deviceID)
            log(.switched(on: on, reported: result.state, accepted: result.accepted / .seconds(1), total: elapsed()),
                deviceID)
            return result.state
        } catch {
            log(.switchFailed(on: on, reason: error.message, after: elapsed()), deviceID)
            throw error
        }
    }

    /// The homeowner's local Identify button. Publishes nothing.
    func identify(_ deviceID: String) async throws(ControlFailure) {
        do throws(ControlFailure) {
            try await home.identify(deviceID)
            log(.identified, deviceID)
        } catch {
            log(.identifyFailed(reason: error.message), deviceID)
            throw error
        }
    }

    private func log(_ event: DeviceActivity, _ deviceID: String) {
        deviceLogs[deviceID, default: ActivityLog()].record(event, at: Date())
    }

    /// Shows a finished snapshot's devices and logs the reads that failed.
    private func show(_ placed: [PlacedDevice]) {
        devices = placed
        reads = home.lastReads
        for (deviceID, problem) in home.lastReadProblems { log(.readProblem(problem), deviceID) }
    }

    /// What a relay said about the recent batches of Device Reports.
    func relayLog(_ url: String) -> ActivityLog<RelayBatch>? {
        relayLogs.first { Self.sameRelay($0.key, url) }?.value
    }

    /// Reads each relay's connection state for the dashboard.
    func refreshRelays() async {
        let health = await link?.health() ?? settings.relays.map { RelayHealth(url: $0, connected: false) }
        relays = health.map { relay in
            var relay = relay
            relay.refused = refused.first { Self.sameRelay($0.key, relay.url) }?.value
            return relay
        }
        if nip05CheckedAt.map({ Date().timeIntervalSince($0) > 600 }) ?? true { checkNip05() }
    }

    private var nip05CheckedAt: Date?
    private var nip05Task: Task<Void, Never>?

    /// Asks the NIP-05 domain whether the agent's configured name lists this
    /// agent's key. Reads only; the app never registers or changes a name.
    private func checkNip05() {
        nip05Task?.cancel()
        guard let identifier = Nip05Identifier.parse(settings.agentNip05), let url = identifier.url, let keys else {
            nip05Check = nil
            return
        }
        nip05CheckedAt = Date()
        let hex = keys.publicKey().toHex()
        nip05Task = Task {
            let result: Nip05Check
            do {
                result = Nip05Check.check(identifier: identifier, hex: hex, document: try await KeyResolver.urlSessionFetch(url))
            } catch {
                result = .unreachable
            }
            if !Task.isCancelled { nip05Check = result }
        }
    }

    /// Records which relays refused the agent's own kind 0 or kind 10002.
    /// Device Reports are signed by one-time keys, so their result says
    /// nothing about whether a relay accepts this agent's own events.
    private func note(_ replies: [String: String?]) {
        refused = replies.compactMapValues { $0 }
    }

    /// Relay URLs may differ by a trailing slash or case.
    private static func sameRelay(_ a: String, _ b: String) -> Bool {
        func norm(_ url: String) -> String {
            var url = url.lowercased()
            while url.hasSuffix("/") { url.removeLast() }
            return url
        }
        return norm(a) == norm(b)
    }

    private var readerKeys: [PublicKey] { Self.keys(settings.readers) }

    private static func keys(_ entries: [KeyEntry]) -> [PublicKey] {
        entries.compactMap { try? PublicKey.parse(publicKey: $0.npub) }
    }

    /// Publishes the agent's kind 0 profile once, on its own short connection:
    /// at startup, and when its NIP-05 or the relays change. Never on a publish tick.
    private func publishProfile() {
        guard let keys else { return }
        profileTask?.cancel()
        let relays = settings.relays
        let nip05 = settings.agentNip05
        profileTask = Task {
            guard let link = try? await RelayLink(relays: relays) else { return }
            if !Task.isCancelled, let profile = try? HomeDataEvents.profile(nip05: nip05, agent: keys) {
                if let replies = try? await link.publish([profile]) { note(replies) }
            }
            await link.close()
        }
    }

    private func restart() {
        running?.cancel()
        nextPublish = nil
        refreshHome()
        guard let keys else { return }
        guard home.hasHome else {
            problem = "No Apple Home is visible. Allow HomeData in Settings › Privacy › HomeKit."
            return
        }
        running = Task {
            announce()
            _ = elect()
            if isPublisher { await run(keys) } else { await standBy() }
        }
    }

    /// Reads the Home for the dashboard every interval and announces this
    /// device, while another device publishes. Opens no relay connection, so
    /// it answers no wakes.
    private func standBy() async {
        problem = nil
        link = nil
        while true {
            if let currentHome, let (_, placed) = await home.snapshot(of: currentHome, owners: [], readers: []) {
                show(placed)
            }
            do {
                try await Task.sleep(for: .seconds(settings.publishInterval))
            } catch {
                return
            }
            announce()
            if elect() {
                restart()
                return
            }
        }
    }

    private func run(_ keys: Keys) async {
        #if targetEnvironment(macCatalyst)
        // Held only while this loop publishes, so standing by releases it.
        let activity = Self.holdAwake(MacWakefulness.of(publishing: isPublisher, keepAwake: settings.keepMacAwake))
        defer { activity.map(ProcessInfo.processInfo.endActivity) }
        #endif
        var listener: Task<Void, Never>?
        var ownLink: RelayLink?
        var handingOver = false
        do {
            let link = try await RelayLink(relays: settings.relays)
            ownLink = link
            self.link = link
            ledger = ReportLedger()
            note(try await link.publish([HomeDataEvents.relayList(settings.relays, agent: keys)]))
            let wraps = try await link.giftWraps(to: keys.publicKey())
            listener = Task { for await wrap in wraps { receive(wrap, keys) } }
            while true {
                await publish(keys)
                nextPublish = Date().addingTimeInterval(settings.publishInterval)
                try await Task.sleep(for: .seconds(settings.publishInterval))
                announce()
                if elect() {
                    handingOver = true
                    break
                }
            }
        } catch is CancellationError {
        } catch {
            problem = "Relays: \(error)"
        }
        listener?.cancel()
        if link === ownLink { link = nil }
        await ownLink?.close()
        if handingOver { restart() }
    }

    #if targetEnvironment(macCatalyst)
    /// Keeps App Nap from stretching the publish timer while the window is
    /// hidden or closed, and with `.systemAwake` keeps the Mac from idle
    /// sleep too, since a sleeping Mac publishes nothing.
    private static func holdAwake(_ wakefulness: MacWakefulness) -> NSObjectProtocol? {
        let options: ProcessInfo.ActivityOptions
        switch wakefulness {
        case .off: return nil
        case .appAwake: options = .userInitiatedAllowingIdleSystemSleep
        case .systemAwake: options = .userInitiated
        }
        return ProcessInfo.processInfo.beginActivity(options: options, reason: "Publishing HomeData snapshots on schedule")
    }
    #endif

    private func includes(_ placed: PlacedDevice) -> Bool {
        settings.selection.includes(deviceID: placed.device.deviceID, roomID: placed.roomID)
    }

    /// No relay took `report`, so its device goes out again next cycle.
    private func forget(_ report: Snapshot) {
        for device in report.devices { ledger.forget(device.deviceID) }
    }

    private func receive(_ wrap: Event, _ keys: Keys) {
        let allowlist = Set(readerKeys.map { $0.toHex() })
        guard let wake = HomeDataEvents.wake(in: wrap, agent: keys),
              wake.isAccepted(allowlist: allowlist, now: Date()) else { return }
        pendingWakes.append(wake.id)
        Task { await publish(keys) }
    }

    /// One cycle at a time. A device that changed since its last report goes
    /// out on its own as soon as it is ready, alongside the others, and the
    /// device reported longest ago goes out again at the end. Wakes that arrive while
    /// devices are being read are answered by the reports still to go out and,
    /// for devices already reported, by the next cycle; wakes that arrive while
    /// reports are being sent get the next cycle.
    private func publish(_ keys: Keys) async {
        guard !publishing, let link else { return }
        publishing = true
        defer { publishing = false }
        repeat {
            let owners = HomeDataEvents.hexPubkeys(settings.owners.map(\.npub))
            guard !owners.isEmpty else {
                problem = "Add the home's owner npub before anything is published."
                return
            }
            refreshHome()
            let readers = readerKeys
            guard !readers.isEmpty else {
                problem = "Add a reader before anything is published."
                if let currentHome, let (_, placed) = await home.snapshot(of: currentHome, owners: owners, readers: []) {
                    show(placed)
                }
                return
            }
            guard let currentHome else { return }
            let answering = pendingWakes
            pendingWakes = []
            loadHomeLocation()
            captureHomeLocationIfUnset()
            let location = HomeLocationSync.payload(homeLocation, precision: settings.locationPrecision)
            /// Each report's replies, by relay.
            var sends: [Task<[String: String?], Never>] = []
            /// The wakes every report sent so far answers.
            var answeredByAll: Set<String>?
            func send(_ report: Snapshot) {
                let wakes = answering + pendingWakes
                if let answered = answeredByAll {
                    answeredByAll = answered.intersection(wakes)
                } else {
                    answeredByAll = Set(wakes)
                }
                sends.append(Task {
                    do {
                        let replies = try await link.publish(HomeDataEvents.snapshotWraps(report, answering: wakes,
                                                                                          readers: readers, agent: keys))
                        if !replies.values.contains(where: { $0 == nil }) { self.forget(report) }
                        self.lastPublished = report.takenAt
                        self.problem = nil
                        return replies
                    } catch {
                        self.forget(report)
                        self.problem = "Publishing: \(error)"
                        return [:]
                    }
                })
            }
            let start = Date()
            guard let (whole, placed) = await home.snapshot(of: currentHome, owners: owners,
                                                            readers: readers.map { $0.toHex() },
                                                            deviceReady: { report, ready in
                guard self.includes(ready) else { return }
                var report = report
                report.homeLocation = location
                report.agentLocation = location
                if let changed = self.ledger.changed(report) { send(changed) }
            })
            else { return }
            show(placed)
            var included = whole
            included.homeLocation = location
            included.agentLocation = location
            included.devices = placed.filter(includes).map(\.device)
            for report in ledger.due(in: included, before: start) { send(report) }
            var batches: [String: RelayBatch] = [:]
            for send in sends {
                for (relay, refusal) in await send.value { batches[relay, default: RelayBatch()].add(refusal: refusal) }
            }
            // A link closed under the batch says nothing about its relays.
            if self.link === link {
                let now = Date()
                for (relay, batch) in batches { relayLogs[relay, default: ActivityLog()].record(batch, at: now) }
            }
            // A wake that some report did not answer, because that device was
            // already reported when it arrived, is answered by another cycle.
            if let answered = answeredByAll {
                pendingWakes.removeAll { answered.contains($0) }
            } else {
                pendingWakes = []
            }
        } while !pendingWakes.isEmpty
    }
}
