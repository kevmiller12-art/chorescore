import SwiftUI
import ChoreScoreKit

/// Create a task from the library or from scratch, and assign it.
struct TaskEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var templateID: UUID?
    @State private var title = ""
    @State private var category: TaskCategory = .household
    @State private var effort: Effort = .everyday
    @State private var points = 30
    @State private var checklistText = ""
    @State private var autoApprove = false
    @State private var assigneeID: UUID?
    @State private var recurrence: Recurrence = .once
    @State private var startDate = Date()
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section("From the library") {
                    Picker("Task", selection: $templateID) {
                        Text("New custom task").tag(UUID?.none)
                        ForEach(model.templates) { template in
                            Text("\(template.title) (\(template.defaultPoints))").tag(UUID?.some(template.id))
                        }
                    }
                }

                if templateID == nil {
                    Section("Task") {
                        TextField("Title", text: $title)
                        Picker("Category", selection: $category) {
                            ForEach(TaskCategory.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                        }
                        Picker("Effort", selection: $effort) {
                            ForEach(Effort.allCases, id: \.self) { effort in
                                Text("\(effort.title) (\(effort.suggestedRange.lowerBound)-\(effort.suggestedRange.upperBound))").tag(effort)
                            }
                        }
                        .onChange(of: effort) { _, newValue in
                            points = newValue.suggestedRange.lowerBound + (newValue.suggestedRange.upperBound - newValue.suggestedRange.lowerBound) / 2
                        }
                        Stepper(value: $points, in: 5...5_000, step: 5) {
                            HStack { Text("Points"); Spacer(); Text(points.pts).monospacedDigit().foregroundStyle(CS.muted) }
                        }
                        TextField("Checklist, one step per line (optional)", text: $checklistText, axis: .vertical)
                            .lineLimit(2...6)
                        Toggle("Approve automatically", isOn: $autoApprove)
                    }
                }

                Section("Assign") {
                    Picker("Who", selection: $assigneeID) {
                        Text("Choose someone").tag(UUID?.none)
                        ForEach(model.members) { member in
                            Text(member.displayName).tag(UUID?.some(member.id))
                        }
                    }
                    Picker("Repeats", selection: $recurrence) {
                        ForEach(Recurrence.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    DatePicker(recurrence == .once ? "Due" : "Starts", selection: $startDate, in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                }

                Section {
                    EmptyView()
                } footer: {
                    Text("Suggested points are a guide, not a wage rate. Changes to a repeating task only affect future, unsubmitted days.")
                }
            }
            .navigationTitle("New task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Assign") { save() }.disabled(!canSave || saving)
                }
            }
        }
    }

    private var canSave: Bool {
        assigneeID != nil && (templateID != nil || !title.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    private func save() {
        guard let assigneeID else { return }
        saving = true
        Task {
            let assigned = await model.perform(success: "Task assigned.") {
                var chosen = templateID
                if chosen == nil {
                    let checklist = checklistText.split(separator: "\n").map(String.init)
                    let template = try await model.service.saveTemplate(TaskTemplate(
                        householdID: model.household?.id ?? UUID(), title: title, category: category, defaultPoints: points,
                        checklist: checklist, approvalPolicy: autoApprove ? .autoApprove : .requiresApproval))
                    chosen = template.id
                }
                return try await model.service.assignTask(templateID: chosen!, assigneeID: assigneeID, recurrence: recurrence,
                                                          startDate: startDate, pointsOverride: nil)
            }
            saving = false
            if assigned != nil { dismiss() }
        }
    }
}
