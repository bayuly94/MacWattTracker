import Foundation

/// Snapshot model of live power data shared between the main app and WidgetKit extension.
public struct LivePowerStatus: Codable {
    public let isExternalConnected: Bool
    public let currentPlnWatt: Double
    public let systemLoadWatt: Double
    public let adapterRating: String
    public let currentLocation: String
    public let currentPlaceName: String
    public let currentSSID: String?
    public let todayWh: Double
    public let todayHomeWh: Double
    public let todayOutsideWh: Double
    public let todayKWh: Double
    public let todayCost: Double
    public let todayDuration: String
    public let todayPeakWatt: Double
    public let monthWh: Double
    public let monthHomeWh: Double
    public let monthOutsideWh: Double
    public let monthKWh: Double
    public let monthCost: Double
    public let monthDuration: String
    public let tariffPerKWh: Double
    public let recentHistory: [RecentDaySummary]
    public let updatedAt: Date

    public init(
        isExternalConnected: Bool,
        currentPlnWatt: Double,
        systemLoadWatt: Double,
        adapterRating: String,
        currentLocation: String = "Home",
        currentPlaceName: String? = nil,
        currentSSID: String? = nil,
        todayWh: Double,
        todayHomeWh: Double? = nil,
        todayOutsideWh: Double = 0.0,
        todayKWh: Double,
        todayCost: Double,
        todayDuration: String,
        todayPeakWatt: Double,
        monthWh: Double,
        monthHomeWh: Double? = nil,
        monthOutsideWh: Double = 0.0,
        monthKWh: Double,
        monthCost: Double,
        monthDuration: String,
        tariffPerKWh: Double,
        recentHistory: [RecentDaySummary],
        updatedAt: Date
    ) {
        self.isExternalConnected = isExternalConnected
        self.currentPlnWatt = currentPlnWatt
        self.systemLoadWatt = systemLoadWatt
        self.adapterRating = adapterRating
        self.currentLocation = currentLocation
        self.currentPlaceName = currentPlaceName ?? currentLocation
        self.currentSSID = currentSSID
        self.todayWh = todayWh
        self.todayHomeWh = todayHomeWh ?? todayWh
        self.todayOutsideWh = todayOutsideWh
        self.todayKWh = todayKWh
        self.todayCost = todayCost
        self.todayDuration = todayDuration
        self.todayPeakWatt = todayPeakWatt
        self.monthWh = monthWh
        self.monthHomeWh = monthHomeWh ?? monthWh
        self.monthOutsideWh = monthOutsideWh
        self.monthKWh = monthKWh
        self.monthCost = monthCost
        self.monthDuration = monthDuration
        self.tariffPerKWh = tariffPerKWh
        self.recentHistory = recentHistory
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case isExternalConnected, currentPlnWatt, systemLoadWatt, adapterRating
        case currentLocation, currentPlaceName, currentSSID
        case todayWh, todayHomeWh, todayOutsideWh, todayKWh, todayCost, todayDuration, todayPeakWatt
        case monthWh, monthHomeWh, monthOutsideWh, monthKWh, monthCost, monthDuration
        case tariffPerKWh, recentHistory, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.isExternalConnected = try container.decode(Bool.self, forKey: .isExternalConnected)
        self.currentPlnWatt = try container.decode(Double.self, forKey: .currentPlnWatt)
        self.systemLoadWatt = try container.decode(Double.self, forKey: .systemLoadWatt)
        self.adapterRating = try container.decode(String.self, forKey: .adapterRating)
        let loc = try container.decodeIfPresent(String.self, forKey: .currentLocation) ?? "Home"
        self.currentLocation = loc
        self.currentPlaceName = try container.decodeIfPresent(String.self, forKey: .currentPlaceName) ?? loc
        self.currentSSID = try container.decodeIfPresent(String.self, forKey: .currentSSID)
        self.todayWh = try container.decode(Double.self, forKey: .todayWh)
        self.todayHomeWh = try container.decodeIfPresent(Double.self, forKey: .todayHomeWh) ?? self.todayWh
        self.todayOutsideWh = try container.decodeIfPresent(Double.self, forKey: .todayOutsideWh) ?? 0.0
        self.todayKWh = try container.decode(Double.self, forKey: .todayKWh)
        self.todayCost = try container.decode(Double.self, forKey: .todayCost)
        self.todayDuration = try container.decode(String.self, forKey: .todayDuration)
        self.todayPeakWatt = try container.decode(Double.self, forKey: .todayPeakWatt)
        self.monthWh = try container.decode(Double.self, forKey: .monthWh)
        self.monthHomeWh = try container.decodeIfPresent(Double.self, forKey: .monthHomeWh) ?? self.monthWh
        self.monthOutsideWh = try container.decodeIfPresent(Double.self, forKey: .monthOutsideWh) ?? 0.0
        self.monthKWh = try container.decode(Double.self, forKey: .monthKWh)
        self.monthCost = try container.decode(Double.self, forKey: .monthCost)
        self.monthDuration = try container.decode(String.self, forKey: .monthDuration)
        self.tariffPerKWh = try container.decode(Double.self, forKey: .tariffPerKWh)
        self.recentHistory = try container.decode([RecentDaySummary].self, forKey: .recentHistory)
        self.updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }

    public static var sharedFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MacWattTracker", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir.appendingPathComponent("live_status.json")
    }

    public static func loadLatest() -> LivePowerStatus {
        guard let data = try? Data(contentsOf: sharedFileURL),
              let status = try? JSONDecoder().decode(LivePowerStatus.self, from: data) else {
            return .placeholder
        }
        return status
    }

    public func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(self) {
            try? data.write(to: Self.sharedFileURL, options: [.atomic])
        }
    }

    public static var placeholder: LivePowerStatus {
        LivePowerStatus(
            isExternalConnected: true,
            currentPlnWatt: 18.5,
            systemLoadWatt: 16.8,
            adapterRating: "140W",
            currentLocation: "Home",
            currentSSID: "Home_WiFi",
            todayWh: 287.4,
            todayHomeWh: 287.4,
            todayOutsideWh: 0.0,
            todayKWh: 0.287,
            todayCost: 415.0,
            todayDuration: "2h 15m",
            todayPeakWatt: 65.0,
            monthWh: 8895.0,
            monthHomeWh: 8895.0,
            monthOutsideWh: 0.0,
            monthKWh: 8.895,
            monthCost: 12850.0,
            monthDuration: "64h 20m",
            tariffPerKWh: 1444.70,
            recentHistory: [
                RecentDaySummary(date: "2026-11-24", label: "Today", kwh: 0.29, cost: 415.0),
                RecentDaySummary(date: "2026-11-23", label: "Yesterday", kwh: 1.45, cost: 2095.0),
                RecentDaySummary(date: "2026-11-22", label: "Sun, Nov 22", kwh: 0.98, cost: 1416.0),
                RecentDaySummary(date: "2026-11-21", label: "Sat, Nov 21", kwh: 1.82, cost: 2629.0)
            ],
            updatedAt: Date()
        )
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
}

public struct RecentDaySummary: Codable, Identifiable {
    public var id: String { date }
    public let date: String
    public let label: String
    public let kwh: Double
    public let cost: Double

    public init(date: String, label: String, kwh: Double, cost: Double) {
        self.date = date
        self.label = label
        self.kwh = kwh
        self.cost = cost
    }
}
