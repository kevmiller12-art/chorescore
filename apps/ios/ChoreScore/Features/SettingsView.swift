import SwiftUI
import ChoreScoreKit

struct SettingsView: View {
    var showsDone = true
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false
    @State private var showingAudit = false

    var body: some View {
        Form {
            if let me = model.me {
                Section {
                    HStack(spacing: CS.Space.m) {
                        MemberAvatar(member: me, size: 48)
                        VStack(alignment: .leading) {
                            Text(me.displayName).font(.headline)
                            Text("\(me.role.title) on \(model.household?.name ?? "")").font(.subheadline).foregroundStyle(CS.muted)
                        }
                    }
                }
            }

            if let household = model.household, let me = model.me, Permissions.canManageHousehold(me) {
                Section {
                    if household.mode != .individual {
                        Toggle("Adults can approve tasks", isOn: Binding(
                            get: { household.adultsCanApprove },
                            set: { value in Task { await model.perform { try await model.service.updateApprovalSettings(adultsCanApprove: value, selfApprovalAllowed: household.selfApprovalAllowed) } } }))
                    }
                    Toggle("Adults can approve their own tasks", isOn: Binding(
                        get: { household.selfApprovalAllowed },
                        set: { value in Task { await model.perform { try await model.service.updateApprovalSettings(adultsCanApprove: household.adultsCanApprove, selfApprovalAllowed: value) } } }))
                } header: {
                    Text("Approval rules")
                } footer: {
                    Text("Children can never approve their own tasks.")
                }
            }

            if model.isAdmin {
                Section {
                    Button("Audit trail") { showingAudit = true }
                }
            }

            Section("Privacy") {
                Label("No ads and no tracking in child profiles.", systemImage: "hand.raised.fill")
                Label("Points have no cash value.", systemImage: "info.circle")
                Button("Delete my account", role: .destructive) { confirmingDelete = true }
            }

            if model.service.isDemo {
                Section {
                    Button("Switch demo profile") { Task { await model.signOut() } }
                    if model.hasLiveBackend {
                        Button("Back to my account") { Task { await model.leaveDemo() } }
                    }
                } footer: {
                    Text("Sample data. It lives only on this device and resets when the app restarts.")
                }
            } else {
                Section {
                    Button("Switch board") { Task { await model.signOut() } }
                    Button("Sign out") { Task { await model.signOutAccount() } }
                }
            }
        }
        .navigationTitle("Settings")
        .toolbar {
            if showsDone {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .sheet(isPresented: $showingAudit) { AuditView() }
        .confirmationDialog("Delete your account?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete account", role: .destructive) {
                Task {
                    await model.perform { try await model.service.deleteAccount() }
                    await model.signOut()
                }
            }
        } message: {
            Text(model.me?.role == .owner ? "As the owner, this closes the board for everyone." : "You'll leave this board and lose access to its data.")
        }
    }
}

struct AuditView: View {
    @Environment(AppModel.self) private var model
    @State private var events: [AuditEvent] = []

    var body: some View {
        NavigationStack {
            List(events) { event in
                VStack(alignment: .leading) {
                    Text(event.action).font(.body.monospaced())
                    Text("\(model.member(event.actorID)?.displayName ?? "Former member") · \(event.at.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(CS.muted)
                }
            }
            .navigationTitle("Audit trail")
            .navigationBarTitleDisplayMode(.inline)
            .task { events = (try? await model.service.auditLog()) ?? [] }
        }
    }
}

struct InboxView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if model.inbox.isEmpty {
                    EmptyStateView(symbol: "bell", title: "No notifications yet.")
                } else {
                    List(model.inbox) { item in
                        HStack(alignment: .top) {
                            Circle().fill(item.readAt == nil ? CS.reward : Color.clear).frame(width: 8, height: 8).padding(.top, 6)
                            VStack(alignment: .leading) {
                                Text(item.message)
                                Text(item.createdAt.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(CS.muted)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel((item.readAt == nil ? "Unread. " : "") + item.message)
                    }
                }
            }
            .navigationTitle("Notifications")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onDisappear { Task { await model.perform { try await model.service.markInboxRead() } } }
        }
    }
}
