import UIKit

@MainActor
enum DemoContent {
    struct Palette {
        let title: String
        let symbol: String
        let color: UIColor
    }

    private static let palettes: [Palette] = [
        .init(title: "Alpine", symbol: "mountain.2.fill", color: UIColor(red: 0.26, green: 0.39, blue: 0.66, alpha: 1)),
        .init(title: "High Desert", symbol: "sun.max.fill", color: UIColor(red: 0.66, green: 0.32, blue: 0.20, alpha: 1)),
        .init(title: "Shoreline", symbol: "water.waves", color: UIColor(red: 0.16, green: 0.47, blue: 0.56, alpha: 1)),
        .init(title: "Pine Forest", symbol: "tree.fill", color: UIColor(red: 0.23, green: 0.47, blue: 0.34, alpha: 1)),
        .init(title: "Night Sky", symbol: "moon.stars.fill", color: UIColor(red: 0.36, green: 0.29, blue: 0.56, alpha: 1))
    ]

    static func palette(at index: Int) -> Palette {
        palettes[index % palettes.count]
    }
}

final class CollectionDemoController: UIViewController, UICollectionViewDataSource {
    enum Mode {
        case collection, feed
    }

    private let mode: Mode

    init(mode: Mode) {
        self.mode = mode
        super.init(nibName: nil, bundle: nil)
        title = mode == .collection ? "UIKit Collection" : "Vertical Paging Feed"
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let isFeed = mode == .feed
        let layout = UICollectionViewCompositionalLayout { _, environment in
            let columns = isFeed ? 1 : (environment.container.effectiveContentSize.width >= 600 ? 3 : 2)
            let height: NSCollectionLayoutDimension = isFeed ? .fractionalHeight(1) : .absolute(144)
            let item = NSCollectionLayoutItem(layoutSize: .init(
                widthDimension: .fractionalWidth(1 / CGFloat(columns)), heightDimension: .fractionalHeight(1)
            ))
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: height),
                repeatingSubitem: item, count: columns
            )
            if !isFeed { group.interItemSpacing = .fixed(12) }
            let section = NSCollectionLayoutSection(group: group)
            if !isFeed {
                section.contentInsets = .init(top: 12, leading: 16, bottom: 12, trailing: 16)
                section.interGroupSpacing = 12
            }
            return section
        }
        let collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collection.contentInsetAdjustmentBehavior = .never
        collection.isPagingEnabled = isFeed
        collection.showsVerticalScrollIndicator = !isFeed
        collection.accessibilityIdentifier = isFeed ? "FeedContent" : "CollectionContent"
        collection.register(DemoCell.self, forCellWithReuseIdentifier: DemoCell.reuseIdentifier)
        collection.dataSource = self
        collection.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collection)
        NSLayoutConstraint.activate([
            collection.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            collection.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            collection.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collection.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        mode == .collection ? 400 : 60
    }

    func collectionView(
        _ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: DemoCell.reuseIdentifier, for: indexPath)
        if let cell = cell as? DemoCell {
            cell.configure(index: indexPath.item, isFeed: mode == .feed)
        }
        return cell
    }
}

private final class DemoCell: UICollectionViewCell {
    static let reuseIdentifier = "DemoCell"
    private let artwork = UIImageView()
    private let indexLabel = UILabel()
    private let titleLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.clipsToBounds = true
        artwork.contentMode = .scaleAspectFit
        artwork.tintColor = .white
        indexLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        indexLabel.textColor = UIColor.white.withAlphaComponent(0.85)
        titleLabel.textColor = .white
        titleLabel.adjustsFontSizeToFitWidth = true
        for child in [artwork, indexLabel, titleLabel] { contentView.addSubview(child) }
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { nil }

    func configure(index: Int, isFeed: Bool) {
        let palette = DemoContent.palette(at: index)
        contentView.backgroundColor = palette.color
        contentView.layer.cornerRadius = isFeed ? 0 : 14
        artwork.image = UIImage(systemName: palette.symbol)
        titleLabel.font = .systemFont(ofSize: isFeed ? 36 : 17, weight: .bold)
        titleLabel.text = palette.title
        let indexText = isFeed ? "CLIP \(index + 1)" : "CARD \(index + 1)"
        indexLabel.text = indexText
        accessibilityLabel = "\(indexText), \(palette.title)"
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let isFeed = contentView.layer.cornerRadius == 0
        let inset: CGFloat = isFeed ? 24 : 12
        let width = contentView.bounds.width
        let height = contentView.bounds.height
        let artSize = isFeed ? min(width * 0.48, height * 0.38) : 38
        artwork.frame = CGRect(x: (width - artSize) / 2, y: (height - artSize) * 0.35,
                               width: artSize, height: artSize)
        let titleHeight: CGFloat = isFeed ? 48 : 23
        titleLabel.frame = CGRect(x: inset, y: height - inset - titleHeight,
                                  width: max(0, width - 2 * inset), height: titleHeight)
        indexLabel.frame = CGRect(x: inset, y: titleLabel.frame.minY - 17,
                                  width: titleLabel.frame.width, height: 16)
    }
}

final class ModalDemoController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Modal Test"
        view.backgroundColor = .systemBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .done, target: self, action: #selector(close)
        )
        let link = UIButton(type: .system)
        link.setTitle("Open Collection in Modal", for: .normal)
        link.addTarget(self, action: #selector(openCollection), for: .touchUpInside)
        link.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(link)
        NSLayoutConstraint.activate([
            link.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            link.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    @objc private func close() { dismiss(animated: true) }

    @objc private func openCollection() {
        navigationController?.pushViewController(CollectionDemoController(mode: .collection), animated: true)
    }
}
