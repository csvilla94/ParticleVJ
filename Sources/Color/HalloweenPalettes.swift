/// Basic Halloween palettes, built from the colors in docs/ARCHITECTURE.md §7. Order is
/// the `color.palette` parameter's value, so append new palettes rather than reordering.
enum HalloweenPalettes {
    /// Label of `color.palette` value 0: no palette, the clip's own colors.
    static let clipColorsLabel = "Clip colors"

    static let pumpkinOrange = "#FF7518"
    static let deepPurple = "#3B0A57"
    static let toxicGreen = "#39FF14"
    static let bloodRed = "#8A0303"
    static let black = "#000000"
    static let ghostlyWhite = "#E8F1F2"

    static let all: [Palette] = [
        Palette("Jack-o'-Lantern", [(0, black), (0.35, bloodRed), (0.7, pumpkinOrange), (1, ghostlyWhite)]),
        Palette("Witching Hour", [(0, black), (0.45, deepPurple), (1, pumpkinOrange)]),
        Palette("Toxic", [(0, black), (0.35, deepPurple), (0.75, toxicGreen), (1, ghostlyWhite)]),
        Palette("Blood Moon", [(0, black), (0.55, bloodRed), (1, pumpkinOrange)]),
        Palette("Ghost", [(0, black), (0.5, deepPurple), (1, ghostlyWhite)]),
        // Reference 4 (owner, 2026-10-30): near-black, cold neutral grey, pale highlights.
        Palette("Ashen", [(0, black), (0.35, "#15181B"), (0.7, "#5E666D"), (1, ghostlyWhite)]),
    ]
}
