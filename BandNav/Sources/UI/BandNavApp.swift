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

    var body: some View {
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
            if viewModel.isComputingRoutes {
                ZStack {
                    Color.black.opacity(0.35).ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView()
                            .scaleEffect(1.2)
                        Text("Đang giải mã điểm đến & tính lộ trình…")
                            .font(.subheadline.weight(.semibold))
                    }
                    .padding(22)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                }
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
