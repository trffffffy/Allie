import SwiftUI

/// Short explanatory copy used in Vela's settings section headers.
@MainActor
func settingsSectionNote(_ value: LocalizedStringKey) -> some View {
    Text(value)
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .textCase(nil)
}

/// Aligns actions at the trailing edge beneath a settings card.
@MainActor
func settingsFooterButtonBar<Content: View>(
    @ViewBuilder content: () -> Content
) -> some View {
    HStack {
        Spacer(minLength: 0)
        content()
    }
    .padding(.top, 10)
    .padding(.trailing, -10)
}

/// Two-closure variant used by pages that place informative copy on the leading
/// side and action buttons on the trailing side.
@MainActor
func settingsFooterButtonBar<Content: View, Buttons: View>(
    @ViewBuilder content: () -> Content,
    @ViewBuilder buttons: () -> Buttons
) -> some View {
    HStack(alignment: .center, spacing: 12) {
        content()
        Spacer(minLength: 0)
        buttons()
    }
    .padding(.top, 10)
    .padding(.trailing, -10)
}
