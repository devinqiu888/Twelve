import SwiftUI
import UIKit

struct InviteCodeField: View {
    private static let length = 5

    let label: String
    @Binding var code: String
    var onSubmit: () -> Void = {}
    var prepareInsertion: (String) -> String = { $0 }
    let accepts: (String) -> Bool

    @Environment(\.isEnabled) private var isEnabled
    @State private var activeSlot: Int?
    @ScaledMetric(relativeTo: .title2) private var fontSize = 26

    var body: some View {
        let font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .semibold)
        let glyphWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
        let characters = Array(code)
        GeometryReader { geometry in
            let stride = min(geometry.size.width / 5, max(55, glyphWidth + 18))
            let width = stride * 5
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    ForEach(0..<Self.length, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(AlbumPaper.panel)
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(index == activeSlot ? AlbumPaper.accent : AlbumPaper.outline,
                                                  lineWidth: index == activeSlot ? 2 : 1)
                            }
                            .overlay {
                                if index < characters.count {
                                    Text(verbatim: String(characters[index]))
                                        .font(Font(font))
                                        .foregroundStyle(AlbumPaper.ink)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.5)
                                }
                            }
                            .padding(.horizontal, 3)
                            .frame(width: stride)
                    }
                }
                .accessibilityHidden(true)
                Editor(label: label, code: $code, activeSlot: $activeSlot, font: font,
                       spacing: stride - glyphWidth, prepareInsertion: prepareInsertion,
                       accepts: accepts, isEnabled: isEnabled, onSubmit: onSubmit)
                    // Give UIKit room for the final character's trailing kern as well.
                    .frame(width: width)
                    .offset(x: (stride - glyphWidth) / 2)
            }
            .frame(width: width)
            .frame(maxWidth: .infinity)
        }
        .frame(height: max(56, font.lineHeight + 14))
    }

    /// The validator receives the entire proposed value, including incomplete input.
    /// The caller chooses the allowed characters and owns any normalization.
    private struct Editor: UIViewRepresentable {
        let label: String
        @Binding var code: String
        @Binding var activeSlot: Int?
        let font: UIFont
        let spacing: CGFloat
        let prepareInsertion: (String) -> String
        let accepts: (String) -> Bool
        let isEnabled: Bool
        let onSubmit: () -> Void

        func makeUIView(context: Context) -> UITextField {
            let field = UITextField()
            field.returnKeyType = .go
            field.enablesReturnKeyAutomatically = true
            field.accessibilityIdentifier = "official.inviteCode"
            field.keyboardType = .asciiCapable
            field.autocorrectionType = .no
            field.autocapitalizationType = .allCharacters
            field.spellCheckingType = .no
            field.smartDashesType = .no
            field.smartQuotesType = .no
            field.smartInsertDeleteType = .no
            field.delegate = context.coordinator
            field.text = code
            field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
            return field
        }

        func updateUIView(_ field: UITextField, context: Context) {
            context.coordinator.editor = self
            // The slots draw the glyphs. UIKit owns the caret, selection and editing.
            field.defaultTextAttributes = [.font: font, .kern: spacing, .foregroundColor: UIColor.clear]
            field.accessibilityLabel = label
            field.accessibilityHint = L10n.text("共五位")
            field.isEnabled = isEnabled
            context.coordinator.render(code, in: field)
        }

        func makeCoordinator() -> Coordinator { Coordinator(editor: self) }

        final class Coordinator: NSObject, UITextFieldDelegate {
            var editor: Editor
            private var renderedCode: String

            init(editor: Editor) {
                self.editor = editor
                renderedCode = editor.code
            }

            func render(_ code: String, in field: UITextField) {
                // Focus and selection can redraw the view before SwiftUI publishes an edit.
                guard renderedCode != code else { return }
                renderedCode = code
                if field.text != code { field.text = code }
            }

            func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange,
                           replacementString replacement: String) -> Bool {
                let text = field.text ?? ""
                guard let selection = Range(range, in: text) else { return false }
                if replacement.isEmpty { return true }
                let insertion = editor.prepareInsertion(replacement)
                let proposed = text.replacingCharacters(in: selection, with: insertion)
                guard !insertion.isEmpty, proposed.count <= InviteCodeField.length, editor.accepts(proposed) else { return false }
                if insertion == replacement { return true }
                field.text = proposed
                if let caret = field.position(from: field.beginningOfDocument, offset: range.location + insertion.utf16.count) {
                    field.selectedTextRange = field.textRange(from: caret, to: caret)
                }
                changed(field)
                return false
            }

            @objc func changed(_ field: UITextField) {
                editor.code = field.text ?? ""
                updateActiveSlot(field)
            }

            func textFieldDidBeginEditing(_ field: UITextField) { updateActiveSlot(field) }
            func textFieldDidChangeSelection(_ field: UITextField) {
                // UIKit also reports selection changes while a new value is being applied.
                DispatchQueue.main.async { [weak self, weak field] in
                    guard let field else { return }
                    self?.updateActiveSlot(field)
                }
            }
            func textFieldShouldReturn(_ field: UITextField) -> Bool {
                editor.onSubmit()
                return false
            }

            func textFieldDidEndEditing(_ field: UITextField) { editor.activeSlot = nil }

            private func updateActiveSlot(_ field: UITextField) {
                guard field.isFirstResponder, let selection = field.selectedTextRange else { return }
                let prefix = field.text(in: field.textRange(from: field.beginningOfDocument, to: selection.start)
                                        ?? selection) ?? ""
                let index = min(prefix.count, InviteCodeField.length - 1)
                if editor.activeSlot != index { editor.activeSlot = index }
            }
        }
    }
}
