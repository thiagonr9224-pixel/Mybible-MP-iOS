import SwiftUI

/// Botão principal com cores fixas e contorno claro: legível sobre qualquer tema.
struct ProminentActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(.sRGB, red: 0.12, green: 0.31, blue: 0.55, opacity: 1),
                        in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.7), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
