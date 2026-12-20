import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MacWattTrackerCore

/// Clean, modern macOS Menu Bar Popover adaptive to Light & Dark Mode.
public struct MenuBarPopoverView: View {
    @ObservedObject var powerMonitor: PowerMonitor

    @State private var selectedTab: Int = 0
    @State private var exportMessage: String? = nil
    @State private var showingExportAlert: Bool = false
    @State private var isRefreshing: Bool = false
    @State private var refreshRotation: Double = 0

    public init(powerMonitor: PowerMonitor) {
        self.powerMonitor = powerMonitor
    }

    public var body: some View {
        VStack(spacing: 0) {
            // MARK: - 1. Header (Live PLN Status & Power Draw)
            headerView
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 12)

            Divider()
                .opacity(0.6)

            // MARK: - 2. Summary Cards (Today & This Month)
            summaryCardsSection
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

            Divider()
                .opacity(0.6)

            // MARK: - 3. Segmented Tab Switcher
            Picker("", selection: $selectedTab) {
                Text("History").tag(0)
                Text("Settings").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()
                .opacity(0.6)

            // MARK: - 4. Tab Content
            if selectedTab == 0 {
                historyListView
            } else {
                settingsView
            }

            Divider()
                .opacity(0.6)

            // MARK: - 5. Footer Info
            footerView
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
        .frame(width: 350, height: 800)
        .background(Color(NSColor.windowBackgroundColor))
        .alert("Export CSV", isPresented: $showingExportAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(exportMessage ?? "")
        }
    }

    // MARK: - Header View
    private var headerView: some View {
        VStack(spacing: 10) {
            // Pill Status Badge & Location Badge
            HStack(spacing: 6) {
                if powerMonitor.isExternalConnected {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 7, height: 7)
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.green)
                        Text("Connected (\(powerMonitor.displayAdapterRating))")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.green)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.green.opacity(0.12))
                    .clipShape(Capsule())

                    // Location Mode Pill Switcher
                    Button(action: {
                        powerMonitor.cycleLocationMode()
                    }) {
                        HStack(spacing: 4) {
                            let isHome = powerMonitor.currentLocation == .home
                            let label = isHome ? "🏠 \(powerMonitor.currentPlaceName)" : "☕️ Outside"
                            Text(label)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(isHome ? .blue : .orange)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(powerMonitor.currentLocation == .home ? Color.blue.opacity(0.12) : Color.orange.opacity(0.12))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Mode: \(powerMonitor.locationMode.rawValue) (\(powerMonitor.currentPlaceName)). Click to switch mode.")
                } else {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.secondary)
                            .frame(width: 7, height: 7)
                        Image(systemName: "battery.100")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.secondary)
                        Text("Battery Mode (Tracking Paused)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color(NSColor.quaternaryLabelColor))
                    .clipShape(Capsule())
                }

                Spacer()

                Button(action: {
                    guard !isRefreshing else { return }
                    isRefreshing = true
                    withAnimation(.easeInOut(duration: 0.45)) {
                        refreshRotation += 360
                    }
                    powerMonitor.samplePower {
                        isRefreshing = false
                    }
                }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(isRefreshing ? .accentColor : .secondary)
                        .rotationEffect(.degrees(refreshRotation))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Refresh power reading now")
            }

            // Big Live Watt Display
            VStack(spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(powerMonitor.isExternalConnected ? String(format: "%.1f", powerMonitor.currentPlnWatt) : "0.0")
                        .font(.system(size: 36, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.primary)

                    Text("W")
                        .font(.system(size: 18, weight: .medium, design: .rounded))
                        .foregroundColor(.secondary)
                }

                if powerMonitor.isExternalConnected {
                    if powerMonitor.currentLocation == .outside {
                        Text("Outside Mode • Energy recorded as Free (Rp 0 to home bill)")
                            .font(.system(size: 11))
                            .foregroundColor(.orange)
                    } else {
                        Text("Estimated Wall Outlet Draw")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                } else {
                    Text("On battery • Wall outlet power = 0 W")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }

            // Sub-info Daya Murni Sistem
            if powerMonitor.isExternalConnected {
                HStack(spacing: 8) {
                    Text("System Load: \(String(format: "%.1f", powerMonitor.systemLoadWatt)) W")
                    Text("•")
                        .foregroundColor(Color(NSColor.tertiaryLabelColor))
                    Text("Adapter Input: \(String(format: "%.1f", powerMonitor.systemPowerInWatt)) W")
                }
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            }
        }
    }

    // MARK: - Summary Cards (Today & This Month)
    private var summaryCardsSection: some View {
        HStack(spacing: 10) {
            // Today Card
            summaryCard(
                title: "TODAY",
                icon: "calendar",
                cost: "Rp \(powerMonitor.formattedTodayCost)",
                lines: todaySummaryLines
            )

            // Month Card
            summaryCard(
                title: "THIS MONTH",
                icon: "chart.bar.fill",
                cost: "Rp \(powerMonitor.formattedMonthCost)",
                lines: monthSummaryLines
            )
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var todaySummaryLines: [(String, String)] {
        var lines: [(String, String)] = []
        if powerMonitor.homePlaces.count > 1 {
            for home in powerMonitor.homePlaces {
                let wh = powerMonitor.todayRecord.whForPlace(placeId: home.id)
                lines.append((home.name, powerMonitor.formattedKWh(wh: wh)))
            }
        } else {
            lines.append(("Home", powerMonitor.formattedKWh(wh: powerMonitor.todayRecord.homeWh)))
        }
        lines.append(("Outside", powerMonitor.formattedKWh(wh: powerMonitor.todayRecord.outsideWh)))
        lines.append(("Duration", powerMonitor.todayRecord.formattedDuration))
        lines.append(("Peak", String(format: "%.1f W", powerMonitor.todayRecord.peakWatt)))
        return lines
    }

    private var monthSummaryLines: [(String, String)] {
        var lines: [(String, String)] = []
        let ym = PowerMonitor.formatYearMonthKey(Date())
        if powerMonitor.homePlaces.count > 1 {
            for home in powerMonitor.homePlaces {
                let wh = HistoryStore.shared.monthlyHomeWh(for: ym, placeId: home.id)
                lines.append((home.name, powerMonitor.formattedKWh(wh: wh)))
            }
        } else {
            lines.append(("Home", powerMonitor.formattedKWh(wh: powerMonitor.monthHomeWh)))
        }
        lines.append(("Outside", powerMonitor.formattedKWh(wh: powerMonitor.monthOutsideWh)))
        lines.append(("Duration", powerMonitor.formatDuration(seconds: powerMonitor.monthActiveSeconds)))
        lines.append(("Rate", "Rp \(powerMonitor.formattedTariff)/kWh"))
        return lines
    }

    private func summaryCard(title: String, icon: String, cost: String, lines: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.secondary)
                Text(title)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.secondary)
            }

            Text(cost)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundColor(.primary)

            VStack(alignment: .leading, spacing: 2) {
                ForEach(lines, id: \.0) { item in
                    HStack {
                        Text(item.0)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Text(item.1)
                            .foregroundColor(.primary)
                            .monospacedDigit()
                    }
                    .font(.system(size: 10))
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(NSColor.controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color(NSColor.separatorColor).opacity(0.4), lineWidth: 0.5)
        )
    }

    // MARK: - Daily History List
    private var historyListView: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                if powerMonitor.historyRecords.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "tray")
                            .font(.system(size: 26))
                            .foregroundColor(.secondary)
                        Text("No usage history recorded yet.")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
                } else {
                    ForEach(powerMonitor.historyRecords) { record in
                        historyRow(record)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private func historyRow(_ record: DailyRecord) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(record.friendlyDateLabel)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.primary)

                    if record.date == powerMonitor.todayRecord.date {
                        Text("Today")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.12))
                            .foregroundColor(.accentColor)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }

                HStack(spacing: 6) {
                    Text(record.formattedDuration)
                    Text("•")
                        .foregroundColor(Color(NSColor.tertiaryLabelColor))
                    Text("Peak \(String(format: "%.0f W", record.peakWatt))")
                    if record.outsideWh > 0 {
                        Text("•")
                            .foregroundColor(Color(NSColor.tertiaryLabelColor))
                        Text("☕️ \(powerMonitor.formattedKWh(wh: record.outsideWh))")
                            .foregroundColor(.orange)
                    }
                }
                .font(.system(size: 10))
                .foregroundColor(.secondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 3) {
                let homeCost = record.calculateTotalCost(homes: powerMonitor.homePlaces)
                Text("Rp \(powerMonitor.formatCurrency(homeCost))")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(.primary)

                Text(powerMonitor.formattedKWh(wh: record.totalWh))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color(NSColor.controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color(NSColor.separatorColor).opacity(0.3), lineWidth: 0.5)
        )
    }

    // MARK: - Settings Tab
    private var settingsView: some View {
        ScrollView {
            VStack(spacing: 12) {
                // Section 1: Location & Detection Policies
                VStack(spacing: 0) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Location Mode")
                                .font(.system(size: 11, weight: .semibold))
                            Text(powerMonitor.locationMode.rawValue)
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                        }

                        Spacer()

                        Picker("", selection: $powerMonitor.locationMode) {
                            ForEach(LocationMode.allCases, id: \.self) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(width: 155)
                    }
                    .padding(10)

                    Divider().opacity(0.4)

                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Outside Charging")
                                .font(.system(size: 11, weight: .semibold))
                            Text(powerMonitor.outsidePolicy == .free ? "Free (Rp 0 to home bill)" : "Pause Tracking")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                        }

                        Spacer()

                        Picker("", selection: $powerMonitor.outsidePolicy) {
                            Text("Free (Rp 0)").tag(OutsidePolicy.free)
                            Text("Pause").tag(OutsidePolicy.pause)
                        }
                        .pickerStyle(.menu)
                        .frame(width: 130)
                    }
                    .padding(10)
                }
                .background(Color(NSColor.controlBackgroundColor).opacity(0.6))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                // Section 2: My Homes (Daftar Rumah & Tarif Masing-masing)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("MY HOMES")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.secondary)

                        Spacer()

                        Button(action: {
                            _ = powerMonitor.addHomePlace(name: "Rumah \(powerMonitor.homePlaces.count + 1)")
                        }) {
                            HStack(spacing: 4) {
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 10))
                                Text("Add Home")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    .padding(.horizontal, 2)

                    ForEach(powerMonitor.homePlaces) { home in
                        homePlaceCard(home)
                    }
                }

                // Section 3: General System
                VStack(spacing: 0) {
                    Toggle("Launch at login", isOn: Binding(
                        get: { powerMonitor.isLaunchAtLogin },
                        set: { newValue in powerMonitor.toggleLaunchAtLogin(enabled: newValue) }
                    ))
                    .font(.system(size: 11, weight: .semibold))
                    .toggleStyle(.switch)
                    .padding(10)
                }
                .background(Color(NSColor.controlBackgroundColor).opacity(0.6))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    // MARK: - Home Place Card
    private func homePlaceCard(_ home: HomePlace) -> some View {
        let isActive = (powerMonitor.currentLocation == .home && powerMonitor.activeHomePlace?.id == home.id)

        return VStack(alignment: .leading, spacing: 8) {
            // Header: Name field + Active badge + Delete button
            HStack(spacing: 6) {
                Image(systemName: "house.fill")
                    .font(.system(size: 11))
                    .foregroundColor(isActive ? .blue : .secondary)

                TextField("Home Name", text: Binding(
                    get: { home.name },
                    set: { newName in
                        var updated = home
                        updated.name = newName
                        powerMonitor.updateHomePlace(updated)
                    }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 11, weight: .semibold))

                Spacer()

                if isActive {
                    Text("ACTIVE")
                        .font(.system(size: 8, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.12))
                        .foregroundColor(.blue)
                        .clipShape(Capsule())
                }

                if powerMonitor.homePlaces.count > 1 {
                    Button(action: {
                        powerMonitor.deleteHomePlace(id: home.id)
                    }) {
                        Image(systemName: "trash")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Delete \(home.name)")
                }
            }

            Divider().opacity(0.4)

            // Tariff Row
            HStack(spacing: 6) {
                Text("PLN Tariff")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.secondary)

                Spacer()

                HStack(spacing: 3) {
                    Text("Rp")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)

                    TextField("1444.70", value: Binding(
                        get: { home.tariffPerKWh },
                        set: { newT in
                            var updated = home
                            updated.tariffPerKWh = newT
                            powerMonitor.updateHomePlace(updated)
                        }
                    ), format: .number.precision(.fractionLength(0...2)))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 75)
                    .font(.system(size: 10))
                    .multilineTextAlignment(.trailing)

                    Text("/kWh")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
            }

            // Quick Tariff Presets
            HStack(spacing: 5) {
                Button("R-1 (1,444)") {
                    var updated = home
                    updated.tariffPerKWh = 1444.70
                    powerMonitor.updateHomePlace(updated)
                }
                .buttonStyle(.bordered)
                .tint(home.tariffPerKWh == 1444.70 ? .accentColor : nil)
                .controlSize(.mini)

                Button("R-2 (1,699)") {
                    var updated = home
                    updated.tariffPerKWh = 1699.53
                    powerMonitor.updateHomePlace(updated)
                }
                .buttonStyle(.bordered)
                .tint(home.tariffPerKWh == 1699.53 ? .accentColor : nil)
                .controlSize(.mini)

                Spacer()
            }

            Divider().opacity(0.4)

            // Wi-Fi SSIDs
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Wi-Fi SSIDs")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)

                    Spacer()

                    if let currentSSID = powerMonitor.currentSSID, !currentSSID.isEmpty {
                        let isAlreadyAdded = home.wifiSSIDs.contains(currentSSID)
                        Button(action: {
                            powerMonitor.toggleCurrentWifiForHome(placeId: home.id)
                        }) {
                            HStack(spacing: 3) {
                                Image(systemName: isAlreadyAdded ? "checkmark.circle.fill" : "plus.circle")
                                    .font(.system(size: 9))
                                Text(isAlreadyAdded ? "Wi-Fi Added" : "+ Current (\(currentSSID))")
                                    .font(.system(size: 9, weight: .semibold))
                            }
                            .foregroundColor(isAlreadyAdded ? .blue : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if home.wifiSSIDs.isEmpty {
                    Text("No Wi-Fi SSIDs assigned")
                        .font(.system(size: 9))
                        .foregroundColor(Color(NSColor.tertiaryLabelColor))
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(home.wifiSSIDs, id: \.self) { wifi in
                                HStack(spacing: 3) {
                                    Image(systemName: "wifi")
                                        .font(.system(size: 8))
                                    Text(wifi)
                                        .font(.system(size: 9))
                                    Button(action: {
                                        powerMonitor.removeWifiFromHome(placeId: home.id, ssid: wifi)
                                    }) {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 8))
                                            .foregroundColor(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.blue.opacity(0.08))
                                .clipShape(Capsule())
                            }
                        }
                    }
                }
            }

            Divider().opacity(0.4)

            // GPS Safe Radius
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("GPS Safe Radius")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.secondary)

                        if let dist = powerMonitor.distance(to: home) {
                            let distText = dist < 1000 ? "\(Int(dist))m away" : String(format: "%.1f km away", dist / 1000.0)
                            Text(dist <= home.radiusMeters ? "Inside radius (\(distText))" : "Outside radius (\(distText))")
                                .font(.system(size: 9))
                                .foregroundColor(.secondary)
                        } else if home.latitude == nil {
                            Text("Coordinates not set")
                                .font(.system(size: 9))
                                .foregroundColor(.secondary)
                        } else {
                            Text("GPS configured")
                                .font(.system(size: 9))
                                .foregroundColor(.secondary)
                        }
                    }

                    Spacer()

                    Picker("", selection: Binding(
                        get: { Int(home.radiusMeters) },
                        set: { powerMonitor.setRadiusForHome(placeId: home.id, meters: Double($0)) }
                    )) {
                        Text("50m").tag(50)
                        Text("100m").tag(100)
                        Text("150m").tag(150)
                        Text("250m").tag(250)
                        Text("500m").tag(500)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 140)
                }

                HStack {
                    Button(action: {
                        powerMonitor.setGPSForHomeToCurrent(placeId: home.id)
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: "location.fill")
                                .font(.system(size: 9))
                            Text(home.latitude == nil ? "Set Current GPS" : "Update GPS")
                                .font(.system(size: 10, weight: .medium))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Spacer()

                    if home.latitude != nil {
                        Button("Reset GPS") {
                            powerMonitor.resetGPSForHome(placeId: home.id)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 9))
                        .foregroundColor(.secondary)
                    }
                }
            }
        }
        .padding(10)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isActive ? Color.blue.opacity(0.3) : Color(NSColor.separatorColor).opacity(0.3), lineWidth: 1)
        )
    }

    // MARK: - Footer View (Updates info & bottom right icon actions)
    private var footerView: some View {
        HStack(alignment: .center) {
            Text("Updates every 5s • v0.1.0")
                .font(.system(size: 10))
                .foregroundColor(.secondary)

            Spacer()

            HStack(spacing: 12) {
                Button(action: exportCSVFile) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help("Export History to CSV File")

                Button(role: .destructive, action: {
                    NSApplication.shared.terminate(nil)
                }) {
                    Image(systemName: "power")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.red.opacity(0.85))
                }
                .buttonStyle(.plain)
                .help("Quit MacWattTracker")
            }
        }
    }

    // MARK: - CSV Export Handler
    private func exportCSVFile() {
        NSApplication.shared.activate(ignoringOtherApps: true)

        let savePanel = NSSavePanel()
        savePanel.title = "Save MacWattTracker History"
        savePanel.nameFieldStringValue = "MacWattTracker_History_\(PowerMonitor.formatDateKey(Date())).csv"
        savePanel.allowedContentTypes = [.commaSeparatedText]

        savePanel.begin { response in
            if response == .OK, let targetURL = savePanel.url {
                do {
                    try powerMonitor.exportCSV(to: targetURL)
                    exportMessage = "History successfully exported to:\n\(targetURL.lastPathComponent)"
                    showingExportAlert = true
                } catch {
                    exportMessage = "Failed to export file: \(error.localizedDescription)"
                    showingExportAlert = true
                }
            }
        }
    }
}
