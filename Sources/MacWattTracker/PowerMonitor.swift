import Foundation
import AppKit
import ServiceManagement
import WidgetKit
import CoreLocation
import CoreWLAN
import MacWattTrackerCore

public enum LocationType: String, Codable {
    case home = "Home"
    case outside = "Outside"
}

public enum LocationMode: String, CaseIterable, Codable {
    case auto = "Auto (GPS & Wi-Fi)"
    case forceHome = "Always Home (🏠)"
    case forceOutside = "Always Outside (☕️)"
}

public enum OutsidePolicy: String, CaseIterable, Codable {
    case free = "Free (Rp 0 - Won't affect home bill)"
    case pause = "Pause tracking when outside"
}

/// Kelas utama pemantau konsumsi daya listrik real-time dari stopkontak (PLN)
/// mengeksekusi `/usr/sbin/ioreg -rw0 -c AppleSmartBattery` secara berkala (5 detik).
public final class PowerMonitor: ObservableObject {
    public static let shared = PowerMonitor()

    // MARK: - Published Properties untuk UI
    @Published public var isExternalConnected: Bool = false
    @Published public var currentPlnWatt: Double = 0.0
    @Published public var systemLoadWatt: Double = 0.0
    @Published public var systemPowerInWatt: Double = 0.0
    @Published public var adapterWatts: Int = 0
    @Published public var adapterName: String = ""
    @Published public var todayRecord: DailyRecord
    @Published public var historyRecords: [DailyRecord] = []
    @Published public var monthTotalWh: Double = 0.0
    @Published public var monthHomeWh: Double = 0.0
    @Published public var monthOutsideWh: Double = 0.0
    @Published public var monthActiveSeconds: Int = 0
    @Published public var isLaunchAtLogin: Bool = false

    // MARK: - Multi-Home Places Tracking
    @Published public var homePlaces: [HomePlace] = []
    @Published public var activeHomePlace: HomePlace? = nil
    @Published public var currentPlaceName: String = "Home"
    @Published public var currentSSID: String? = nil
    @Published public var currentLocation: LocationType = .home

    // MARK: - GPS Location & Safe Radius Detection
    @Published public var currentLatitude: Double? = nil
    @Published public var currentLongitude: Double? = nil
    @Published public var distanceFromHome: Double? = nil
    @Published public var isGpsActive: Bool = false

    public var homeLatitude: Double? {
        get { activeHomePlace?.latitude ?? homePlaces.first?.latitude }
        set {
            if let targetId = activeHomePlace?.id ?? homePlaces.first?.id {
                setGPSForHome(placeId: targetId, latitude: newValue ?? 0.0, longitude: homeLongitude ?? 0.0)
            }
        }
    }
    public var homeLongitude: Double? {
        get { activeHomePlace?.longitude ?? homePlaces.first?.longitude }
        set {
            if let targetId = activeHomePlace?.id ?? homePlaces.first?.id {
                setGPSForHome(placeId: targetId, latitude: homeLatitude ?? 0.0, longitude: newValue ?? 0.0)
            }
        }
    }
    public var homeRadiusMeters: Double {
        get { activeHomePlace?.radiusMeters ?? homePlaces.first?.radiusMeters ?? 150.0 }
        set {
            if let targetId = activeHomePlace?.id ?? homePlaces.first?.id {
                setRadiusForHome(placeId: targetId, meters: newValue)
            }
        }
    }
    public var homeWifiNetworks: [String] {
        homePlaces.flatMap { $0.wifiSSIDs }
    }

    @Published public var locationMode: LocationMode {
        didSet {
            UserDefaults.standard.set(locationMode.rawValue, forKey: "locationMode")
            updateCurrentLocation()
        }
    }
    @Published public var outsidePolicy: OutsidePolicy {
        didSet {
            UserDefaults.standard.set(outsidePolicy.rawValue, forKey: "outsidePolicy")
        }
    }

    // MARK: - Pengaturan (Persisted via UserDefaults)
    @Published public var tariffPerKWh: Double {
        didSet {
            UserDefaults.standard.set(tariffPerKWh, forKey: "tariffPerKWh")
        }
    }

    /// Standard Apple USB-C power adapter conversion efficiency compensation factor (~90% efficiency)
    public let efficiencyFactor: Double = 1.10

    // MARK: - Internal State
    private let historyStore = HistoryStore.shared
    private var timer: Timer?
    private var lastSampleTime: Date?
    private let sampleInterval: TimeInterval = 5.0
    private let samplingQueue = DispatchQueue(label: "com.macwatttracker.sampling", qos: .userInitiated)
    private var consecutiveFailedSSIDSamples: Int = 0

    // MARK: - Inisialisasi
    private init() {
        // Ambil pengaturan yang tersimpan atau nilai default Rp 1.444,70 / kWh (PLN Golongan R-1)
        let savedTariff = UserDefaults.standard.double(forKey: "tariffPerKWh")
        let initialTariff: Double
        if savedTariff <= 0 || savedTariff == 1550.0 {
            initialTariff = 1444.70
            UserDefaults.standard.set(1444.70, forKey: "tariffPerKWh")
        } else {
            initialTariff = savedTariff
        }
        self.tariffPerKWh = initialTariff

        // Load HomePlaces
        if let data = UserDefaults.standard.data(forKey: "savedHomePlaces"),
           let saved = try? JSONDecoder().decode([HomePlace].self, from: data),
           !saved.isEmpty {
            self.homePlaces = saved
        } else {
            var savedHomeWifis = UserDefaults.standard.stringArray(forKey: "homeWifiNetworks") ?? []
            if let legacyMap = UserDefaults.standard.dictionary(forKey: "wifiProfileMap") as? [String: String] {
                for (ssid, profileName) in legacyMap where profileName == "Home" && ssid != "<redacted>" && !savedHomeWifis.contains(ssid) {
                    savedHomeWifis.append(ssid)
                }
            }
            savedHomeWifis.removeAll(where: { $0 == "<redacted>" })

            var lat: Double? = nil
            var lon: Double? = nil
            if UserDefaults.standard.object(forKey: "homeLatitude") != nil {
                lat = UserDefaults.standard.double(forKey: "homeLatitude")
                lon = UserDefaults.standard.double(forKey: "homeLongitude")
            }
            let rad = UserDefaults.standard.double(forKey: "homeRadiusMeters")
            let initialRadius = rad > 0 ? rad : 150.0

            let defaultHome = HomePlace(
                name: "Rumah Utama",
                tariffPerKWh: initialTariff,
                wifiSSIDs: savedHomeWifis,
                latitude: lat,
                longitude: lon,
                radiusMeters: initialRadius
            )
            let initialHomes = [defaultHome]
            self.homePlaces = initialHomes
            if let data = try? JSONEncoder().encode(initialHomes) {
                UserDefaults.standard.set(data, forKey: "savedHomePlaces")
            }
        }

        let rawMode = UserDefaults.standard.string(forKey: "locationMode") ?? ""
        self.locationMode = LocationMode(rawValue: rawMode) ?? .auto
        let rawPolicy = UserDefaults.standard.string(forKey: "outsidePolicy") ?? ""
        self.outsidePolicy = OutsidePolicy(rawValue: rawPolicy) ?? .free

        let todayStr = Self.formatDateKey(Date())
        self.todayRecord = historyStore.getRecord(for: todayStr)

        // Auto-repair today's record if erroneous outside energy accumulated while in Always Home mode
        if self.locationMode == .forceHome && self.todayRecord.outsideWh > 0 {
            self.todayRecord.homeWh += self.todayRecord.outsideWh
            self.todayRecord.outsideWh = 0.0
            self.historyStore.updateRecord(self.todayRecord)
        }

        registerSleepWakeNotifications()
        refreshMonthlyAndHistory()
        checkLaunchAtLoginStatus()
        startMonitoring()
        LocationManager.shared.start()
    }

    deinit {
        timer?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    // MARK: - Sleep / Wake Protection
    private func registerSleepWakeNotifications() {
        let center = NSWorkspace.shared.notificationCenter

        center.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            // Saat Mac akan tidur: hentikan tracking durasi & reset lastSampleTime
            self.lastSampleTime = nil
            self.currentPlnWatt = 0.0
        }

        center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            // Saat Mac bangun: reset lastSampleTime agar selisih waktu tidur tidak terakumulasi
            self.lastSampleTime = nil
            self.samplePower()
        }
    }

    // MARK: - Timer Pemantauan
    public func startMonitoring() {
        timer?.invalidate()
        // Sampel pertama langsung
        samplePower()

        timer = Timer.scheduledTimer(withTimeInterval: sampleInterval, repeats: true) { [weak self] _ in
            self?.samplePower()
        }
    }

    public func stopMonitoring() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Eksekusi ioreg & Parsing
    public func samplePower(completion: (() -> Void)? = nil) {
        samplingQueue.async { [weak self] in
            guard let self = self else {
                DispatchQueue.main.async { completion?() }
                return
            }

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
            process.arguments = ["-rw0", "-c", "AppleSmartBattery"]

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe() // Buang stderr

            let detectedSSID = Self.detectCurrentSSID()

            do {
                try process.run()
                process.waitUntilExit()

                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                guard let output = String(data: data, encoding: .utf8) else {
                    DispatchQueue.main.async { completion?() }
                    return
                }

                self.processIoregOutput(output, detectedSSID: detectedSSID, completion: completion)
            } catch {
                print("[MacWattTracker] Gagal menjalankan /usr/sbin/ioreg: \(error)")
                DispatchQueue.main.async { completion?() }
            }
        }
    }

    private func processIoregOutput(_ output: String, detectedSSID: String?, completion: (() -> Void)? = nil) {
        let now = Date()
        let todayStr = Self.formatDateKey(now)

        // 1. Cek apakah charger terhubung
        let isConnected = parseExternalConnected(from: output)

        // 2. Parse SystemPowerIn, SystemLoad, dan Adapter Info
        let (pIn_mW, pLoad_mW, parsedWatts, parsedName) = parseBatteryTelemetry(from: output)

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }

            if let ssid = detectedSSID, !ssid.isEmpty {
                self.consecutiveFailedSSIDSamples = 0
                self.currentSSID = ssid
            } else {
                self.consecutiveFailedSSIDSamples += 1
                if self.consecutiveFailedSSIDSamples >= 3 {
                    self.currentSSID = nil
                }
            }
            self.updateCurrentLocation()

            // Periksa pergantian hari kalender
            if self.todayRecord.date != todayStr {
                self.todayRecord = self.historyStore.getRecord(for: todayStr)
                self.refreshMonthlyAndHistory()
            }

            self.isExternalConnected = isConnected

            if isConnected {
                // ---- KONDISI: TERHUBUNG KE CHARGER ----
                let isOutsidePaused = (self.currentLocation == .outside && self.outsidePolicy == .pause)
                let rawWatt = (pIn_mW > 0 ? Double(pIn_mW) : Double(pLoad_mW)) / 1000.0
                let plnWatt = rawWatt * self.efficiencyFactor

                if isOutsidePaused {
                    self.currentPlnWatt = 0.0
                    self.lastSampleTime = now
                } else {
                    if let lastTime = self.lastSampleTime {
                        let dt = now.timeIntervalSince(lastTime)

                        // Proteksi Sleep/Wake: Jika selisih waktu > 60 detik, abaikan interval
                        if dt > 0 && dt <= 60.0 {
                            let energyWh = plnWatt * (dt / 3600.0)
                            if self.currentLocation == .home {
                                self.todayRecord.homeWh += energyWh
                                let targetHomeId = self.activeHomePlace?.id.uuidString ?? self.homePlaces.first?.id.uuidString
                                if let hid = targetHomeId {
                                    self.todayRecord.homeWhByPlace[hid, default: 0.0] += energyWh
                                }
                            } else {
                                self.todayRecord.outsideWh += energyWh
                            }
                            self.todayRecord.totalWh += energyWh
                            self.todayRecord.activeSeconds += Int(round(dt))
                            self.todayRecord.peakWatt = max(self.todayRecord.peakWatt, plnWatt)

                            self.historyStore.updateRecord(self.todayRecord)
                        }
                    } else {
                        // Sampel pertama setelah charger dicolok atau setelah bangun tidur
                        if plnWatt > self.todayRecord.peakWatt {
                            self.todayRecord.peakWatt = plnWatt
                            self.historyStore.updateRecord(self.todayRecord)
                        }
                    }

                    self.lastSampleTime = now
                    self.currentPlnWatt = plnWatt
                }

                self.systemLoadWatt = Double(pLoad_mW) / 1000.0
                self.systemPowerInWatt = Double(pIn_mW) / 1000.0
                self.adapterWatts = parsedWatts
                self.adapterName = parsedName

            } else {
                // ---- KONDISI: MODE BATERAI (CHARGER DICABUT) ----
                // Aplikasi tidak boleh membaca/mencatat konsumsi watt baterai sama sekali.
                self.currentPlnWatt = 0.0
                self.systemLoadWatt = 0.0
                self.systemPowerInWatt = 0.0
                // Reset lastSampleTime agar saat charger dicolok kembali tidak terjadi lonjakan selisih waktu
                self.lastSampleTime = nil
            }

            self.refreshMonthlyAndHistory()
            completion?()
        }
    }

    // MARK: - Parser Helpers

    private func parseExternalConnected(from output: String) -> Bool {
        // Cari "ExternalConnected" = Yes
        if let regex = try? NSRegularExpression(pattern: "\"ExternalConnected\"\\s*=\\s*Yes", options: .caseInsensitive) {
            let nsString = output as NSString
            let match = regex.firstMatch(in: output, range: NSRange(location: 0, length: nsString.length))
            if match != nil { return true }
        }
        return false
    }

    private func parseBatteryTelemetry(from output: String) -> (pIn: Int, pLoad: Int, watts: Int, name: String) {
        func extractInt(pattern: String) -> Int? {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            let nsString = output as NSString
            guard let match = regex.firstMatch(in: output, range: NSRange(location: 0, length: nsString.length)),
                  match.numberOfRanges > 1 else { return nil }
            return Int(nsString.substring(with: match.range(at: 1)))
        }

        func extractString(pattern: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            let nsString = output as NSString
            guard let match = regex.firstMatch(in: output, range: NSRange(location: 0, length: nsString.length)),
                  match.numberOfRanges > 1 else { return nil }
            return nsString.substring(with: match.range(at: 1))
        }

        let pIn = extractInt(pattern: "\"SystemPowerIn\"\\s*=\\s*(\\d+)") ?? 0
        let pLoad = extractInt(pattern: "\"SystemLoad\"\\s*=\\s*(\\d+)") ?? 0
        let watts = extractInt(pattern: "\"Watts\"\\s*=\\s*(\\d+)") ?? 0
        let name = extractString(pattern: "\"Name\"\\s*=\\s*\"([^\"]+)\"") ?? ""

        return (pIn, pLoad, watts, name)
    }

    // MARK: - Location & GPS Management

    public func updateCurrentLocation() {
        // 1. Manual Override: Force Location Mode
        if locationMode == .forceHome {
            currentLocation = .home
            activeHomePlace = homePlaces.first
            currentPlaceName = activeHomePlace?.name ?? "Home"
            return
        } else if locationMode == .forceOutside {
            currentLocation = .outside
            activeHomePlace = nil
            currentPlaceName = "Outside"
            return
        }

        // 2. Wi-Fi SSID Match across all homes
        if let ssid = currentSSID, !ssid.isEmpty {
            if let matchedHome = homePlaces.first(where: { $0.wifiSSIDs.contains(ssid) }) {
                currentLocation = .home
                activeHomePlace = matchedHome
                currentPlaceName = matchedHome.name

                if let currentLat = currentLatitude, let currentLon = currentLongitude,
                   let hLat = matchedHome.latitude, let hLon = matchedHome.longitude {
                    let homeLoc = CLLocation(latitude: hLat, longitude: hLon)
                    let currentLoc = CLLocation(latitude: currentLat, longitude: currentLon)
                    self.distanceFromHome = currentLoc.distance(from: homeLoc)
                }
                return
            }
        }

        // 3. GPS Lat/Long Safe Radius Match across all homes
        if let currentLat = currentLatitude, let currentLon = currentLongitude {
            let currentLoc = CLLocation(latitude: currentLat, longitude: currentLon)
            let accuracy = LocationManager.shared.lastLocation?.horizontalAccuracy ?? 0.0
            let accuracyBuffer = (accuracy > 0) ? min(max(accuracy - 50.0, 0.0), 100.0) : 0.0

            var candidates: [(home: HomePlace, dist: Double)] = []
            for home in homePlaces {
                if let hLat = home.latitude, let hLon = home.longitude {
                    let homeLoc = CLLocation(latitude: hLat, longitude: hLon)
                    let dist = currentLoc.distance(from: homeLoc)
                    let effectiveRadius = home.radiusMeters + accuracyBuffer
                    if dist <= effectiveRadius {
                        candidates.append((home, dist))
                    }
                }
            }

            if let nearest = candidates.min(by: { $0.dist < $1.dist }) {
                currentLocation = .home
                activeHomePlace = nearest.home
                currentPlaceName = nearest.home.name
                self.distanceFromHome = nearest.dist
                return
            }
        }

        // 4. Fallback: Outside
        currentLocation = .outside
        activeHomePlace = nil
        currentPlaceName = "Outside"
    }

    // MARK: - Multi-Home CRUD Operations

    public func saveHomePlaces() {
        if let data = try? JSONEncoder().encode(homePlaces) {
            UserDefaults.standard.set(data, forKey: "savedHomePlaces")
        }
        updateCurrentLocation()
    }

    @discardableResult
    public func addHomePlace(name: String, tariff: Double = 1444.70) -> HomePlace {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "Rumah \(homePlaces.count + 1)" : trimmed
        let newHome = HomePlace(name: finalName, tariffPerKWh: tariff)
        homePlaces.append(newHome)
        saveHomePlaces()
        return newHome
    }

    public func updateHomePlace(_ place: HomePlace) {
        guard let index = homePlaces.firstIndex(where: { $0.id == place.id }) else { return }
        homePlaces[index] = place
        saveHomePlaces()
        if activeHomePlace?.id == place.id {
            activeHomePlace = place
            currentPlaceName = place.name
        }
    }

    public func deleteHomePlace(id: UUID) {
        guard homePlaces.count > 1 else { return }
        homePlaces.removeAll(where: { $0.id == id })
        if activeHomePlace?.id == id {
            activeHomePlace = homePlaces.first
            currentPlaceName = activeHomePlace?.name ?? "Home"
        }
        saveHomePlaces()
    }

    public func toggleCurrentWifiForHome(placeId: UUID) {
        guard let ssid = currentSSID, !ssid.isEmpty, let index = homePlaces.firstIndex(where: { $0.id == placeId }) else { return }
        if homePlaces[index].wifiSSIDs.contains(ssid) {
            homePlaces[index].wifiSSIDs.removeAll(where: { $0 == ssid })
        } else {
            for i in 0..<homePlaces.count {
                homePlaces[i].wifiSSIDs.removeAll(where: { $0 == ssid })
            }
            homePlaces[index].wifiSSIDs.append(ssid)
        }
        saveHomePlaces()
    }

    public func removeWifiFromHome(placeId: UUID, ssid: String) {
        guard let index = homePlaces.firstIndex(where: { $0.id == placeId }) else { return }
        homePlaces[index].wifiSSIDs.removeAll(where: { $0 == ssid })
        saveHomePlaces()
    }

    public func setGPSForHome(placeId: UUID, latitude: Double, longitude: Double, radius: Double? = nil) {
        guard let index = homePlaces.firstIndex(where: { $0.id == placeId }) else { return }
        homePlaces[index].latitude = latitude
        homePlaces[index].longitude = longitude
        if let r = radius {
            homePlaces[index].radiusMeters = r
        }
        saveHomePlaces()
    }

    public func setGPSForHomeToCurrent(placeId: UUID) {
        guard let loc = LocationManager.shared.lastLocation, loc.horizontalAccuracy >= 0 else {
            LocationManager.shared.requestPermission()
            return
        }
        setGPSForHome(placeId: placeId, latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
    }

    public func resetGPSForHome(placeId: UUID) {
        guard let index = homePlaces.firstIndex(where: { $0.id == placeId }) else { return }
        homePlaces[index].latitude = nil
        homePlaces[index].longitude = nil
        saveHomePlaces()
    }

    public func setRadiusForHome(placeId: UUID, meters: Double) {
        guard let index = homePlaces.firstIndex(where: { $0.id == placeId }) else { return }
        homePlaces[index].radiusMeters = meters
        saveHomePlaces()
    }

    public func isWifiInHome(placeId: UUID, ssid: String) -> Bool {
        guard let home = homePlaces.first(where: { $0.id == placeId }) else { return false }
        return home.wifiSSIDs.contains(ssid)
    }

    // MARK: - Legacy Helper Controls

    public func setHomeLocationToCurrent() {
        if let targetId = activeHomePlace?.id ?? homePlaces.first?.id {
            setGPSForHomeToCurrent(placeId: targetId)
        }
    }

    public func setHomeLocation(latitude: Double, longitude: Double) {
        if let targetId = activeHomePlace?.id ?? homePlaces.first?.id {
            setGPSForHome(placeId: targetId, latitude: latitude, longitude: longitude)
        }
    }

    public func resetHomeLocation() {
        if let targetId = activeHomePlace?.id ?? homePlaces.first?.id {
            resetGPSForHome(placeId: targetId)
        }
    }

    public func setHomeRadius(meters: Double) {
        if let targetId = activeHomePlace?.id ?? homePlaces.first?.id {
            setRadiusForHome(placeId: targetId, meters: meters)
        }
    }

    public func handleGPSLocationUpdate(_ location: CLLocation) {
        guard location.horizontalAccuracy >= 0 else { return }

        self.isGpsActive = true
        self.currentLatitude = location.coordinate.latitude
        self.currentLongitude = location.coordinate.longitude

        // First time setup: Automatically calibrate first home if coordinates are missing
        if let first = homePlaces.first, first.latitude == nil || first.longitude == nil {
            if location.horizontalAccuracy <= 150.0 {
                setGPSForHome(placeId: first.id, latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
                self.distanceFromHome = 0.0
            }
            updateCurrentLocation()
            return
        }

        if let active = activeHomePlace ?? homePlaces.first,
           let hLat = active.latitude, let hLon = active.longitude {
            let homeLoc = CLLocation(latitude: hLat, longitude: hLon)
            self.distanceFromHome = location.distance(from: homeLoc)
        }

        updateCurrentLocation()
    }

    public func distance(to place: HomePlace) -> Double? {
        guard let lat = place.latitude, let lon = place.longitude,
              let currentLoc = LocationManager.shared.lastLocation else { return nil }
        return currentLoc.distance(from: CLLocation(latitude: lat, longitude: lon))
    }

    public func reallocateTodayOutsideToHome() {
        if todayRecord.outsideWh > 0 {
            todayRecord.homeWh += todayRecord.outsideWh
            todayRecord.outsideWh = 0.0
            historyStore.updateRecord(todayRecord)
            refreshMonthlyAndHistory()
        }
    }

    public static func detectCurrentSSID() -> String? {
        // 1. Primary: CoreWLAN (returns real SSID when Location Services is authorized)
        if let ssid = CWWiFiClient.shared().interface()?.ssid(), !ssid.isEmpty, ssid != "<redacted>" {
            return ssid
        }

        // 2. Fallback: ipconfig getsummary (filter out macOS <redacted> placeholder)
        for iface in ["en0", "en1"] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/ipconfig")
            process.arguments = ["getsummary", iface]

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()

            do {
                try process.run()
                process.waitUntilExit()

                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                if let output = String(data: data, encoding: .utf8) {
                    for line in output.components(separatedBy: "\n") {
                        let trimmed = line.trimmingCharacters(in: .whitespaces)
                        if trimmed.hasPrefix("SSID : ") {
                            let ssid = String(trimmed.dropFirst("SSID : ".count)).trimmingCharacters(in: .whitespaces)
                            if !ssid.isEmpty && ssid != "<redacted>" {
                                return ssid
                            }
                        }
                    }
                }
            } catch {
                continue
            }
        }
        return nil
    }

    public var isCurrentWifiHome: Bool {
        guard let ssid = currentSSID else { return false }
        return homeWifiNetworks.contains(ssid)
    }

    public func toggleCurrentWifiAsHome() {
        guard currentSSID != nil else { return }
        if let targetId = activeHomePlace?.id ?? homePlaces.first?.id {
            toggleCurrentWifiForHome(placeId: targetId)
        }
    }

    public func addHomeWifi(_ ssid: String) {
        let trimmed = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let targetId = activeHomePlace?.id ?? homePlaces.first?.id {
            if !isWifiInHome(placeId: targetId, ssid: trimmed) {
                guard let index = homePlaces.firstIndex(where: { $0.id == targetId }) else { return }
                homePlaces[index].wifiSSIDs.append(trimmed)
                saveHomePlaces()
            }
        }
    }

    public func removeHomeWifi(_ ssid: String) {
        for place in homePlaces {
            removeWifiFromHome(placeId: place.id, ssid: ssid)
        }
    }

    public func cycleLocationMode() {
        switch locationMode {
        case .auto:
            locationMode = .forceHome
        case .forceHome:
            locationMode = .forceOutside
        case .forceOutside:
            locationMode = .auto
        }
    }

    // MARK: - Agregasi & Refresh

    public func refreshMonthlyAndHistory() {
        let yearMonth = Self.formatYearMonthKey(Date())
        self.monthTotalWh = historyStore.monthlyWh(for: yearMonth)
        self.monthHomeWh = historyStore.monthlyHomeWh(for: yearMonth)
        self.monthOutsideWh = historyStore.monthlyOutsideWh(for: yearMonth)
        self.monthActiveSeconds = historyStore.monthlyActiveSeconds(for: yearMonth)
        self.historyRecords = historyStore.allRecordsSortedDesc()
        saveLiveStatusSnapshot()
    }

    private func saveLiveStatusSnapshot() {
        let yearMonth = Self.formatYearMonthKey(Date())
        let recent = historyRecords.prefix(5).map { r in
            RecentDaySummary(
                date: r.date,
                label: r.friendlyDateLabel,
                kwh: r.homeKWh,
                cost: r.calculateTotalCost(homes: homePlaces)
            )
        }

        let snapshot = LivePowerStatus(
            isExternalConnected: isExternalConnected,
            currentPlnWatt: currentPlnWatt,
            systemLoadWatt: systemLoadWatt,
            adapterRating: displayAdapterRating,
            currentLocation: currentLocation.rawValue,
            currentPlaceName: currentPlaceName,
            currentSSID: currentSSID,
            todayWh: todayRecord.totalWh,
            todayHomeWh: todayRecord.homeWh,
            todayOutsideWh: todayRecord.outsideWh,
            todayKWh: todayRecord.totalKWh,
            todayCost: todayRecord.calculateTotalCost(homes: homePlaces),
            todayDuration: todayRecord.formattedDuration,
            todayPeakWatt: todayRecord.peakWatt,
            monthWh: monthTotalWh,
            monthHomeWh: monthHomeWh,
            monthOutsideWh: monthOutsideWh,
            monthKWh: monthTotalWh / 1000.0,
            monthCost: historyStore.monthlyHomeCost(for: yearMonth, homes: homePlaces),
            monthDuration: formatDuration(seconds: monthActiveSeconds),
            tariffPerKWh: activeHomePlace?.tariffPerKWh ?? tariffPerKWh,
            recentHistory: Array(recent),
            updatedAt: Date()
        )
        snapshot.save()
        WidgetCenter.shared.reloadTimelines(ofKind: "MacWattTrackerWidget")
    }

    public func resetTodayData() {
        let todayStr = Self.formatDateKey(Date())
        historyStore.resetRecord(for: todayStr)
        self.todayRecord = historyStore.getRecord(for: todayStr)
        self.lastSampleTime = nil
        refreshMonthlyAndHistory()
    }

    public func exportCSV(to url: URL) throws {
        try historyStore.saveCSV(to: url, tariffPerKWh: tariffPerKWh, homes: homePlaces)
    }

    // MARK: - Formatters & Display Helpers

    public var displayAdapterRating: String {
        if let match = adapterName.range(of: "\\d+W", options: .regularExpression) {
            return String(adapterName[match])
        }
        if adapterWatts > 0 {
            return "\(adapterWatts)W"
        }
        return "140W"
    }

    public var formattedTariff: String {
        let currentTariff = activeHomePlace?.tariffPerKWh ?? tariffPerKWh
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = "."
        formatter.decimalSeparator = ","
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: currentTariff)) ?? String(format: "%.2f", currentTariff)
    }

    public var formattedTodayCost: String {
        let cost = todayRecord.calculateTotalCost(homes: homePlaces)
        return formatCurrency(cost)
    }

    public var formattedMonthCost: String {
        let yearMonth = Self.formatYearMonthKey(Date())
        let cost = historyStore.monthlyHomeCost(for: yearMonth, homes: homePlaces)
        return formatCurrency(cost)
    }

    public func formattedKWh(wh: Double) -> String {
        let kwh = wh / 1000.0
        return String(format: "%.3f kWh", kwh)
    }

    public func formatCurrency(_ amount: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = "."
        formatter.decimalSeparator = ","
        formatter.maximumFractionDigits = 0
        let rounded = NSNumber(value: Int(round(amount)))
        return formatter.string(from: rounded) ?? "\(Int(round(amount)))"
    }

    public func formattedRupiah(amount: Double) -> String {
        return "Rp \(formatCurrency(amount))"
    }

    public func formatDuration(seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60

        if hours > 0 {
            return "\(hours)h \(minutes)m"
        } else if minutes > 0 {
            return "\(minutes)m \(secs)s"
        } else {
            return "\(secs)s"
        }
    }

    public static func formatDateKey(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    public static func formatYearMonthKey(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM"
        return formatter.string(from: date)
    }

    // MARK: - Auto Start (Launch at Login)
    public func checkLaunchAtLoginStatus() {
        if #available(macOS 13.0, *) {
            isLaunchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }

    public func toggleLaunchAtLogin(enabled: Bool) {
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
                checkLaunchAtLoginStatus()
            } catch {
                print("[MacWattTracker] SMAppService error: \(error). Menggunakan AppleScript fallback...")
                applyAppleScriptAutoStart(enabled: enabled)
            }
        } else {
            applyAppleScriptAutoStart(enabled: enabled)
        }
    }

    private func applyAppleScriptAutoStart(enabled: Bool) {
        let script = enabled ?
            "tell application \"System Events\" to make login item at end with properties {path:\"/Applications/MacWattTracker.app\", hidden:false, name:\"MacWattTracker\"}" :
            "tell application \"System Events\" to delete login item \"MacWattTracker\""
        var errorDict: NSDictionary?
        if let appleScript = NSAppleScript(source: script) {
            appleScript.executeAndReturnError(&errorDict)
        }
        isLaunchAtLogin = enabled
    }
}
