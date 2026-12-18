import SwiftUI

@main
struct BandNavApp: App {
    @StateObject private var viewModel = NavigationViewModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootContainerView(viewModel: viewModel)
                .preferredColorScheme(viewModel.preferredColorScheme)
                .onOpenURL { url in
                    viewModel.handleIncomingURL(url)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        viewModel.onAppBecameActive()
                    }
                }
        }
    }
}

private struct RootContainerView: View {
    @ObservedObject var viewModel: NavigationViewModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let p = D3Palette(scheme: colorScheme)

        NavigationStack {
            Group {
                if let activeRoute = viewModel.activeRoute {
                    ActiveNavigationView(viewModel: viewModel, route: activeRoute)
                } else if let previewDest = viewModel.previewDestination, !viewModel.candidateRoutes.isEmpty {
                    RoutePreviewView(viewModel: viewModel, destination: previewDest)
                } else {
                    HomeView(viewModel: viewModel)
                }
            }
        }
        .sheet(isPresented: $viewModel.showSettings) {
            SettingsView(viewModel: viewModel)
                .preferredColorScheme(viewModel.preferredColorScheme)
        }
        .sheet(isPresented: $viewModel.showAddPlaceSheet) {
            SavedPlacesSheet(viewModel: viewModel)
                .preferredColorScheme(viewModel.preferredColorScheme)
        }
        .overlay {
            if viewModel.isComputingRoutes || viewModel.isLoadingRandomTest {
                ZStack {
                    Color.black.opacity(p.isLight ? 0.25 : 0.50).ignoresSafeArea()
                    VStack(spacing: 14) {
                        ProgressView()
                            .tint(p.signal)
                            .scaleEffect(1.25)
                        Text(viewModel.isLoadingRandomTest ? "Đang tạo tuyến test ngẫu nhiên…" : "Đang giải mã điểm đến & tính lộ trình…")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 22)
                    .d3FloatingSurface(radius: D3Radius.tile)
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
                }
                .animation(D3Spring.soft, value: viewModel.isComputingRoutes || viewModel.isLoadingRandomTest)
            }
        }
        .alert("Thông báo", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("Đóng", role: .cancel) { viewModel.errorMessage = nil }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }
}
