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

    var body: some View {
        let p = D3Palette(scheme: colorScheme)
        let snap = viewModel.activeSnapshot

        Map(position: $cameraPosition) {
            if routeCoordinates.count >= 2 {
                MapPolyline(coordinates: routeCoordinates)
                    .stroke(
                        Color.white.opacity(p.isLight ? 0.92 : 0.28),
                        style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round)
                    )
                MapPolyline(coordinates: routeCoordinates)
                    .stroke(
                        p.signal,
                        style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round)
                    )
            }

            if let userCoord = currentDisplayCoordinate {
                Annotation("", coordinate: userCoord) {
                    RadarPulseMarker(accent: p.signal, isNavigatingChevron: viewModel.arrivalSummary == nil)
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
        .mapStyle(.standard(elevation: .realistic))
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
                updateNavigationCamera(animated: true)
            }
        }
        .onChange(of: viewModel.liveHeading) { _, _ in
            if is3DCamera && isFollowingUser && viewModel.arrivalSummary == nil {
                updateNavigationCamera(animated: true)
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
            TurnListSheet(route: route, currentStepIndex: snap?.currentStepIndex)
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
                    Text(
                        viewModel.isSimulating4x
                            ? (
                                viewModel.simulator.isPausedRedLight
                                    ? "ĐÈN ĐỎ • 0 KM/H"
                                    : (
                                        viewModel.simulator.isAlertReadPacing
                                            ? "CHẠY THỬ • ĐỌC THẺ BAND"
                                            : (viewModel.simulator.isSlowingForCorner
                                                ? "CHẠY THỬ • CHẬM QUA CUA (1x)"
                                                : "CHẠY THỬ 3D • \(Int(viewModel.simulator.speedMultiplier))x")
                                    )
                            )
                            : (viewModel.isRerouting ? "ĐANG TÍNH LẠI ĐƯỜNG…" : "ĐANG DẪN ĐƯỜNG")
                    )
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

    // MARK: - Right Edge Floating Controls

    private func rightFloatingButtons(palette p: D3Palette) -> some View {
        VStack(spacing: 10) {
            if viewModel.arrivalSummary == nil {
                D3MapCircleButton(
                    systemImage: "",
                    tint: is3DCamera ? p.signal : p.textPrimary,
                    textLabel: is3DCamera ? "3D" : "2D"
                ) {
                    is3DCamera.toggle()
                }
            }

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

            // Interactive Simulator Lab Bar (visible ONLY during simulation, hidden 100% on real rides!)
            if viewModel.isSimulating4x {
                simulatorLabBar(palette: p)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Speedometer Dial (Left) + Live Band ANCS Pop Pill (Right)
            HStack(alignment: .bottom, spacing: 10) {
                SpeedometerDial(speedKmh: Int((snap?.speedKmh ?? 0).rounded()))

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
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(BandNotificationFormatter.formatMinutes(snap.remainingDurationSeconds))
                                    .font(.system(size: 21, weight: .heavy, design: .rounded))
                                    .monospacedDigit()
                                    .contentTransition(.numericText(value: snap.remainingDurationSeconds))
                                    .foregroundStyle(p.textPrimary)
                                Text("• còn \(BandNotificationFormatter.formatDistanceShort(snap.remainingRouteMeters))")
                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(p.textSecondary)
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

    // MARK: - Interactive Simulator Lab Bar (Sofa Testing Only)

    private func simulatorLabBar(palette p: D3Palette) -> some View {
        let isRedLight = viewModel.simulator.isPausedRedLight
        let mult = Int(viewModel.simulator.speedMultiplier)
        let speedLabel = (viewModel.simulator.isSlowingForCorner && mult > 1)
            ? "\(mult)x→1x"
            : "\(mult)x"

        return ScrollView(.horizontal) {
            HStack(spacing: 7) {
                Button {
                    D3Haptics.light()
                    viewModel.cycleSimulatorSpeed()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "gauge.with.dots.needle.67percent")
                            .font(.system(size: 11, weight: .heavy))
                        Text(speedLabel)
                            .font(.system(size: 12, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                    }
                    .foregroundStyle(p.signal)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(p.signalSubtle))
                }
                .buttonStyle(D3TactileButtonStyle())

                Button {
                    D3Haptics.light()
                    viewModel.toggleSimulatorRedLight()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isRedLight ? "play.fill" : "pause.fill")
                            .font(.system(size: 11, weight: .heavy))
                        Text(isRedLight ? "Chạy tiếp" : "Đèn đỏ")
                            .font(.system(size: 12, weight: .heavy))
                    }
                    .foregroundStyle(isRedLight ? Color(hex: 0x141416) : p.textPrimary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(isRedLight ? p.amber : p.bgTray))
                }
                .buttonStyle(D3TactileButtonStyle())

                Button {
                    D3Haptics.light()
                    viewModel.simulatorJumpToNextTurn()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 11, weight: .heavy))
                        Text("Cua kế")
                            .font(.system(size: 12, weight: .heavy))
                    }
                    .foregroundStyle(p.textPrimary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(p.bgTray))
                }
                .buttonStyle(D3TactileButtonStyle())

                Button {
                    D3Haptics.medium()
                    viewModel.simulatorInjectOffRoute()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.uturn.left.circle.fill")
                            .font(.system(size: 11, weight: .heavy))
                        Text("Lệch 75m")
                            .font(.system(size: 12, weight: .heavy))
                    }
                    .foregroundStyle(p.rose)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(p.roseSubtle))
                }
                .buttonStyle(D3TactileButtonStyle())

                Button {
                    D3Haptics.medium()
                    viewModel.simulatorInjectWrongWay()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11, weight: .heavy))
                        Text("Ngược 180°")
                            .font(.system(size: 12, weight: .heavy))
                    }
                    .foregroundStyle(p.amber)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(p.amberSubtle))
                }
                .buttonStyle(D3TactileButtonStyle())
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
        .d3FloatingSurface(radius: 999)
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
            .d3FloatingSurface(radius: 999)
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
                    Text(summary.wasSimulated4x ? "MÔ PHỎNG 4x" : "THỜI GIAN")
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

    // MARK: - 3D Camera & Free-Look Helpers

    private var routeCoordinates: [CLLocationCoordinate2D] {
        route.polyline.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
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

    private func updateNavigationCamera(animated: Bool) {
        let targetCam: MapCamera

        if is3DCamera, let user = currentDisplayCoordinate {
            // Project camera target ~48m ahead along live heading so rider chevron sits comfortably below center
            let heading = viewModel.liveHeading
            let rad = heading * .pi / 180.0
            let forwardMeters = 48.0
            let dLat = (forwardMeters * cos(rad)) / 111_132.92
            let dLon = (forwardMeters * sin(rad)) / max(1.0, 111_319.49 * cos(user.latitude * .pi / 180.0))
            let lookAheadCenter = CLLocationCoordinate2D(
                latitude: user.latitude + dLat,
                longitude: user.longitude + dLon
            )
            targetCam = MapCamera(
                centerCoordinate: lookAheadCenter,
                distance: 290,
                heading: heading,
                pitch: 62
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
            withAnimation(D3Spring.soft) {
                cameraPosition = .camera(targetCam)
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
