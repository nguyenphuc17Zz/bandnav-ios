import SwiftUI

struct HomeView: View {
    @ObservedObject var viewModel: NavigationViewModel
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerStatusCard
                permissionChecklistBanner
                smartSearchBar
                if viewModel.hasClipboardURLHint {
                    clipboardSuggestionCard
                }
                if !viewModel.searchResults.isEmpty {
                    searchResultsList
                }
                savedPlacesSection
                if !viewModel.recentDestinations.isEmpty {
                    recentDestinationsSection
                }
                shortcutTipCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("BandNav")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    viewModel.showSettings = true
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.body.weight(.semibold))
                }
                .accessibilityLabel("Cài đặt")
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = viewModel.toastMessage {
                Text(toast)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.blue.gradient, in: Capsule())
                    .shadow(radius: 6)
                    .padding(.bottom, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    // MARK: - Subviews

    private var headerStatusCard: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: viewModel.settings.routingEngine == .googleRoutes && !viewModel.googleAPIKey.isEmpty ? "scooter" : "map.fill")
                        .foregroundStyle(.blue)
                    Text(engineSummaryText)
                        .font(.subheadline.weight(.semibold))
                }
                Text(avoidanceSummaryText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 5) {
                Circle()
                    .fill(viewModel.notifier.isAuthorized ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                Text(viewModel.notifier.isAuthorized ? "ANCS Bật" : "Chưa bật TB")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(viewModel.notifier.isAuthorized ? .green : .orange)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private var permissionChecklistBanner: some View {
        let needsLocation = !viewModel.locationService.hasAlwaysPermission
        let needsNotif = !viewModel.notifier.isAuthorized

        if needsLocation || needsNotif {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("Cần cấp đủ quyền để rung khi khóa máy")
                        .font(.subheadline.weight(.semibold))
                }

                HStack(spacing: 10) {
                    if needsLocation {
                        Button("Bật GPS Luôn luôn") {
                            viewModel.locationService.requestPermission()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    if needsNotif {
                        Button("Bật Thông báo") {
                            Task { _ = await viewModel.notifier.requestAuthorization() }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .controlSize(.small)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var smartSearchBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)

                TextField("Tìm quán/đường hoặc dán link Google Maps…", text: $viewModel.searchQuery)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($isSearchFocused)
                    .onChange(of: viewModel.searchQuery) { _, newValue in
                        viewModel.onSearchQueryChanged(newValue)
                    }
                    .onSubmit {
                        isSearchFocused = false
                        viewModel.submitSearchBar()
                    }

                if viewModel.isSearching {
                    ProgressView().scaleEffect(0.8)
                } else if !viewModel.searchQuery.isEmpty {
                    Button {
                        viewModel.searchQuery = ""
                        viewModel.onSearchQueryChanged("")
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))

            HStack(spacing: 10) {
                PasteButton(payloadType: String.self) { strings in
                    isSearchFocused = false
                    viewModel.handlePastedStrings(strings)
                }
                .buttonStyle(.bordered)
                .labelStyle(.titleAndIcon)
                .tint(.blue)
                .buttonBorderShape(.roundedRectangle(radius: 12))

                if !viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        isSearchFocused = false
                        viewModel.submitSearchBar()
                    } label: {
                        Label("Tìm tuyến ngay", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                }
            }
        }
    }

    private var clipboardSuggestionCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "link.circle.fill")
                .font(.title2)
                .foregroundStyle(.blue)

            VStack(alignment: .leading, spacing: 2) {
                Text("Phát hiện đường link vừa copy")
                    .font(.subheadline.weight(.semibold))
                Text("Dẫn đường ngay từ link Google Maps (Zalo/Messenger)?")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()

            PasteButton(payloadType: String.self) { strings in
                viewModel.handlePastedStrings(strings)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .tint(.blue)

            Button {
                viewModel.dismissClipboardHint()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.blue.opacity(0.35), lineWidth: 1)
        )
    }

    private var searchResultsList: some View {
        VStack(spacing: 0) {
            ForEach(viewModel.searchResults) { item in
                Button {
                    isSearchFocused = false
                    viewModel.selectSearchResult(item)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "mappin.circle.fill")
                            .foregroundStyle(.red)
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            if !item.address.isEmpty {
                                Text(item.address)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                }
                if item.id != viewModel.searchResults.last?.id {
                    Divider().padding(.leading, 44)
                }
            }
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var savedPlacesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Địa điểm đã lưu")
                    .font(.headline)
                Spacer()
                Button {
                    viewModel.showAddPlaceSheet = true
                } label: {
                    Label("Thêm", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                }
            }

            if viewModel.savedPlaces.isEmpty {
                Button {
                    viewModel.showAddPlaceSheet = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "house.and.flag.fill")
                            .font(.title2)
                            .foregroundStyle(.blue)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Lưu Nhà, Công ty hoặc Quán quen")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("Bấm 1 chạm để dẫn đường ngay không cần tìm lại")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "plus")
                            .foregroundStyle(.blue)
                    }
                    .padding(14)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                }
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(viewModel.savedPlaces) { place in
                        Button {
                            viewModel.selectSavedPlace(place)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Image(systemName: place.iconName)
                                    .font(.title3)
                                    .foregroundStyle(.blue)
                                Text(place.name)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(place.address)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                viewModel.deleteSavedPlace(place)
                            } label: {
                                Label("Xóa địa điểm", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
    }

    private var recentDestinationsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("5 điểm gần đây")
                    .font(.headline)
                Spacer()
                Button("Xóa lịch sử") {
                    viewModel.clearRecents()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            VStack(spacing: 0) {
                ForEach(viewModel.recentDestinations) { recent in
                    Button {
                        viewModel.selectRecentDestination(recent)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "clock.arrow.circlepath")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(recent.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if !recent.address.isEmpty {
                                    Text(recent.address)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                    }
                    if recent.id != viewModel.recentDestinations.last?.id {
                        Divider().padding(.leading, 42)
                    }
                }
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var shortcutTipCard: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "square.and.arrow.up.circle.fill")
                .font(.title3)
                .foregroundStyle(.teal)
            VStack(alignment: .leading, spacing: 3) {
                Text("Mẹo đi nhanh 1 chạm từ Google Maps")
                    .font(.footnote.weight(.semibold))
                Text("Tìm địa điểm trên Google Maps → Chia sẻ → chọn phím tắt \"Chỉ đường Band\" (gọi bandnav://go?input=...). Xem mục Cài đặt để test rung trên Band 11 Pro.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Helpers

    private var engineSummaryText: String {
        if viewModel.settings.routingEngine == .googleRoutes && !viewModel.googleAPIKey.isEmpty {
            let used = viewModel.googleQuota.currentUsedCount()
            return "Google Xe máy (\(used)/\(viewModel.settings.googleMonthlySoftCap))"
        }
        return "Apple MapKit (Miễn phí)"
    }

    private var avoidanceSummaryText: String {
        var parts: [String] = []
        if viewModel.settings.avoidHighways { parts.append("Tránh cao tốc") }
        if viewModel.settings.avoidTolls { parts.append("Tránh thu phí") }
        if viewModel.settings.avoidFerries { parts.append("Tránh phà") }
        return parts.isEmpty ? "Chế độ Ô tô (mọi tuyến)" : parts.joined(separator: " • ")
    }
}
