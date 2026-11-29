import SwiftUI
import ChoreScoreKit

struct RewardEditorView: View {
    let reward: Reward?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var details = ""
    @State private var category: RewardCategory = .custom
    @State private var cost = 500
    @State private var adultsOnly = false
    @State private var limited = false
    @State private var quantity = 1
    @State private var fulfillment = ""
    @State private var everyone = true
    @State private var eligible: Set<UUID> = []
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Reward") {
                    TextField("Name", text: $name)
                    TextField("Description (optional)", text: $details, axis: .vertical).lineLimit(1...4)
                    Picker("Category", selection: $category) {
                        ForEach(RewardCategory.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }
                    Stepper(value: $cost, in: 10...100_000, step: cost < 1_000 ? 10 : 250) {
                        HStack { Text("Cost"); Spacer(); Text(cost.pts).monospacedDigit().foregroundStyle(CS.muted) }
                    }
                }
                Section("Who can redeem") {
                    Toggle("Adults only", isOn: $adultsOnly)
                    Toggle("Everyone eligible", isOn: $everyone)
                    if !everyone {
                        ForEach(model.members.filter { !adultsOnly || !$0.isChild }) { member in
                            Toggle(member.displayName, isOn: Binding(
                                get: { eligible.contains(member.id) },
                                set: { isOn in if isOn { eligible.insert(member.id) } else { eligible.remove(member.id) } }))
                        }
                    }
                }
                Section("Availability") {
                    Toggle("Limited quantity", isOn: $limited)
                    if limited { Stepper("\(quantity) available", value: $quantity, in: 0...100) }
                    TextField("How it's fulfilled (optional)", text: $fulfillment, axis: .vertical).lineLimit(1...3)
                }
                Section {
                    EmptyView()
                } footer: {
                    Text("\(BrandCopy.householdFunded) Cost changes apply to future requests only. Keep relationship rewards mutual and never about obligations.")
                }
            }
            .navigationTitle(reward == nil ? "New reward" : "Edit reward")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(saving || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard let reward else { return }
        name = reward.name
        details = reward.details
        category = reward.category
        cost = reward.cost
        adultsOnly = reward.adultsOnly
        limited = reward.quantityRemaining != nil
        quantity = reward.quantityRemaining ?? 1
        fulfillment = reward.fulfillmentNotes
        everyone = reward.eligibleMemberIDs == nil
        eligible = Set(reward.eligibleMemberIDs ?? [])
    }

    private func save() {
        var updated = reward ?? Reward(householdID: model.household?.id ?? UUID(), name: name, category: category, cost: cost)
        updated.name = name
        updated.details = details
        updated.category = category
        updated.cost = cost
        updated.adultsOnly = adultsOnly
        updated.quantityRemaining = limited ? quantity : nil
        updated.fulfillmentNotes = fulfillment
        updated.eligibleMemberIDs = everyone ? nil : Array(eligible)
        let toSave = updated
        saving = true
        Task {
            let saved = await model.perform(success: "Reward saved.") { try await model.service.saveReward(toSave) }
            saving = false
            if saved != nil { dismiss() }
        }
    }
}
