import OutageKit
import SwiftUI

extension PlaceColor {
    /// The system colors of Reminders. `rose` is a custom pale pink.
    var color: Color {
        switch self {
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .cyan: .cyan
        case .blue: .blue
        case .indigo: .indigo
        case .pink: .pink
        case .purple: .purple
        case .brown: .brown
        case .gray: .gray
        case .rose: Color(red: 0.91, green: 0.70, blue: 0.68)
        }
    }
}

/// The symbols that you can select for a location.
enum PlaceSymbols {
    static let all = [
        "house.fill", "building.2.fill", "building.columns.fill", "briefcase.fill", "graduationcap.fill", "studentdesk",
        "cart.fill", "cup.and.saucer.fill", "fork.knife", "dumbbell.fill", "cross.case.fill", "stethoscope",
        "car.fill", "tram.fill", "airplane", "tent.fill", "tree.fill", "mountain.2.fill",
        "figure.2.and.child.holdinghands", "person.fill", "pawprint.fill", "bed.double.fill", "sofa.fill", "gamecontroller.fill",
        "heart.fill", "star.fill", "flag.fill", "mappin", "bolt.fill", "leaf.fill",
    ]
}

/// The round icon of a location: a white symbol on the location color.
struct PlaceIcon: View {
    let symbol: String
    let color: PlaceColor
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.color.gradient, in: Circle())
            .accessibilityHidden(true)
    }
}

/// The appearance block: the large icon, the name field, the color palette and the symbol grid.
/// The layout follows "New List" in Reminders.
struct PlaceAppearanceEditor: View {
    @Binding var place: Place
    let namePrompt: String
    /// The edit form has its own name field: then the popover shows only the icon, colors and symbols.
    var showsName = true

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 6)

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 14) {
                PlaceIcon(symbol: place.symbol, color: place.color, size: 72)
                    .shadow(color: place.color.color.opacity(0.35), radius: 10, y: 4)
                if showsName {
                    TextField(tr("Назва", "Name"), text: $place.name, prompt: Text(namePrompt))
                        .textFieldStyle(.plain)
                        .font(.title2.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 12)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))

            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(PlaceColor.allCases, id: \.self) { c in
                    Button { place.color = c } label: {
                        Circle()
                            .fill(c.color)
                            .frame(width: 26, height: 26)
                            .padding(3)
                            .overlay {
                                if place.color == c { Circle().strokeBorder(.secondary, lineWidth: 2) }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(c.rawValue)
                    .accessibilityAddTraits(place.color == c ? .isSelected : [])
                }
            }
            .padding(12)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))

            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(PlaceSymbols.all, id: \.self) { symbol in
                    Button { place.symbol = symbol } label: {
                        Image(systemName: symbol)
                            .font(.system(size: 14, weight: .medium))
                            .frame(width: 32, height: 32)
                            .background(.quaternary, in: Circle())
                            .padding(3)
                            .overlay {
                                if place.symbol == symbol { Circle().strokeBorder(.secondary, lineWidth: 2) }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(symbol)
                    .accessibilityAddTraits(place.symbol == symbol ? .isSelected : [])
                }
            }
            .padding(12)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
        }
    }
}
