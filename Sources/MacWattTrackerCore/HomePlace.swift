import Foundation

/// Entity representing an individual home or living place with its own PLN tariff, Wi-Fi SSIDs, and GPS coordinates.
public struct HomePlace: Codable, Identifiable, Hashable, Equatable {
    public var id: UUID
    public var name: String
    public var tariffPerKWh: Double
    public var wifiSSIDs: [String]
    public var latitude: Double?
    public var longitude: Double?
    public var radiusMeters: Double

    public init(
        id: UUID = UUID(),
        name: String,
        tariffPerKWh: Double = 1444.70,
        wifiSSIDs: [String] = [],
        latitude: Double? = nil,
        longitude: Double? = nil,
        radiusMeters: Double = 150.0
    ) {
        self.id = id
        self.name = name
        self.tariffPerKWh = tariffPerKWh
        self.wifiSSIDs = wifiSSIDs
        self.latitude = latitude
        self.longitude = longitude
        self.radiusMeters = radiusMeters
    }
}
