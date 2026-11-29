import SwiftUI

@main
struct MacWattTrackerApp: App {
    @StateObject private var powerMonitor = PowerMonitor.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(powerMonitor: powerMonitor)
        } label: {
            HStack(spacing: 3) {
                if powerMonitor.isExternalConnected {
                    Image(systemName: "bolt.fill")
                        .renderingMode(.template)
                    Text(trayText(watt: "\(Int(round(powerMonitor.currentPlnWatt)))W"))
                        .monospacedDigit()
                } else {
                    Image(systemName: BatterySymbol.name(for: powerMonitor.batteryPercent))
                        .renderingMode(.template)
                    if powerMonitor.showBatteryPercentInMenuBar, let percent = powerMonitor.batteryPercent {
                        Text("\(percent)%")
                            .monospacedDigit()
                    }
                }
            }
        }
        .menuBarExtraStyle(.window)
    }

    private func trayText(watt: String) -> String {
        guard powerMonitor.showBatteryPercentInMenuBar, let percent = powerMonitor.batteryPercent else {
            return watt
        }
        return "\(watt) · \(percent)%"
    }
}

/// Maps a charge level to the closest SF Symbols battery glyph.
enum BatterySymbol {
    static func name(for percent: Int?, charging: Bool = false) -> String {
        if charging { return "battery.100percent.bolt" }
        guard let p = percent else { return "battery.100percent" }
        switch p {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}
