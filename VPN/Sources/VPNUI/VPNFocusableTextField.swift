import DotfilesUI
import SwiftUI

/// AppKit-backed text/secure input field delegating to `DotfilesUI.DotfilesTextField`
/// with auto-focus, Escape/Return hooks, and a `2pt` `theme.accentColor` focus ring.
struct VPNFocusableTextField: View {
    @Binding var text: String
    let placeholder: String
    let theme: DotfilesThemePalette
    var isSecure: Bool = false
    var autoFocus: Bool = false
    var selectAllOnFocus: Bool = false
    var accessibilityLabel: String? = nil
    var onSubmit: (() -> Void)? = nil
    var onCancel: (() -> Void)? = nil
    var trailingAccessory: AnyView? = nil

    var body: some View {
        DotfilesTextField(
            text: $text,
            placeholder: placeholder,
            theme: theme,
            isSecure: isSecure,
            autoFocus: autoFocus,
            selectAllOnFocus: selectAllOnFocus,
            accessibilityLabel: accessibilityLabel,
            onSubmit: onSubmit,
            onCancel: onCancel,
            trailingAccessory: trailingAccessory
        )
    }
}
