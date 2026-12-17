import SwiftUI

struct SavedPlacesSheet: View {
    @ObservedObject var viewModel: NavigationViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var name: String = ""
    @State private var selectedIcon: String = "house.fill"
    @State private var addressOrLink: String = ""
    @State private var useCurrentLocation: Bool = false
    @State private var isSaving: Bool = false
    @State private var localError: String?

    private let presets: [(label: String, icon: String)] = [
        ("Nhà", "house.fill"),
        ("Công ty", "briefcase.fill"),
        ("Quán quen", "fork.knife"),
        ("Khác", "mappin.circle.fill")
    ]

    var body: some View {
        let p = D3Palette(scheme: colorScheme)

        NavigationStack {
            Form {
                Section("Tên & Biểu tượng") {
                    HStack(spacing: 8) {
                        ForEach(presets, id: \.icon) { preset in
                            let isSelected = selectedIcon == preset.icon
                            Button {
                                D3Haptics.light()
                                selectedIcon = preset.icon
                                if name.isEmpty && preset.label != "Khác" {
                                    name = preset.label
                                }
                            } label: {
                                VStack(spacing: 5) {
                                    Image(systemName: preset.icon)
                                        .font(.system(size: 18, weight: .bold))
                                    Text(preset.label)
                                        .font(.system(size: 11, weight: .bold))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous)
                                        .fill(isSelected ? p.signalSubtle : p.bgTray)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: D3Radius.row, style: .continuous)
                                        .strokeBorder(isSelected ? p.signal : p.borderSubtle, lineWidth: isSelected ? 1.5 : 1)
                                )
                                .foregroundStyle(isSelected ? p.signal : p.textPrimary)
                            }
                            .buttonStyle(D3TactileButtonStyle())
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))

                    TextField("Tên gọi ngắn (VD: Nhà, Công ty, Phòng gym)", text: $name)
                }

                Section("Vị trí") {
                    Toggle("Dùng vị trí GPS hiện tại", isOn: $useCurrentLocation)

                    if !useCurrentLocation {
                        TextField("Dán link Google Maps hoặc nhập địa chỉ…", text: $addressOrLink, axis: .vertical)
                            .lineLimit(1...4)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        PasteButton(payloadType: String.self) { strings in
                            let combined = strings
                                .map { GoogleMapsLinkParser.sanitizePastedText($0) }
                                .filter { !$0.isEmpty }
                                .joined(separator: "\n")
                            if !combined.isEmpty {
                                D3Haptics.light()
                                addressOrLink = combined
                                if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    switch GoogleMapsLinkParser.parse(input: combined) {
                                    case .coordinate(_, let label), .needsRedirect(_, let label):
                                        if let label, !label.isEmpty { name = label }
                                    case .searchQuery:
                                        break
                                    }
                                }
                            }
                        }
                        .buttonStyle(.bordered)
                        .tint(p.signal)
                    }
                }

                if let localError {
                    Section {
                        Text(localError)
                            .font(.footnote)
                            .foregroundStyle(p.rose)
                    }
                }
            }
            .tint(p.signal)
            .navigationTitle("Lưu địa điểm quen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Hủy") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Lưu") { save() }
                            .fontWeight(.bold)
                            .disabled(
                                name.trimmingCharacters(in: .whitespaces).isEmpty ||
                                (!useCurrentLocation && addressOrLink.trimmingCharacters(in: .whitespaces).isEmpty)
                            )
                    }
                }
            }
        }
    }

    private func save() {
        D3Haptics.medium()
        isSaving = true
        localError = nil
        Task {
            do {
                try await viewModel.addSavedPlace(
                    name: name,
                    iconName: selectedIcon,
                    input: addressOrLink,
                    useCurrentLocation: useCurrentLocation
                )
                D3Haptics.success()
                dismiss()
            } catch {
                localError = error.localizedDescription
            }
            isSaving = false
        }
    }
}
