import SwiftUI
import ChoreScoreKit

struct TeamView: View {
    @Environment(AppModel.self) private var model
    @State private var showingInvite = false
    @State private var showingChild = false
    @State private var removing: Member?
    @State private var pairingCode: PairingCode?

    struct PairingCode: Identifiable {
        let id = UUID()
        let name: String
        let code: String
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Members") {
                    ForEach(model.members) { member in
                        HStack(spacing: CS.Space.m) {
                            MemberAvatar(member: member)
                            VStack(alignment: .leading) {
                                Text(member.displayName + (member.id == model.me?.id ? " (you)" : "")).font(.body.weight(.semibold))
                                Text(member.role.title + (member.ageBand.map { ", \($0.rawValue)" } ?? ""))
                                    .font(.caption).foregroundStyle(CS.muted)
                            }
                        }
                        .swipeActions {
                            if canRemove(member) {
                                Button("Remove", role: .destructive) { removing = member }
                            }
                            if member.isChild && model.isAdmin && !model.service.isDemo {
                                Button("Connect device") { connect(member) }.tint(CS.Palette.violet)
                            }
                        }
                        .contextMenu {
                            if member.isChild && model.isAdmin && !model.service.isDemo {
                                Button("Connect a device", systemImage: "iphone.and.arrow.forward") { connect(member) }
                            }
                        }
                    }
                }

                if model.isAdmin {
                    Section {
                        Button { showingInvite = true } label: { Label("Invite an adult", systemImage: "envelope") }
                        if model.household?.mode == .family {
                            Button { showingChild = true } label: { Label("Add a child profile", systemImage: "person.badge.plus") }
                        }
                    } footer: {
                        Text("Children don't need an email. A parent or guardian manages their profile.")
                    }
                }

                if !model.invitations.isEmpty {
                    Section("Open invites") {
                        ForEach(model.invitations) { invite in
                            VStack(alignment: .leading) {
                                Text(invite.email)
                                Text(invite.isExpired ? "Expired" : "\(invite.role.title), expires \(invite.expiresAt.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.caption).foregroundStyle(invite.isExpired ? CS.error : CS.muted)
                            }
                            .swipeActions {
                                Button("Revoke", role: .destructive) {
                                    Task { await model.perform(success: "Invite revoked.") { try await model.service.revokeInvitation(id: invite.id) } }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Team")
            .refreshable { await model.refresh() }
            .sheet(isPresented: $showingInvite) { InviteView() }
            .sheet(isPresented: $showingChild) { AddChildView() }
            .sheet(item: $pairingCode) { pairing in
                VStack(spacing: CS.Space.l) {
                    Text("Connect \(pairing.name)'s device").font(.title2.bold())
                    Text(pairing.code)
                        .font(.system(size: 44, weight: .heavy, design: .rounded).monospacedDigit())
                        .tracking(6)
                        .textSelection(.enabled)
                    Text("On their device, open Chore Score, tap \"I'm a kid and I have a code from my parent\", and enter this code. It works once and expires in 15 minutes.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(CS.muted)
                    Button("Done") { pairingCode = nil }.buttonStyle(.csPrimary)
                }
                .padding(CS.Space.xl)
                .presentationDetents([.medium])
            }
            .confirmationDialog("Remove \(removing?.displayName ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                                titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    if let member = removing {
                        Task { await model.perform(success: "\(member.displayName) was removed.") { try await model.service.removeMember(id: member.id) } }
                    }
                }
            } message: {
                Text("Their open tasks are canceled. Approved history and points stay in the audit trail.")
            }
        }
    }

    private func connect(_ member: Member) {
        Task {
            if let code = await model.perform({ try await model.service.createChildPairingCode(childID: member.id) }) {
                pairingCode = PairingCode(name: member.displayName, code: code)
            }
        }
    }

    private func canRemove(_ member: Member) -> Bool {
        guard let me = model.me, Permissions.canInvite(me) else { return false }
        if member.role == .owner || member.id == me.id { return false }
        return !(me.role == .coAdmin && member.role == .coAdmin)
    }
}

struct InviteView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var role: MemberRole = .adult
    @State private var created: Invitation?

    var body: some View {
        NavigationStack {
            if let created, let code = created.shareCode {
                VStack(alignment: .leading, spacing: CS.Space.l) {
                    Text("Invite ready").font(.title2.bold())
                    Text("Send this code to \(created.email). They sign in with that email, tap Join with an invite code, and paste it. It expires in 7 days.")
                        .foregroundStyle(CS.muted)
                    Text(code).font(.callout.monospaced()).textSelection(.enabled).padding(CS.Space.m)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(CS.surface, in: RoundedRectangle(cornerRadius: CS.Radius.button))
                    ShareLink(item: "Join my Chore Score board! Sign in with \(created.email) and use this invite code: \(code)") {
                        Label("Share invite", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.csPrimary)
                    Button("Done") { dismiss() }.buttonStyle(.csSecondary)
                    Spacer()
                }
                .padding(CS.Space.xl)
            } else {
            Form {
                Section {
                    TextField("Email", text: $email)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Picker("Role", selection: $role) {
                        Text("Adult").tag(MemberRole.adult)
                        Text("Co-admin").tag(MemberRole.coAdmin)
                    }
                } footer: {
                    Text("Invites expire after 7 days and only work for this email address. You'll get a code to share.")
                }
            }
            .navigationTitle("Invite an adult")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        Task {
                            created = await model.perform(success: "Invite created.", { try await model.service.inviteAdult(email: email, role: role) })
                        }
                    }
                    .disabled(email.isEmpty)
                }
            }
            }
        }
    }
}

struct AddChildView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var ageBand: AgeBand = .age8to12
    @State private var consent = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("First name or nickname", text: $name)
                    Picker("Age", selection: $ageBand) {
                        ForEach(AgeBand.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } footer: {
                    Text("We only keep a display name and an age range. No email, photo or location.")
                }
                Section {
                    Toggle("I'm this child's parent or guardian and I consent to creating this profile.", isOn: $consent)
                } footer: {
                    Text("Demo only: production uses a verified parental consent step before any child data is collected.")
                }
            }
            .navigationTitle("Add a child")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        Task {
                            if await model.perform(success: "\(name) joined the board.", {
                                try await model.service.addChildProfile(displayName: name, ageBand: ageBand, guardianConsent: consent)
                            }) != nil {
                                dismiss()
                            }
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || !consent)
                }
            }
        }
    }
}
