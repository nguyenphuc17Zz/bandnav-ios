import SwiftUI
import MapKit

struct HomeView: View {
    @ObservedObject var viewModel: NavigationViewModel
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isSearchFocused: Bool

    @State private var cameraPosition: MapCameraPosition = .camera(
        MapCamera(
            centerCoordinate: CLLocationCoordinate2D(latitude: 10.7769, longitude: 106.7009),
            distance: 2800,
            heading: 0,
            pitch: 48
        )
    )
    @State private var is3DMap: Bool = true
    @State private var hasCenteredOnUser: Bool = false
    @State private var isSheetExpanded: Bool = false
    @State private var showMapPinPicker: Bool = false
    @GestureState private var sheetDragOffset: CGFloat = 0

    var body: some View {
        let p = D3Palette(scheme: colorScheme)

        GeometryReader { geo in
            let compactHeight = max(320, min(420, geo.size.height * 0.46))
            let expandedHeight = max(compactHeight + 140, geo.size.height * 0.82)
            let baseHeight = isSheetExpanded ? expandedHeight : compactHeight
            let liveHeight = max(compactHeight - 28, min(expandedHeight + 24, baseHeight - sheetDragOffset))

            ZStack(alignment: .bottom) {
                // Full-screen 3D Elevated MapKit Background
                Map(position: $cameraPosition) {
                    if let userCoord = userMapCoordinate {
                        Annotation("", coordinate: userCoord) {
                            RadarPulseMarker(accent: p.signal, isNavigatingChevron: false)
                        }
                    }

                    ForEach(viewModel.savedPlaces) { place in
                        Annotation(
                            place.name,
                            coordinate: CLLocationCoordinate2D(
                                latitude: place.coordinate.latitude,
                                longitude: place.coordinate.longitude
                            )
                        ) {
                            Button {
                                D3Haptics.light()
                                viewModel.selectSavedPlace(place)
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(p.bgCard)
                                        .frame(width: 30, height: 30)
                                        .overlay(Circle().strokeBorder(p.signal, lineWidth: 2))
                                        .shadow(color: p.shadowColor, radius: 6, y: 2)
                                    Image(systemName: place.iconName)
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(p.signal)
                                }
                            }
                            .buttonStyle(D3TactileButtonStyle())
                        }
                    }
                }
                .mapStyle(viewModel.settings.mapStyle.swiftUIMapStyle(showsTraffic: viewModel.settings.showLiveTraffic))
                .mapControls { }
                .ignoresSafeArea()
                .onAppear {
                    if let coord = viewModel.locationService.latestCoordinate {
                        hasCenteredOnUser = true
                        centerMap(on: coord, animated: false)
                    }
                }
                .onChange(of: viewModel.locationService.latestCoordinate) { _, newCoord in
                    if let coord = newCoord, !hasCenteredOnUser {
                        hasCenteredOnUser = true
                        centerMap(on: coord, animated: true)
                    }
                }

                // Top Floating Status Bar + Permission Banner + Toast
                VStack(spacing: 10) {
                    topFloatingBar(palette: p)
                    permissionChecklistBanner(palette: p)
                    if let toast = viewModel.toastMessage {
                        Text(toast)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(p.inkText)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(Capsule().fill(p.inkFill))
                            .shadow(color: p.shadowColor, radius: 12, y: 4)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .animation(D3Spring.soft, value: viewModel.toastMessage)

                // Floating Map Controls (Layers + 3D/2D + Recenter) hovering cleanly above Sheet
                if !isSheetExpanded {
                    VStack(spacing: 10) {
                        D3MapLayerMenuButton(
                            currentStyle: viewModel.settings.mapStyle,
                            showsTraffic: viewModel.settings.showLiveTraffic,
                            onSelectStyle: { viewModel.setMapStyle($0) },
                            onToggleTraffic: { viewModel.toggleLiveTraffic() }
                        )

                        D3MapCircleButton(
                            systemImage: "",
                            tint: is3DMap ? p.signal : p.textPrimary,
                            textLabel: is3DMap ? "3D" : "2D"
                        ) {
                            is3DMap.toggle()
                            if let coord = viewModel.locationService.latestCoordinate {
                                centerMap(on: coord, animated: true)
                            } else {
                                centerMap(on: Coordinate(latitude: 10.7769, longitude: 106.7009), distance: 2600, animated: true)
                            }
                        }

                        D3MapCircleButton(systemImage: "location.fill", tint: p.signal) {
                            if let coord = viewModel.locationService.latestCoordinate {
                                centerMap(on: coord, animated: true)
                            } else {
                                viewModel.locationService.requestOneShotFix()
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 14)
                    .padding(.bottom, liveHeight + 14)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }

                // Concentric Bento 2-Detent Draggable Bottom Sheet
                bentoBottomSheet(palette: p, height: liveHeight)
            }
            .animation(D3Spring.soft, value: isSheetExpanded)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: isSearchFocused) { _, focused in
            if focused && !isSheetExpanded {
                withAnimation(D3Spring.soft) { isSheetExpanded = true }
            }
        }
        .onChange(of: viewModel.searchResults.count) { _, count in
            if count > 0 && !isSheetExpanded {
                withAnimation(D3Spring.soft) { isSheetExpanded = true }
            }
        }
        .fullScreenCover(isPresented: $showMapPinPicker) {
            D3MapPinPickerView(
                title: "Chọn điểm trên bản đồ",
                subtitleHint: "Kéo bản đồ đặt đầu kim vào nơi muốn đến",
                initialCoordinate: viewModel.locationService.latestCoordinate ?? Coordinate(latitude: 10.7769, longitude: 106.7009),
                userCoordinate: viewModel.locationService.latestCoordinate
            ) { pickedCoord in
                viewModel.pickMapPinDestination(coordinate: pickedCoord)
            }
            .preferredColorScheme(viewModel.preferredColorScheme)
        }
    }

    // MARK: - Top Bar & Permission Banner

    private func topFloatingBar(palette p: D3Palette) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(viewModel.notifier.isAuthorized ? p.emerald : p.amber)
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(viewModel.notifier.isAuthorized ? "BandNav • ANCS Bật" : "BandNav • Chưa bật TB")
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(p.textPrimary)
                    Text(engineSummaryText)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.textSecondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .d3FloatingSurface(radius: 999, style: .frostedGlass)

            Spacer()

            D3MapCircleButton(
                systemImage: colorScheme == .light ? "moon.fill" : "sun.max.fill",
                tint: colorScheme == .light ? p.textPrimary : p.amber
            ) {
                viewModel.toggleAppearanceQuick(currentScheme: colorScheme)
            }
            .accessibilityLabel("Đổi giao diện Sáng/Tối")

            D3MapCircleButton(systemImage: "gearshape.fill") {
                viewModel.showSettings = true
            }
            .accessibilityLabel("Cài đặt")
        }
    }

    @ViewBuilder
    private func permissionChecklistBanner(palette p: D3Palette) -> some View {
        let needsLocation = !viewModel.locationService.hasAlwaysPermission
        let needsNotif = !viewModel.notifier.isAuthorized

        if needsLocation || needsNotif {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(p.amber)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Cấp đủ quyền để Band rung khi khóa máy")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    HStack(spacing: 8) {
                        if needsLocation {
                            Button("Bật GPS Luôn") {
                                D3Haptics.light()
                                viewModel.locationService.requestPermission()
                            }
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(p.signal))
                            .buttonStyle(D3TactileButtonStyle())
                        }
                        if needsNotif {
                            Button("Bật Thông báo") {
                                D3Haptics.light()
                                Task { _ = await viewModel.notifier.requestAuthorization() }
                            }
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(p.amber))
                            .buttonStyle(D3TactileButtonStyle())
                        }
                    }
                    .padding(.top, 2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .d3FloatingSurface(radius: D3Radius.tile)
        }
    }

    // MARK: - Concentric Bento Bottom Sheet

    private func bentoBottomSheet(palette p: D3Palette, height: CGFloat) -> some View {
        VStack(spacing: 0) {
            // Drag Handle Zone
            VStack(spacing: 8) {
                Capsule()
                    .fill(p.borderMedium)
                    .frame(width: 40, height: 4.5)
                    .padding(.top, 10)
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 10)
            .contentShape(Rectangle())
            .onTapGesture {
                D3Haptics.light()
                isSearchFocused = false
                withAnimation(D3Spring.soft) {
                    isSheetExpanded.toggle()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 6)
                    .updating($sheetDragOffset) { value, state, _ in
                        state = value.translation.height
                    }
                    .onEnded { value in
                        let dy = value.translation.height
                        if dy < -45 {
                            D3Haptics.light()
                            withAnimation(D3Spring.soft) { isSheetExpanded = true }
                        } else if dy > 45 {
                            D3Haptics.light()
                            isSearchFocused = false
                            withAnimation(D3Spring.soft) { isSheetExpanded = false }
                        }
                    }
            )

            // Search & Multiline Paste Field (Pinned at top of sheet)
            smartSearchArea(palette: p)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)

            // Scrollable Bento Content
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if viewModel.hasClipboardURLHint {
                        clipboardSuggestionCard(palette: p)
                    }

                    quickPOIChipsRow(palette: p)

                    if !viewModel.searchResults.isEmpty {
                        searchResultsList(palette: p)
                    }

                    savedPlacesBentoSection(palette: p)

                    if !viewModel.recentDestinations.isEmpty {
                        recentDestinationsSection(palette: p)
                    }

                    shortcutTipCard(palette: p)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 26)
            }
            .scrollIndicators(.hidden)
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .background(
            UnevenRoundedRectangle(
                topLeadingRadius: D3Radius.sheet,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: D3Radius.sheet,
                style: .continuous
            )
            .fill(p.bgCard)
            .shadow(color: p.shadowColor, radius: 22, x: 0, y: -6)
            .ignoresSafeArea(edges: .bottom)
        )
        .overlay(alignment: .top) {
            UnevenRoundedRectangle(
                topLeadingRadius: D3Radius.sheet,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: D3Radius.sheet,
                style: .continuous
            )
            .stroke(p.borderSubtle, lineWidth: 1)
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
        }
    }

    // MARK: - Search & Paste Block

    private func smartSearchArea(palette p: D3Palette) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(p.textMuted)

                TextField(
                    "Tìm quán, đường hoặc dán link Google Maps…",
                    text: $viewModel.searchQuery,
                    axis: .vertical
                )
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(p.textPrimary)
                .lineLimit(1...4)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($isSearchFocused)
                .onChange(of: viewModel.searchQuery) { oldValue, newValue in
                    let delta = newValue.count - oldValue.count
                    if delta >= 8 && GoogleMapsLinkParser.looksLikeMapLinkOrCoords(newValue) {
                        isSearchFocused = false
                        D3Haptics.medium()
                    }
                    viewModel.onSearchQueryChanged(newValue, previousValue: oldValue)
                }
                .onSubmit {
                    isSearchFocused = false
                    viewModel.submitSearchBar()
                }

                if viewModel.isSearching {
                    ProgressView()
                        .tint(p.signal)
                        .scaleEffect(0.85)
                } else if !viewModel.searchQuery.isEmpty {
                    Button {
                        D3Haptics.light()
                        viewModel.clearSearch()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(p.textMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                    .fill(p.bgTray)
            )
            .overlay(
                RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                    .strokeBorder(isSearchFocused ? p.signal.opacity(0.6) : p.borderSubtle, lineWidth: isSearchFocused ? 1.5 : 1)
            )

            if GoogleMapsLinkParser.looksLikeMapLinkOrCoords(viewModel.searchQuery) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(p.emerald)
                    Text("Đã nhận link / tọa độ Google Maps — bấm Tìm tuyến ngay!")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(p.emerald)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
            }

            HStack(spacing: 8) {
                if viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    PasteButton(payloadType: String.self) { strings in
                        isSearchFocused = false
                        D3Haptics.medium()
                        viewModel.handlePastedStrings(strings)
                    }
                    .buttonStyle(.borderedProminent)
                    .labelStyle(.titleAndIcon)
                    .tint(p.signal)
                    .buttonBorderShape(.roundedRectangle(radius: D3Radius.row))

                    Spacer(minLength: 4)

                    Text("Dán link / địa chỉ là đi ngay • \(avoidanceShortText)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                } else {
                    PasteButton(payloadType: String.self) { strings in
                        isSearchFocused = false
                        D3Haptics.medium()
                        viewModel.handlePastedStrings(strings)
                    }
                    .buttonStyle(.bordered)
                    .labelStyle(.titleAndIcon)
                    .tint(p.signal)
                    .buttonBorderShape(.roundedRectangle(radius: D3Radius.row))

                    Button {
                        isSearchFocused = false
                        D3Haptics.medium()
                        viewModel.submitSearchBar()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                                .font(.system(size: 13, weight: .bold))
                            Text("Tìm tuyến ngay")
                                .font(.system(size: 14, weight: .heavy))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous)
                                .fill(p.signal)
                        )
                    }
                    .buttonStyle(D3TactileButtonStyle())
                }
            }
        }
    }

    // MARK: - Quick POI Chips (G Navigation Inspired)

    private func quickPOIChipsRow(palette p: D3Palette) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Button {
                    D3Haptics.light()
                    isSearchFocused = false
                    showMapPinPicker = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.system(size: 12, weight: .bold))
                        Text("Chọn trên map")
                            .font(.system(size: 13, weight: .bold))
                    }
                    .foregroundStyle(p.signal)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(p.signalSubtle))
                    .overlay(
                        Capsule().strokeBorder(p.signal.opacity(0.26), lineWidth: 1)
                    )
                }
                .buttonStyle(D3TactileButtonStyle())

                ForEach(QuickPOICategory.allCases) { category in
                    let isSelected = viewModel.activePOICategory == category
                    Button {
                        D3Haptics.light()
                        isSearchFocused = false
                        withAnimation(D3Spring.soft) { isSheetExpanded = true }
                        viewModel.searchQuickPOI(category)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: category.systemImage)
                                .font(.system(size: 12, weight: .bold))
                            Text(category.label)
                                .font(.system(size: 13, weight: .bold))
                        }
                        .foregroundStyle(isSelected ? p.inkText : p.textPrimary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 9)
                        .background(
                            Capsule().fill(isSelected ? p.inkFill : p.bgTray)
                        )
                        .overlay(
                            Capsule().strokeBorder(isSelected ? Color.clear : p.borderSubtle, lineWidth: 1)
                        )
                    }
                    .buttonStyle(D3TactileButtonStyle())
                }

                Menu {
                    Button {
                        D3Haptics.medium()
                        viewModel.startRandomTest(mode: .aroundMe, lockScreenCountdown: false)
                    } label: {
                        Label("Random đường quanh bạn (4x • phanh cua)", systemImage: "die.face.5.fill")
                    }

                    Button {
                        D3Haptics.medium()
                        viewModel.startRandomTest(mode: .aroundMe, lockScreenCountdown: true)
                    } label: {
                        Label("Random quanh bạn • Khóa máy 4s", systemImage: "lock.fill")
                    }

                    Divider()

                    Button {
                        D3Haptics.medium()
                        viewModel.startRandomTest(mode: .hcmcComplex, lockScreenCountdown: false)
                    } label: {
                        Label("Random địa danh & vòng xuyến TP.HCM", systemImage: "building.2.fill")
                    }

                    Button {
                        D3Haptics.medium()
                        viewModel.startRandomTest(mode: .offlineStress, lockScreenCountdown: false)
                    } label: {
                        Label("Stress-Test 5 thế khó (Offline)", systemImage: "bolt.shield.fill")
                    }
                } label: {
                    HStack(spacing: 6) {
                        if viewModel.isLoadingRandomTest {
                            ProgressView()
                                .tint(p.amber)
                                .scaleEffect(0.75)
                        } else {
                            Image(systemName: "die.face.5.fill")
                                .font(.system(size: 12, weight: .bold))
                        }
                        Text("Test ngẫu nhiên")
                            .font(.system(size: 13, weight: .bold))
                    }
                    .foregroundStyle(p.amber)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(p.amberSubtle))
                    .overlay(
                        Capsule().strokeBorder(p.amber.opacity(0.32), lineWidth: 1)
                    )
                } primaryAction: {
                    D3Haptics.medium()
                    isSearchFocused = false
                    viewModel.startRandomTest(mode: .aroundMe, lockScreenCountdown: false)
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    // MARK: - Clipboard Suggestion

    private func clipboardSuggestionCard(palette p: D3Palette) -> some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous)
                    .fill(p.emerald.opacity(0.16))
                    .frame(width: 38, height: 38)
                Image(systemName: "link")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(p.emerald)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Phát hiện link vừa copy")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(p.textPrimary)
                Text("Dẫn đường ngay từ Google Maps?")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(p.textSecondary)
            }

            Spacer(minLength: 4)

            PasteButton(payloadType: String.self) { strings in
                D3Haptics.medium()
                viewModel.handlePastedStrings(strings)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .tint(p.emerald)

            Button {
                D3Haptics.light()
                viewModel.dismissClipboardHint()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(p.textMuted)
                    .padding(6)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                .fill(p.emeraldSubtle)
        )
        .overlay(
            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                .strokeBorder(p.emerald.opacity(0.32), lineWidth: 1)
        )
    }

    // MARK: - Live Search / POI Results

    private func searchResultsList(palette p: D3Palette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(viewModel.activePOICategory.map { "\($0.label) gần bạn" } ?? "Kết quả tìm kiếm")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(p.textSecondary)
                Spacer()
                Button("Đóng") {
                    D3Haptics.light()
                    viewModel.clearSearch()
                }
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(p.signal)
            }

            VStack(spacing: 0) {
                ForEach(viewModel.searchResults) { item in
                    Button {
                        isSearchFocused = false
                        D3Haptics.medium()
                        viewModel.selectSearchResult(item)
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: D3Radius.small, style: .continuous)
                                    .fill(p.signalSubtle)
                                    .frame(width: 34, height: 34)
                                Image(systemName: viewModel.activePOICategory?.systemImage ?? "mappin.and.ellipse")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(p.signal)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name)
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(p.textPrimary)
                                    .lineLimit(1)
                                if !item.address.isEmpty {
                                    Text(item.address)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(p.textSecondary)
                                        .lineLimit(1)
                                }
                            }

                            Spacer(minLength: 4)

                            if let origin = viewModel.locationService.latestCoordinate {
                                let d = origin.distance(to: item.coordinate)
                                Text(BandNotificationFormatter.formatDistanceShort(d))
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(p.textSecondary)
                            }

                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(p.textMuted)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(D3TactileButtonStyle(pressedScale: 0.985))

                    if item.id != viewModel.searchResults.last?.id {
                        Divider()
                            .overlay(p.borderSubtle)
                            .padding(.leading, 56)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                    .fill(p.bgTray)
            )
            .overlay(
                RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                    .strokeBorder(p.borderSubtle, lineWidth: 1)
            )
        }
    }

    // MARK: - Saved Places Concentric Bento Grid

    private func savedPlacesBentoSection(palette p: D3Palette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Địa điểm quen")
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundStyle(p.textPrimary)
                Spacer()
                Button {
                    D3Haptics.light()
                    viewModel.showAddPlaceSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 13, weight: .bold))
                        Text("Thêm")
                            .font(.system(size: 13, weight: .bold))
                    }
                    .foregroundStyle(p.signal)
                }
                .buttonStyle(.plain)
            }

            if viewModel.savedPlaces.isEmpty {
                Button {
                    D3Haptics.light()
                    viewModel.showAddPlaceSheet = true
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous)
                                .fill(p.signalSubtle)
                                .frame(width: 40, height: 40)
                            Image(systemName: "house.and.flag.fill")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(p.signal)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Lưu Nhà, Công ty hoặc Quán quen")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(p.textPrimary)
                            Text("Bấm 1 chạm để đi ngay không cần tìm lại")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(p.textSecondary)
                        }
                        Spacer()
                        Image(systemName: "plus")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(p.signal)
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                            .fill(p.bgTray)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                            .strokeBorder(p.borderSubtle, lineWidth: 1)
                    )
                }
                .buttonStyle(D3TactileButtonStyle())
            } else {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(viewModel.savedPlaces) { place in
                        Button {
                            D3Haptics.medium()
                            viewModel.selectSavedPlace(place)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: D3Radius.small, style: .continuous)
                                        .fill(p.signalSubtle)
                                        .frame(width: 34, height: 34)
                                    Image(systemName: place.iconName)
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(p.signal)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(place.name)
                                        .font(.system(size: 13, weight: .heavy))
                                        .foregroundStyle(p.textPrimary)
                                        .lineLimit(1)
                                    Text(place.address)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(p.textSecondary)
                                        .lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(11)
                            .background(
                                RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                                    .fill(p.bgTray)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                                    .strokeBorder(p.borderSubtle, lineWidth: 1)
                            )
                        }
                        .buttonStyle(D3TactileButtonStyle())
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

    // MARK: - Recent Destinations

    private func recentDestinationsSection(palette p: D3Palette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("5 điểm gần đây")
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundStyle(p.textPrimary)
                Spacer()
                Button("Xóa lịch sử") {
                    D3Haptics.light()
                    viewModel.clearRecents()
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(p.textSecondary)
                .buttonStyle(.plain)
            }

            VStack(spacing: 0) {
                ForEach(viewModel.recentDestinations) { recent in
                    Button {
                        D3Haptics.medium()
                        viewModel.selectRecentDestination(recent)
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: D3Radius.small, style: .continuous)
                                    .fill(p.bgCard)
                                    .frame(width: 32, height: 32)
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(p.textSecondary)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(recent.name)
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(p.textPrimary)
                                    .lineLimit(1)
                                if !recent.address.isEmpty {
                                    Text(recent.address)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(p.textSecondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(p.textMuted)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(D3TactileButtonStyle(pressedScale: 0.985))

                    if recent.id != viewModel.recentDestinations.last?.id {
                        Divider()
                            .overlay(p.borderSubtle)
                            .padding(.leading, 54)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                    .fill(p.bgTray)
            )
            .overlay(
                RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                    .strokeBorder(p.borderSubtle, lineWidth: 1)
            )
        }
    }

    // MARK: - Shortcut Tip Card

    private func shortcutTipCard(palette p: D3Palette) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: D3Radius.small, style: .continuous)
                    .fill(p.signalSubtle)
                    .frame(width: 32, height: 32)
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(p.signal)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Mẹo đi nhanh 1 chạm từ Google Maps")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(p.textPrimary)
                Text("Tìm địa điểm trên Google Maps → Chia sẻ → chọn phím tắt \"Chỉ đường Band\" (bandnav://go?input=...). Vào Cài đặt để test rung Band 11 Pro.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(p.textSecondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                .fill(p.bgTray)
        )
        .overlay(
            RoundedRectangle(cornerRadius: D3Radius.tile, style: .continuous)
                .strokeBorder(p.borderSubtle, lineWidth: 1)
        )
    }

    // MARK: - Helpers

    private var userMapCoordinate: CLLocationCoordinate2D? {
        guard let c = viewModel.locationService.latestCoordinate else { return nil }
        return CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude)
    }

    private func centerMap(on coord: Coordinate, distance: Double = 620, animated: Bool) {
        let cam = MapCamera(
            centerCoordinate: CLLocationCoordinate2D(latitude: coord.latitude, longitude: coord.longitude),
            distance: distance,
            heading: 0,
            pitch: is3DMap ? 52 : 0
        )
        if animated {
            withAnimation(D3Spring.soft) {
                cameraPosition = .camera(cam)
            }
        } else {
            cameraPosition = .camera(cam)
        }
    }

    private var engineSummaryText: String {
        if viewModel.settings.routingEngine == .googleRoutes && !viewModel.googleAPIKey.isEmpty {
            let used = viewModel.googleQuota.currentUsedCount()
            return "Google Xe máy (\(used)/\(viewModel.settings.googleMonthlySoftCap))"
        }
        return "Apple MapKit • Miễn phí"
    }

    private var avoidanceShortText: String {
        var parts: [String] = []
        if viewModel.settings.avoidHighways { parts.append("Né cao tốc") }
        if viewModel.settings.avoidTolls { parts.append("Né thu phí") }
        if viewModel.settings.avoidFerries { parts.append("Né phà") }
        return parts.isEmpty ? "Chế độ Ô tô" : parts.joined(separator: " • ")
    }
}
