import SwiftUI
import ChoreScoreKit

/// Sign-in and board picker for the live backend.
/// Adults sign in with a one-time email code. Children connect with a code from a parent, with no email.
struct AccountWelcomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CS.Space.xl) {
                    VStack(alignment: .leading, spacing: CS.Space.m) {
                        Wordmark(size: 34)
                        Text("Do more.\nEarn more.\nLive more.")
                            .font(.system(size: 44, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                        Text(BrandCopy.promise)
                            .font(.title3.weight(.medium))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    .padding(.top, CS.Space.xxl)

                    if model.isAuthenticated {
                        BoardPickerSection()
                    } else {
                        SignInSection()
                    }

                    Button("Explore with sample data") { Task { await model.useDemo() } }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, CS.Space.xxl)
                }
                .padding(.horizontal, CS.Space.xl)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(CS.Palette.navy.ignoresSafeArea())
        }
    }
}

private struct SignInSection: View {
    @Environment(AppModel.self) private var model
    @State private var email = ""
    @State private var code = ""
    @State private var codeSent = false
    @State private var working = false
    @State private var showingChildPairing = false

    var body: some View {
        VStack(alignment: .leading, spacing: CS.Space.m) {
            Text(BrandCopy.welcome).font(.title2.bold()).foregroundStyle(.white)
            if !codeSent {
                Text("Enter your email and we'll send you a 6-digit code. No password needed.")
                    .foregroundStyle(.white.opacity(0.75))
                DarkField(placeholder: "you@example.com", text: $email)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    working = true
                    Task {
                        codeSent = await model.sendCode(to: email)
                        working = false
                    }
                } label: {
                    if working { ProgressView() } else { Text("Send my code") }
                }
                .buttonStyle(.csPrimary)
                .disabled(working || !email.contains("@"))
            } else {
                Text("We sent a code to \(email). It can take a minute to arrive.")
                    .foregroundStyle(.white.opacity(0.75))
                DarkField(placeholder: "123456", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                Button {
                    working = true
                    Task {
                        _ = await model.verify(email: email, code: code)
                        working = false
                    }
                } label: {
                    if working { ProgressView() } else { Text("Sign in") }
                }
                .buttonStyle(.csPrimary)
                .disabled(working || code.filter(\.isNumber).count < 6)
                Button("Use a different email") { codeSent = false; code = "" }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CS.Palette.lime)
            }

            Divider().overlay(.white.opacity(0.2)).padding(.vertical, CS.Space.s)

            Button("I'm a kid and I have a code from my parent") { showingChildPairing = true }
                .buttonStyle(.csSecondary)
        }
        .sheet(isPresented: $showingChildPairing) { ChildPairingView() }
    }
}

private struct BoardPickerSection: View {
    @Environment(AppModel.self) private var model
    @State private var boards: [DemoProfile] = []
    @State private var loaded = false
    @State private var showingSetup = false
    @State private var showingJoin = false

    var body: some View {
        VStack(alignment: .leading, spacing: CS.Space.m) {
            Text(boards.isEmpty ? "Let's set up your board." : "Your boards")
                .font(.title2.bold()).foregroundStyle(.white)
            if !loaded {
                ProgressView().tint(.white)
            }
            ForEach(boards) { board in
                Button {
                    Task { await model.signIn(board.member.id) }
                } label: {
                    HStack(spacing: CS.Space.m) {
                        MemberAvatar(member: board.member, size: 40)
                        VStack(alignment: .leading) {
                            Text(board.householdName).font(.headline).foregroundStyle(.white)
                            Text("\(board.member.displayName), \(board.member.role.title)")
                                .font(.subheadline).foregroundStyle(.white.opacity(0.7))
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.white.opacity(0.5))
                    }
                    .padding(CS.Space.m)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: CS.Radius.button))
                }
                .accessibilityLabel("Open \(board.householdName)")
            }
            Button("Start a new board") { showingSetup = true }.buttonStyle(.csPrimary)
            Button("Join with an invite code") { showingJoin = true }.buttonStyle(.csSecondary)
            Button("Sign out") { Task { await model.signOutAccount() } }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CS.Palette.lime)
        }
        .task {
            boards = await model.service.demoProfiles()
            loaded = true
        }
        .sheet(isPresented: $showingSetup) { BoardSetupView() }
        .sheet(isPresented: $showingJoin) { JoinBoardView() }
    }
}

private struct DarkField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(.white.opacity(0.4)))
            .font(.title3.weight(.semibold))
            .foregroundStyle(.white)
            .padding(CS.Space.m)
            .frame(minHeight: 50)
            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: CS.Radius.button))
    }
}

struct JoinBoardView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var name = ""
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Invite code", text: $code)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                    TextField("Your name", text: $name)
                        .textContentType(.givenName)
                } footer: {
                    Text("Paste the code from your invite. It only works for the email address it was sent to.")
                }
            }
            .navigationTitle("Join a board")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Join") {
                        working = true
                        Task {
                            if await model.acceptInvite(code: code, name: name) { dismiss() }
                            working = false
                        }
                    }
                    .disabled(working || code.count < 10 || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

struct ChildPairingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("8-digit code", text: $code)
                        .keyboardType(.numberPad)
                        .font(.title2.monospacedDigit())
                } footer: {
                    Text("Ask your parent to open Team, tap your name, and choose Connect a device. The code works once and expires after 15 minutes.")
                }
            }
            .navigationTitle("Connect to your family")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Connect") {
                        working = true
                        Task {
                            await model.pairChild(code: code)
                            working = false
                            if model.isSignedIn { dismiss() }
                        }
                    }
                    .disabled(working || code.filter(\.isNumber).count != 8)
                }
            }
        }
    }
}
