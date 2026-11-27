import CoreGraphics
import Foundation
import SwiftTexMathCore

#if !canImport(UIKit) && canImport(AppKit) && !targetEnvironment(macCatalyst)
import AppKit

@MainActor
extension MathLabel {
    func setupPlatform() {
        wantsLayer = true
        layer?.backgroundColor = .clear
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        errorLabel.textColor = .systemRed
        errorLabel.isEditable = false
        errorLabel.isBordered = false
        errorLabel.drawsBackground = false
        errorLabel.lineBreakMode = .byWordWrapping
        errorLabel.maximumNumberOfLines = 0
        errorLabel.isHidden = true
        addSubview(errorLabel)
    }

    func updateErrorLabelPlatform(_ message: String?) {
        if let message {
            errorLabel.stringValue = message
            errorLabel.isHidden = !displayErrorInline
        } else {
            errorLabel.isHidden = true
        }
    }

    func applyAccessibilityLabelPlatform(_ label: String) {
        setAccessibilityLabel(label)
    }

    func setNeedsDisplayPlatform() {
        needsDisplay = true
    }

    func invalidateIntrinsicContentSizePlatform() {
        invalidateIntrinsicContentSize()
    }

    func layoutErrorLabelPlatform() {
        errorLabel.frame = CGRect(
            x: bounds.minX + contentInsets.leading,
            y: bounds.minY + contentInsets.top,
            width: max(0, bounds.width - contentInsets.leading - contentInsets.trailing),
            height: max(0, bounds.height - contentInsets.top - contentInsets.bottom)
        )
    }

    @objc func copyLatexAction() {
        _ = copyLatexToPasteboard()
    }
}
#endif
