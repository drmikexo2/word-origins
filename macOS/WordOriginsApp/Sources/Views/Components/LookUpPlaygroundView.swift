import AppKit
import SwiftUI

/// Native AppKit selectable text surface where macOS Force Click, Three-Finger Tap,
/// Control-Command-D, and Right-Click → Look Up work directly out of the box.
struct LookUpPlaygroundView: NSViewRepresentable {
    let words: [(word: String, language: String)]

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = false
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 8, height: 10)
        textView.isAutomaticLinkDetectionEnabled = false
        textView.autoresizingMask = [.width]
        scroll.documentView = textView
        updateText(in: textView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        if let textView = scroll.documentView as? NSTextView {
            updateText(in: textView)
        }
    }

    private func updateText(in textView: NSTextView) {
        let attributed = NSMutableAttributedString()
        let serifFont = NSFont(descriptor: NSFont.systemFont(ofSize: 18, weight: .medium).fontDescriptor.withDesign(.serif)
            ?? NSFont.systemFont(ofSize: 18).fontDescriptor, size: 18) ?? NSFont.systemFont(ofSize: 18)
        let labelFont = NSFont.systemFont(ofSize: 12, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 8

        let list = words.isEmpty
            ? [("etymology", "English"), ("limit", "English"), ("chocolate", "Spanish"), ("天ぷら", "Japanese")]
            : words

        for (index, item) in list.enumerated() {
            if index > 0 {
                attributed.append(NSAttributedString(
                    string: "   ·   ",
                    attributes: [
                        .font: labelFont,
                        .foregroundColor: NSColor.tertiaryLabelColor,
                        .paragraphStyle: paragraph,
                    ]
                ))
            }
            attributed.append(NSAttributedString(
                string: item.word,
                attributes: [
                    .font: serifFont,
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: paragraph,
                ]
            ))
            attributed.append(NSAttributedString(
                string: " (\(item.language))",
                attributes: [
                    .font: labelFont,
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .paragraphStyle: paragraph,
                ]
            ))
        }

        textView.textStorage?.setAttributedString(attributed)
    }
}
