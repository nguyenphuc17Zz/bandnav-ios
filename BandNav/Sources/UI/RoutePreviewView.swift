import SwiftUI
import MapKit

struct RoutePreviewView: View {
    @ObservedObject var viewModel: NavigationViewModel
    let destination: ResolvedDestination
    @Environment(\.colorScheme) private var colorScheme

    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var is3DPreview: Bool = true
    @State private var showTurnList: Bool = false
    @State private var showPinPicker: Bool = false

    var body: some View {
        let p = D3Palette(scheme: colorScheme)

        Map(position: $cameraPosition) {
            ForEach(alternateRoutes) { route in
                MapPolyline(coordinates: mapCoordinates(for: route))
                    .stroke(
                        Color.gray.opacity(p.isLight ? 0.55 : 0.65),
                        style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [7, 6])
                    )
            }

            if let selected = viewModel.selectedCandidateRoute {
                if mapCoordinates(for: selected).count >= 2 {
                    MapPolyline(coordinates: mapCoordinates(for: selected))
                        .stroke(
                            Color.white.opacity(p.isLight ? 0.90 : 0.30),
                            style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round)
                        )
                    MapPolyline(coordinates: mapCoordinates(for: selected))
                        .stroke(
                            p.signal,
                            style: StrokeStyle(lineWidth: 6.5, lineCap: .round, lineJoin: .round)
                        )
                }

                if let start = mapCoordinates(for: selected).first {
                    Annotation("Xuất phát", coordinate: start) {
                        Circle()
                            .fill(p.emerald)
                            .frame(width: 15, height: 15)
                            .overlay(Circle().stroke(Color.white, lineWidth: 3))
                            .shadow(color: p.shadowColor, radius: 4, y: 2)
                    }
                }
            }

            Marker(
                destination.name,
                coordinate: CLLocationCoordinate2D(
                    latitude: destination.coordinate.latitude,
                    longitude: destination.coordinate.longitude
                )
            )
            .tint(p.rose)
        }
        .mapStyle(viewModel.settings.mapStyle.swiftUIMapStyle(showsTraffic: viewModel.settings.showLiveTraffic))
        .mapControls { }
        .ignoresSafeArea()
        .onAppear { fitCameraToSelectedRoute(animated: false) }
        .onChange(of: destination.id) { _, _ in
            fitCameraToSelectedRoute(animated: true)
        }
        .onChange(of: viewModel.selectedRouteIndex) { _, _ in
            fitCameraToSelectedRoute(animated: true)
        }
        .onChange(of: is3DPreview) { _, _ in
            fitCameraToSelectedRoute(animated: true)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 8) {
                topFloatingControls(palette: p)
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
            .animation(D3Spring.soft, value: viewModel.toastMessage)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomBentoDeck(palette: p)
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showTurnList) {
            if let selected = viewModel.selectedCandidateRoute {
                TurnListSheet(route: selected, currentStepIndex: nil)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .preferredColorScheme(viewModel.preferredColorScheme)
            }
        }
        .fullScreenCover(isPresented: $showPinPicker) {
            D3MapPinPickerView(
                title: "Chỉnh vị trí ghim",
                subtitleHint: "Kéo bản đồ để căn đúng cổng nhà / đầu hẻm",
                initialCoordinate: destination.coordinate,
                userCoordinate: viewModel.locationService.latestCoordinate
            ) { newCoord in
                viewModel.pickMapPinDestination(
                    coordinate: newCoord,
                    keepExistingName: destination.name
                )
            }
            .preferredColorScheme(viewModel.preferredColorScheme)
        }
    }

    // MARK: - Top Floating Controls

    private func topFloatingControls(palette p: D3Palette) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Button {
                D3Haptics.light()
                viewModel.closePreview()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .heavy))
                    Text("Đổi điểm")
                        .font(.system(size: 13, weight: .heavy))
                        .lineLimit(1)
                }
                .foregroundStyle(p.textPrimary)
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .d3FloatingSurface(radius: 999, style: .frostedGlass)
            }
            .buttonStyle(D3TactileButtonStyle())

            Spacer(minLength: 4)

            VehicleSpringPill(isMotorbikeMode: viewModel.isMotorbikeMode) { motorbike in
                viewModel.setMotorbikeMode(motorbike)
            }

            Spacer(minLength: 4)

            VStack(spacing: 8) {
                D3MapLayerMenuButton(
                    currentStyle: viewModel.settings.mapStyle,
                    showsTraffic: viewModel.settings.showLiveTraffic,
                    onSelectStyle: { viewModel.setMapStyle($0) },
                    onToggleTraffic: { viewModel.toggleLiveTraffic() }
                )

                D3MapCircleButton(
                    systemImage: colorScheme == .light ? "moon.fill" : "sun.max.fill",
                    tint: colorScheme == .light ? p.textPrimary : p.amber
                ) {
                    viewModel.toggleAppearanceQuick(currentScheme: colorScheme)
                }

                D3MapCircleButton(
                    systemImage: "",
                    tint: is3DPreview ? p.signal : p.textPrimary,
                    textLabel: is3DPreview ? "3D" : "2D"
                ) {
                    is3DPreview.toggle()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    // MARK: - Bottom Concentric Bento Deck

    private func bottomBentoDeck(palette p: D3Palette) -> some View {
        let isSaved = viewModel.isPlaceSaved(coordinate: destination.coordinate)
        let isExactPin = destination.source.isExactPin
        let badgeDistanceSuffix: String = {
            guard let origin = viewModel.locationService.latestCoordinate else { return "" }
            let d = origin.distance(to: destination.coordinate)
            return " • Cách bạn \(BandNotificationFormatter.formatDistanceShort(d))"
        }()
        let badgeText: String = {
            if isExactPin {
                return "\(destination.source.rawValue)\(badgeDistanceSuffix)"
            }
            return "Khớp theo tên — kiểm tra ghim\(badgeDistanceSuffix)"
        }()

        return VStack(alignment: .leading, spacing: 11) {
            if let banner = viewModel.routingNoticeBanner {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(p.amber)
                    Text(banner)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous)
                        .fill(p.amberSubtle)
                )
            }

            // Destination Header + 1-Tap Bookmark + Human-Readable Verification Badge + Quick Actions
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(destination.name)
                            .font(.system(size: 19, weight: .heavy))
                            .foregroundStyle(p.textPrimary)
                            .lineLimit(1)

                        if !destination.address.isEmpty {
                            Text(destination.address)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(p.textSecondary)
                                .lineLimit(2)
                        }
                    }

                    Spacer(minLength: 4)

                    // 1-tap Bookmark into Địa điểm quen
                    Button {
                        if isSaved {
                            D3Haptics.light()
                        } else {
                            D3Haptics.success()
                        }
                        viewModel.toggleBookmark(for: destination)
                    } label: {
                        Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(isSaved ? p.signal : p.textSecondary)
                            .frame(width: 38, height: 38)
                            .background(
                                RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous)
                                    .fill(isSaved ? p.signalSubtle : p.bgTray)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous)
                                    .strokeBorder(isSaved ? p.signal.opacity(0.35) : p.borderSubtle, lineWidth: 1)
                            )
                    }
                    .buttonStyle(D3TactileButtonStyle())
                    .accessibilityLabel(isSaved ? "Bỏ lưu địa điểm quen" : "Lưu vào địa điểm quen")
                }

                // Clear human-readable Pin Trust Badge (Emerald when exact, Amber when approximate search)
                HStack(spacing: 5) {
                    Image(systemName: isExactPin ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .bold))
                    Text(badgeText)
                        .font(.system(size: 11, weight: .bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.84)
                }
                .foregroundStyle(isExactPin ? p.emerald : p.amber)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(isExactPin ? p.emeraldSubtle : p.amberSubtle)
                )

                // Quick Utility Row: Chỉnh ghim (Grab/Be style) + Xem X bước
                HStack(spacing: 8) {
                    Button {
                        D3Haptics.light()
                        showPinPicker = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "mappin.and.ellipse")
                                .font(.system(size: 11, weight: .heavy))
                            Text("Chỉnh ghim")
                                .font(.system(size: 12, weight: .heavy))
                        }
                        .foregroundStyle(isExactPin ? p.textPrimary : p.amber)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            Capsule().fill(isExactPin ? p.bgTray : p.amberSubtle)
                        )
                        .overlay(
                            Capsule().strokeBorder(isExactPin ? p.borderSubtle : p.amber.opacity(0.40), lineWidth: 1)
                        )
                    }
                    .buttonStyle(D3TactileButtonStyle())

                    if let sel = viewModel.selectedCandidateRoute, !sel.steps.isEmpty {
                        Button {
                            D3Haptics.light()
                            showTurnList = true
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "list.bullet")
                                    .font(.system(size: 11, weight: .heavy))
                                Text("Xem \(sel.steps.count) bước")
                                    .font(.system(size: 12, weight: .heavy))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(p.signal)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(p.signalSubtle))
                        }
                        .buttonStyle(D3TactileButtonStyle())
                    }

                    Spacer(minLength: 0)
                }
            }

            // Candidate Route Cards (Zero AI blue tint on text!)
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(Array(viewModel.candidateRoutes.enumerated()), id: \.element.id) { idx, route in
                        let isSelected = idx == viewModel.selectedRouteIndex
                        Button {
                            D3Haptics.light()
                            withAnimation(D3Spring.settle) {
                                viewModel.selectedRouteIndex = idx
                            }
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                                        Text(BandNotificationFormatter.formatMinutes(route.durationSeconds))
                                            .font(.system(size: 19, weight: .heavy, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundStyle(p.textPrimary)
                                        Text("• \(BandNotificationFormatter.formatDistanceShort(route.distanceMeters))")
                                            .font(.system(size: 13, weight: .bold, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundStyle(p.textSecondary)
                                        Text("• tới \(BandNotificationFormatter.formatArrivalClock(remainingSeconds: route.durationSeconds))")
                                            .font(.system(size: 12, weight: .bold, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundStyle(p.emerald)
                                            .lineLimit(1)
                                    }
                                    Text(route.summary)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(p.textSecondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }

                                Spacer(minLength: 4)

                                VStack(alignment: .trailing, spacing: 5) {
                                    Text(route.engineUsed == .googleRoutes ? "Google Xe máy" : "Apple MapKit")
                                        .font(.system(size: 10, weight: .heavy))
                                        .foregroundStyle(isSelected ? .white : p.textSecondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(
                                            Capsule().fill(isSelected ? p.signal : p.bgCard)
                                        )

                                    Text("\(route.steps.count) đoạn • \(avoidBadgeShort)")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(p.textMuted)
                                        .lineLimit(1)
                                }
                            }
                            .padding(13)
                            .background(
                                RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                                    .fill(isSelected ? p.signalSubtle : p.bgTray)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                                    .strokeBorder(isSelected ? p.signal : p.borderSubtle, lineWidth: isSelected ? 2 : 1)
                            )
                        }
                        .buttonStyle(D3TactileButtonStyle(pressedScale: 0.98))
                    }
                }
            }
            .frame(maxHeight: viewModel.candidateRoutes.count > 2 ? 195 : 175)
            .scrollIndicators(.hidden)

            // Primary Royal Signal Blue CTA + Recessed 4x 3D Simulation Button
            VStack(spacing: 8) {
                Button {
                    D3Haptics.medium()
                    viewModel.startSelectedRoute(simulate4x: false)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 15, weight: .bold))
                        if let sel = viewModel.selectedCandidateRoute {
                            Text("BẮT ĐẦU DẪN ĐƯỜNG (\(BandNotificationFormatter.formatMinutes(sel.durationSeconds)))")
                        } else {
                            Text("BẮT ĐẦU DẪN ĐƯỜNG")
                        }
                    }
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(
                        RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                            .fill(p.signal)
                    )
                    .shadow(color: p.signal.opacity(0.32), radius: 12, y: 5)
                }
                .buttonStyle(D3TactileButtonStyle())

                HStack(spacing: 8) {
                    Button {
                        D3Haptics.light()
                        viewModel.startSelectedRoute(simulate4x: true, lockScreenCountdown: false)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(p.amber)
                            Text("Chạy thử 3D (tự phanh cua)")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(p.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(
                            RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous)
                                .fill(p.bgTray)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous)
                                .strokeBorder(p.borderSubtle, lineWidth: 1)
                        )
                    }
                    .buttonStyle(D3TactileButtonStyle())

                    Button {
                        D3Haptics.medium()
                        viewModel.startSelectedRoute(simulate4x: true, lockScreenCountdown: true)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 11, weight: .heavy))
                            Text("Khóa máy 4s")
                                .font(.system(size: 12, weight: .heavy))
                                .lineLimit(1)
                        }
                        .foregroundStyle(p.signal)
                        .padding(.horizontal, 12)
                        .frame(height: 42)
                        .background(
                            RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous)
                                .fill(p.signalSubtle)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous)
                                .strokeBorder(p.signal.opacity(0.28), lineWidth: 1)
                        )
                    }
                    .buttonStyle(D3TactileButtonStyle())
                }
            }
        }
        .padding(16)
        .d3FloatingSurface(radius: D3Radius.sheet)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    // MARK: - Helpers

    private var alternateRoutes: [NavigationRoute] {
        let selectedId = viewModel.selectedCandidateRoute?.id
        return viewModel.candidateRoutes.filter { $0.id != selectedId && $0.polyline.count >= 2 }
    }

    private func mapCoordinates(for route: NavigationRoute) -> [CLLocationCoordinate2D] {
        route.polyline.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
    }

    private var avoidBadgeShort: String {
        if viewModel.isMotorbikeMode {
            return "Né cao tốc"
        }
        return "Ô tô"
    }

    private func fitCameraToSelectedRoute(animated: Bool) {
        guard let route = viewModel.selectedCandidateRoute, !route.polyline.isEmpty else { return }
        let lats = route.polyline.map(\.latitude)
        let lons = route.polyline.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(),
              let minLon = lons.min(), let maxLon = lons.max() else { return }

        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) * 0.5,
            longitude: (minLon + maxLon) * 0.5
        )
        let cornerA = Coordinate(latitude: minLat, longitude: minLon)
        let cornerB = Coordinate(latitude: maxLat, longitude: maxLon)
        let diagonalMeters = cornerA.distance(to: cornerB)
        let cameraDistance = max(480.0, diagonalMeters * (is3DPreview ? 2.25 : 2.0))

        let cam = MapCamera(
            centerCoordinate: center,
            distance: cameraDistance,
            heading: 0,
            pitch: is3DPreview ? 38 : 0
        )

        if animated {
            withAnimation(D3Spring.soft) {
                cameraPosition = .camera(cam)
            }
        } else {
            cameraPosition = .camera(cam)
        }
    }
}
