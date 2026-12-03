import SwiftUI

extension View {
    /// Shows the app's error message on an open sheet. The window's own alert can't appear while a
    /// sheet covers it, so without this a failed Save looks like nothing happened.
    func sheetAlert(_ model: AppModel) -> some View {
        alert("ShootCal Backup", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
            Button("OK") { model.alert = nil }
        } message: {
            Text(model.alert ?? "")
        }
    }
}
