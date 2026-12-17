import SwiftUI
import MapKit

struct ActiveNavigationView: View {
    @ObservedObject var viewModel: NavigationViewModel
    let route: NavigationRoute
    @Environment(\.colorScheme) private var colorScheme

    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var is3DCamera: Bool = true
    @State private var bandPillPopped: Bool = false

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
                    RadarPulseMarker(accent: p.signal, isNavigatingChevron: true)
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
        .ignoresSafeArea()
        .onAppear {
            updateNavigationCamera(animated: false)
        }
        .onChange(of: viewModel.liveCoordinate) { _, _ in
            if is3DCamera {
                updateNavigationCamera(animated: true)
            }
        }
        .onChange(of: viewModel.liveHeading) { _, _ in
            if is3DCamera {
                updateNavigationCamera(animated: true)
            }
        }
        .onChange(of: is3DCamera) { _, _ in
            updateNavigationCamera(animated: true)
        }
        .onChange(of: viewModel.bandPulseTick) { _, _ in
            triggerBandPillPop()
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            topTurnHUDContainer(palette: p, snapshot: snap)
        }
        .overlay(alignment: .trailing) {
            rightFloatingButtons(palette: p)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomCockpitArea(palette: p, snapshot: snap)
        }
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
    }

    // MARK: - Top Floating Turn HUD ("Trên: ... / Ra: ...")

    private func topTurnHUDContainer(palette p: D3Palette, snapshot snap: NavigationSnapshot?) -> some View {
        VStack(spacing: 8) {
            topTurnHUDCard(palette: p, snapshot: snap)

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
            if isOffRoute { return Color.white.opacity(0.18) }
            if isArrive { return Color.white.opacity(0.18) }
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
            // Top Micro-Status Row
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(viewModel.isSimulating4x ? p.amber : (isOffRoute ? Color.white : p.emerald))
                        .frame(width: 7, height: 7)
                    Text(
                        viewModel.isSimulating4x
                            ? "CHẠY THỬ 3D 4x"
                            : (viewModel.isRerouting ? "ĐANG TÍNH LẠI ĐƯỜNG…" : "ĐANG DẪN ĐƯỜNG")
                    )
                    .font(.system(size: 10, weight: .heavy))
                    .tracking(0.4)
                    .foregroundStyle(secondaryText)
                }

                Spacer()

                if let snap {
                    Text(
                        "\(viewModel.settings.speedAdaptiveMilestones ? "Mốc tốc độ" : "Mốc cố định") • \(snap.currentStepIndex + 1)/\(max(1, snap.totalSteps))"
                    )
                    .font(.system(size: 10, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(secondaryText)
                }
            }

            // Main Arrow Tile + Odometer Distance + "Trên: / Ra:"
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous)
                        .fill(iconTileFill)
                        .frame(width: 58, height: 58)
                    Image(systemName: maneuverSystemImage(for: snap?.upcomingManeuver ?? .straight))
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
        )
        .overlay(
            RoundedRectangle(cornerRadius: D3Radius.hud, style: .continuous)
                .strokeBorder(useInvertedSurface ? Color.white.opacity(0.14) : p.borderSubtle, lineWidth: 1)
        )
        .shadow(color: p.shadowColor, radius: 18, x: 0, y: 8)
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
            D3MapCircleButton(
                systemImage: "",
                tint: is3DCamera ? p.signal : p.textPrimary,
                textLabel: is3DCamera ? "3D" : "2D"
            ) {
                is3DCamera.toggle()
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

    // MARK: - Bottom Cockpit Area (Speedometer + Band Pulse Pill + Dock)

    private func bottomCockpitArea(palette p: D3Palette, snapshot snap: NavigationSnapshot?) -> some View {
        VStack(spacing: 10) {
            // Speedometer Dial (Left) + Live Band ANCS Pop Pill (Right)
            HStack(alignment: .bottom, spacing: 10) {
                SpeedometerDial(speedKmh: Int((snap?.speedKmh ?? 0).rounded()))

                Spacer(minLength: 6)

                bandStatusPopPill(palette: p)
            }
            .padding(.horizontal, 2)

            // Concentric Floating Cockpit Dock
            VStack(spacing: 12) {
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

                // Giant 1-hand Controls: Resend to Band + 0.8s Hold-to-Stop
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

                    HoldToStopButton(duration: 0.8) {
                        viewModel.stopNavigation(clearAlerts: false)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(16)
            .d3FloatingSurface(radius: D3Radius.sheet)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func bandStatusPopPill(palette p: D3Palette) -> some View {
        HStack(spacing: 7) {
            Circle()
                .fill(p.emerald)
                .frame(width: 8, height: 8)
            Image(systemName: "applewatch.radiowaves.left.and.right")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(p.emerald)
            Text(viewModel.lastBandPayload != nil ? "Band đã rung" : "Band sẵn sàng")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(p.textPrimary)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .d3FloatingSurface(radius: 999)
        .overlay(
            Capsule().strokeBorder(bandPillPopped ? p.emerald : Color.clear, lineWidth: 2)
        )
        .scaleEffect(bandPillPopped ? 1.08 : 1.0)
        .animation(D3Spring.pop, value: bandPillPopped)
    }

    // MARK: - 3D Camera & Helpers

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

    private func maneuverSystemImage(for maneuver: ManeuverType) -> String {
        switch maneuver {
        case .depart, .straight: return "arrow.up"
        case .slightRight: return "arrow.up.right"
        case .right: return "arrow.turn.up.right"
        case .sharpRight: return "arrow.uturn.right"
        case .slightLeft: return "arrow.up.left"
        case .left: return "arrow.turn.up.left"
        case .sharpLeft: return "arrow.uturn.left"
        case .uTurnLeft: return "arrow.uturn.left"
        case .uTurnRight: return "arrow.uturn.right"
        case .roundabout: return "arrow.triangle.2.circlepath"
        case .merge: return "arrow.merge"
        case .arrive: return "flag.checkered"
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
