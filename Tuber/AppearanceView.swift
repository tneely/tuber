import SwiftUI

struct AppearanceView: View {
    @Environment(AppAppearance.self) private var appearance
    @State private var hasFailed = false

    var body: some View {
        TuberList {
            Section {
                ForEach(TuberTheme.allCases) { theme in
                    themeButton(theme)
                }
            } header: {
                Text("Theme")
            } footer: {
                if appearance.canChangeIcon {
                    Text("Your theme also changes the Tuber icon on your Home Screen.")
                }
            }
        }
        .navigationTitle("Appearance")
        .alert("Couldn’t change the app icon", isPresented: $hasFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Try choosing the theme again.")
        }
    }

    private func themeButton(_ theme: TuberTheme) -> some View {
        let isSelected = appearance.theme == theme
        return Button {
            Task {
                do {
                    try await appearance.select(theme)
                } catch {
                    hasFailed = true
                }
            }
        } label: {
            HStack(spacing: 14) {
                TuberCar()
                    .frame(width: 34)
                    .foregroundStyle(TuberStyle.onPrimary)
                    .frame(width: 46, height: 46)
                    .background(theme.primary, in: .rect(cornerRadius: 10))
                Text(theme.title)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(appearance.isChanging)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
