import DeviceActivity
import FamilyControls
import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject private var model: ElapseModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var pickerPresented = false
    @State private var tutorialPresented = TutorialVisitStore.reserveFirstVisit()
    @State private var aboutPresented = false
    #if DEBUG
    @State private var diagnosticsPresented = false
    #endif
    @State private var notificationPermissionInProgress = false

    @Environment(\.colorScheme) private var scheme

    private var tint: Color { EverPalette.tide(scheme) }
    private var appCount: Int { model.selection.applicationTokens.count }
    private var mayViewToday: Bool { appCount > 0 && model.hasFamilyAuthorization }

    private var monitoringStatus: HomeMonitoringStatus {
        if !model.hasFamilyAuthorization && model.pulseStoreStatus != "corrupt" { return .needsPermission }
        guard model.pulseStoreStatus == "ready" else { return .needsAttention }
        if model.actualRegistrationPresent && !model.pulseSnapshot.monitoringDesired { return .needsAttention }
        return HomeMonitoringStatus.resolve(
            authorized: model.hasFamilyAuthorization,
            selectedAppCount: model.selection.applicationTokens.count,
            desired: model.pulseSnapshot.monitoringDesired,
            exactRegistration: model.isMonitoring && model.systemScheduleRepeatsDaily == true,
            intervalActive: model.pulseSnapshot.lifecycleState == .active,
            intervalCycleIsToday: model.pulseSnapshot.intervalCycleKey == PulseCycle.key(for: Date()),
            registrationFailed: model.pulseSnapshot.phase == .failed
        )
    }

    private var statusKey: LocalizedStringKey {
        switch monitoringStatus {
        case .needsPermission: return "home.status.permission"
        case .needsApps: return "home.status.apps"
        case .off: return "home.status.off"
        case .on: return "home.status.on"
        case .checking: return "home.status.checking"
        case .needsAttention: return "home.status.attention"
        }
    }

    private var statusDetailKey: LocalizedStringKey {
        if monitoringStatus == .needsPermission { return "home.detail.permission" }
        if model.pulseStoreStatus == "corrupt" { return "home.detail.corrupt" }
        if model.pulseStoreStatus != "ready" { return "home.detail.unavailable" }
        if model.selection.applicationTokens.isEmpty && model.canStopExperiment && model.hasFamilyAuthorization {
            return "home.detail.reselect"
        }
        switch monitoringStatus {
        case .needsPermission: return "home.detail.permission"
        case .needsApps: return "home.detail.apps"
        case .off: return "home.detail.off"
        case .on: return "home.detail.on"
        case .checking: return "home.detail.checking"
        case .needsAttention: return "home.detail.attention"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Everwhile")
                            .font(.system(.largeTitle, design: .serif, weight: .semibold))
                            .foregroundStyle(scheme == .dark ? Color.white : EverPalette.ink)
                            .accessibilityAddTraits(.isHeader)
                        Text("home.tagline").font(.subheadline).foregroundStyle(.secondary)
                    }
                    statusPanel
                    settings
                    if model.canStopExperiment {
                        Label("home.editLocked", systemImage: "lock")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if !model.selection.categoryTokens.isEmpty || !model.selection.webDomainTokens.isEmpty {
                        Text("home.appsOnly").font(.footnote).foregroundStyle(.secondary)
                    }
                    if ["save_failed", "interval_save_failed", "selection_save_failed",
                        "selection_decode_failed", "selection_read_failed", "shared_diagnostic_write_failed"].contains(model.lastResult) {
                        Text("home.saveIssue").font(.footnote)
                    }
                    Divider()
                    todayLink
                }
                .padding(.horizontal, 22).padding(.bottom, 28)
                .frame(maxWidth: 610)
                .frame(maxWidth: .infinity)
            }
            .background(EverPalette.paper(scheme).ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .tint(tint)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("about.title", systemImage: "info.circle") { aboutPresented = true }
                            .accessibilityIdentifier("about-open")
                        #if DEBUG
                        Button("home.diagnostics", systemImage: "slider.horizontal.3") { diagnosticsPresented = true }
                            .accessibilityIdentifier("developer-diagnostics")
                        #endif
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .accessibilityLabel(Text("home.menu"))
                    }
                    .accessibilityIdentifier("home-menu")
                }
            }
            #if DEBUG
            .navigationDestination(isPresented: $diagnosticsPresented) { DiagnosticsView() }
            #endif
            .sheet(isPresented: $aboutPresented) { AboutSupportView() }
            .sheet(isPresented: $tutorialPresented) {
                QuickStartTutorialView()
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
            .familyActivityPicker(
                isPresented: $pickerPresented,
                selection: Binding(
                    get: { model.selection },
                    set: { model.updateSelection($0) }
                )
            )
            .task { await model.refreshState() }
            .refreshable { await model.refreshState() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                Task { await model.refreshState() }
            }
            .task(id: monitoringStatus) {
                // The extension writes asynchronously. Only re-read while checking, never re-register here.
                guard monitoringStatus == .checking else { return }
                for delay in [1, 2, 4, 8] {
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                    guard scenePhase == .active, monitoringStatus == .checking else { return }
                    model.refreshExperimentState()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await model.refreshState() } }
            }
        }
    }

    @ViewBuilder
    private var primaryAction: some View {
        if model.hasFamilyAuthorization && model.pulseStoreStatus != "ready" && !model.canStopExperiment {
            Button("home.retry") { Task { await model.refreshState() } }.buttonStyle(.bordered)
        } else if monitoringStatus == .needsPermission {
            Button {
                Task { await model.requestFamilyAuthorization() }
            } label: {
                Label("home.allowScreenTime", systemImage: "hourglass").frame(maxWidth: .infinity)
            }
            .buttonStyle(SunButton())
            .accessibilityIdentifier("allow-screen-time")
            if model.isFamilyAuthorizationDenied,
               let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                Button("home.openSettings") { openURL(settingsURL) }
            }
            if model.canStopExperiment {
                Button("home.stop") { model.stopMonitoring() }
            }
        } else if model.canStopExperiment {
            Button(role: .destructive) { model.stopMonitoring() } label: {
                Label("home.stop", systemImage: "stop.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(EverPalette.amber)
        } else if model.selection.applicationTokens.isEmpty {
            Button { pickerPresented = true } label: {
                Text("home.chooseApps").frame(maxWidth: .infinity)
            }
            .buttonStyle(SunButton())
        } else {
            Button {
                notificationPermissionInProgress = true
                Task {
                    defer { notificationPermissionInProgress = false }
                    // First-use UI integration only; registration/reconcile stay unchanged.
                    if model.notificationStatus == .notDetermined {
                        await model.requestNotificationAuthorization()
                    }
                    model.startMonitoring()
                }
            } label: {
                Label("home.start", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(SunButton())
            .disabled(notificationPermissionInProgress || !model.canChangeSelection || model.pulseStoreStatus != "ready")
        }
    }


    private var statusPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Horizon(isOn: monitoringStatus == .on)
                .frame(height: dynamicTypeSize.isAccessibilitySize ? 72 : 126)
            VStack(alignment: .leading, spacing: 13) {
                Text(statusKey)
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(statusDetailKey)
                    .font(.subheadline).foregroundStyle(.white.opacity(0.86))
                    .fixedSize(horizontal: false, vertical: true)
                primaryAction
                    .controlSize(.large)
                if mayViewToday {
                    if model.notificationStatus == .notDetermined {
                        if model.canStopExperiment {
                            Button("home.allowAlerts") { Task { await model.requestNotificationAuthorization() } }
                        } else {
                            Text("home.notifications.firstStart").font(.footnote)
                        }
                    } else if model.notificationStatus != .authorized || model.notificationAlertSetting != .enabled {
                        Text("home.notifications.disabled").font(.footnote)
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                            Button("home.alertSettings") { openURL(url) }
                        }
                    }
                }
                if ["stop_intent_save_failed", "stop_unconfirmed"].contains(model.lastResult) {
                    Text("home.stopIssue").font(.footnote)
                }
            }
            .tint(EverPalette.amber)
            .foregroundStyle(.white)
            .padding(.horizontal, 22).padding(.top, 4).padding(.bottom, 22)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(EverPalette.ink)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private var settings: some View {
        VStack(spacing: 14) {
            Button { pickerPresented = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "square.stack.3d.up")
                        .foregroundStyle(tint).frame(width: 24).accessibilityHidden(true)
                    adaptiveRow {
                        Text(appCount == 0 ? "home.chooseApps" : "home.selected").font(.headline)
                        if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 4) }
                        HStack(spacing: 4) {
                            Text(verbatim: "\(appCount)")
                            Text(appCount == 1 ? "home.app" : "home.apps")
                        }.monospacedDigit().foregroundStyle(.secondary)
                    }
                    Image(systemName: model.canChangeSelection ? "chevron.right" : "lock")
                        .font(.footnote).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!model.hasFamilyAuthorization || !model.canChangeSelection || notificationPermissionInProgress)
            .accessibilityHint(Text(model.canChangeSelection ? "home.chooseApps.hint" : "home.editLocked"))
            Divider()
            HStack(spacing: 12) {
                Image(systemName: "bell").foregroundStyle(tint).frame(width: 24).accessibilityHidden(true)
                Text("home.interval").font(.headline)
                Spacer(minLength: 0)
                Text("home.minutes").font(.subheadline).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5),
                                     count: dynamicTypeSize.isAccessibilitySize ? 2 : 5), spacing: 6) {
                ForEach(DayPulsePlan.supportedIntervals, id: \.self) { minutes in
                    intervalOption(minutes)
                }
            }
            .disabled(!model.canChangeInterval || notificationPermissionInProgress)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("home.changeInterval"))
        }
    }

    private var adaptiveRow: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
    }

    private func intervalOption(_ minutes: Int) -> some View {
        let selected = model.configuredIntervalMinutes == minutes
        return Button { model.updateInterval(to: minutes) } label: {
            Text(verbatim: "\(minutes)")
                .font(.body.weight(selected ? .bold : .regular).monospacedDigit())
                .frame(maxWidth: .infinity, minHeight: 46)
                .foregroundStyle(selected ? (scheme == .dark ? EverPalette.ink : Color.white) : Color.primary)
                .background(selected ? tint : tint.opacity(scheme == .dark ? 0.13 : 0.07), in: Capsule())
                .overlay(alignment: .bottom) {
                    if selected { Circle().frame(width: 4, height: 4).padding(.bottom, 5)
                        .foregroundStyle(scheme == .dark ? EverPalette.ink : Color.white) }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: "\(minutes) \(String(localized: "home.minutes"))"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var todayLink: some View {
        NavigationLink {
            TodayReportView()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "chart.bar.fill").font(.title3)
                    .foregroundStyle(tint).frame(width: 46, height: 46)
                    .background(tint.opacity(0.1), in: Circle()).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("home.today").font(.title3.weight(.semibold))
                    Text(mayViewToday ? "home.today.detail" : "home.today.empty")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").foregroundStyle(tint).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!mayViewToday)
    }
}

private struct SunButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12).padding(.vertical, 14)
            .foregroundStyle(EverPalette.ink)
            .background(EverPalette.amber.opacity(configuration.isPressed ? 0.82 : 1), in: Capsule())
    }
}

#if DEBUG
private struct DiagnosticsView: View {
    @EnvironmentObject private var model: ElapseModel

    var body: some View {
        Form {
            Section("diagnostics.permissions") {
                LabeledContent("diagnostics.screenTime", value: model.authorizationDescription)
                LabeledContent("diagnostics.notifications", value: model.notificationDescription)
                LabeledContent("diagnostics.alerts", value: model.notificationAlertDescription)
                Button("diagnostics.requestNotifications") {
                    Task { await model.requestNotificationAuthorization() }
                }
            }
            Section("diagnostics.registration") {
                LabeledContent("diagnostics.configuration", value: model.pulseSnapshot.shortID)
                LabeledContent("diagnostics.state", value: model.experimentRegistrationDescription)
                LabeledContent("diagnostics.plannedEvents", value: String(model.pulseSnapshot.plannedEventCount))
                LabeledContent("diagnostics.systemEvents", value: model.observedRegisteredEventCount.map { String($0) } ?? "—")
                LabeledContent("diagnostics.lifecycle", value: model.pulseSnapshot.lifecycleState.rawValue)
                LabeledContent("diagnostics.generation", value: String(model.pulseSnapshot.intervalGeneration))
                LabeledContent("diagnostics.recoveries", value: String(model.pulseSnapshot.recoveryCount))
                LabeledContent("diagnostics.callbacks", value: String(model.pulseSnapshot.callbackCount))
                LabeledContent("diagnostics.requests", value: String(model.pulseSnapshot.acceptedRequestCount))
            }
            Section("diagnostics.tools") {
                Text("diagnostics.testNote").font(.footnote).foregroundStyle(.secondary)
                Button("diagnostics.testNotification") {
                    Task { await model.sendOrdinaryTestNotification() }
                }
                Button("diagnostics.refresh") {
                    Task { await model.refreshState() }
                }
                Button("diagnostics.copy") {
                    UIPasteboard.general.string = model.diagnosticSummary
                }
            }
            if let message = model.statusMessage {
                Section("diagnostics.lastResult") { Text(message).textSelection(.enabled) }
            }
            Section("diagnostics.summary") {
                LabeledContent("diagnostics.version", value: model.versionDescription)
                Text(model.diagnosticSummary)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
            }
        }
        .navigationTitle("diagnostics.title")
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif

struct TodayReportView: View {
    @EnvironmentObject private var model: ElapseModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var scheme
    @State private var cutoff = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.hasFamilyAuthorization && !model.selection.applicationTokens.isEmpty {
                Text("today.scope")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 22).padding(.top, 6)
                DeviceActivityReport(.elapseToday, filter: DeviceActivityFilter(
                    segment: .hourly(during: TodayInterval.make(now: cutoff)),
                    devices: nil, applications: model.selection.applicationTokens))
            } else {
                ContentUnavailableView("home.today.empty", systemImage: "chart.bar")
            }
        }
        .background(EverPalette.paper(scheme))
        .navigationTitle("today.title")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { cutoff = Date() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            cutoff = Date()
        }
    }
}

extension DeviceActivityReport.Context {
    static let elapseToday = Self("elapse.today")
}
