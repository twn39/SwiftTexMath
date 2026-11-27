import CoreGraphics
import Foundation
import SwiftTexMathCore

#if canImport(UIKit) && !os(watchOS)
import UIKit

@MainActor
extension MathLabel: @preconcurrency UIEditMenuInteractionDelegate {
    func setupPlatform() {
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        isUserInteractionEnabled = true
        let interaction = UIEditMenuInteraction(delegate: self)
        addInteraction(interaction)
        editMenuInteraction = interaction
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPressForCopy(_:)))
        addGestureRecognizer(longPress)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: MathLabel, _) in
            if self.adjustsFontForContentSizeCategory {
                self.invalidateMath()
            }
        }
        errorLabel.textColor = .systemRed
        errorLabel.numberOfLines = 0
        errorLabel.font = .preferredFont(forTextStyle: .caption1)
        errorLabel.isHidden = true
        addSubview(errorLabel)
    }

    func updateErrorLabelPlatform(_ message: String?) {
        if let message {
            errorLabel.text = message
            errorLabel.isHidden = !displayErrorInline
        } else {
            errorLabel.isHidden = true
        }
    }

    func applyAccessibilityLabelPlatform(_ label: String) {
        accessibilityLabel = label
    }

    func setNeedsDisplayPlatform() {
        setNeedsDisplay()
    }

    func invalidateIntrinsicContentSizePlatform() {
        invalidateIntrinsicContentSize()
    }

    func layoutErrorLabelPlatform() {
        errorLabel.frame = bounds.inset(
            by: UIEdgeInsets(
                top: contentInsets.top,
                left: contentInsets.leading,
                bottom: contentInsets.bottom,
                right: contentInsets.trailing
            )
        )
    }

    @objc private func handleLongPressForCopy(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, allowsCopyingLatex, !latex.isEmpty else { return }
        let configuration = UIEditMenuConfiguration(
            identifier: nil,
            sourcePoint: gesture.location(in: self)
        )
        editMenuInteraction?.presentEditMenu(with: configuration)
    }

    public func editMenuInteraction(
        _ interaction: UIEditMenuInteraction,
        menuFor configuration: UIEditMenuConfiguration,
        suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        guard allowsCopyingLatex, !latex.isEmpty else { return nil }
        let copy = UIAction(title: "Copy LaTeX") { [weak self] _ in
            _ = self?.copyLatexToPasteboard()
        }
        return UIMenu(children: [copy])
    }
}
#endif
