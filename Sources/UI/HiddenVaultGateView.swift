import SwiftUI

struct HiddenVaultGateView: View {
    @Bindable var security: HiddenVaultSecurity
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""
    @State private var confirmation = ""
    @State private var message: String?
    @State private var isError = false
    @State private var busy = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: "eye.slash.circle.fill").font(.system(size: 54)).foregroundStyle(.secondary)
                Text(security.isPinSet ? "Unlock Hidden Vault" : "Set Hidden Vault Passcode")
                    .font(.title2.bold())
                SecureField("4-digit passcode", text: $pin)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: pin) { _, value in pin = String(value.filter(\.isNumber).prefix(4)) }
                if !security.isPinSet {
                    SecureField("Confirm passcode", text: $confirmation)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: confirmation) { _, value in confirmation = String(value.filter(\.isNumber).prefix(4)) }
                }
                if security.lockoutRemainingMs > 0 {
                    Text("Temporarily locked. Try again after the lockout period.")
                        .font(.footnote).foregroundStyle(.red)
                }
                if let message { Text(message).font(.footnote).foregroundStyle(isError ? .red : .secondary) }
                Button {
                    submit()
                } label: {
                    if busy { ProgressView() }
                    else { Text(security.isPinSet ? "Unlock" : "Create Passcode").frame(maxWidth: .infinity) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy || pin.count != 4 || (!security.isPinSet && confirmation.count != 4) || security.lockoutRemainingMs > 0)
                if security.isPinSet {
                    Button {
                        Task {
                            busy = true
                            defer { busy = false }
                            do { try await security.unlockWithBiometrics(); dismiss() }
                            catch { message = error.localizedDescription; isError = true }
                        }
                    } label: {
                        Label("Unlock with Face ID / Touch ID", systemImage: "faceid")
                    }
                }
                Spacer()
            }
            .padding(24)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Cancel") { dismiss() } } }
        }
    }

    private func submit() {
        do {
            if security.isPinSet {
                switch security.verifyPIN(pin) {
                case .success: dismiss()
                case .wrong: message = "Incorrect passcode."; isError = true
                case .lockedOut: message = "Too many attempts. Please wait before trying again."; isError = true
                case .notSet: message = "Set a passcode first."; isError = true
                }
            } else {
                guard pin == confirmation else { message = "Passcodes do not match."; isError = true; return }
                try security.setPIN(pin)
                dismiss()
            }
        } catch { message = error.localizedDescription; isError = true }
    }
}