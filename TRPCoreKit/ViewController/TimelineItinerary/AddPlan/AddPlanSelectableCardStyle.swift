//
//  AddPlanSelectableCardStyle.swift
//  TRPCoreKit
//

import UIKit

/// Selected / unselected look shared by the Add Plan mode and category cards:
/// a selected card gets a primary border, the light primary background and a corner check mark;
/// an icon circle made by `makeIconCircle` turns white so it stays visible on that background.
enum AddPlanSelectableCardStyle {

    static let checkmarkSize: CGFloat = 18
    static let checkmarkInset: CGFloat = 8

    /// Adds the hidden corner check mark to `card` once and returns it.
    @discardableResult
    static func installCheckmark(on card: UIView) -> UIImageView {
        if let existing = checkmark(in: card) {
            return existing
        }
        let checkmark = SelectableCardCheckmarkView(image: UIImage(systemName: "checkmark.circle.fill"))
        checkmark.translatesAutoresizingMaskIntoConstraints = false
        checkmark.tintColor = ColorSet.primary.uiColor
        checkmark.contentMode = .scaleAspectFit
        checkmark.isUserInteractionEnabled = false
        checkmark.isHidden = true
        card.addSubview(checkmark)
        NSLayoutConstraint.activate([
            checkmark.topAnchor.constraint(equalTo: card.topAnchor, constant: checkmarkInset),
            checkmark.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -checkmarkInset),
            checkmark.widthAnchor.constraint(equalToConstant: checkmarkSize),
            checkmark.heightAnchor.constraint(equalToConstant: checkmarkSize),
        ])
        return checkmark
    }

    /// Circle behind a card icon, recoloured by `apply` with the card's selection.
    static func makeIconCircle(cornerRadius: CGFloat) -> UIView {
        let circle = SelectableCardIconCircleView()
        circle.translatesAutoresizingMaskIntoConstraints = false
        circle.backgroundColor = iconCircleColor(isSelected: false)
        circle.layer.cornerRadius = cornerRadius
        return circle
    }

    static func iconCircleColor(isSelected: Bool) -> UIColor {
        return isSelected ? .white : ColorSet.bgPink.uiColor
    }

    /// Applies the selected look, or restores the given unselected border.
    static func apply(to card: UIView,
                      isSelected: Bool,
                      selectedBorderWidth: CGFloat,
                      unselectedBorderColor: UIColor,
                      unselectedBorderWidth: CGFloat = 1) {
        let checkmark = installCheckmark(on: card)
        if isSelected {
            card.layer.borderColor = ColorSet.primary.uiColor.cgColor
            card.layer.borderWidth = selectedBorderWidth
            card.backgroundColor = ColorSet.bgPink.uiColor
            checkmark.isHidden = false
            card.bringSubviewToFront(checkmark)
        } else {
            card.layer.borderColor = unselectedBorderColor.cgColor
            card.layer.borderWidth = unselectedBorderWidth
            card.backgroundColor = .white
            checkmark.isHidden = true
        }
        iconCircles(in: card).forEach { $0.backgroundColor = iconCircleColor(isSelected: isSelected) }
    }

    private static func iconCircles(in card: UIView) -> [UIView] {
        card.subviews.filter { $0 is SelectableCardIconCircleView }
    }

    private static func checkmark(in card: UIView) -> UIImageView? {
        card.subviews.compactMap { $0 as? SelectableCardCheckmarkView }.first
    }
}

private final class SelectableCardCheckmarkView: UIImageView {}

private final class SelectableCardIconCircleView: UIView {}
