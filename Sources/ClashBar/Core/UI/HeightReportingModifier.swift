import SwiftUI

struct HeightReportingModifier: ViewModifier {
    let onChange: (CGFloat) -> Void

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: self.onChange)
    }
}

extension View {
    func reportHeight(_ onChange: @escaping (CGFloat) -> Void) -> some View {
        modifier(HeightReportingModifier(onChange: onChange))
    }
}
