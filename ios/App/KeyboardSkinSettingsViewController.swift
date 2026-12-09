import UIKit

final class KeyboardSkinSettingsViewController: UITableViewController {
    private let load: () -> KeyboardPreferences
    private let save: (KeyboardPreferences) throws -> Void
    init(load: @escaping () -> KeyboardPreferences, save: @escaping (KeyboardPreferences) throws -> Void) {
        self.load = load; self.save = save
        super.init(style: .insetGrouped)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidLoad() {
        super.viewDidLoad(); title = "Keyboard Skin"
        tableView.accessibilityIdentifier = "keyboard-skins"
        tableView.rowHeight = 76
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { KeyboardSkin.catalog.count }
    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let skin = KeyboardSkin.catalog[path.row]
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        var content = cell.defaultContentConfiguration(); content.text = skin.name
        content.image = preview(skin); content.imageProperties.maximumSize = CGSize(width: 104, height: 48)
        cell.contentConfiguration = content
        let selected = skin.id == KeyboardSkin.find(load().skinID).id
        cell.accessoryType = selected ? .checkmark : .none
        cell.accessibilityIdentifier = "keyboard-skin.\(skin.id)"
        if selected { cell.accessibilityTraits.insert(.selected) }
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        var preferences = load(); preferences.skinID = KeyboardSkin.catalog[path.row].id
        do { try save(preferences); tableView.reloadData() }
        catch {
            let alert = UIAlertController(title: "Couldn’t save skin", message: "Please try again.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default)); present(alert, animated: true)
        }
    }
    private func preview(_ skin: KeyboardSkin) -> UIImage {
        let traits = traitCollection
        return UIGraphicsImageRenderer(size: CGSize(width: 104, height: 48)).image { context in
            let previous = KeyboardSkinPaint.selected
            KeyboardSkinPaint.selected = skin
            defer { KeyboardSkinPaint.selected = previous }
            KeyboardSkinPaint.background.resolvedColor(with: traits).setFill()
            UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 104, height: 48), cornerRadius: 8).fill()
            for (index, letter) in ["A", "B", "↵"].enumerated() {
                let action = index == 2
                let rect = CGRect(x: 5 + index * 33, y: 6, width: 28, height: 36)
                let path = UIBezierPath(roundedRect: rect, cornerRadius: min(CGFloat(action ? (skin.surface(traits)?.pillRadius ?? skin.surface(traits)?.radius ?? 6) : skin.surface(traits)?.radius ?? 6), rect.width / 2))
                skin.color(action ? \.action : \.key, traits: traits, fallback: action ? .label : .systemBackground).setFill(); path.fill()
                let gloss = KeyboardSkinGloss()
                gloss.configure(skin: skin, traits: traits, role: action ? \.action : \.key,
                    bounds: CGRect(origin: .zero, size: rect.size), radius: min(CGFloat(action ? (skin.surface(traits)?.pillRadius ?? skin.surface(traits)?.radius ?? 6) : skin.surface(traits)?.radius ?? 6), rect.width / 2))
                context.cgContext.saveGState(); context.cgContext.translateBy(x: rect.minX, y: rect.minY)
                if !gloss.isHidden { context.cgContext.translateBy(x: gloss.frame.minX, y: gloss.frame.minY); gloss.render(in: context.cgContext) }
                context.cgContext.restoreGState()
                if skin.palette(traits)?.finish == nil, skin.palette(traits) != nil, let surface = skin.surface, surface.borderWidth > 0 {
                    skin.color(\.border, traits: traits, fallback: .clear).setStroke()
                    path.lineWidth = CGFloat(surface.borderWidth); path.stroke()
                }
                let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 16), .foregroundColor: skin.color(action ? \.actionText : \.text, traits: traits, fallback: action ? .systemBackground : .label)]
                let text = letter as NSString; let size = text.size(withAttributes: attributes)
                text.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: attributes)
            }
        }
    }
}
