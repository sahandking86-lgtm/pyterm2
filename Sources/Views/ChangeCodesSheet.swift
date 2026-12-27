import SwiftUI

struct ChangeCodesSheet: View {
    @EnvironmentObject var session: Session
    @Environment(\.dismiss) private var dismiss
    let onDone: () -> Void

    @State private var newPass = ""
    @State private var confirm = ""
    @State private var calc = ""
    @State private var working = false
    @State private var message: String?

    private var normalizedCalc: String { Calc.normalize(calc) }

    private var calcValid: Bool {
        let n = normalizedCalc
        let hasOp = n.dropFirst().contains(where: { "+−×÷".contains($0) })
        return Calc.evaluate(n) != nil && hasOp
    }

    private var canSave: Bool {
        newPass.count >= 10 && newPass == confirm && calcValid && !working
    }

    private var hint: String {
        if newPass.count < 10 { return "Passphrase needs at least 10 characters." }
        if newPass != confirm { return "The two passphrases don't match." }
        if !calcValid { return "Enter a calculation like 1945+911 (numbers with + - x /)." }
        return "Ready. Your files are not re-encrypted, so this is instant."
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("New passphrase") {
                    SecureField("New passphrase", text: $newPass)
                    SecureField("Repeat passphrase", text: $confirm)
                }
                Section("New secret calculation") {
                    TextField("e.g. 1945+911", text: $calc)
                        .keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
                Section {
                    if let message { Text(message).foregroundStyle(.red) }
                    Text(hint).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Change codes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { save() }.disabled(!canSave)
                }
            }
        }
    }

    private func save() {
        let p = newPass
        let e = normalizedCalc
        Task { @MainActor in
            working = true
            message = nil
            do {
                try await session.changeCredentials(newPass: p, newExpr: e)
                dismiss()
                onDone()
            } catch {
                message = error.localizedDescription
                working = false
            }
        }
    }
}
