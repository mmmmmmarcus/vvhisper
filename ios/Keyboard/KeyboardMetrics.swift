import UIKit
#if KEYBOARD_TESTING
@testable import vvhisper
#endif

/// iOS 27 Figma references: 12890:27040 / 31610 / 31654 / 30558, and 12740:24279.
/// Keep device-specific safe areas system-owned rather than drawing a phone frame.
struct KeyboardMetrics {
    enum Arrangement { case phone, outerPortrait, innerPortrait, outerLandscape, innerLandscape, tablet }
    let arrangement: Arrangement
    let mini: Bool
    enum TabletGrid { case standard, extended, largeFourRow }
    let tabletGrid: TabletGrid
    var hasNumberRow: Bool { tabletGrid == .extended }
    let tabletLandscape: Bool
    var rowCount: CGFloat { mini ? 1 : hasNumberRow ? 5 : 4 }
    var numberRowReduction: CGFloat { hasNumberRow ? (tabletLandscape ? 20 : 15.5) : 0 }
    var tablet: Bool { arrangement == .tablet }
    /// Language and emoji sit inside the bottom key row. Regular iPhones use
    /// the same single bottom row as Duo (2026-11-26); no extra accessory row.
    var inlineAccessories: Bool { arrangement == .phone || arrangement == .outerPortrait || arrangement == .innerPortrait || arrangement == .outerLandscape }
    var split: Bool { arrangement == .innerLandscape }
    private(set) var inset: CGFloat
    let keyHeight: CGFloat
    let rowGap: CGFloat
    let keyGap: CGFloat
    let middleInset: CGFloat
    let sideGap: CGFloat
    let shiftWidth: CGFloat
    let returnWidth: CGFloat
    let cornerRadius: CGFloat
    let fontSize: CGFloat
    // iPadOS supplies its own toolbar and bottom inset around the extension.
    var candidateHeight: CGFloat { mini ? 0 : tablet ? 45 : split ? 43.333 : arrangement == .outerLandscape ? 43 : 47 }
    var topInset: CGFloat { mini ? inset : 0 }
    var bottomInset: CGFloat { mini ? inset : hasNumberRow ? 4 : tablet ? 8 : arrangement == .outerLandscape ? 4 : split ? 3.667 : arrangement == .innerPortrait ? 3.333 : arrangement == .outerPortrait ? 6.667 : 0 }
    var contentHeight: CGFloat { topInset + candidateHeight + rowCount * keyHeight - numberRowReduction + (rowCount - 1) * rowGap + bottomInset }
    var miniFunctionWidth: CGFloat { max(44, min(60, shiftWidth)) }
    /// One letter key in the phone's ten-key top row.
    let letterWidth: CGFloat
    var switcherWidth: CGFloat { arrangement == .phone ? letterWidth : split ? 46.667 : arrangement == .outerLandscape ? 45.333 : arrangement == .innerPortrait ? 50.667 : arrangement == .outerPortrait ? 39.667 : 42 }
    var languageWidth: CGFloat { arrangement == .phone ? 1.25 * letterWidth : switcherWidth }
    // Keep historical layout budgets; all character ink uses the midpoint of the
    // previous alphabet (2/3) and symbol (1) sizes.
    var characterFont: UIFont { letterFont.withSize(fontSize * 5 / 6) }
    var letterFont: UIFont { UIFont(name: "SFCompact-Regular", size: fontSize) ?? .systemFont(ofSize: fontSize) }

    init(width: CGFloat, landscape: Bool = false, mini: Bool = false, tablet: Bool = false) {
        self.mini = mini
        // Full-width 13-inch iPads have a shorter, dedicated number row.
        // Use the hosted width so a narrow window can return to the compact grid.
        // The 1408pt iPadOS 27.3 capture uses the large four-row variant.
        let largeFourRow = tablet && landscape && !mini && abs(width - 1408) < 0.5
        let extended = tablet && !mini && width >= (landscape ? 1300 : 1000)
        tabletGrid = largeFourRow ? .largeFourRow : extended ? .extended : .standard
        tabletLandscape = tablet && landscape
        var phoneLetter: CGFloat = 0
        if tablet && width >= 600 {
            arrangement = .tablet
            if extended && !largeFourRow {
                inset = landscape ? 5 : 3.5
                keyGap = inset * 2
                keyHeight = landscape ? 79 : 61
                rowGap = landscape ? 9 : 7
            } else {
                inset = mini ? 8 : landscape ? 15 : 9
                keyHeight = mini ? (landscape ? 54 : 50) : largeFourRow ? 88 : landscape ? 74 : 55.5
                rowGap = landscape ? 12 : 9
                keyGap = mini ? 7 : width < 744 ? 6 : landscape ? 14 : 10
            }
            middleInset = 20; sideGap = 12; shiftWidth = 76; returnWidth = 100
            cornerRadius = mini ? 8 : 11
            fontSize = mini ? 24 : landscape ? 30 : 24
        } else if width >= 750 && landscape || width >= 800 {
            arrangement = .innerLandscape
            inset = 10.333; keyHeight = 42.333; rowGap = 13; keyGap = 10.333
            middleInset = 39.67; sideGap = 26; shiftWidth = 92.667
            returnWidth = 112; cornerRadius = 12; fontSize = 30
        } else if landscape {
            arrangement = .outerLandscape
            inset = 5; keyHeight = 33.333; rowGap = 9; keyGap = 7.333
            middleInset = 26; sideGap = 17.67; shiftWidth = 60.333
            returnWidth = 104; cornerRadius = 10; fontSize = 25
        } else if width >= 600 {
            arrangement = .innerPortrait
            inset = 11.667; keyHeight = 49.667; rowGap = 14; keyGap = 9
            middleInset = 32.333; sideGap = 22; shiftWidth = 74.333
            returnWidth = 120; cornerRadius = 12; fontSize = 31
        } else if width >= 450 {
            arrangement = .outerPortrait
            // Measured against both native keyboards on iPhone Duo, 2026-11-16.
            inset = 0; keyHeight = 44.667; rowGap = 11.667; keyGap = 6.667
            middleInset = 22.667; sideGap = 14.667; shiftWidth = 54
            returnWidth = 96; cornerRadius = 10; fontSize = 28
        } else {
            arrangement = .phone
            inset = 6.67; keyHeight = 43; rowGap = 11; keyGap = 6
            middleInset = 20; sideGap = 13.333; shiftWidth = 45
            // Bottom row (designer spec 2026-11-26): circular 123, Language 1.25,
            // Emoji 1, Return 2.5 letter keys; Space takes the rest.
            let letter = max(20, (width - 2 * 6.67 - 9 * 6) / 10); phoneLetter = letter
            returnWidth = 2.5 * letter
            cornerRadius = 8.5; fontSize = 25
        }
        letterWidth = phoneLetter
        // Mini has no candidate strip to provide breathing room. Match its top
        // and sides, including the full-layout Duo variant with no side inset.
        if mini { inset = max(8, inset) }
    }

    /// Fit only the granted frame; never feed this result into height negotiation.
    /// Inner portrait preserves its historical gap while the original font fits.
    /// Full outer portrait balances its gaps against the original legend height.
    struct VerticalLayout {
        let candidateHeight: CGFloat
        let topInset: CGFloat
        let bottomInset: CGFloat
        let keyHeight: CGFloat
        let rowGap: CGFloat
        let firstRowHeight: CGFloat
        var rowsHeight: CGFloat { firstRowHeight + (rowCount - 1) * keyHeight + max(0, rowCount - 1) * rowGap }
        private let rowCount: CGFloat
        /// Below this boundary the approved 9pt gap + original-font policy is
        /// impossible. Retain the pre-existing fitter, NOT a new smaller-gap fix.
        let isBelowInnerPortraitSpacingMinimum: Bool

        init(metrics: KeyboardMetrics, availableHeight: CGFloat, displayScale: CGFloat = 1) {
            rowCount = metrics.rowCount
            candidateHeight = metrics.candidateHeight
            let height = max(0, min(metrics.contentHeight, availableHeight))
            let innerPortrait = metrics.arrangement == .innerPortrait && !metrics.mini
            let scale = max(1, displayScale)
            // KeyControl's original font and vertical legend offset need
            // lineHeight + 4. Round UP so even the shortest pixel-rounded row fits.
            let minimumKeyHeight = ceil((metrics.letterFont.lineHeight + 4) * scale) / scale
            let minimumHeight = candidateHeight + 4 * minimumKeyHeight + 3 * 9
            isBelowInnerPortraitSpacingMinimum = innerPortrait && height < minimumHeight
            if innerPortrait && !isBelowInnerPortraitSpacingMinimum {
                topInset = metrics.topInset
                bottomInset = max(0, metrics.bottomInset - (metrics.contentHeight - height))
                let rowsBudget = height - candidateHeight - topInset - bottomInset
                // Prefer 14pt, then reduce only as far as 9pt to keep the font.
                // Quantizing the gap down preserves enough space for every row.
                rowGap = min(metrics.rowGap, floor((rowsBudget - 4 * minimumKeyHeight) / 3 * scale) / scale)
                keyHeight = (rowsBudget - 3 * rowGap) / 4
                firstRowHeight = keyHeight
                return
            }
            var deficit = max(0, metrics.contentHeight - height)
            let bottomReduction = min(metrics.bottomInset, deficit)
            bottomInset = metrics.bottomInset - bottomReduction; deficit -= bottomReduction
            let topReduction = min(metrics.topInset, deficit)
            topInset = metrics.topInset - topReduction; deficit -= topReduction
            let gaps = max(0, rowCount - 1)
            var minimumGap: CGFloat = 2
            if metrics.arrangement == .outerPortrait && !metrics.mini {
                // Keep up to 8pt between rows while each pixel-rounded cap still
                // fits its original legend. Below that budget, give space back
                // to the caps before shrinking them; never spend more than exists.
                let budget = max(0, height - candidateHeight - topInset - bottomInset)
                let gapWithFullLegend = (budget - rowCount * minimumKeyHeight) / gaps
                minimumGap = min(budget / gaps, max(2, min(8, gapWithFullLegend)))
            }
            let gapReduction = gaps > 0 ? min(max(0, metrics.rowGap - minimumGap), deficit / gaps) : 0
            rowGap = metrics.rowGap - gapReduction; deficit -= gapReduction * gaps
            let normalRows = rowCount - metrics.numberRowReduction / metrics.keyHeight
            keyHeight = max(0, metrics.keyHeight - deficit / normalRows)
            firstRowHeight = keyHeight * (1 - metrics.numberRowReduction / metrics.keyHeight)
        }
    }

    @MainActor static let actionKeyFill = UIColor { $0.userInterfaceStyle == .dark ? .white : .black }
    @MainActor static let actionKeyInk = UIColor { $0.userInterfaceStyle == .dark ? .black : .white }

    @MainActor static let keyFill = UIColor { traits in
        let dark = traits.userInterfaceStyle == .dark
        if traits.accessibilityContrast == .high || UIAccessibility.isReduceTransparencyEnabled {
            return UIColor(white: dark ? 0.27 : 1, alpha: 1)
        }
        // Near-white caps in light mode, with a little of the system's tinted
        // backdrop still visible. Keep the darker glass treatment in dark mode.
        return UIColor(white: 1, alpha: dark ? 0.18 : 0.96)
    }
}
