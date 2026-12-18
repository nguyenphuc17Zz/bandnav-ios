import SwiftUI
import MapKit

struct ActiveNavigationView: View {
    @ObservedObject var viewModel: NavigationViewModel
    let route: NavigationRoute
    @Environment(\.colorScheme) private var colorScheme

    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var is3DCamera: Bool = true
    @State private var isFollowingUser: Bool = true
    @State private var freeLookResetTask: Task<Void, Never>?
    @State private var bandPillPopped: Bool = false
    @State private var showBandPreviewPopover: Bool = false
    @State private var showTurnList: Bool = false
    @State private var showBandHistorySheet: Bool = false
    @State private var isStressToolsExpanded: Bool = false
    @State private var isDraggingScrubber: Bool = false
    @State private var dragScrubberFraction: Double = 0

    var body: some View {
        let p = D3Palette(scheme: colorScheme)
        let snap = viewModel.activeSnapshot
        let splitRoute = splitRouteCoordinates(snapshot: snap)
        let turnBeacon = upcomingTurnBeacon(snapshot: snap)

        Map(position: $cameraPosition) {
            // 1. Traveled portion behind rider (dimmed neutral slate so remaining path pops immediately)
            if splitRoute.traveled.count >= 2 {
                MapPolyline(coordinates: splitRoute.traveled)
                    .stroke(
                        Color.white.opacity(p.isLight ? 0.55 : 0.16),
                        style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round)
                    )
                MapPolyline(coordinates: splitRoute.traveled)
                    .stroke(
                        Color.gray.opacity(p.isLight ? 0.45 : 0.36),
                        style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round)
                    )
            }

            // 2. Active remaining route ahead (vibrant Royal Signal Blue + crisp casing)
            if splitRoute.remaining.count >= 2 {
                MapPolyline(coordinates: splitRoute.remaining)
                    .stroke(
                        Color.white.opacity(p.isLight ? 0.94 : 0.28),
                        style: StrokeStyle(lineWidth: 11.5, lineCap: .round, lineJoin: .round)
                    )
                MapPolyline(coordinates: splitRoute.remaining)
                    .stroke(
                        p.signal,
                        style: StrokeStyle(lineWidth: 7.5, lineCap: .round, lineJoin: .round)
                    )
            }

            // 3. Upcoming intersection turn beacon anchored directly on the upcoming corner
            if let beacon = turnBeacon {
                Annotation("", coordinate: beacon.coordinate) {
                    ZStack {
                        Circle()
                            .fill(beacon.isImminent ? p.amber : p.signal)
                            .frame(width: 26, height: 26)
                            .overlay(Circle().stroke(Color.white, lineWidth: 2.5))
                            .shadow(color: Color.black.opacity(0.28), radius: 5, y: 2)
                        Image(systemName: D3ManeuverIcon.systemImage(for: beacon.maneuver))
                            .font(.system(size: 12, weight: .black))
                            .foregroundStyle(beacon.isImminent ? Color(hex: 0x141416) : .white)
                    }
                }
            }

            if viewModel.isSimulating4x,
               viewModel.simulator.isGPSJitterEnabled,
               let rawCoord = viewModel.simulator.lastRawSimulatedCoordinate {
                Annotation("", coordinate: CLLocationCoordinate2D(latitude: rawCoord.latitude, longitude: rawCoord.longitude)) {
                    ZStack {
                        Circle()
                            .fill(p.amber.opacity(0.28))
                            .frame(width: 24, height: 24)
                        Circle()
                            .fill(p.amber)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                    }
                }
            }

            if let userCoord = currentDisplayCoordinate {
                Annotation("", coordinate: userCoord) {
                    RadarPulseMarker(
                        accent: p.signal,
                        isNavigatingChevron: viewModel.arrivalSummary == nil,
                        headingDegrees: is3DCamera ? 0 : viewModel.liveHeading
                    )
                }
            }

            Marker(
                route.destinationName,
                coordinate: CLLocationCoordinate2D(
                    latitude: route.destinationCoordinate.latitude,
                    longitude: route.destinationCoordinate.longitude
                )
            )
            .tint(p.rose)
        }
        .mapStyle(viewModel.settings.mapStyle.swiftUIMapStyle(showsTraffic: viewModel.settings.showLiveTraffic))
        .mapControls { }
        .onChange(of: cameraPosition.positionedByUser) { _, byUser in
            if byUser && viewModel.arrivalSummary == nil && is3DCamera {
                enterFreeLookMode()
            }
        }
        .onMapCameraChange(frequency: .onEnd) { _ in
            if !isFollowingUser && is3DCamera && viewModel.arrivalSummary == nil {
                scheduleFreeLookAutoRecenter()
            }
        }
        .ignoresSafeArea()
        .onAppear {
            updateNavigationCamera(animated: false)
        }
        .onDisappear {
            freeLookResetTask?.cancel()
            freeLookResetTask = nil
        }
        .onChange(of: viewModel.liveCoordinate) { _, _ in
            if is3DCamera && isFollowingUser && viewModel.arrivalSummary == nil {
                updateNavigationCamera(animated: true, snappyLiveTracking: true)
            }
        }
        .onChange(of: viewModel.liveHeading) { _, _ in
            if is3DCamera && isFollowingUser && viewModel.arrivalSummary == nil {
                updateNavigationCamera(animated: true, snappyLiveTracking: true)
            }
        }
        .onChange(of: is3DCamera) { _, now3D in
            if now3D {
                freeLookResetTask?.cancel()
                isFollowingUser = true
            }
            updateNavigationCamera(animated: true)
        }
        .onChange(of: viewModel.bandPulseTick) { _, _ in
            triggerBandPillPop()
        }
        .onChange(of: viewModel.arrivalSummary) { _, summary in
            if let summary {
                freeLookResetTask?.cancel()
                showBandPreviewPopover = false
                focusCameraOnArrival(summary.coordinate)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if viewModel.arrivalSummary == nil {
                topTurnHUDContainer(palette: p, snapshot: snap)
            } else {
                arrivalTopToastOnly(palette: p)
            }
        }
        .overlay(alignment: .trailing) {
            rightFloatingButtons(palette: p)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let summary = viewModel.arrivalSummary {
                arrivalSummaryDeck(palette: p, summary: summary)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                bottomCockpitArea(palette: p, snapshot: snap)
            }
        }
        .animation(D3Spring.soft, value: viewModel.arrivalSummary != nil)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showTurnList) {
            TurnListSheet(
                route: route,
                currentStepIndex: snap?.currentStepIndex,
                onSelectStepForSimulation: viewModel.isSimulating4x ? { tappedIdx in
                    viewModel.simulatorJumpToTurnStep(tappedIdx)
                } : nil
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .preferredColorScheme(viewModel.preferredColorScheme)
        }
        .sheet(isPresented: $showBandHistorySheet) {
            BandAlertTimelineSheet(viewModel: viewModel)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(viewModel.preferredColorScheme)
        }
    }

    // MARK: - Top Floating Turn HUD ("Trên: ... / Ra: ...", Tap for Turn List)

    private func topTurnHUDContainer(palette p: D3Palette, snapshot snap: NavigationSnapshot?) -> some View {
        VStack(spacing: 8) {
            topTurnHUDCard(palette: p, snapshot: snap)
                .contentShape(RoundedRectangle(cornerRadius: D3Radius.hud, style: .continuous))
                .onTapGesture {
                    D3Haptics.light()
                    showTurnList = true
                }

            if let la = snap?.lookAheadTurn {
                doubleTurnBanner(palette: p, lookAhead: la)
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else if let follow = snap?.followingStepPreview,
                      viewModel.simulator.lockCountdownRemaining == 0,
                      viewModel.simulator.tunnelRemainingSeconds == 0 {
                followingStepTab(palette: p, preview: follow)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            if viewModel.isSimulating4x && viewModel.simulator.lockCountdownRemaining > 0 {
                HStack(spacing: 10) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(p.amber)
                    Text("Khóa màn hình ngay • Bắt đầu sau \(viewModel.simulator.lockCountdownRemaining)s")
                        .font(.system(size: 12, weight: .heavy))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Spacer(minLength: 4)
                    Button("Chạy ngay") {
                        D3Haptics.light()
                        viewModel.cancelLockCountdownAndStartNow()
                    }
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(Color(hex: 0x141416))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(p.amber))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous).fill(Color(hex: 0x141416)))
                .shadow(color: p.shadowColor, radius: 10, y: 4)
                .transition(.move(edge: .top).combined(with: .opacity))
            } else if viewModel.isSimulating4x && viewModel.simulator.tunnelRemainingSeconds > 0 {
                HStack(spacing: 8) {
                    Image(systemName: "antenna.radiowaves.left.and.right.slash")
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(.white)
                    Text("Đang chui hầm mất GPS • Ra hầm sau \(String(format: "%.1fs", viewModel.simulator.tunnelRemainingSeconds))")
                        .font(.system(size: 12, weight: .heavy))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous).fill(p.rose))
                .shadow(color: p.rose.opacity(0.32), radius: 10, y: 4)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if let toast = viewModel.toastMessage {
                Text(toast)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(p.inkText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(p.inkFill))
                    .shadow(color: p.shadowColor, radius: 10, y: 4)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .animation(D3Spring.pop, value: snap?.lookAheadTurn)
        .animation(D3Spring.soft, value: viewModel.toastMessage)
    }

    @ViewBuilder
    private func arrivalTopToastOnly(palette p: D3Palette) -> some View {
        if let toast = viewModel.toastMessage {
            Text(toast)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(p.inkText)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Capsule().fill(p.inkFill))
                .shadow(color: p.shadowColor, radius: 10, y: 4)
                .padding(.top, 10)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private func topTurnHUDCard(palette p: D3Palette, snapshot snap: NavigationSnapshot?) -> some View {
        let isOffRoute = (snap?.isOffRoute ?? false) || viewModel.isRerouting
        let isArrive = snap?.upcomingManeuver == .arrive
        let isImminent = (snap.map { $0.distanceToTurnMeters <= $0.imminentThresholdMeters } ?? false) && !isArrive
        let isDoublePulseImminent = isImminent && (snap?.upcomingManeuver.requiresDoublePulseAtImminent ?? false)

        // Editorial contrast palette: crisp surface normally; unmistakable high-contrast inversion when imminent/off-route
        let useInvertedSurface = isOffRoute || isArrive || isImminent
        let cardFill: Color = {
            if isOffRoute { return p.rose }
            if isArrive { return p.emerald }
            if isImminent {
                if p.isLight {
                    return Color(hex: 0x141416) // Editorial Deep Ink inversion in sunlight!
                } else {
                    return isDoublePulseImminent ? p.amber : p.signal
                }
            }
            return p.bgCard
        }()

        let primaryText: Color = {
            if !useInvertedSurface { return p.textPrimary }
            if !p.isLight && isDoublePulseImminent { return Color(hex: 0x09090B) }
            return .white
        }()

        let secondaryText: Color = {
            if !useInvertedSurface { return p.textSecondary }
            if !p.isLight && isDoublePulseImminent { return Color(hex: 0x09090B).opacity(0.75) }
            return Color.white.opacity(0.76)
        }()

        let iconTileFill: Color = {
            if isOffRoute || isArrive { return Color.white.opacity(0.18) }
            if isImminent {
                return isDoublePulseImminent ? p.amber : p.signal
            }
            return p.signalSubtle
        }()

        let iconTileTint: Color = {
            if isOffRoute || isArrive { return .white }
            if isImminent {
                return isDoublePulseImminent ? Color(hex: 0x141416) : .white
            }
            return p.signal
        }()

        let distMeters = snap?.distanceToTurnMeters ?? 0
        let distFormatted = BandNotificationFormatter.formatDistanceShort(distMeters)
        let actionUpper = snap.map {
            let base = BandNotificationFormatter.actionUppercase(for: $0.upcomingManeuver)
            return isImminent ? "\(base) NGAY" : base
        } ?? "ĐANG ĐỊNH VỊ"

        return VStack(alignment: .leading, spacing: 10) {
            // Top Micro-Status Row (with subtle Turn List hint chevron)
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(viewModel.isSimulating4x ? p.amber : (isOffRoute ? Color.white : p.emerald))
                        .frame(width: 7, height: 7)
                    Text(simulatorOrLiveTopStatusText)
                    .font(.system(size: 10, weight: .heavy))
                    .tracking(0.4)
                    .foregroundStyle(secondaryText)
                }

                Spacer()

                if let snap {
                    HStack(spacing: 4) {
                        Text("Bước \(snap.currentStepIndex + 1)/\(max(1, snap.totalSteps))")
                            .font(.system(size: 10, weight: .bold))
                            .monospacedDigit()
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .heavy))
                    }
                    .foregroundStyle(secondaryText)
                }
            }

            // Main Arrow Tile + Odometer Distance + "Trên: / Ra:"
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous)
                        .fill(iconTileFill)
                        .frame(width: 58, height: 58)
                    Image(systemName: D3ManeuverIcon.systemImage(for: snap?.upcomingManeuver ?? .straight))
                        .font(.system(size: 27, weight: .heavy))
                        .foregroundStyle(iconTileTint)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(distFormatted)
                            .font(.system(size: 30, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText(value: distMeters))
                            .foregroundStyle(primaryText)
                            .animation(D3Spring.settle, value: distFormatted)

                        Text(actionUpper)
                            .font(.system(size: 15, weight: .heavy))
                            .foregroundStyle(isImminent && p.isLight ? (isDoublePulseImminent ? p.amber : p.signal) : primaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }

                    if let snap {
                        if let onRoad = snap.onRoadName, !onRoad.isEmpty,
                           onRoad.caseInsensitiveCompare(snap.toRoadName ?? "") != .orderedSame {
                            HStack(spacing: 4) {
                                Text("Trên:")
                                    .foregroundStyle(secondaryText)
                                Text(onRoad)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(secondaryText)
                                    .lineLimit(1)
                            }
                            .font(.system(size: 13))
                        }

                        if let toRoad = snap.toRoadName, !toRoad.isEmpty {
                            HStack(spacing: 4) {
                                Text(snap.upcomingManeuver == .arrive ? "Đích:" : "Ra:")
                                    .foregroundStyle(secondaryText)
                                Text(toRoad)
                                    .fontWeight(.heavy)
                                    .foregroundStyle(primaryText)
                                    .lineLimit(1)
                            }
                            .font(.system(size: 16))
                        }
                    }
                }

                Spacer(minLength: 0)
            }

            // 3pt Turn-Proximity Fill Bar (250m -> 0m peripheral-vision countdown)
            if !isOffRoute && !isArrive && distMeters <= 250.0 {
                let fillFraction = max(0.04, min(1.0, 1.0 - (distMeters / 250.0)))
                let barTrack: Color = useInvertedSurface ? Color.white.opacity(0.16) : p.bgTray
                let barFill: Color = {
                    if isImminent {
                        return isDoublePulseImminent ? p.amber : (p.isLight ? p.signal : .white)
                    }
                    return p.signal
                }()
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(barTrack)
                        Capsule()
                            .fill(barFill)
                            .frame(width: max(8, geo.size.width * fillFraction))
                    }
                }
                .frame(height: 3)
                .padding(.top, 2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: D3Radius.hud, style: .continuous)
                .fill(cardFill)
                .shadow(color: p.shadowColor, radius: 18, x: 0, y: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: D3Radius.hud, style: .continuous)
                .strokeBorder(useInvertedSurface ? Color.white.opacity(0.14) : p.borderSubtle, lineWidth: 1)
                .allowsHitTesting(false)
        )
        .animation(D3Spring.soft, value: useInvertedSurface)
    }

    private func followingStepTab(palette p: D3Palette, preview: LookAheadTurn) -> some View {
        let labelText: String = {
            if let road = preview.roadName, !road.isEmpty {
                return road
            }
            return BandNotificationFormatter.actionTitleCase(for: preview.maneuver)
        }()

        return HStack {
            HStack(spacing: 6) {
                Text("Sau đó")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(p.textSecondary)
                Image(systemName: D3ManeuverIcon.systemImage(for: preview.maneuver))
                    .font(.system(size: 11, weight: .black))
                    .foregroundStyle(p.signal)
                Text(labelText)
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .d3FloatingSurface(radius: D3Radius.row, style: .frostedGlass)

            Spacer(minLength: 0)
        }
    }

    private func doubleTurnBanner(palette p: D3Palette, lookAhead la: LookAheadTurn) -> some View {
        let sym = BandNotificationFormatter.symbol(for: la.maneuver, style: viewModel.settings.symbolStyle)
        let verb = BandNotificationFormatter.actionTitleCase(for: la.maneuver)
        let road = la.roadName.map { " \($0)" } ?? ""
        let symPart = sym.isEmpty ? "" : "\(sym) "

        return HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 13, weight: .heavy))
            Text("Sau \(BandNotificationFormatter.formatDistanceShort(la.distanceMeters)) \(symPart)\(verb)\(road)!")
                .font(.system(size: 13, weight: .heavy))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Color(hex: 0x141416))
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous)
                .fill(p.amber)
        )
        .shadow(color: p.amber.opacity(0.32), radius: 10, y: 4)
    }

    // MARK: - Right Edge Floating Controls (Apple Maps Frosted Glass Rail)

    private func rightFloatingButtons(palette p: D3Palette) -> some View {
        let isVoiceMuted = viewModel.settings.voiceMode == .off

        return VStack(spacing: 9) {
            if viewModel.arrivalSummary == nil {
                D3MapCircleButton(
                    systemImage: "",
                    tint: is3DCamera ? p.signal : p.textPrimary,
                    textLabel: is3DCamera ? "3D" : "2D"
                ) {
                    is3DCamera.toggle()
                }
            }

            D3MapLayerMenuButton(
                currentStyle: viewModel.settings.mapStyle,
                showsTraffic: viewModel.settings.showLiveTraffic,
                onSelectStyle: { viewModel.setMapStyle($0) },
                onToggleTraffic: { viewModel.toggleLiveTraffic() }
            )

            D3MapCircleButton(
                systemImage: isVoiceMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                tint: isVoiceMuted ? p.textMuted : p.signal
            ) {
                viewModel.toggleQuickVoiceMute()
            }
            .accessibilityLabel(isVoiceMuted ? "Bật giọng nói" : "Tắt giọng nói")

            D3MapCircleButton(
                systemImage: colorScheme == .light ? "moon.fill" : "sun.max.fill",
                tint: colorScheme == .light ? p.textPrimary : p.amber
            ) {
                viewModel.toggleAppearanceQuick(currentScheme: colorScheme)
            }

            D3MapCircleButton(systemImage: "gearshape.fill") {
                viewModel.showSettings = true
            }
        }
        .padding(.trailing, 14)
    }

    // MARK: - Bottom Cockpit Area (Free-Look Recenter + Band Preview + Speedometer + Dock)

    private func bottomCockpitArea(palette p: D3Palette, snapshot snap: NavigationSnapshot?) -> some View {
        let totalMeters = max(1.0, route.distanceMeters)
        let remainingMeters = snap?.remainingRouteMeters ?? totalMeters
        let progressFraction = max(0.0, min(1.0, 1.0 - (remainingMeters / totalMeters)))

        return VStack(spacing: 10) {
            // Optional Mini Band 11 Pro OLED Card (toggled by tapping the Band Pill)
            if showBandPreviewPopover, let payload = viewModel.lastBandPayload {
                miniBandOLEDPreviewCard(payload: payload, palette: p)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 2)
                    .transition(.scale(scale: 0.92, anchor: .bottomTrailing).combined(with: .opacity))
            }

            // Free-Look Recenter Pill (appears only when user pans/zooms the 3D map)
            if !isFollowingUser && is3DCamera {
                HStack {
                    Button {
                        recenterOnUser()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "location.north.fill")
                                .font(.system(size: 12, weight: .heavy))
                            Text("Về giữa")
                                .font(.system(size: 13, weight: .heavy))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(p.signal))
                        .shadow(color: p.signal.opacity(0.38), radius: 10, y: 4)
                    }
                    .buttonStyle(D3TactileButtonStyle())
                    Spacer()
                }
                .padding(.horizontal, 2)
                .transition(.scale(scale: 0.88, anchor: .bottomLeading).combined(with: .opacity))
            }

            // Interactive Compact Simulator Lab Deck (visible ONLY during simulation, hidden 100% on real rides!)
            if viewModel.isSimulating4x {
                simulatorLabDeck(palette: p)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Speedometer Dial (Real ride) OR Compact Speed Pill (Simulation to keep 3D map spacious) + Live Band Pill
            HStack(alignment: .bottom, spacing: 10) {
                if viewModel.isSimulating4x {
                    let simMult = viewModel.simulator.activeEffectiveMultiplier
                    HStack(spacing: 4) {
                        Text("\(Int((snap?.speedKmh ?? 0).rounded()))")
                            .font(.system(size: 14, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(p.textPrimary)
                        Text("km/h")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(p.textMuted)
                        if simMult > 1 {
                            Text("• \(simMult)x")
                                .font(.system(size: 11, weight: .heavy, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(p.signal)
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .d3FloatingSurface(radius: 999, style: .frostedGlass)
                } else {
                    SpeedometerDial(speedKmh: Int((snap?.speedKmh ?? 0).rounded()))
                }

                Spacer(minLength: 6)

                bandStatusPopPill(palette: p)
            }
            .padding(.horizontal, 2)

            // Concentric Floating Cockpit Dock + 3pt Progress Hairline
            VStack(spacing: 12) {
                // 3pt trip progress hairline
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(p.bgTray)
                        Capsule()
                            .fill(p.signal)
                            .frame(width: max(8, geo.size.width * progressFraction))
                            .animation(D3Spring.soft, value: progressFraction)
                    }
                }
                .frame(height: 3.5)

                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        if let snap {
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text(BandNotificationFormatter.formatMinutes(snap.remainingDurationSeconds))
                                    .font(.system(size: 21, weight: .heavy, design: .rounded))
                                    .monospacedDigit()
                                    .contentTransition(.numericText(value: snap.remainingDurationSeconds))
                                    .foregroundStyle(p.textPrimary)
                                Text("• \(BandNotificationFormatter.formatDistanceShort(snap.remainingRouteMeters))")
                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(p.textSecondary)
                                Text("• tới \(BandNotificationFormatter.formatArrivalClock(remainingSeconds: snap.remainingDurationSeconds))")
                                    .font(.system(size: 12, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(p.emerald)
                                    .lineLimit(1)
                            }
                        }
                        Text("Đích: \(route.destinationName)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(p.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    VStack(alignment: .trailing, spacing: 3) {
                        HStack(spacing: 4) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(p.emerald)
                            Text("Khóa máy OK")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(p.emerald)
                        }
                        Text(voiceShortStatus)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(p.textSecondary)
                    }
                }

                // Giant 1-hand Instant Controls: Resend to Band + 1-Tap Stop
                HStack(spacing: 10) {
                    Button {
                        D3Haptics.medium()
                        viewModel.resendCurrentAlertToBand()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "applewatch.radiowaves.left.and.right")
                                .font(.system(size: 14, weight: .bold))
                            Text("Bắn lại Band")
                                .font(.system(size: 14, weight: .heavy))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .padding(.horizontal, 10)
                        .foregroundStyle(p.signal)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(
                            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                                .fill(p.signalSubtle)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                                .strokeBorder(p.signal.opacity(0.24), lineWidth: 1)
                        )
                    }
                    .buttonStyle(D3TactileButtonStyle())

                    Button {
                        D3Haptics.medium()
                        viewModel.stopNavigation(clearAlerts: false)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 13, weight: .bold))
                            Text("Dừng")
                                .font(.system(size: 15, weight: .heavy))
                        }
                        .padding(.horizontal, 12)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(
                            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                                .fill(p.rose)
                        )
                        .shadow(color: p.rose.opacity(0.28), radius: 10, y: 4)
                    }
                    .buttonStyle(D3TactileButtonStyle())
                }
            }
            .padding(16)
            .d3FloatingSurface(radius: D3Radius.sheet)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .animation(D3Spring.pop, value: isFollowingUser)
        .animation(D3Spring.pop, value: showBandPreviewPopover)
    }

    // MARK: - Compact Interactive Simulator Lab Deck (Sofa Testing Only)

    private var simulatorOrLiveTopStatusText: String {
        if !viewModel.isSimulating4x {
            return viewModel.isRerouting ? "ĐANG TÍNH LẠI ĐƯỜNG…" : "ĐANG DẪN ĐƯỜNG"
        }
        let sim = viewModel.simulator
        if sim.lockCountdownRemaining > 0 {
            return "CHỜ KHÓA MÁY • \(sim.lockCountdownRemaining)s"
        }
        if sim.tunnelRemainingSeconds > 0 {
            return "CHUI HẦM • MẤT GPS"
        }
        if sim.isPausedRedLight {
            return "ĐÈN ĐỎ • 0 KM/H"
        }
        if sim.isAlertReadPacing {
            return "ĐỌC THẺ BAND • RỒI \(sim.speedMode.shortLabel.uppercased())"
        }
        if sim.isSlowingForCorner && sim.isAutoCornerBrakeEnabled && sim.speedMode != .x1 {
            return "PHANH CUA (1x) • RỒI \(sim.speedMode.shortLabel.uppercased())"
        }
        return "CHẠY THỬ • \(sim.speedMode.shortLabel.uppercased())"
    }

    private func simulatorLabDeck(palette p: D3Palette) -> some View {
        let sim = viewModel.simulator
        let isRedLight = sim.isPausedRedLight
        let displayFrac = isDraggingScrubber ? dragScrubberFraction : sim.progressFraction
        let displayMeters = displayFrac * sim.totalRouteMeters
        let isBraking = sim.isSlowingForCorner && sim.isAutoCornerBrakeEnabled && sim.speedMode != .x1
        let speedPillLabel = isBraking ? "\(sim.speedMode.shortLabel)→1x" : sim.speedMode.shortLabel
        let hasCollision = viewModel.alertCollisionCount > 0

        return VStack(spacing: 7) {
            // Live Band Alert Read-Pacing Countdown Strip (visible ONLY during the 4.5s/5.2s read pause)
            if sim.isAlertReadPacing && sim.alertReadRemainingSeconds > 0.05 {
                let ratio = max(0.0, min(1.0, sim.alertReadRemainingSeconds / max(0.1, sim.alertReadTotalSeconds)))
                HStack(spacing: 8) {
                    Image(systemName: "applewatch.radiowaves.left.and.right")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(p.emerald)
                    Text("Đọc thẻ Band • \(String(format: "%.1fs", sim.alertReadRemainingSeconds))")
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(p.textPrimary)

                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(p.bgTray)
                            Capsule()
                                .fill(p.emerald)
                                .frame(width: max(4, g.size.width * ratio))
                        }
                    }
                    .frame(height: 5)

                    Button("Bỏ qua") {
                        D3Haptics.light()
                        viewModel.skipSimulatorAlertReadPacing()
                    }
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(p.signal)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(p.signalSubtle))
                }
                .padding(.horizontal, 4)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // Row 1: Video-Style Route Timeline Scrubber with Turn Milestone Dots
            HStack(spacing: 8) {
                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    let thumbX = max(8, min(w - 8, w * displayFrac))

                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(p.bgTray)
                            .frame(height: 6)

                        Capsule()
                            .fill(p.signal)
                            .frame(width: max(6, w * displayFrac), height: 6)

                        ForEach(Array(sim.turnMarkerFractions.enumerated()), id: \.offset) { _, markFrac in
                            Circle()
                                .fill(markFrac <= displayFrac ? Color.white : p.amber)
                                .frame(width: 5, height: 5)
                                .position(x: max(4, min(w - 4, w * markFrac)), y: 11)
                        }

                        Circle()
                            .fill(Color.white)
                            .frame(width: 16, height: 16)
                            .overlay(Circle().stroke(p.signal, lineWidth: 2.5))
                            .shadow(color: p.shadowColor, radius: 3, y: 1)
                            .position(x: thumbX, y: 11)
                    }
                    .frame(height: 22)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { val in
                                let f = max(0.0, min(0.995, val.location.x / w))
                                isDraggingScrubber = true
                                dragScrubberFraction = f
                            }
                            .onEnded { val in
                                let f = max(0.0, min(0.995, val.location.x / w))
                                isDraggingScrubber = false
                                D3Haptics.light()
                                viewModel.scrubSimulator(toFraction: f)
                            }
                    )
                }
                .frame(height: 22)

                Text("\(BandNotificationFormatter.formatDistanceShort(displayMeters))/\(BandNotificationFormatter.formatDistanceShort(sim.totalRouteMeters))")
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)

            // Row 2: Compact Primary Transport & Auto-Speed Strip
            HStack(spacing: 6) {
                Button {
                    D3Haptics.light()
                    viewModel.simulatorJumpToPreviousTurn()
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 12, weight: .heavy))
                        .foregroundStyle(p.textPrimary)
                        .frame(width: 34, height: 32)
                        .background(Capsule().fill(p.bgTray))
                }
                .buttonStyle(D3TactileButtonStyle())
                .accessibilityLabel("Tua lại cua trước")

                Button {
                    D3Haptics.light()
                    viewModel.toggleSimulatorRedLight()
                } label: {
                    Image(systemName: isRedLight ? "play.fill" : "pause.fill")
                        .font(.system(size: 12, weight: .heavy))
                        .foregroundStyle(isRedLight ? Color(hex: 0x141416) : p.textPrimary)
                        .frame(width: 36, height: 32)
                        .background(Capsule().fill(isRedLight ? p.amber : p.bgTray))
                }
                .buttonStyle(D3TactileButtonStyle())
                .accessibilityLabel(isRedLight ? "Chạy tiếp" : "Giả lập đèn đỏ")

                Button {
                    D3Haptics.light()
                    viewModel.simulatorJumpToNextTurn()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 12, weight: .heavy))
                        .foregroundStyle(p.textPrimary)
                        .frame(width: 34, height: 32)
                        .background(Capsule().fill(p.bgTray))
                }
                .buttonStyle(D3TactileButtonStyle())
                .accessibilityLabel("Nhảy tới cua kế")

                Button {
                    D3Haptics.light()
                    viewModel.cycleSimulatorSpeed()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isBraking ? "tortoise.fill" : "gauge.with.dots.needle.67percent")
                            .font(.system(size: 10, weight: .heavy))
                        Text(speedPillLabel)
                            .font(.system(size: 11, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    .foregroundStyle(isBraking ? Color(hex: 0x141416) : p.signal)
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(Capsule().fill(isBraking ? p.amber : p.signalSubtle))
                }
                .buttonStyle(D3TactileButtonStyle())

                Spacer(minLength: 0)

                Button {
                    D3Haptics.light()
                    showBandHistorySheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "list.bullet.rectangle.portrait")
                            .font(.system(size: 11, weight: .heavy))
                        Text("\(viewModel.bandAlertHistory.count)")
                            .font(.system(size: 11, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                        if hasCollision {
                            Circle()
                                .fill(p.amber)
                                .frame(width: 6, height: 6)
                        }
                    }
                    .foregroundStyle(p.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(Capsule().fill(p.bgTray))
                }
                .buttonStyle(D3TactileButtonStyle())
                .accessibilityLabel("Lịch sử thẻ Band")

                Button {
                    D3Haptics.light()
                    withAnimation(D3Spring.pop) {
                        isStressToolsExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "flask.fill")
                            .font(.system(size: 11, weight: .heavy))
                        Image(systemName: isStressToolsExpanded ? "chevron.down" : "chevron.up")
                            .font(.system(size: 8, weight: .heavy))
                    }
                    .foregroundStyle((isStressToolsExpanded || sim.isGPSJitterEnabled) ? Color(hex: 0x141416) : p.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(Capsule().fill((isStressToolsExpanded || sim.isGPSJitterEnabled) ? p.amber : p.bgTray))
                }
                .buttonStyle(D3TactileButtonStyle())
                .accessibilityLabel("Mở công cụ Stress-Test")
            }

            // Row 3: Expandable Real-World Stress-Test Pills (Collapsed by default to keep 3D map spacious!)
            if isStressToolsExpanded {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        Button {
                            D3Haptics.light()
                            viewModel.toggleSimulatorAutoCornerBrake()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: sim.isAutoCornerBrakeEnabled ? "checkmark.shield.fill" : "bolt.slash.fill")
                                    .font(.system(size: 10, weight: .heavy))
                                Text(sim.isAutoCornerBrakeEnabled ? "Phanh cua: BẬT" : "Phanh cua: TẮT")
                                    .font(.system(size: 11, weight: .heavy))
                            }
                            .foregroundStyle(sim.isAutoCornerBrakeEnabled ? p.emerald : p.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(sim.isAutoCornerBrakeEnabled ? p.emeraldSubtle : p.bgTray))
                        }
                        .buttonStyle(D3TactileButtonStyle())

                        Button {
                            D3Haptics.medium()
                            viewModel.toggleSimulatorGPSJitter()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "dot.radiowaves.left.and.right")
                                    .font(.system(size: 10, weight: .heavy))
                                Text(sim.isGPSJitterEnabled ? "Nhiễu GPS: BẬT" : "Nhiễu GPS")
                                    .font(.system(size: 11, weight: .heavy))
                            }
                            .foregroundStyle(sim.isGPSJitterEnabled ? Color(hex: 0x141416) : p.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(sim.isGPSJitterEnabled ? p.amber : p.bgTray))
                        }
                        .buttonStyle(D3TactileButtonStyle())

                        Button {
                            D3Haptics.medium()
                            viewModel.simulatorInjectTunnelBlackout()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "antenna.radiowaves.left.and.right.slash")
                                    .font(.system(size: 10, weight: .heavy))
                                Text("Chui hầm")
                                    .font(.system(size: 11, weight: .heavy))
                            }
                            .foregroundStyle(p.rose)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(p.roseSubtle))
                        }
                        .buttonStyle(D3TactileButtonStyle())

                        Button {
                            D3Haptics.medium()
                            viewModel.simulatorInjectOffRoute()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.uturn.left.circle.fill")
                                    .font(.system(size: 10, weight: .heavy))
                                Text("Lệch 75m")
                                    .font(.system(size: 11, weight: .heavy))
                            }
                            .foregroundStyle(p.rose)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(p.roseSubtle))
                        }
                        .buttonStyle(D3TactileButtonStyle())

                        Button {
                            D3Haptics.medium()
                            viewModel.simulatorInjectWrongWay()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 10, weight: .heavy))
                                Text("Ngược 180°")
                                    .font(.system(size: 11, weight: .heavy))
                            }
                            .foregroundStyle(p.amber)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(p.amberSubtle))
                        }
                        .buttonStyle(D3TactileButtonStyle())

                        Button {
                            D3Haptics.medium()
                            viewModel.rerollRandomTest()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "die.face.5.fill")
                                    .font(.system(size: 10, weight: .heavy))
                                Text("Đổi đường")
                                    .font(.system(size: 11, weight: .heavy))
                            }
                            .foregroundStyle(p.signal)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(p.signalSubtle))
                        }
                        .buttonStyle(D3TactileButtonStyle())
                    }
                }
                .scrollIndicators(.hidden)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .d3FloatingSurface(radius: D3Radius.tile, style: .frostedGlass)
        .animation(D3Spring.soft, value: sim.isAlertReadPacing)
        .animation(D3Spring.pop, value: isStressToolsExpanded)
    }

    // MARK: - Live Band Pill & Mini OLED Wrist Card

    private func bandStatusPopPill(palette p: D3Palette) -> some View {
        let liveTitle = viewModel.lastBandPayload?.title ?? "Band sẵn sàng"
        let hasPayload = viewModel.lastBandPayload != nil

        return Button {
            guard hasPayload else { return }
            D3Haptics.light()
            withAnimation(D3Spring.pop) {
                showBandPreviewPopover.toggle()
            }
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(p.emerald)
                    .frame(width: 8, height: 8)
                Image(systemName: "applewatch.radiowaves.left.and.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(p.emerald)
                Text(liveTitle)
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if hasPayload {
                    Image(systemName: showBandPreviewPopover ? "chevron.down" : "chevron.up")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(p.textMuted)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
            .d3FloatingSurface(radius: 999, style: .frostedGlass)
            .overlay(
                Capsule()
                    .strokeBorder(bandPillPopped ? p.emerald : Color.clear, lineWidth: 2)
                    .allowsHitTesting(false)
            )
            .scaleEffect(bandPillPopped ? 1.07 : 1.0)
            .animation(D3Spring.pop, value: bandPillPopped)
            .frame(maxWidth: 235, alignment: .trailing)
        }
        .buttonStyle(D3TactileButtonStyle(pressedScale: 0.97))
    }

    private func miniBandOLEDPreviewCard(payload: BandAlertPayload, palette p: D3Palette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(p.emerald)
                    .frame(width: 6, height: 6)
                Text("BAND 11 PRO • ANCS")
                    .font(.system(size: 9, weight: .heavy))
                    .tracking(0.6)
                    .foregroundStyle(Color.white.opacity(0.62))
                Spacer()
                if payload.doublePulse {
                    Text("RUNG 2 NHỊP")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(Color(hex: 0x09090B))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(p.amber))
                }
            }

            Text(payload.title)
                .font(.system(size: 15, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(2)

            if !payload.body.isEmpty {
                Text(payload.body)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.84))
                    .lineLimit(4)
            }

            if !viewModel.bandAlertHistory.isEmpty {
                Button {
                    D3Haptics.light()
                    showBandPreviewPopover = false
                    showBandHistorySheet = true
                } label: {
                    HStack(spacing: 4) {
                        Text("Xem lịch sử \(viewModel.bandAlertHistory.count) thẻ")
                            .font(.system(size: 10, weight: .heavy))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .heavy))
                    }
                    .foregroundStyle(p.emerald)
                    .padding(.top, 2)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(width: 248, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                .fill(Color(hex: 0x09090B))
                .shadow(color: Color.black.opacity(0.36), radius: 16, y: 6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                .allowsHitTesting(false)
        )
        .onTapGesture {
            D3Haptics.light()
            withAnimation(D3Spring.pop) {
                showBandPreviewPopover = false
            }
        }
    }

    // MARK: - Arrival Summary Deck (GPS Already Off for Battery Safety)

    private func arrivalSummaryDeck(palette p: D3Palette, summary: ArrivalSummary) -> some View {
        let isSaved = viewModel.isPlaceSaved(coordinate: summary.coordinate)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: summary.wasIdleAutoStop ? "pause.circle.fill" : "checkmark.seal.fill")
                        .font(.system(size: 13, weight: .heavy))
                    Text(summary.wasIdleAutoStop ? "ĐÃ TỰ DỪNG" : "ĐÃ TỚI NƠI")
                        .font(.system(size: 11, weight: .heavy))
                        .tracking(0.5)
                }
                .foregroundStyle(summary.wasIdleAutoStop ? p.amber : p.emerald)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(summary.wasIdleAutoStop ? p.amberSubtle : p.emeraldSubtle))

                Spacer()

                Text("Đã tắt GPS tiết kiệm pin")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(p.textSecondary)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(summary.destinationName)
                    .font(.system(size: 21, weight: .heavy))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(2)

                if !summary.destinationAddress.isEmpty {
                    Text(summary.destinationAddress)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(2)
                }
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("QUÃNG ĐƯỜNG")
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(0.5)
                        .foregroundStyle(p.textMuted)
                    Text(BandNotificationFormatter.formatDistanceShort(summary.totalDistanceMeters))
                        .font(.system(size: 20, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(p.textPrimary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                        .fill(p.bgTray)
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(summary.wasSimulated4x ? "MÔ PHỎNG 3D" : "THỜI GIAN")
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(0.5)
                        .foregroundStyle(p.textMuted)
                    Text(BandNotificationFormatter.formatMinutes(summary.elapsedSeconds))
                        .font(.system(size: 20, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(p.textPrimary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                        .fill(p.bgTray)
                )
            }

            HStack(spacing: 10) {
                if summary.wasSimulated4x {
                    Button {
                        D3Haptics.medium()
                        viewModel.rerollRandomTest()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "die.face.5.fill")
                                .font(.system(size: 14, weight: .bold))
                            Text("Test tuyến mới")
                                .font(.system(size: 14, weight: .heavy))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .padding(.horizontal, 12)
                        .foregroundStyle(p.signal)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(
                            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                                .fill(p.signalSubtle)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                                .strokeBorder(p.signal.opacity(0.30), lineWidth: 1)
                        )
                    }
                    .buttonStyle(D3TactileButtonStyle())
                } else {
                    Button {
                        if isSaved {
                            D3Haptics.light()
                        } else {
                            D3Haptics.success()
                        }
                        viewModel.toggleBookmark(
                            name: summary.destinationName,
                            address: summary.destinationAddress,
                            coordinate: summary.coordinate
                        )
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
                                .font(.system(size: 14, weight: .bold))
                            Text(isSaved ? "Đã lưu" : "Lưu điểm quen")
                                .font(.system(size: 14, weight: .heavy))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .padding(.horizontal, 12)
                        .foregroundStyle(isSaved ? p.signal : p.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(
                            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                                .fill(isSaved ? p.signalSubtle : p.bgTray)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                                .strokeBorder(isSaved ? p.signal.opacity(0.35) : p.borderSubtle, lineWidth: 1)
                        )
                    }
                    .buttonStyle(D3TactileButtonStyle())
                }

                Button {
                    D3Haptics.success()
                    viewModel.dismissArrivalAndReturnHome()
                } label: {
                    Text("Hoàn tất")
                        .font(.system(size: 15, weight: .heavy))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(
                            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                                .fill(p.signal)
                        )
                        .shadow(color: p.signal.opacity(0.32), radius: 12, y: 5)
                }
                .buttonStyle(D3TactileButtonStyle())
            }
        }
        .padding(18)
        .d3FloatingSurface(radius: D3Radius.sheet)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    // MARK: - 3D Camera, Dynamic Auto-Zoom & 2-Tone Route Helpers

    private struct TurnBeacon {
        let coordinate: CLLocationCoordinate2D
        let maneuver: ManeuverType
        let isImminent: Bool
    }

    private func splitRouteCoordinates(snapshot snap: NavigationSnapshot?) -> (traveled: [CLLocationCoordinate2D], remaining: [CLLocationCoordinate2D]) {
        let poly = route.polyline
        guard poly.count >= 2 else { return ([], []) }

        let polyLen = PolylineDecoder.totalLength(poly)
        guard polyLen > 1.0 else {
            return ([], poly.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) })
        }

        let fraction: Double
        if viewModel.isSimulating4x {
            fraction = viewModel.simulator.progressFraction
        } else if let matched = snap?.matchedProgressMeters, route.distanceMeters > 1.0 {
            fraction = max(0.0, min(1.0, matched / route.distanceMeters))
        } else if let rem = snap?.remainingRouteMeters, route.distanceMeters > 1.0 {
            fraction = max(0.0, min(1.0, 1.0 - (rem / route.distanceMeters)))
        } else {
            fraction = 0.0
        }

        let splitMeters = fraction * polyLen
        let parts = PolylineDecoder.split(polyline: poly, atDistance: splitMeters)
        return (
            traveled: parts.traveled.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) },
            remaining: parts.remaining.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        )
    }

    private func upcomingTurnBeacon(snapshot snap: NavigationSnapshot?) -> TurnBeacon? {
        guard viewModel.arrivalSummary == nil,
              let snap,
              snap.upcomingManeuver != .arrive,
              snap.distanceToTurnMeters > 10.0,
              route.steps.indices.contains(snap.currentStepIndex) else {
            return nil
        }
        let corner = route.steps[snap.currentStepIndex].endCoordinate
        let isImminent = snap.distanceToTurnMeters <= snap.imminentThresholdMeters
        return TurnBeacon(
            coordinate: CLLocationCoordinate2D(latitude: corner.latitude, longitude: corner.longitude),
            maneuver: snap.upcomingManeuver,
            isImminent: isImminent
        )
    }

    private var currentDisplayCoordinate: CLLocationCoordinate2D? {
        if let c = viewModel.liveCoordinate {
            return CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude)
        }
        if let c = viewModel.locationService.latestCoordinate {
            return CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude)
        }
        return route.steps.first.map {
            CLLocationCoordinate2D(latitude: $0.startCoordinate.latitude, longitude: $0.startCoordinate.longitude)
        }
    }

    private func enterFreeLookMode() {
        if isFollowingUser {
            D3Haptics.light()
            withAnimation(D3Spring.pop) {
                isFollowingUser = false
            }
        }
        scheduleFreeLookAutoRecenter()
    }

    private func scheduleFreeLookAutoRecenter() {
        freeLookResetTask?.cancel()
        freeLookResetTask = Task {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if !isFollowingUser && is3DCamera && viewModel.arrivalSummary == nil {
                    recenterOnUser()
                }
            }
        }
    }

    private func recenterOnUser() {
        freeLookResetTask?.cancel()
        freeLookResetTask = nil
        D3Haptics.medium()
        withAnimation(D3Spring.pop) {
            isFollowingUser = true
        }
        updateNavigationCamera(animated: true)
    }

    private func focusCameraOnArrival(_ coord: Coordinate) {
        let cam = MapCamera(
            centerCoordinate: CLLocationCoordinate2D(latitude: coord.latitude, longitude: coord.longitude),
            distance: 360,
            heading: 0,
            pitch: 42
        )
        withAnimation(D3Spring.soft) {
            cameraPosition = .camera(cam)
        }
    }

    private func updateNavigationCamera(animated: Bool, snappyLiveTracking: Bool = false) {
        let targetCam: MapCamera

        if is3DCamera, let user = currentDisplayCoordinate {
            // Dynamic Apple Maps-grade Auto-Zoom: close-up 185m near corners (<= 120m), wide 360-405m on straightaways!
            let distToTurn = viewModel.activeSnapshot?.distanceToTurnMeters ?? 300.0
            let speedKmh = viewModel.activeSnapshot?.speedKmh ?? 30.0
            let cameraDistance: Double
            let cameraPitch: Double
            let forwardMeters: Double

            if distToTurn <= 120.0 {
                cameraDistance = 185.0
                cameraPitch = 66.0
                forwardMeters = 32.0
            } else if distToTurn <= 260.0 {
                let t = (distToTurn - 120.0) / 140.0
                cameraDistance = 185.0 + 115.0 * t
                cameraPitch = 66.0 - 5.0 * t
                forwardMeters = 32.0 + 18.0 * t
            } else {
                cameraDistance = speedKmh >= 45.0 ? 405.0 : 360.0
                cameraPitch = 56.0
                forwardMeters = 60.0
            }

            let heading = viewModel.liveHeading
            let rad = heading * .pi / 180.0
            let dLat = (forwardMeters * cos(rad)) / 111_132.92
            let dLon = (forwardMeters * sin(rad)) / max(1.0, 111_319.49 * cos(user.latitude * .pi / 180.0))
            let lookAheadCenter = CLLocationCoordinate2D(
                latitude: user.latitude + dLat,
                longitude: user.longitude + dLon
            )
            targetCam = MapCamera(
                centerCoordinate: lookAheadCenter,
                distance: cameraDistance,
                heading: heading,
                pitch: cameraPitch
            )
        } else {
            // 2D full-route overview
            let lats = route.polyline.map(\.latitude)
            let lons = route.polyline.map(\.longitude)
            if let minLat = lats.min(), let maxLat = lats.max(),
               let minLon = lons.min(), let maxLon = lons.max() {
                let center = CLLocationCoordinate2D(
                    latitude: (minLat + maxLat) * 0.5,
                    longitude: (minLon + maxLon) * 0.5
                )
                let diag = Coordinate(latitude: minLat, longitude: minLon)
                    .distance(to: Coordinate(latitude: maxLat, longitude: maxLon))
                targetCam = MapCamera(
                    centerCoordinate: center,
                    distance: max(550.0, diag * 2.15),
                    heading: 0,
                    pitch: 0
                )
            } else {
                let fallback = currentDisplayCoordinate ?? CLLocationCoordinate2D(
                    latitude: route.destinationCoordinate.latitude,
                    longitude: route.destinationCoordinate.longitude
                )
                targetCam = MapCamera(centerCoordinate: fallback, distance: 700, heading: 0, pitch: 0)
            }
        }

        if animated {
            if snappyLiveTracking {
                // Tight linear 0.24s tracking matches 4 Hz fixes -> eliminates visual map lag behind Band alerts!
                withAnimation(.linear(duration: 0.24)) {
                    cameraPosition = .camera(targetCam)
                }
            } else {
                withAnimation(D3Spring.soft) {
                    cameraPosition = .camera(targetCam)
                }
            }
        } else {
            cameraPosition = .camera(targetCam)
        }
    }

    private func triggerBandPillPop() {
        bandPillPopped = true
        Task {
            try? await Task.sleep(nanoseconds: 750_000_000)
            await MainActor.run {
                bandPillPopped = false
            }
        }
    }

    private var voiceShortStatus: String {
        switch viewModel.settings.voiceMode {
        case .headphonesOnly:
            return viewModel.voiceCoach.isHeadphoneConnected ? "🎧 Tai nghe đã nối" : "🎧 Chờ tai nghe"
        case .always:
            return "🔊 Đọc loa ngoài"
        case .off:
            return "🔇 Tắt giọng nói"
        }
    }
}

// MARK: - Live Band Alert Timeline Sheet (Measures Exact Spacing & Overlap Warnings)

struct BandAlertTimelineSheet: View {
    @ObservedObject var viewModel: NavigationViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    var body: some View {
        let p = D3Palette(scheme: colorScheme)
        let records = viewModel.bandAlertHistory
        let minDelta = viewModel.minAlertSpacingSeconds
        let collisions = viewModel.alertCollisionCount

        NavigationStack {
            Group {
                if records.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "applewatch.radiowaves.left.and.right")
                            .font(.largeTitle)
                            .foregroundStyle(p.textMuted)
                        Text("Chưa có thẻ Band nào trong chuyến này")
                            .font(.headline)
                        Text("Bắt đầu chạy thử hoặc dẫn đường — mỗi lần bắn thẻ lên Band 11 Pro sẽ ghi mốc giây chi tiết tại đây.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 30)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 12) {
                            // Spacing & Collision Health Summary
                            HStack(spacing: 8) {
                                metricBox(
                                    label: "TỔNG THẺ",
                                    value: "\(records.count)",
                                    accent: p.signal,
                                    palette: p
                                )
                                metricBox(
                                    label: "NHỊP GẦN NHẤT",
                                    value: minDelta.map { String(format: "+%.1fs", $0) } ?? "—",
                                    accent: (minDelta ?? 99) >= 3.5 ? p.emerald : p.amber,
                                    palette: p
                                )
                                metricBox(
                                    label: "SÁT NHAU <3.5s",
                                    value: collisions == 0 ? "0 ✓" : "\(collisions) !",
                                    accent: collisions == 0 ? p.emerald : p.amber,
                                    palette: p
                                )
                            }

                            VStack(spacing: 8) {
                                ForEach(Array(records.enumerated()), id: \.element.id) { idx, rec in
                                    alertRow(record: rec, index: idx + 1, palette: p)
                                }
                            }
                        }
                        .padding(14)
                    }
                }
            }
            .background(p.bgCanvas.ignoresSafeArea())
            .navigationTitle("Lịch sử thẻ Band")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Đóng") { dismiss() }
                        .fontWeight(.bold)
                        .foregroundStyle(p.signal)
                }
            }
        }
    }

    private func metricBox(label: String, value: String, accent: Color, palette p: D3Palette) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 9, weight: .heavy))
                .tracking(0.4)
                .foregroundStyle(p.textMuted)
            Text(value)
                .font(.system(size: 17, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                .fill(p.bgCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                .strokeBorder(p.borderSubtle, lineWidth: 1)
        )
    }

    private func alertRow(record: BandAlertRecord, index: Int, palette p: D3Palette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("#\(index)")
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(p.textMuted)

                Text(Self.timeFormatter.string(from: record.timestamp))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(p.textSecondary)

                Text(record.eventLabel)
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(p.signal)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(p.signalSubtle))

                Spacer(minLength: 4)

                if let delta = record.deltaSeconds {
                    let tooClose = record.isTooCloseWarning
                    Text(String(format: "+%.1fs ", delta) + (tooClose ? "⚠️" : "✓"))
                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(tooClose ? Color(hex: 0x141416) : p.emerald)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(tooClose ? p.amber : p.emeraldSubtle))
                }
            }

            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.title)
                        .font(.system(size: 14, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                    if !record.body.isEmpty {
                        Text(record.body)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.84))
                            .lineLimit(3)
                    }
                }
                Spacer(minLength: 4)
                if record.doublePulse {
                    Text("2 NHỊP")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(Color(hex: 0x141416))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(p.amber))
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous)
                    .fill(Color(hex: 0x09090B))
            )
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                .fill(p.bgCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                .strokeBorder(record.isTooCloseWarning ? p.amber.opacity(0.65) : p.borderSubtle, lineWidth: 1)
        )
    }
}
