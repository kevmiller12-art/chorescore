import SwiftUI
import ChoreScoreKit

struct TasksView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case today = "Today", upcoming = "Upcoming", submitted = "Pending", returned = "Returned", done = "Done"
        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var model
    @State private var filter: Filter = .today
    @State private var onlyMine = false
    @State private var search = ""
    @State private var showingEditor = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Filter", selection: $filter) {
                        ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    if model.isAdmin {
                        Toggle("Only my tasks", isOn: $onlyMine)
                    }
                }
                Section {
                    if filtered.isEmpty {
                        EmptyStateView(symbol: "checkmark.circle.fill", title: filter == .today ? BrandCopy.emptyTasks : "Nothing here right now.")
                            .listRowBackground(Color.clear)
                    }
                    ForEach(filtered) { task in
                        NavigationLink(value: TaskRoute(id: task.id)) {
                            TaskRow(task: task, assignee: model.isAdmin ? model.member(task.assigneeID) : nil)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(CS.background.ignoresSafeArea())
            .navigationTitle("Tasks")
            .searchable(text: $search, prompt: "Search tasks")
            .refreshable { await model.refresh() }
            .navigationDestination(for: TaskRoute.self) { TaskDetailView(taskID: $0.id) }
            .toolbar {
                if model.isAdmin {
                    ToolbarItem(placement: .primaryAction) {
                        Button { showingEditor = true } label: { Label("New task", systemImage: "plus") }
                    }
                }
            }
            .sheet(isPresented: $showingEditor) { TaskEditorView() }
        }
    }

    private var filtered: [TaskOccurrence] {
        let calendar = Calendar.current
        var list = (model.isAdmin && !onlyMine) ? model.tasks : model.myTasks
        switch filter {
        case .today:
            list = list.filter { $0.status.isOpen && (calendar.isDateInToday($0.dueAt) || $0.isOverdue) }
        case .upcoming:
            list = list.filter { $0.status.isOpen && $0.dueAt > Date() && !calendar.isDateInToday($0.dueAt) }
        case .submitted:
            list = list.filter { $0.status == .submitted }
        case .returned:
            list = list.filter { $0.status == .returned }
        case .done:
            list = list.filter { $0.status == .approved }.sorted { ($0.reviewedAt ?? $0.dueAt) > ($1.reviewedAt ?? $1.dueAt) }
        }
        let query = search.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            list = list.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.category.title.localizedCaseInsensitiveContains(query) }
        }
        return list
    }
}

struct TaskDetailView: View {
    let taskID: UUID
    @Environment(AppModel.self) private var model
    @State private var checklist: [ChecklistItem] = []
    @State private var note = ""
    @State private var returnReason = ""
    @State private var showingReturn = false
    @State private var showingCancel = false
    @State private var working = false
    /// One key per intent, reused on retry so a double tap or timeout can't double-submit.
    @State private var submitKey = UUID().uuidString
    @State private var reviewKey = UUID().uuidString

    private var task: TaskOccurrence? { model.tasks.first { $0.id == taskID } }

    var body: some View {
        Group {
            if let task {
                content(task)
            } else {
                EmptyStateView(symbol: "questionmark.circle", title: "This task isn't available.")
            }
        }
        .background(CS.background.ignoresSafeArea())
        .navigationTitle(task?.title ?? "Task")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if let task { checklist = task.checklist } }
        .onChange(of: task?.version) { _, _ in
            if let task { checklist = task.checklist }
        }
    }

    @ViewBuilder
    private func content(_ task: TaskOccurrence) -> some View {
        let isMine = task.assigneeID == model.me?.id
        let canReview = model.me.flatMap { me in model.household.map { Permissions.canReview(me, assigneeID: task.assigneeID, household: $0) } } ?? false
        ScrollView {
            VStack(alignment: .leading, spacing: CS.Space.xl) {
                VStack(alignment: .leading, spacing: CS.Space.m) {
                    HStack {
                        Label(task.category.title, systemImage: task.category.symbol).font(.subheadline.weight(.semibold)).foregroundStyle(CS.muted)
                        Spacer()
                        PointsChip(points: task.points)
                    }
                    Text(task.title).font(.largeTitle.weight(.heavy)).foregroundStyle(CS.foreground)
                    HStack(spacing: CS.Space.l) {
                        StatusBadge(status: task.status, isOverdue: task.isOverdue)
                        Label(task.dueAt.formatted(.dateTime.weekday(.wide).month().day()), systemImage: "calendar")
                            .font(.caption.weight(.semibold)).foregroundStyle(CS.muted)
                        if let assignee = model.member(task.assigneeID), !isMine {
                            Label(assignee.displayName, systemImage: "person").font(.caption.weight(.semibold)).foregroundStyle(CS.muted)
                        }
                    }
                    if task.isOverdue { Text(BrandCopy.overdue).font(.subheadline).foregroundStyle(CS.muted) }
                    if !task.details.isEmpty { Text(task.details).foregroundStyle(CS.foreground) }
                }

                if let reason = task.returnReason, task.status == .returned {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(BrandCopy.returned, systemImage: "arrow.uturn.backward.circle.fill").font(.headline).foregroundStyle(CS.error)
                        Text(reason).foregroundStyle(CS.foreground)
                    }
                    .csCard()
                }

                if !checklist.isEmpty {
                    VStack(alignment: .leading, spacing: CS.Space.s) {
                        SectionHeader(title: "Checklist", trailing: "\(checklist.filter(\.done).count)/\(checklist.count)")
                        ForEach($checklist) { $item in
                            Toggle(isOn: $item.done) { Text(item.title) }
                                .toggleStyle(ChecklistToggleStyle())
                                .disabled(!(isMine && task.status.isOpen))
                        }
                    }
                    .csCard()
                }

                if isMine && task.status.isOpen {
                    VStack(alignment: .leading, spacing: CS.Space.m) {
                        TextField("Add a short note (optional)", text: $note, axis: .vertical)
                            .lineLimit(2...4)
                            .padding(CS.Space.m)
                            .background(CS.surface, in: RoundedRectangle(cornerRadius: CS.Radius.button))
                            .overlay(RoundedRectangle(cornerRadius: CS.Radius.button).stroke(CS.border))
                        Button {
                            submit(task)
                        } label: {
                            if working { ProgressView() } else { Text(task.status == .returned ? "Resubmit" : "Mark as done") }
                        }
                        .buttonStyle(.csPrimary)
                        .disabled(working || !checklist.allSatisfy(\.done))
                        if task.approvalPolicy == .requiresApproval {
                            Text("Points stay pending until someone approves.").font(.caption).foregroundStyle(CS.muted)
                        }
                    }
                }

                if task.status == .submitted {
                    VStack(alignment: .leading, spacing: CS.Space.s) {
                        Label(isMine ? BrandCopy.taskSubmitted : "Submitted for review", systemImage: "hourglass")
                            .font(.headline).foregroundStyle(CS.reward)
                        if let note = task.note { Text("“\(note)”").foregroundStyle(CS.foreground) }
                        if let submitted = task.submittedAt {
                            Text("Submitted \(submitted.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(CS.muted)
                        }
                    }
                    .csCard()

                    if canReview {
                        HStack(spacing: CS.Space.m) {
                            Button("Return") { showingReturn = true }.buttonStyle(.csSecondary)
                            Button { approve(task) } label: {
                                if working { ProgressView() } else { Text("Approve +\(task.points)") }
                            }
                            .buttonStyle(.csPrimary)
                        }
                        .disabled(working)
                    }
                }

                if task.status == .approved {
                    Label(isMine ? BrandCopy.approved : "Approved. Points posted.", systemImage: "checkmark.seal.fill")
                        .font(.headline).foregroundStyle(CS.success).csCard()
                }

                if !task.history.isEmpty {
                    VStack(alignment: .leading, spacing: CS.Space.s) {
                        SectionHeader(title: "History")
                        ForEach(task.history) { entry in
                            HStack(alignment: .top) {
                                StatusBadge(status: entry.status)
                                Spacer()
                                VStack(alignment: .trailing) {
                                    Text(model.member(entry.actorID)?.displayName ?? "Someone").font(.caption.weight(.semibold))
                                    Text(entry.at.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(CS.muted)
                                }
                            }
                            if let message = entry.message { Text(message).font(.caption).foregroundStyle(CS.muted) }
                        }
                    }
                    .csCard()
                }

                if model.isAdmin && task.status.isOpen {
                    Button("Cancel this task", role: .destructive) { showingCancel = true }
                        .buttonStyle(.csDestructive)
                }
            }
            .padding(CS.Space.l)
        }
        .alert("Return with feedback", isPresented: $showingReturn) {
            TextField("What needs another pass?", text: $returnReason)
            Button("Return") { returnTask(task) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Keep it short and constructive.")
        }
        .confirmationDialog("Cancel this task?", isPresented: $showingCancel, titleVisibility: .visible) {
            Button("Cancel task", role: .destructive) {
                Task { await model.perform(success: "Task canceled.") { try await model.service.cancelTask(occurrenceID: task.id, expectedVersion: task.version) } }
            }
        }
    }

    private func submit(_ task: TaskOccurrence) {
        working = true
        Task {
            let result = await model.perform {
                try await model.service.submitTask(occurrenceID: task.id, expectedVersion: task.version, checklist: checklist,
                                                   note: note, idempotencyKey: submitKey)
            }
            if let result {
                model.show(result.status == .approved ? BrandCopy.approved : BrandCopy.taskSubmitted)
                if result.status == .approved { model.celebrate += 1 }
                submitKey = UUID().uuidString
                note = ""
            }
            working = false
        }
    }

    private func approve(_ task: TaskOccurrence) {
        working = true
        Task {
            if await model.perform(success: "Approved. \(task.points) points posted.", celebrate: true, {
                try await model.service.reviewTask(occurrenceID: task.id, decision: .approve, expectedVersion: task.version, idempotencyKey: reviewKey)
            }) != nil {
                reviewKey = UUID().uuidString
            }
            working = false
        }
    }

    private func returnTask(_ task: TaskOccurrence) {
        let reason = returnReason
        working = true
        Task {
            if await model.perform(success: "Returned with feedback.", {
                try await model.service.reviewTask(occurrenceID: task.id, decision: .returnTask(reason: reason), expectedVersion: task.version,
                                                   idempotencyKey: reviewKey)
            }) != nil {
                reviewKey = UUID().uuidString
                returnReason = ""
            }
            working = false
        }
    }
}

struct ChecklistToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: CS.Space.m) {
                Image(systemName: configuration.isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(configuration.isOn ? CS.success : CS.muted)
                configuration.label.foregroundStyle(CS.foreground).strikethrough(configuration.isOn, color: CS.muted)
                Spacer()
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "Done" : "Not done")
    }
}
