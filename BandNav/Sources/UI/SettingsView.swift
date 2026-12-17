import SwiftUI

struct SettingsView: View {
    @ObservedObject var viewModel: NavigationViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let p = D3Palette(scheme: colorScheme)

        NavigationStack {
            Form {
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

                // 4. Quick Band Tests
                Section {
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
                } header: {
                    Text("Kiểm tra ngay trên cổ tay")
                } footer: {
                    Text("Bấm nút test xong hãy khóa màn hình iPhone ngay trong 3 giây để iOS đẩy thông báo ANCS sang Band 11 Pro.")
                }

                // 5. Voice & App Experience
                Section {
                    Picker("Giọng nói tiếng Việt", selection: $viewModel.settings.voiceMode) {
                        ForEach(VoiceMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    HStack {
                        Text("Trạng thái tai nghe")
                        Spacer()
                        Text(viewModel.voiceCoach.isHeadphoneConnected ? "Đã kết nối" : "Chưa nối tai nghe")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(viewModel.voiceCoach.isHeadphoneConnected ? p.emerald : .secondary)
                    }

                    Toggle("Giữ sáng màn hình iPhone khi dẫn đường", isOn: $viewModel.settings.keepPhoneScreenAwake)
                    Toggle("Chạm Địa điểm đã lưu là chạy ngay", isOn: $viewModel.settings.instantStartForSavedPlaces)

                    Picker("Giao diện iPhone", selection: $viewModel.settings.appearance) {
                        ForEach(AppAppearance.allCases) { app in
                            Text(app.displayName).tag(app)
                        }
                    }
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
                    Text("BandNav v1.2.0 • Viterbi 3D Cockpit cho Huawei Band 11 Pro")
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 8)
                }
            }
            .tint(p.signal)
            .navigationTitle("Cài đặt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Xong") { dismiss() }
                        .fontWeight(.bold)
                }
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
}
