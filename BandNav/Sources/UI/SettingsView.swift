import SwiftUI

struct SettingsView: View {
    @ObservedObject var viewModel: NavigationViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var showTelemetrySheet: Bool = false
    @State private var showBandHistorySheet: Bool = false

    var body: some View {
        let p = D3Palette(scheme: colorScheme)
        let diag = viewModel.notifier.diagnostics
        let gpsAlways = viewModel.locationService.hasAlwaysPermission

        NavigationStack {
            Form {
                // 0. Pre-Flight ANCS & GPS Diagnostics
                Section {
                    diagnosticRow(
                        title: "GPS chạy nền (Luôn luôn)",
                        ok: gpsAlways,
                        hint: gpsAlways ? "Sẵn sàng" : "Thiếu quyền",
                        palette: p
                    )
                    diagnosticRow(
                        title: "Thông báo & Màn hình khóa",
                        ok: diag.isAuthorized && diag.lockScreenEnabled && diag.soundEnabled,
                        hint: (diag.isAuthorized && diag.lockScreenEnabled && diag.soundEnabled) ? "ANCS Bật" : "Kiểm tra lại",
                        palette: p
                    )
                    diagnosticRow(
                        title: "Hiển thị bản xem trước = Luôn luôn",
                        ok: diag.showPreviewsAlways,
                        hint: diag.showPreviewsAlways ? "Hiện đủ chữ" : "Bị ẩn khi khóa!",
                        palette: p
                    )
                    diagnosticRow(
                        title: "Tai nghe Bluetooth (giọng nói)",
                        ok: viewModel.voiceCoach.isHeadphoneConnected,
                        hint: viewModel.voiceCoach.isHeadphoneConnected ? "Đã kết nối" : "Chưa nối",
                        palette: p
                    )

                    if !gpsAlways || !diag.allReadyForBandANCS {
                        Button {
                            D3Haptics.light()
                            viewModel.openAppSettings()
                        } label: {
                            Label("Mở Cài đặt iPhone để bật ngay", systemImage: "gearshape.arrow.triangle.2.circlepath")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(p.amber)
                        }
                    }
                } header: {
                    Text("Chẩn đoán nhanh ANCS & GPS")
                }

                // 1. Routing Engine & Google Routes API Key
                Section {
                    Picker("Nguồn tính đường", selection: $viewModel.settings.routingEngine) {
                        ForEach(RoutingEngineChoice.allCases) { engine in
                            Text(engine.displayName).tag(engine)
                        }
                    }

                    SecureField("Dán Google Routes API Key (tùy chọn)", text: $viewModel.googleAPIKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    let used = viewModel.googleQuota.currentUsedCount()
                    let cap = viewModel.settings.googleMonthlySoftCap
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Lượt Google Xe máy tháng này")
                            Spacer()
                            Text("\(used) / \(cap)")
                                .font(.subheadline.monospacedDigit().weight(.bold))
                                .foregroundStyle(used >= cap ? p.rose : p.signal)
                        }
                        ProgressView(value: Double(min(used, cap)), total: Double(max(1, cap)))
                            .tint(used >= cap ? p.rose : p.signal)
                        Text("Chạm trần an toàn \(cap) lượt sẽ tự chuyển mượt sang Apple MapKit miễn phí (tự reset đầu tháng mới).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Lộ trình & Google API")
                }

                // 2. Road Avoidance for Vietnam Motorbike
                Section {
                    Toggle("Tránh đường cao tốc (cấm xe máy)", isOn: $viewModel.settings.avoidHighways)
                    Toggle("Tránh trạm thu phí", isOn: $viewModel.settings.avoidTolls)
                    Toggle("Tránh phà", isOn: $viewModel.settings.avoidFerries)
                } header: {
                    Text("Tránh đường (Xe máy VN)")
                }

                // 3. Band 11 Pro Display & Vibration
                Section {
                    Picker("Kiểu ký tự mũi tên", selection: $viewModel.settings.symbolStyle) {
                        ForEach(SymbolStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }

                    Toggle("Mốc tự co giãn theo tốc độ (~18s / ~5s)", isOn: $viewModel.settings.speedAdaptiveMilestones)

                    if !viewModel.settings.speedAdaptiveMilestones {
                        Stepper(
                            "Mốc chuẩn bị: \(Int(viewModel.settings.fixedPrepareMeters))m",
                            value: $viewModel.settings.fixedPrepareMeters,
                            in: 120...450,
                            step: 25
                        )
                        Stepper(
                            "Mốc sát cua: \(Int(viewModel.settings.fixedImminentMeters))m",
                            value: $viewModel.settings.fixedImminentMeters,
                            in: 30...120,
                            step: 10
                        )
                    }

                    Toggle("1 thẻ duy nhất trên Band (tự xóa thẻ cũ)", isOn: $viewModel.settings.singleCardOnBand)
                    Toggle("Báo xác nhận ngay sau khi vừa quẹo", isOn: $viewModel.settings.postTurnConfirmEnabled)
                    Toggle("Theo dõi chủ động (500m → 250m → 120m → 50m)", isOn: $viewModel.settings.activeTrackingCountdown)

                    if viewModel.settings.activeTrackingCountdown {
                        Text("Chỉ cập nhật khi xe đang chạy (đứng đèn đỏ im lặng 100%). Thẻ cũ tự thu hồi qua ANCS để vuốt lên trên Band luôn chỉ thấy đúng 1 thẻ mới nhất.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Toggle("Nhắc giữ nhịp mỗi 1 km đường thẳng", isOn: $viewModel.settings.straightHeartbeatEnabled)
                    }

                    Toggle("Rung 2 nhịp sát cua Trái / Quay đầu", isOn: $viewModel.settings.doublePulseLeftUTurn)
                    Toggle("Nút hỏi đường trên Band (⏭ / ⏮ / ⏯)", isOn: $viewModel.settings.bandRemoteControlEnabled)

                    if viewModel.settings.bandRemoteControlEnabled {
                        Text("Khi BẬT: bấm ⏭ trên widget Nhạc của Band để bắn lại thẻ ANCS ngay, ⏮ để tính lại đường, ⏯ bật/tắt giọng nói. Lưu ý: sẽ tạm dừng Spotify/YouTube trong lúc dẫn đường.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Rung & Hiển thị trên Band 11 Pro")
                }

                // 4. Pro Band Testing & Telemetry Lab
                Section {
                    Button {
                        D3Haptics.medium()
                        viewModel.startRandomTest(mode: .aroundMe, lockScreenCountdown: false)
                    } label: {
                        Label("Random đường thật quanh bạn (4x • phanh cua)", systemImage: "die.face.5.fill")
                            .fontWeight(.semibold)
                            .foregroundStyle(p.signal)
                    }

                    Button {
                        D3Haptics.medium()
                        viewModel.startRandomTest(mode: .aroundMe, lockScreenCountdown: true)
                    } label: {
                        Label("Random quanh bạn • Đếm 4s khóa máy", systemImage: "lock.fill")
                            .foregroundStyle(p.signal)
                    }

                    Button {
                        D3Haptics.medium()
                        viewModel.startRandomTest(mode: .hcmcComplex, lockScreenCountdown: false)
                    } label: {
                        Label("Random giao lộ & vòng xuyến TP.HCM", systemImage: "building.2.fill")
                    }

                    Button {
                        D3Haptics.medium()
                        viewModel.startRandomTest(mode: .offlineStress, lockScreenCountdown: false)
                    } label: {
                        Label("Tuyến Stress-Test 5 thế khó (Offline)", systemImage: "bolt.shield.fill")
                    }

                    Button {
                        D3Haptics.medium()
                        viewModel.triggerSingleCardSequenceTest()
                    } label: {
                        Label("Test chuỗi 3 nhịp 1 thẻ duy nhất (3s→6s→9s)", systemImage: "bolt.horizontal.circle.fill")
                    }

                    Button {
                        D3Haptics.light()
                        viewModel.triggerTestBuzz(doublePulseSample: false)
                    } label: {
                        Label("Test rung 1 nhịp Quẹo phải (sau 3s)", systemImage: "applewatch.radiowaves.left.and.right")
                    }

                    Button {
                        D3Haptics.light()
                        viewModel.triggerTestBuzz(doublePulseSample: true)
                    } label: {
                        Label("Test rung 2 nhịp Quẹo trái (sau 3s)", systemImage: "waveform.path")
                    }

                    Button {
                        D3Haptics.light()
                        viewModel.triggerFontTest()
                    } label: {
                        Label("Test bộ ký tự trên Band (sau 3s)", systemImage: "textformat")
                    }

                    Button {
                        D3Haptics.light()
                        showBandHistorySheet = true
                    } label: {
                        HStack {
                            Label("Lịch sử thẻ Band (đo khoảng cách giây)", systemImage: "list.bullet.rectangle.portrait")
                            Spacer()
                            Text("\(viewModel.bandAlertHistory.count) thẻ")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    Button {
                        D3Haptics.light()
                        showTelemetrySheet = true
                    } label: {
                        HStack {
                            Label("Nhật ký Viterbi GPS (debug)", systemImage: "doc.text.magnifyingglass")
                            Spacer()
                            Text("\(viewModel.telemetryLog.count) dòng")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Phòng Test trên cổ tay")
                } footer: {
                    Text("Mọi tuyến Random & Stress-Test đều dùng Apple MapKit miễn phí (0 tốn quota Google). Chọn bản \"Đếm 4s khóa máy\" để kịp khóa iPhone bỏ túi trước thẻ đầu tiên.")
                }

                // 5. Voice & App Experience
                Section {
                    Picker("Giọng nói tiếng Việt", selection: $viewModel.settings.voiceMode) {
                        ForEach(VoiceMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    Toggle("Giữ sáng màn hình iPhone khi dẫn đường", isOn: $viewModel.settings.keepPhoneScreenAwake)
                    Toggle("Chạm Địa điểm đã lưu là chạy ngay", isOn: $viewModel.settings.instantStartForSavedPlaces)

                    Picker("Giao diện iPhone", selection: $viewModel.settings.appearance) {
                        ForEach(AppAppearance.allCases) { app in
                            Text(app.displayName).tag(app)
                        }
                    }

                    Picker("Chế độ bản đồ 3D", selection: $viewModel.settings.mapStyle) {
                        ForEach(MapDisplayStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }

                    Toggle("Hiển thị kẹt xe trực tiếp (Live Traffic)", isOn: $viewModel.settings.showLiveTraffic)
                } header: {
                    Text("Giọng nói & Trải nghiệm")
                }

                // 6. Critical iOS ANCS Checklist
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("1. Cài đặt iPhone → Thông báo → BandNav → Bật Màn hình khóa & Trung tâm thông báo, Hiển thị bản xem trước = LUÔN LUÔN (Always).")
                        Text("2. Cài đặt iPhone → Bluetooth → (i) Band 11 Pro → Bật Chia sẻ thông báo hệ thống.")
                        Text("3. Huawei Health → Thiết bị → Band 11 Pro → Thông báo → Bật BandNav.")
                        Text("4. Nếu dùng Chế độ Tập trung khi lái xe (Driving Focus), thêm BandNav vào danh sách được phép.")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } header: {
                    Text("Checklist bắt buộc để Band 11 Pro luôn rung")
                } footer: {
                    Text("BandNav v1.4.0 • Flagship 3D Map, Auto-Zoom & Pro Test Lab")
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 8)
                }
            }
            .tint(p.signal)
            .navigationTitle("Cài đặt")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                Task { await viewModel.notifier.refreshAuthorizationStatus() }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Xong") { dismiss() }
                        .fontWeight(.bold)
                }
            }
            .sheet(isPresented: $showTelemetrySheet) {
                telemetryLogSheet(palette: p)
                    .preferredColorScheme(viewModel.preferredColorScheme)
            }
            .sheet(isPresented: $showBandHistorySheet) {
                BandAlertTimelineSheet(viewModel: viewModel)
                    .preferredColorScheme(viewModel.preferredColorScheme)
            }
            .overlay(alignment: .bottom) {
                if let toast = viewModel.toastMessage {
                    Text(toast)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(p.inkText)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(p.inkFill))
                        .shadow(color: p.shadowColor, radius: 12, y: 4)
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(D3Spring.soft, value: viewModel.toastMessage)
        }
    }

    private func diagnosticRow(title: String, ok: Bool, hint: String, palette p: D3Palette) -> some View {
        HStack(spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? p.emerald : p.amber)
            Text(title)
                .font(.subheadline)
            Spacer()
            Text(hint)
                .font(.caption.weight(.bold))
                .foregroundStyle(ok ? p.emerald : p.amber)
        }
    }

    private func telemetryLogSheet(palette p: D3Palette) -> some View {
        NavigationStack {
            Group {
                if viewModel.telemetryLog.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.largeTitle)
                            .foregroundStyle(p.textMuted)
                        Text("Chưa có dữ liệu hành trình")
                            .font(.headline)
                        Text("Chạy thử 3D hoặc dẫn đường ngoài đường rồi quay lại đây để xem & copy log Viterbi.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 30)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(viewModel.telemetryLog.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundStyle(p.textPrimary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(14)
                    }
                }
            }
            .background(p.bgCanvas.ignoresSafeArea())
            .navigationTitle("Nhật ký Viterbi (60 dòng)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Xóa", role: .destructive) {
                        viewModel.clearTelemetryLog()
                    }
                    .disabled(viewModel.telemetryLog.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        Button("Copy") {
                            D3Haptics.success()
                            viewModel.copyTelemetryLogToClipboard()
                        }
                        .fontWeight(.bold)
                        .disabled(viewModel.telemetryLog.isEmpty)

                        Button("Đóng") {
                            showTelemetrySheet = false
                        }
                    }
                }
            }
        }
    }
}
