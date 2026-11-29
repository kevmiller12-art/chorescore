import SwiftUI
import ChoreScoreKit

/// Welcome and sign-in. In demo mode, sign-in means choosing a sample profile. Sign in with Apple and email
/// arrive with the Supabase backend.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var profiles: [DemoProfile] = []
    @State private var showingSetup = false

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

                    DemoBanner()

                    VStack(alignment: .leading, spacing: CS.Space.m) {
                        Text(BrandCopy.welcome).font(.title2.bold()).foregroundStyle(.white)
                        Text("Pick a sample profile to explore, or start your own board.")
                            .foregroundStyle(.white.opacity(0.75))
                        ForEach(groupedNames, id: \.self) { name in
                            Text(name.uppercased())
                                .font(.caption.weight(.bold)).tracking(1.2)
                                .foregroundStyle(CS.Palette.lime)
                                .padding(.top, CS.Space.s)
                            ForEach(profiles.filter { $0.householdName == name }) { profile in
                                Button {
                                    Task { await model.signIn(profile.member.id) }
                                } label: {
                                    HStack(spacing: CS.Space.m) {
                                        MemberAvatar(member: profile.member, size: 40)
                                        VStack(alignment: .leading) {
                                            Text(profile.member.displayName).font(.headline).foregroundStyle(.white)
                                            Text(profile.member.role.title + (profile.member.ageBand.map { ", \($0.rawValue)" } ?? ""))
                                                .font(.subheadline).foregroundStyle(.white.opacity(0.7))
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").foregroundStyle(.white.opacity(0.5))
                                    }
                                    .padding(CS.Space.m)
                                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: CS.Radius.button))
                                }
                                .accessibilityLabel("Sign in as \(profile.member.displayName), \(profile.member.role.title)")
                            }
                        }
                    }

                    Button("Start a new board") { showingSetup = true }
                        .buttonStyle(.csPrimary)
                    if model.hasLiveBackend {
                        Button("Back to sign in") { Task { await model.leaveDemo() } }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CS.Palette.lime)
                            .frame(maxWidth: .infinity)
                    }
                    Color.clear.frame(height: CS.Space.xxl)
                }
                .padding(.horizontal, CS.Space.xl)
            }
            .background(CS.Palette.navy.ignoresSafeArea())
            .sheet(isPresented: $showingSetup) { BoardSetupView() }
            .task { profiles = await model.service.demoProfiles() }
        }
        .preferredColorScheme(nil)
    }

    private var groupedNames: [String] {
        var seen: [String] = []
        for profile in profiles where !seen.contains(profile.householdName) { seen.append(profile.householdName) }
        return seen
    }
}

struct BoardSetupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var mode: HouseholdMode = .family
    @State private var name = ""
    @State private var ownerName = ""
    @State private var timeZoneID = TimeZone.current.identifier
    @State private var starter = true
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Board type") {
                    Picker("Board type", selection: $mode) {
                        ForEach(HouseholdMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Text(mode.blurb).font(.subheadline).foregroundStyle(CS.muted)
                }
                Section("Details") {
                    TextField("Board name", text: $name)
                        .textInputAutocapitalization(.words)
                    TextField("Your name", text: $ownerName)
                        .textContentType(.givenName)
                    Picker("Time zone", selection: $timeZoneID) {
                        ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0).tag($0) }
                    }
                }
                Section {
                    Toggle("Add starter tasks and rewards", isOn: $starter)
                } footer: {
                    Text("You can invite others later from the Team tab.")
                }
            }
            .navigationTitle("New board")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        saving = true
                        Task {
                            if await model.createBoard(name: name, mode: mode, ownerName: ownerName, timeZoneID: timeZoneID, starter: starter) {
                                dismiss()
                            }
                            saving = false
                        }
                    }
                    .disabled(saving || name.trimmingCharacters(in: .whitespaces).isEmpty || ownerName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
