import SwiftUI

struct SavedPlacesSheet: View {
    @ObservedObject var viewModel: NavigationViewModel
    @Environment(\.dismiss) private var dismiss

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
        NavigationStack {
            Form {
                Section("Tên & Biểu tượng") {
                    HStack(spacing: 8) {
                        ForEach(presets, id: \.icon) { preset in
                            Button {
                                selectedIcon = preset.icon
                                if name.isEmpty && preset.label != "Khác" {
                                    name = preset.label
                                }
                            } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: preset.icon)
                                        .font(.title3)
                                    Text(preset.label)
                                        .font(.caption2)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(
                                    selectedIcon == preset.icon ? Color.blue.opacity(0.16) : Color(uiColor: .tertiarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 10)
                                )
                                .foregroundStyle(selectedIcon == preset.icon ? .blue : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    TextField("Tên gọi ngắn (VD: Nhà, Công ty, Phòng gym)", text: $name)
                }

                Section("Vị trí") {
                    Toggle("Dùng vị trí GPS hiện tại", isOn: $useCurrentLocation)

                    if !useCurrentLocation {
                        TextField("Dán link Google Maps hoặc nhập địa chỉ…", text: $addressOrLink)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }

                if let localError {
                    Section {
                        Text(localError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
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
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || (!useCurrentLocation && addressOrLink.trimmingCharacters(in: .whitespaces).isEmpty))
                    }
                }
            }
        }
    }

    private func save() {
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
                dismiss()
            } catch {
                localError = error.localizedDescription
            }
            isSaving = false
        }
    }
}
