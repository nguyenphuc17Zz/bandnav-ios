import SwiftUI
import MapKit

struct RoutePreviewView: View {
    @ObservedObject var viewModel: NavigationViewModel
    let destination: ResolvedDestination

    @State private var cameraPosition: MapCameraPosition = .automatic

    var body: some View {
        VStack(spacing: 0) {
            // Interactive Mini Map displaying 1-3 candidate routes
            ZStack(alignment: .bottom) {
                Map(position: $cameraPosition) {
                    ForEach(alternateRoutes) { route in
                        MapPolyline(coordinates: mapCoordinates(for: route))
                            .stroke(Color.gray.opacity(0.55), style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [6, 5]))
                    }

                    if let selected = viewModel.selectedCandidateRoute {
                        if mapCoordinates(for: selected).count >= 2 {
                            MapPolyline(coordinates: mapCoordinates(for: selected))
                                .stroke(Color.blue, style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                        }
                        if let start = mapCoordinates(for: selected).first {
                            Annotation("Xuất phát", coordinate: start) {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 14, height: 14)
                                    .overlay(Circle().stroke(.white, lineWidth: 2.5))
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
                    .tint(.red)
                }
                .frame(height: 245)
                .onAppear { fitCameraToSelectedRoute() }
                .onChange(of: viewModel.selectedRouteIndex) { _, _ in fitCameraToSelectedRoute() }

                // Avoidance badge + 1-tap Motorbike/Car mode switch
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: viewModel.settings.avoidHighways ? "scooter" : "car.fill")
                        Text(avoidBadgeText)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.75), in: Capsule())

                    Spacer()

                    Button("Đổi Xe máy/Ô tô") {
                        viewModel.toggleQuickMotorbikeAvoidance()
                    }
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                }
                .padding(10)
            }

            // Route cards + Giant CTA buttons
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let banner = viewModel.routingNoticeBanner {
                        HStack(spacing: 8) {
                            Image(systemName: "info.circle.fill")
                                .foregroundStyle(.orange)
                            Text(banner)
                                .font(.caption)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(destination.name)
                            .font(.title3.weight(.bold))
                        if !destination.address.isEmpty {
                            Text(destination.address)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    VStack(spacing: 8) {
                        ForEach(Array(viewModel.candidateRoutes.enumerated()), id: \.element.id) { idx, route in
                            let isSelected = idx == viewModel.selectedRouteIndex
                            Button {
                                viewModel.selectedRouteIndex = idx
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 8) {
                                            Text(BandNotificationFormatter.formatMinutes(route.durationSeconds))
                                                .font(.headline.weight(.bold))
                                                .foregroundStyle(.primary)
                                            Text("• \(BandNotificationFormatter.formatDistanceShort(route.distanceMeters))")
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.secondary)
                                        }
                                        Text(route.summary)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 4) {
                                        Text(route.engineUsed == .googleRoutes ? "Google Xe máy" : "Apple MapKit")
                                            .font(.caption2.weight(.bold))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(
                                                (isSelected ? Color.blue : Color.secondary.opacity(0.2)),
                                                in: Capsule()
                                            )
                                            .foregroundStyle(isSelected ? .white : .secondary)

                                        Text("\(route.steps.count) đoạn")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(13)
                                .background(
                                    isSelected ? Color.blue.opacity(0.10) : Color(uiColor: .secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 14)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14)
                                        .stroke(isSelected ? Color.blue : Color.clear, lineWidth: 2)
                                )
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(uiColor: .systemGroupedBackground))

            // Thumb-friendly bottom bar
            VStack(spacing: 10) {
                Button {
                    viewModel.startSelectedRoute(simulate4x: false)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                        if let sel = viewModel.selectedCandidateRoute {
                            Text("BẮT ĐẦU DẪN ĐƯỜNG (\(BandNotificationFormatter.formatMinutes(sel.durationSeconds)))")
                        } else {
                            Text("BẮT ĐẦU DẪN ĐƯỜNG")
                        }
                    }
                    .font(.headline.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .clipShape(RoundedRectangle(cornerRadius: 16))

                Button {
                    viewModel.startSelectedRoute(simulate4x: true)
                } label: {
                    Label("Chạy thử lộ trình tua nhanh 4x (test tại nhà)", systemImage: "bolt.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.bordered)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color(uiColor: .systemBackground))
        }
        .navigationTitle("Chọn tuyến đường")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Đổi điểm") {
                    viewModel.closePreview()
                }
            }
        }
    }

    private var alternateRoutes: [NavigationRoute] {
        let selectedId = viewModel.selectedCandidateRoute?.id
        return viewModel.candidateRoutes.filter { $0.id != selectedId && $0.polyline.count >= 2 }
    }

    private func mapCoordinates(for route: NavigationRoute) -> [CLLocationCoordinate2D] {
        route.polyline.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
    }

    private var avoidBadgeText: String {
        var items: [String] = []
        if viewModel.settings.avoidHighways { items.append("Tránh cao tốc") }
        if viewModel.settings.avoidTolls { items.append("Né thu phí") }
        if viewModel.settings.avoidFerries { items.append("Né phà") }
        return items.isEmpty ? "Chế độ Ô tô" : items.joined(separator: " · ")
    }

    private func fitCameraToSelectedRoute() {
        guard let route = viewModel.selectedCandidateRoute, !route.polyline.isEmpty else { return }
        let lats = route.polyline.map(\.latitude)
        let lons = route.polyline.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(),
              let minLon = lons.min(), let maxLon = lons.max() else { return }

        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) * 0.5,
            longitude: (minLon + maxLon) * 0.5
        )
        let span = MKCoordinateSpan(
            latitudeDelta: max(0.006, (maxLat - minLat) * 1.45),
            longitudeDelta: max(0.006, (maxLon - minLon) * 1.45)
        )
        cameraPosition = .region(MKCoordinateRegion(center: center, span: span))
    }
}
