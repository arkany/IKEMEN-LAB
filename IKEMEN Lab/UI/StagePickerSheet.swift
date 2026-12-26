import Cocoa
import Combine

// MARK: - StagePickerSheet

/// Sheet for selecting stages to add to a collection
class StagePickerSheet: NSViewController {
    
    // MARK: - Properties
    
    private var collection: Collection
    private var allStages: [StageInfo] = []
    private var filteredStages: [StageInfo] = []
    private var selectedStageFolders: Set<String> = []
    private var cancellables = Set<AnyCancellable>()
    
    var onDismiss: (() -> Void)?
    
    // UI Components
    private var titleLabel: NSTextField!
    private var searchField: NSSearchField!
    private var collectionView: NSCollectionView!
    private var scrollView: NSScrollView!
    private var selectionCountLabel: NSTextField!
    private var addAllButton: NSButton!
    private var doneButton: NSButton!
    
    // MARK: - Initialization
    
    init(collection: Collection) {
        self.collection = collection
        super.init(nibName: nil, bundle: nil)
        
        // Initialize selected stages from existing collection
        selectedStageFolders = Set(collection.stages)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    // MARK: - View Lifecycle
    
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 500))
        view.wantsLayer = true
        view.layer?.backgroundColor = DesignColors.pickerBackground.cgColor
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        loadStages()
    }
    
    // MARK: - Setup
    
    private func setupUI() {
        // Header
        let headerView = NSView()
        headerView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerView)
        
        titleLabel = NSTextField(labelWithString: "Add Stages to Collection")
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = DesignFonts.header(size: 18)
        titleLabel.textColor = DesignColors.textPrimary
        headerView.addSubview(titleLabel)
        
        doneButton = NSButton(title: "Done", target: self, action: #selector(doneClicked))
        doneButton.translatesAutoresizingMaskIntoConstraints = false
        doneButton.bezelStyle = .rounded
        doneButton.keyEquivalent = "\r"
        headerView.addSubview(doneButton)
        
        // Search field
        searchField = NSSearchField()
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderString = "Search stages..."
        searchField.target = self
        searchField.action = #selector(searchChanged)
        searchField.sendsSearchStringImmediately = true
        view.addSubview(searchField)
        
        // Collection view
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 180, height: 40)
        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 8
        layout.sectionInset = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        
        collectionView = NSCollectionView()
        collectionView.collectionViewLayout = layout
        collectionView.delegate = self
        collectionView.dataSource = self
        collectionView.backgroundColors = [.clear]
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = true
        collectionView.register(StagePickerItem.self, forItemWithIdentifier: StagePickerItem.identifier)
        
        scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = collectionView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.backgroundColor = .clear
        scrollView.drawsBackground = false
        scrollView.wantsLayer = true
        scrollView.layer?.backgroundColor = DesignColors.pickerScrollBackground.cgColor
        scrollView.layer?.cornerRadius = 8
        view.addSubview(scrollView)
        
        // Footer
        let footerView = NSView()
        footerView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(footerView)
        
        selectionCountLabel = NSTextField(labelWithString: "Selected: 0 stages")
        selectionCountLabel.translatesAutoresizingMaskIntoConstraints = false
        selectionCountLabel.font = DesignFonts.body(size: 13)
        selectionCountLabel.textColor = DesignColors.textSecondary
        footerView.addSubview(selectionCountLabel)
        
        addAllButton = NSButton(title: "Add All Visible", target: self, action: #selector(addAllClicked))
        addAllButton.translatesAutoresizingMaskIntoConstraints = false
        addAllButton.bezelStyle = .inline
        addAllButton.isBordered = false
        addAllButton.font = DesignFonts.body(size: 13)
        addAllButton.contentTintColor = DesignColors.badgeStage
        footerView.addSubview(addAllButton)
        
        // Layout
        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            headerView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            headerView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            headerView.heightAnchor.constraint(equalToConstant: 32),
            
            titleLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            
            doneButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            doneButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            
            searchField.topAnchor.constraint(equalTo: headerView.bottomAnchor, constant: 16),
            searchField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            searchField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            searchField.heightAnchor.constraint(equalToConstant: 28),
            
            scrollView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 16),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            scrollView.bottomAnchor.constraint(equalTo: footerView.topAnchor, constant: -16),
            
            footerView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            footerView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            footerView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
            footerView.heightAnchor.constraint(equalToConstant: 32),
            
            selectionCountLabel.leadingAnchor.constraint(equalTo: footerView.leadingAnchor),
            selectionCountLabel.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),
            
            addAllButton.trailingAnchor.constraint(equalTo: footerView.trailingAnchor),
            addAllButton.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),
        ])
    }
    
    private func loadStages() {
        // Use IkemenBridge to get cached stages
        allStages = IkemenBridge.shared.stages.sorted { $0.name.lowercased() < $1.name.lowercased() }
        filteredStages = allStages
        
        // Entries from earlier versions can be a file name or a folder name
        if var current = CollectionStore.shared.collection(withId: collection.id) {
            let updated = current.stages.map { entry in
                allStages.first { $0.matches(collectionEntry: entry) }?.collectionEntry ?? entry
            }
            if updated != current.stages {
                current.stages = updated
                CollectionStore.shared.update(current)
            }
            selectedStageFolders = Set(updated)
        }
        
        collectionView.reloadData()
        updateSelectionCount()
    }
    
    private func updateSelectionCount() {
        selectionCountLabel.stringValue = "Selected: \(selectedStageFolders.count) stages"
    }
    
    // MARK: - Actions
    
    @objc private func searchChanged() {
        let query = searchField.stringValue.lowercased().trimmingCharacters(in: .whitespaces)
        
        if query.isEmpty {
            filteredStages = allStages
        } else {
            filteredStages = allStages.filter { stage in
                stage.name.lowercased().contains(query) ||
                stage.defFile.lastPathComponent.lowercased().contains(query) ||
                stage.author.lowercased().contains(query)
            }
        }
        
        collectionView.reloadData()
    }
    
    @objc private func addAllClicked() {
        for stage in filteredStages {
            let folder = stage.collectionEntry
            selectedStageFolders.insert(folder)
        }
        
        syncToCollection()
        collectionView.reloadData()
        updateSelectionCount()
    }
    
    @objc private func doneClicked() {
        syncToCollection()
        onDismiss?()
        // Dismiss the sheet window properly
        if let sheetWindow = view.window, let parentWindow = sheetWindow.sheetParent {
            parentWindow.endSheet(sheetWindow)
        } else {
            dismiss(nil)
        }
    }
    
    private func syncToCollection() {
        // Get current collection
        guard var updatedCollection = CollectionStore.shared.collection(withId: collection.id) else { return }
        
        // Update stages list
        // Keep the order of stages that stay, and add new ones in the order shown
        let kept = updatedCollection.stages.filter { selectedStageFolders.contains($0) }
        let added = allStages.map(\.collectionEntry).filter { selectedStageFolders.contains($0) && !kept.contains($0) }
        updatedCollection.stages = kept + added
        CollectionStore.shared.update(updatedCollection)
        
        // Update local reference
        collection = updatedCollection
    }
    
    func toggleStage(_ folder: String) {
        if selectedStageFolders.contains(folder) {
            selectedStageFolders.remove(folder)
        } else {
            selectedStageFolders.insert(folder)
        }
        updateSelectionCount()
    }
    
    func isStageSelected(_ folder: String) -> Bool {
        return selectedStageFolders.contains(folder)
    }
}

// MARK: - NSCollectionViewDataSource

extension StagePickerSheet: NSCollectionViewDataSource {
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        return filteredStages.count
    }
    
    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: StagePickerItem.identifier, for: indexPath) as! StagePickerItem
        let stage = filteredStages[indexPath.item]
        let folder = stage.collectionEntry
        item.configure(with: stage, isSelected: isStageSelected(folder))
        item.onToggle = { [weak self] in
            self?.toggleStage(folder)
            item.updateCheckmark(self?.isStageSelected(folder) ?? false)
        }
        return item
    }
}

// MARK: - NSCollectionViewDelegate

extension StagePickerSheet: NSCollectionViewDelegate {
    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        // Selection handled by item click
        collectionView.deselectItems(at: indexPaths)
    }
}

// MARK: - StagePickerItem

class StagePickerItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("StagePickerItem")
    
    private var containerView: NSView!
    private var checkmarkView: NSImageView!
    private var nameLabel: NSTextField!
    
    var onToggle: (() -> Void)?
    
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 180, height: 40))
        view.wantsLayer = true
        
        containerView = NSView()
        containerView.translatesAutoresizingMaskIntoConstraints = false
        containerView.wantsLayer = true
        containerView.layer?.backgroundColor = DesignColors.pickerItemBackground.cgColor
        containerView.layer?.cornerRadius = 6
        view.addSubview(containerView)
        
        // Checkmark
        checkmarkView = NSImageView()
        checkmarkView.translatesAutoresizingMaskIntoConstraints = false
        checkmarkView.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
        checkmarkView.contentTintColor = DesignColors.positive
        checkmarkView.isHidden = true
        containerView.addSubview(checkmarkView)
        
        // Empty circle (unselected)
        let emptyCircle = NSImageView()
        emptyCircle.translatesAutoresizingMaskIntoConstraints = false
        emptyCircle.identifier = NSUserInterfaceItemIdentifier("emptyCircle")
        emptyCircle.image = NSImage(systemSymbolName: "circle", accessibilityDescription: nil)
        emptyCircle.contentTintColor = DesignColors.textTertiary
        containerView.addSubview(emptyCircle)
        
        nameLabel = NSTextField(labelWithString: "")
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = DesignFonts.body(size: 12)
        nameLabel.textColor = DesignColors.textPrimary
        nameLabel.lineBreakMode = .byTruncatingTail
        containerView.addSubview(nameLabel)
        
        NSLayoutConstraint.activate([
            containerView.topAnchor.constraint(equalTo: view.topAnchor),
            containerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            containerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            containerView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            
            checkmarkView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 8),
            checkmarkView.centerYAnchor.constraint(equalTo: containerView.centerYAnchor),
            checkmarkView.widthAnchor.constraint(equalToConstant: 18),
            checkmarkView.heightAnchor.constraint(equalToConstant: 18),
            
            emptyCircle.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 8),
            emptyCircle.centerYAnchor.constraint(equalTo: containerView.centerYAnchor),
            emptyCircle.widthAnchor.constraint(equalToConstant: 18),
            emptyCircle.heightAnchor.constraint(equalToConstant: 18),
            
            nameLabel.leadingAnchor.constraint(equalTo: checkmarkView.trailingAnchor, constant: 8),
            nameLabel.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -8),
            nameLabel.centerYAnchor.constraint(equalTo: containerView.centerYAnchor),
        ])
        
        // Add click gesture
        let clickGesture = NSClickGestureRecognizer(target: self, action: #selector(itemClicked))
        containerView.addGestureRecognizer(clickGesture)
    }
    
    func configure(with stage: StageInfo, isSelected: Bool) {
        nameLabel.stringValue = stage.name
        updateCheckmark(isSelected)
    }
    
    func updateCheckmark(_ selected: Bool) {
        checkmarkView.isHidden = !selected
        
        // Find and update empty circle
        if let emptyCircle = containerView.subviews.first(where: { $0.identifier?.rawValue == "emptyCircle" }) {
            emptyCircle.isHidden = selected
        }
        
        // Update background
        containerView.layer?.backgroundColor = selected
            ? DesignColors.pickerItemSelectedBackground.cgColor
            : DesignColors.pickerItemBackground.cgColor
    }
    
    @objc private func itemClicked() {
        onToggle?()
    }
}
