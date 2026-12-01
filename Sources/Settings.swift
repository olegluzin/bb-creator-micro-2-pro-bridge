import AppKit

final class BridgeSettingsWindow: NSWindowController, NSWindowDelegate {
    private struct LightControls {
        let color: NSColorWell
        let brightness: NSSlider
        let value: NSTextField
    }

    private var lightControls: [LightState: LightControls] = [:]
    private let calibrationStatus = NSTextField(wrappingLabelWithString: "")
    private let saveStatus = NSTextField(labelWithString: "")
    private let startCalibration = NSButton(title: "Калибровать кнопки…", target: nil, action: nil)
    private let saveCalibration = NSButton(title: "Сохранить порядок", target: nil, action: nil)
    private let cancelCalibration = NSButton(title: "Отмена", target: nil, action: nil)
    private let layoutButton = NSButton(title: "Включить команды BB", target: nil, action: nil)
    private let extraButton = NSButton(title: "Включить колёсико и джойстик", target: nil, action: nil)
    private let layoutStatus = NSTextField(labelWithString: "")
    private var layout: PadLayout = .chats
    private var extraControls = false

    var onApply: (([String: LightStyle]) throws -> Void)?
    var onStartCalibration: (() -> Void)?
    var onSaveCalibration: (() -> Void)?
    var onCancelCalibration: (() -> Void)?
    var onChangeLayout: ((PadLayout) -> Void)?
    var onChangeExtraControls: ((Bool) -> Void)?

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 610, height: 565),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Настройки \(appName)"
        window.isReleasedWhenClosed = false
        window.delegate = self
        setUpControls(in: window)
        window.center()
    }

    required init?(coder: NSCoder) { nil }

    func open(using settings: BridgePreferences) {
        if window?.isVisible != true {
            setPalette(from: settings)
            saveStatus.stringValue = ""
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { onCancelCalibration?() }

    func updateCalibration(available: Bool, active: Bool, count: Int, layout: PadLayout, extraControls: Bool = false) {
        self.layout = layout
        self.extraControls = extraControls
        layoutButton.isEnabled = available && !active
        layoutButton.title = layout == .commands ? "Использовать 12 кнопок чатов" : "Включить команды BB"
        layoutStatus.stringValue = layout == .commands ? "6 чатов и команды BB" : "12 кнопок чатов"
        extraButton.isHidden = layout != .commands
        extraButton.isEnabled = available && !active
        extraButton.title = extraControls ? "Выключить колёсико и джойстик" : "Включить колёсико и джойстик"
        startCalibration.isHidden = active
        startCalibration.isEnabled = available
        saveCalibration.isHidden = !active
        saveCalibration.isEnabled = count > 0
        cancelCalibration.isHidden = !active
        if active {
            calibrationStatus.stringValue = "Нажимайте кнопки чатов по порядку. Считано: \(count) из \(layout.chatSlots.count)."
        } else if available {
            calibrationStatus.stringValue = "Кнопки открывают чаты по порядку в Pinned. Калибровка меняет порядок физических клавиш."
        } else {
            calibrationStatus.stringValue = "Для калибровки переключите микропад на слой BB."
        }
    }

    func showStatus(_ message: String) { saveStatus.stringValue = message }

    private func setUpControls(in window: NSWindow) {
        guard let content = window.contentView else { return }
        let labels: [NSView] = [NSView(), NSTextField(labelWithString: "Цвет"),
                               NSTextField(labelWithString: "Яркость"), NSView()]
        let grid = NSGridView(views: [labels] + LightState.allCases.map(makeLightRow))
        grid.columnSpacing = 15
        grid.rowSpacing = 8
        grid.yPlacement = .center
        grid.column(at: 3).xPlacement = .trailing

        startCalibration.target = self
        startCalibration.action = #selector(beginCalibration)
        saveCalibration.target = self
        saveCalibration.action = #selector(finishCalibration)
        cancelCalibration.target = self
        cancelCalibration.action = #selector(abandonCalibration)
        let calibrationButtons = NSStackView(views: [startCalibration, saveCalibration, cancelCalibration])
        layoutButton.target = self
        layoutButton.action = #selector(changeLayout)
        extraButton.target = self
        extraButton.action = #selector(changeExtraControls)
        layoutStatus.textColor = .secondaryLabelColor
        let layoutControls = NSStackView(views: [layoutButton, layoutStatus])
        layoutControls.spacing = 10

        let defaults = NSButton(title: "Стандартные цвета", target: self, action: #selector(resetPalette))
        let save = NSButton(title: "Применить", target: self, action: #selector(applyPalette))
        save.keyEquivalent = "\r"
        let colorButtons = NSStackView(views: [save, defaults, saveStatus])
        colorButtons.spacing = 10
        saveStatus.textColor = .secondaryLabelColor
        calibrationStatus.textColor = .secondaryLabelColor
        calibrationStatus.preferredMaxLayoutWidth = 552

        let colorsTitle = heading("Подсветка")
        let orderTitle = heading("Порядок кнопок")
        let stack = NSStackView(views: [colorsTitle, grid, colorButtons, orderTitle, layoutControls, extraButton,
                                        calibrationStatus, calibrationButtons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 11
        stack.setCustomSpacing(22, after: colorButtons)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -28),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 23),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -20),
        ])
        updateCalibration(available: false, active: false, count: 0, layout: .chats)
    }

    private func heading(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        return label
    }

    private func makeLightRow(_ state: LightState) -> [NSView] {
        let label = NSTextField(labelWithString: state.title)
        let color = NSColorWell()
        color.setAccessibilityLabel("\(state.title): цвет")
        color.widthAnchor.constraint(equalToConstant: 48).isActive = true
        let slider = NSSlider(value: 0, minValue: 0, maxValue: 100, target: self,
                              action: #selector(brightnessChanged(_:)))
        slider.isContinuous = true
        slider.setAccessibilityLabel("\(state.title): яркость")
        slider.widthAnchor.constraint(equalToConstant: 200).isActive = true
        let value = NSTextField(labelWithString: "")
        value.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        value.textColor = .secondaryLabelColor
        value.widthAnchor.constraint(equalToConstant: 37).isActive = true
        value.alignment = .right
        lightControls[state] = LightControls(color: color, brightness: slider, value: value)
        return [label, color, slider, value]
    }

    private func setPalette(from settings: BridgePreferences) {
        for (state, controls) in lightControls {
            let style = settings.style(for: state)
            let color = style.color
            controls.color.color = NSColor(srgbRed: Double((color >> 16) & 255) / 255,
                                          green: Double((color >> 8) & 255) / 255,
                                          blue: Double(color & 255) / 255, alpha: 1)
            controls.brightness.integerValue = Int((style.brightness * 100).rounded())
            controls.value.stringValue = "\(controls.brightness.integerValue)%"
        }
    }

    @objc private func brightnessChanged(_ sender: NSSlider) {
        lightControls.values.first { $0.brightness === sender }?.value.stringValue = "\(sender.integerValue)%"
        saveStatus.stringValue = ""
    }

    @objc private func resetPalette() {
        setPalette(from: .defaults)
        saveStatus.stringValue = ""
    }

    @objc private func applyPalette() {
        do {
            var palette: [String: LightStyle] = [:]
            for (state, controls) in lightControls {
                guard let color = controls.color.color.usingColorSpace(.sRGB) else {
                    throw Failure("Выберите цвет в пространстве RGB.")
                }
                func byte(_ component: CGFloat) -> Int { Int((min(max(component, 0), 1) * 255).rounded()) }
                let red = byte(color.redComponent)
                let green = byte(color.greenComponent)
                let blue = byte(color.blueComponent)
                palette[state.rawValue] = LightStyle(color: red << 16 | green << 8 | blue,
                                                      brightness: Double(controls.brightness.integerValue) / 100)
            }
            try onApply?(palette)
            saveStatus.stringValue = "Сохранено"
        } catch {
            let alert = NSAlert(error: error)
            if let window { alert.beginSheetModal(for: window) }
        }
    }

    @objc private func beginCalibration() { onStartCalibration?() }
    @objc private func finishCalibration() { onSaveCalibration?() }
    @objc private func abandonCalibration() { onCancelCalibration?() }

    @objc private func changeLayout() { onChangeLayout?(layout == .commands ? .chats : .commands) }
    @objc private func changeExtraControls() { onChangeExtraControls?(!extraControls) }
}
