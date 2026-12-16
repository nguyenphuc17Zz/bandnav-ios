import SwiftUI
import MapKit

struct ActiveNavigationView: View {
    @ObservedObject var viewModel: NavigationViewModel
    let route: NavigationRoute

    var body: some View {
        let snap = viewModel.activeSnapshot
        let formatted = snap.map { BandNotificationFormatter.formatOnDemand(snapshot: $0, settings: viewModel.settings) }

        VStack(spacing: 14) {
            // Upper Half: High-Contrast Turn Card ("Trên: ... / Ra: ...")
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(
                        viewModel.isSimulating4x ? "CHẠY THỬ 4x" : (viewModel.isRerouting ? "ĐANG TÍNH LẠI…" : "ĐANG DẪN ĐƯỜNG"),
                        systemImage: viewModel.isSimulating4x ? "bolt.fill" : "location.north.fill"
                    )
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.24), in: Capsule())

                    Spacer()

                    if let snap {
                        Text("\(Int(snap.speedKmh.rounded())) km/h")
                            .font(.caption.monospacedDigit().weight(.bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.24), in: Capsule())
                    }
                }

                Text(formatted?.title ?? "Đang định vị GPS…")
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                    .minimumScaleFactor(0.7)
                    .lineLimit(2)

                if let snap {
                    VStack(alignment: .leading, spacing: 4) {
                        if let onRoad = snap.onRoadName, !onRoad.isEmpty,
                           onRoad.caseInsensitiveCompare(snap.toRoadName ?? "") != .orderedSame {
                            HStack(spacing: 4) {
                                Text("Trên:")
                                    .opacity(0.8)
                                Text(onRoad)
                                    .fontWeight(.semibold)
                            }
                            .font(.subheadline)
                        }

                        if let toRoad = snap.toRoadName, !toRoad.isEmpty {
                            HStack(spacing: 4) {
                                Text(snap.upcomingManeuver == .arrive ? "Đích:" : "Ra:")
                                    .opacity(0.85)
                                Text(toRoad)
                                    .fontWeight(.bold)
                            }
                            .font(.title3)
                        }

                        if let la = snap.lookAheadTurn {
                            let sym = BandNotificationFormatter.symbol(for: la.maneuver, style: viewModel.settings.symbolStyle)
                            let verb = BandNotificationFormatter.actionTitleCase(for: la.maneuver)
                            let road = la.roadName.map { " \($0)" } ?? ""
                            Text("Sau \(BandNotificationFormatter.formatDistanceShort(la.distanceMeters)) \(sym) \(verb)\(road)!")
                                .font(.footnote.weight(.bold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.yellow.opacity(0.92), in: RoundedRectangle(cornerRadius: 8))
                                .foregroundStyle(.black)
                                .padding(.top, 2)
                        }
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(bannerColor(for: snap).gradient, in: RoundedRectangle(cornerRadius: 22))
            .shadow(color: .black.opacity(0.15), radius: 8, y: 4)

            // Compact Route Progress + Mini Map
            VStack(spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Đích: \(route.destinationName)")
                            .font(.subheadline.weight(.bold))
                            .lineLimit(1)
                        if let snap {
                            Text("Còn \(BandNotificationFormatter.formatDistanceShort(snap.remainingRouteMeters)) • \(BandNotificationFormatter.formatMinutes(snap.remainingDurationSeconds))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(viewModel.settings.speedAdaptiveMilestones ? "Mốc tốc độ" : "Mốc cố định")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.blue)
                        Text(voiceShortStatus)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                // Live Mini Map
                Map {
                    if routeCoordinates.count >= 2 {
                        MapPolyline(coordinates: routeCoordinates)
                            .stroke(Color.blue, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    }
                    if let userCoord = currentDisplayCoordinate {
                        Annotation("Bạn", coordinate: userCoord) {
                            Circle()
                                .fill(Color.blue)
                                .frame(width: 16, height: 16)
                                .overlay(Circle().stroke(.white, lineWidth: 3))
                                .shadow(radius: 3)
                        }
                    }
                    Marker(
                        route.destinationName,
                        coordinate: CLLocationCoordinate2D(
                            latitude: route.destinationCoordinate.latitude,
                            longitude: route.destinationCoordinate.longitude
                        )
                    )
                    .tint(.red)
                }
                .frame(height: 155)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .allowsHitTesting(false)

                HStack(spacing: 8) {
                    Image(systemName: "lock.fill")
                        .foregroundStyle(.green)
                    Text("Bạn có thể khóa màn hình iPhone bỏ túi ngay — Band 11 Pro sẽ tự rung đúng từng khúc cua.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))

            Spacer(minLength: 4)

            // Lower Half: Giant 1-hand Thumb Controls
            VStack(spacing: 10) {
                Button {
                    viewModel.resendCurrentAlertToBand()
                } label: {
                    Label("Bắn lại thẻ lên Band ngay", systemImage: "applewatch.radiowaves.left.and.right")
                        .font(.headline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                }
                .buttonStyle(.bordered)
                .tint(.blue)
                .clipShape(RoundedRectangle(cornerRadius: 16))

                Button(role: .destructive) {
                    viewModel.stopNavigation(clearAlerts: false)
                } label: {
                    Label("DỪNG DẪN ĐƯỜNG", systemImage: "stop.fill")
                        .font(.headline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
        }
        .padding(16)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    viewModel.showSettings = true
                } label: {
                    Image(systemName: "gearshape.fill")
                }
            }
        }
        .overlay(alignment: .top) {
            if let toast = viewModel.toastMessage {
                Text(toast)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.8), in: Capsule())
                    .padding(.top, 6)
            }
        }
    }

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
        return nil
    }

    private func bannerColor(for snapshot: NavigationSnapshot?) -> Color {
        guard let snap = snapshot else { return .blue }
        if snap.isOffRoute || viewModel.isRerouting { return .red }
        if snap.upcomingManeuver == .arrive { return .green }
        if snap.distanceToTurnMeters <= snap.imminentThresholdMeters {
            return snap.upcomingManeuver.requiresDoublePulseAtImminent ? .orange : .indigo
        }
        return .blue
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
