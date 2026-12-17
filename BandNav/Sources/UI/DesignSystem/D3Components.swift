import SwiftUI
import MapKit

// MARK: - Tactile Spring Button Style

struct D3TactileButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(D3Spring.press, value: configuration.isPressed)
    }
}

// MARK: - Circular Floating Map Icon Button

struct D3MapCircleButton: View {
    @Environment(\.colorScheme) private var colorScheme
    let systemImage: String
    var tint: Color? = nil
    var textLabel: String? = nil
    let action: () -> Void

    var body: some View {
        let p = D3Palette(scheme: colorScheme)
        Button {
            D3Haptics.light()
            action()
        } label: {
            Group {
                if let textLabel {
                    Text(textLabel)
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .foregroundStyle(tint ?? p.textPrimary)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(tint ?? p.textPrimary)
                }
            }
            .frame(width: 42, height: 42)
            .background(Circle().fill(p.bgCard))
            .overlay(Circle().strokeBorder(p.borderSubtle, lineWidth: 1))
            .shadow(color: p.shadowColor, radius: 10, x: 0, y: 4)
        }
        .buttonStyle(D3TactileButtonStyle())
    }
}

// MARK: - Live Radar Pulse Marker (Respects Reduce Motion)

struct RadarPulseMarker: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let accent: Color
    var isNavigatingChevron: Bool = false

    @State private var pulseExpanded: Bool = false

    var body: some View {
        ZStack {
            if !reduceMotion {
                Circle()
                    .stroke(accent.opacity(pulseExpanded ? 0.0 : 0.45), lineWidth: 2)
                    .frame(width: pulseExpanded ? 54 : 18, height: pulseExpanded ? 54 : 18)
                    .animation(.easeOut(duration: 1.7).repeatForever(autoreverses: false), value: pulseExpanded)
            }

            if isNavigatingChevron {
                Circle()
                    .fill(Color.white)
                    .frame(width: 32, height: 32)
                    .overlay(Circle().stroke(accent, lineWidth: 3))
                    .shadow(color: .black.opacity(0.24), radius: 6, y: 2)
                Image(systemName: "location.north.fill")
                    .font(.system(size: 15, weight: .black))
                    .foregroundStyle(accent)
                    .offset(y: -1)
            } else {
                Circle()
                    .fill(accent)
                    .frame(width: 16, height: 16)
                    .overlay(Circle().stroke(Color.white, lineWidth: 3))
                    .shadow(color: accent.opacity(0.4), radius: 5, y: 2)
            }
        }
        .onAppear {
            if !reduceMotion {
                pulseExpanded = true
            }
        }
    }
}

// MARK: - Circular G-Navigation Style Speedometer Dial (Odometer Tabular Numerals)

struct SpeedometerDial: View {
    @Environment(\.colorScheme) private var colorScheme
    let speedKmh: Int

    var body: some View {
        let p = D3Palette(scheme: colorScheme)
        let isFast = speedKmh >= 60

        VStack(spacing: 1) {
            Text("\(speedKmh)")
                .font(.system(size: 24, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(speedKmh)))
                .foregroundStyle(isFast ? p.amber : p.textPrimary)
                .animation(D3Spring.settle, value: speedKmh)
            Text("KM/H")
                .font(.system(size: 9, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(p.textMuted)
        }
        .frame(width: 68, height: 68)
        .background(Circle().fill(p.bgCard))
        .overlay(
            Circle().strokeBorder(isFast ? p.amber : p.borderSubtle, lineWidth: isFast ? 2.5 : 1)
        )
        .shadow(color: p.shadowColor, radius: 14, x: 0, y: 6)
        .animation(D3Spring.soft, value: isFast)
    }
}

// MARK: - Spring Segmented Vehicle Switcher (Motorbike <-> Car)

struct VehicleSpringPill: View {
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var pillNS
    let isMotorbikeMode: Bool
    let onSelectMotorbike: (Bool) -> Void

    var body: some View {
        let p = D3Palette(scheme: colorScheme)
        HStack(spacing: 2) {
            pillButton(title: "Xe máy", icon: "scooter", selected: isMotorbikeMode, palette: p) {
                if !isMotorbikeMode {
                    D3Haptics.light()
                    onSelectMotorbike(true)
                }
            }
            pillButton(title: "Ô tô", icon: "car.fill", selected: !isMotorbikeMode, palette: p) {
                if isMotorbikeMode {
                    D3Haptics.light()
                    onSelectMotorbike(false)
                }
            }
        }
        .padding(4)
        .background(Capsule().fill(p.bgCard))
        .overlay(Capsule().strokeBorder(p.borderSubtle, lineWidth: 1))
        .shadow(color: p.shadowColor, radius: 12, x: 0, y: 4)
    }

    private func pillButton(
        title: String,
        icon: String,
        selected: Bool,
        palette: D3Palette,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .bold))
                Text(title)
                    .font(.system(size: 12, weight: .bold))
            }
            .foregroundStyle(selected ? palette.inkText : palette.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background {
                if selected {
                    Capsule()
                        .fill(palette.inkFill)
                        .matchedGeometryEffect(id: "vehicle-active-pill", in: pillNS)
                }
            }
        }
        .buttonStyle(.plain)
        .animation(D3Spring.settle, value: isMotorbikeMode)
    }
}

// MARK: - Hold-to-Confirm Stop Button (0.8s — d3motion-pro Recipe #2)

struct HoldToStopButton: View {
    @Environment(\.colorScheme) private var colorScheme
    let duration: TimeInterval
    let onConfirmed: () -> Void

    @State private var isHolding: Bool = false
    @State private var didFireConfirm: Bool = false
    @State private var progress: CGFloat = 0.0
    @State private var holdTask: Task<Void, Never>?

    init(duration: TimeInterval = 0.8, onConfirmed: @escaping () -> Void) {
        self.duration = duration
        self.onConfirmed = onConfirmed
    }

    var body: some View {
        let p = D3Palette(scheme: colorScheme)

        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                    .fill(p.roseSubtle)

                RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                    .fill(p.rose)
                    .frame(width: max(0, geo.size.width * progress))

                HStack(spacing: 6) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 13, weight: .bold))
                    Text(isHolding ? "Đang giữ để dừng…" : "Giữ 0.8s để Dừng")
                        .font(.system(size: 14, weight: .heavy))
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
                .padding(.horizontal, 10)
                .foregroundStyle(progress > 0.35 ? Color.white : p.rose)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .overlay(
                RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                    .strokeBorder(p.rose.opacity(0.26), lineWidth: 1)
            )
            .scaleEffect(isHolding ? 0.97 : 1.0)
            .animation(D3Spring.press, value: isHolding)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !isHolding && !didFireConfirm {
                            beginHold()
                        }
                    }
                    .onEnded { _ in
                        didFireConfirm = false
                        cancelHold()
                    }
            )
        }
        .frame(height: 52)
        .onDisappear {
            holdTask?.cancel()
            holdTask = nil
        }
    }

    private func beginHold() {
        isHolding = true
        D3Haptics.light()
        holdTask?.cancel()

        let start = Date()
        holdTask = Task {
            while !Task.isCancelled {
                let elapsed = Date().timeIntervalSince(start)
                let fraction = min(1.0, elapsed / duration)
                await MainActor.run {
                    withAnimation(.linear(duration: 0.03)) {
                        progress = CGFloat(fraction)
                    }
                }
                if fraction >= 1.0 {
                    await MainActor.run {
                        D3Haptics.heavy()
                        didFireConfirm = true
                        isHolding = false
                        progress = 0
                        onConfirmed()
                    }
                    return
                }
                try? await Task.sleep(nanoseconds: 25_000_000)
            }
        }
    }

    private func cancelHold() {
        holdTask?.cancel()
        holdTask = nil
        isHolding = false
        withAnimation(D3Spring.settle) {
            progress = 0
        }
    }
}

// MARK: - Quick POI Categories (G Navigation style)

enum QuickPOICategory: String, CaseIterable, Identifiable {
    case gasStation
    case coffee
    case parking
    case pharmacy

    var id: String { rawValue }

    var label: String {
        switch self {
        case .gasStation: return "Cây xăng"
        case .coffee: return "Cà phê"
        case .parking: return "Bãi xe"
        case .pharmacy: return "Nhà thuốc"
        }
    }

    var systemImage: String {
        switch self {
        case .gasStation: return "fuelpump.fill"
        case .coffee: return "cup.and.saucer.fill"
        case .parking: return "parkingsign.circle.fill"
        case .pharmacy: return "cross.case.fill"
        }
    }

    var searchQuery: String {
        switch self {
        case .gasStation: return "Trạm xăng"
        case .coffee: return "Quán cà phê"
        case .parking: return "Bãi giữ xe"
        case .pharmacy: return "Nhà thuốc"
        }
    }
}

// MARK: - Shared Maneuver SF Symbol Helper

enum D3ManeuverIcon {
    static func systemImage(for maneuver: ManeuverType) -> String {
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
}

// MARK: - Shared Turn-by-Turn List Sheet (Preview & Active Red-Light Peek)

struct TurnListSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let route: NavigationRoute
    let currentStepIndex: Int?

    var body: some View {
        let p = D3Palette(scheme: colorScheme)

        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 10) {
                        // Compact route summary pill
                        HStack(spacing: 10) {
                            Image(systemName: route.engineUsed == .googleRoutes ? "scooter" : "map.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(p.signal)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Đích: \(route.destinationName)")
                                    .font(.system(size: 14, weight: .heavy))
                                    .foregroundStyle(p.textPrimary)
                                    .lineLimit(1)
                                Text("\(BandNotificationFormatter.formatMinutes(route.durationSeconds)) • \(BandNotificationFormatter.formatDistanceShort(route.distanceMeters)) • \(route.steps.count) đoạn")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(p.textSecondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(13)
                        .background(
                            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                                .fill(p.bgTray)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                                .strokeBorder(p.borderSubtle, lineWidth: 1)
                        )

                        // Turn-by-turn steps
                        VStack(spacing: 8) {
                            ForEach(Array(route.steps.enumerated()), id: \.element.id) { idx, step in
                                turnStepRow(step: step, index: idx, palette: p)
                                    .id(idx)
                            }

                            // Arrival destination footer row
                            HStack(spacing: 12) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous)
                                        .fill(p.emeraldSubtle)
                                        .frame(width: 38, height: 38)
                                    Image(systemName: "flag.checkered")
                                        .font(.system(size: 16, weight: .heavy))
                                        .foregroundStyle(p.emerald)
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Tới đích: \(route.destinationName)")
                                        .font(.system(size: 14, weight: .heavy))
                                        .foregroundStyle(p.textPrimary)
                                        .lineLimit(2)
                                    if let addr = route.destinationAddress, !addr.isEmpty {
                                        Text(addr)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(p.textSecondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                                    .fill(p.bgTray)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                                    .strokeBorder(p.emerald.opacity(0.30), lineWidth: 1)
                            )
                        }
                    }
                    .padding(16)
                }
                .scrollIndicators(.hidden)
                .background(p.bgCanvas.ignoresSafeArea())
                .onAppear {
                    if let cur = currentStepIndex, route.steps.indices.contains(cur) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            withAnimation(D3Spring.soft) {
                                proxy.scrollTo(cur, anchor: .top)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Danh sách khúc cua")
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

    private func turnStepRow(step: RouteStep, index idx: Int, palette p: D3Palette) -> some View {
        let isCurrent = currentStepIndex == idx
        let isUpcomingNext = currentStepIndex.map { idx == $0 + 1 } ?? false
        let isPast = currentStepIndex.map { idx < $0 } ?? false

        let actionTitle = BandNotificationFormatter.actionTitleCase(for: step.maneuver)
        let roadHeadline: String = {
            if let road = step.roadName, !road.isEmpty {
                return idx == 0 ? "\(actionTitle) trên \(road)" : "\(actionTitle) ra \(road)"
            }
            let cleaned = step.instruction.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? actionTitle : cleaned
        }()

        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous)
                    .fill(isCurrent ? p.signal : (isUpcomingNext ? p.signalSubtle : p.bgCard))
                    .frame(width: 38, height: 38)
                Image(systemName: D3ManeuverIcon.systemImage(for: step.maneuver))
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(isCurrent ? Color.white : (isUpcomingNext ? p.signal : p.textPrimary))
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(roadHeadline)
                    .font(.system(size: 14, weight: isCurrent || isUpcomingNext ? .heavy : .bold))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Text(BandNotificationFormatter.formatDistanceShort(step.distanceMeters))
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isCurrent ? p.signal : p.textSecondary)

                    if step.durationSeconds >= 45 {
                        Text("• \(BandNotificationFormatter.formatMinutes(step.durationSeconds))")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(p.textMuted)
                    }
                }
            }

            Spacer(minLength: 4)

            if isCurrent {
                Text("Đang đi")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(p.signal))
            } else if isUpcomingNext {
                Text("Sắp rẽ")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(p.amber)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(p.amberSubtle))
            } else {
                Text("#\(idx + 1)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(p.textMuted)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                .fill(isCurrent ? p.signalSubtle : p.bgTray)
        )
        .overlay(
            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                .strokeBorder(isCurrent ? p.signal : p.borderSubtle, lineWidth: isCurrent ? 1.5 : 1)
        )
        .opacity(isPast ? 0.42 : 1.0)
    }
}

// MARK: - Grab/Be-Style Center Crosshair Pin & Precision Map Picker

struct D3CenterCrosshairPin: View {
    let accent: Color
    let isLifted: Bool

    var body: some View {
        ZStack {
            // Exact ground contact dot (mathematically aligned with map viewport center!)
            Ellipse()
                .fill(Color.black.opacity(isLifted ? 0.18 : 0.30))
                .frame(width: isLifted ? 18 : 12, height: isLifted ? 7 : 5)

            // Pin stem + circular head rising above the contact dot
            VStack(spacing: 0) {
                ZStack {
                    Circle()
                        .fill(accent)
                        .frame(width: 34, height: 34)
                        .overlay(Circle().stroke(Color.white, lineWidth: 3))
                        .shadow(color: accent.opacity(0.38), radius: 8, y: 4)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 10, height: 10)
                }

                Capsule()
                    .fill(Color(hex: 0x141416))
                    .frame(width: 3, height: 16)
            }
            .offset(y: isLifted ? -34 : -25)
            .scaleEffect(isLifted ? 1.06 : 1.0)
        }
        .animation(D3Spring.pop, value: isLifted)
        .allowsHitTesting(false)
    }
}

struct D3MapPinPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let title: String
    let subtitleHint: String
    let initialCoordinate: Coordinate
    let userCoordinate: Coordinate?
    let onConfirm: (Coordinate) -> Void

    @State private var cameraPosition: MapCameraPosition
    @State private var pickedCoordinate: Coordinate
    @State private var isDraggingMap: Bool = false
    @State private var is3DPitch: Bool = false

    init(
        title: String,
        subtitleHint: String = "Kéo bản đồ để đặt đầu kim đúng cổng nhà hoặc đầu hẻm",
        initialCoordinate: Coordinate,
        userCoordinate: Coordinate?,
        onConfirm: @escaping (Coordinate) -> Void
    ) {
        self.title = title
        self.subtitleHint = subtitleHint
        self.initialCoordinate = initialCoordinate
        self.userCoordinate = userCoordinate
        self.onConfirm = onConfirm
        let initCam = MapCamera(
            centerCoordinate: CLLocationCoordinate2D(
                latitude: initialCoordinate.latitude,
                longitude: initialCoordinate.longitude
            ),
            distance: 300,
            heading: 0,
            pitch: 0
        )
        _cameraPosition = State(initialValue: .camera(initCam))
        _pickedCoordinate = State(initialValue: initialCoordinate)
    }

    var body: some View {
        let p = D3Palette(scheme: colorScheme)

        VStack(spacing: 0) {
            // Crisp Header Bar
            HStack(spacing: 12) {
                Button {
                    D3Haptics.light()
                    dismiss()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .heavy))
                        Text("Hủy")
                            .font(.system(size: 14, weight: .bold))
                    }
                    .foregroundStyle(p.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(p.bgTray))
                }
                .buttonStyle(D3TactileButtonStyle())

                Spacer()

                Text(title)
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(1)

                Spacer()

                // Balance spacing on trailing side
                Button {
                    D3Haptics.light()
                    is3DPitch.toggle()
                    let cam = MapCamera(
                        centerCoordinate: CLLocationCoordinate2D(
                            latitude: pickedCoordinate.latitude,
                            longitude: pickedCoordinate.longitude
                        ),
                        distance: 300,
                        heading: 0,
                        pitch: is3DPitch ? 45 : 0
                    )
                    withAnimation(D3Spring.soft) {
                        cameraPosition = .camera(cam)
                    }
                } label: {
                    Text(is3DPitch ? "3D" : "2D")
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .foregroundStyle(is3DPitch ? p.signal : p.textPrimary)
                        .frame(width: 44, height: 34)
                        .background(Capsule().fill(p.bgTray))
                }
                .buttonStyle(D3TactileButtonStyle())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(p.bgCard)
            .overlay(alignment: .bottom) {
                Divider().overlay(p.borderSubtle)
            }

            // Full unobstructed Map rectangle -> center of overlay == exact camera.centerCoordinate!
            Map(position: $cameraPosition) {
                if let user = userCoordinate {
                    Annotation("", coordinate: CLLocationCoordinate2D(latitude: user.latitude, longitude: user.longitude)) {
                        RadarPulseMarker(accent: p.signal, isNavigatingChevron: false)
                    }
                }
            }
            .mapStyle(.standard(elevation: .realistic))
            .mapControls { }
            .onMapCameraChange(frequency: .continuous) { context in
                let c = context.camera.centerCoordinate
                pickedCoordinate = Coordinate(latitude: c.latitude, longitude: c.longitude)
                if !isDraggingMap {
                    isDraggingMap = true
                }
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                let c = context.camera.centerCoordinate
                pickedCoordinate = Coordinate(latitude: c.latitude, longitude: c.longitude)
                if isDraggingMap {
                    isDraggingMap = false
                    D3Haptics.light()
                }
            }
            .overlay(alignment: .center) {
                D3CenterCrosshairPin(accent: p.rose, isLifted: isDraggingMap)
            }
            .overlay(alignment: .bottomTrailing) {
                if let user = userCoordinate {
                    D3MapCircleButton(systemImage: "location.fill", tint: p.signal) {
                        let cam = MapCamera(
                            centerCoordinate: CLLocationCoordinate2D(latitude: user.latitude, longitude: user.longitude),
                            distance: 300,
                            heading: 0,
                            pitch: is3DPitch ? 45 : 0
                        )
                        withAnimation(D3Spring.soft) {
                            cameraPosition = .camera(cam)
                        }
                    }
                    .padding(14)
                }
            }

            // Bottom Confirm Deck
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous)
                            .fill(p.roseSubtle)
                            .frame(width: 40, height: 40)
                        Image(systemName: "mappin.and.ellipse")
                            .font(.system(size: 17, weight: .heavy))
                            .foregroundStyle(p.rose)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(isDraggingMap ? "Đang di chuyển ghim…" : subtitleHint)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(p.textPrimary)
                            .lineLimit(2)

                        if let user = userCoordinate {
                            let dist = user.distance(to: pickedCoordinate)
                            Text("Cách vị trí bạn: \(BandNotificationFormatter.formatDistanceShort(dist))")
                                .font(.system(size: 12, weight: .heavy, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(p.emerald)
                        }
                    }
                    Spacer(minLength: 0)
                }

                Button {
                    D3Haptics.success()
                    onConfirm(pickedCoordinate)
                    dismiss()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16, weight: .bold))
                        Text("Xác nhận vị trí này")
                            .font(.system(size: 15, weight: .heavy))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(
                        RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                            .fill(p.signal)
                    )
                    .shadow(color: p.signal.opacity(0.30), radius: 12, y: 5)
                }
                .buttonStyle(D3TactileButtonStyle())
            }
            .padding(16)
            .background(p.bgCard.ignoresSafeArea(edges: .bottom))
            .overlay(alignment: .top) {
                Divider().overlay(p.borderSubtle)
            }
        }
        .background(p.bgCanvas.ignoresSafeArea())
    }
}
