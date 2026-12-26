import AllieKit
import SwiftUI

struct VelaDroppySettingsView: View {
    var body: some View {
        VelaSettingsPane()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: DroppyRadius.xxl, style: .continuous))
    }
}
