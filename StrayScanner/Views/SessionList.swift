//
//  SessionList.swift
//  Stray Scanner
//
//  Created by Kenneth Blomqvist on 11/15/20.
//  Copyright © 2020 Stray Robots. All rights reserved.
//

import SwiftUI
import CoreData

class SessionListViewModel: ObservableObject {
    private var dataContext: NSManagedObjectContext?
    @Published var sessions: [Recording] = []
    /// The size of each recording in bytes. Missing until it is known.
    @Published private(set) var sizes: [NSManagedObjectID: Int64] = [:]

    init() {
        guard let appDelegate = UIApplication.shared.delegate as? AppDelegate else { return }
        dataContext = appDelegate.persistentContainer.viewContext
        self.sessions = []
        NotificationCenter.default.addObserver(self, selector: #selector(sessionsChanged), name: NSNotification.Name("sessionsChanged"), object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func fetchSessions() {
        let request = NSFetchRequest<NSManagedObject>(entityName: "Recording")
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: false)]
        do {
            let fetched: [NSManagedObject] = try dataContext?.fetch(request) ?? []
            sessions = fetched.map { session in
                return session as! Recording
            }

        } catch let error as NSError {
            print("Something went wrong. Error: \(error), \(error.userInfo)")
        }
    }

    /// The sessions grouped by the day they were recorded on, newest first.
    var sessionsByDay: [(day: Date, sessions: [Recording])] {
        let groups = Dictionary(grouping: sessions) { session in
            Calendar.current.startOfDay(for: session.createdAt ?? .distantPast)
        }
        return groups.sorted { $0.key > $1.key }.map { (day: $0.key, sessions: $0.value) }
    }

    @objc func sessionsChanged() {
        fetchSessions()
    }

    /// Measures the recordings that have no size yet, newest first.
    @MainActor
    func loadSizes() async {
        for session in sessions where sizes[session.objectID] == nil {
            guard !Task.isCancelled else { return }
            guard !session.isDeleted, let directory = session.directoryPath() else { continue }
            let id = session.objectID
            if let size = await RecordingSizes.shared.size(of: directory) {
                sizes[id] = size
            }
        }
    }

    /// The size of the recordings together, or nil if it isn't known for all of them.
    func totalSize(_ recordings: [Recording]) -> Int64? {
        let known = recordings.compactMap { sizes[$0.objectID] }
        return known.count == recordings.count ? known.reduce(0, +) : nil
    }

    func delete(_ recordings: [Recording]) {
        Recording.delete(recordings)
        fetchSessions()
    }

}

struct SessionList: View {
    @StateObject private var viewModel = SessionListViewModel()
    @State private var showingInfo = false
    @State private var showingNewSession = false
    @State private var editMode = EditMode.inactive
    @State private var selection = Set<NSManagedObjectID>()
    @State private var recordingsToDelete: [Recording] = []
    @State private var showingDeleteAlert = false

    var body: some View {
        NavigationStack {
            // Without a selection otherwise, because the opened row would stay highlighted after going back.
            List(selection: isSelecting ? $selection : nil) {
                ForEach(viewModel.sessionsByDay, id: \.day) { group in
                    Section {
                        ForEach(group.sessions, id: \.objectID) { recording in
                            row(recording)
                        }
                    } header: {
                        Text(dayTitle(group.day))
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Color.primary)
                            .textCase(nil)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .overlay {
                if viewModel.sessions.isEmpty {
                    ContentUnavailableView("No Recordings", systemImage: "cube.transparent",
                        description: Text("Record a session, and it will appear here."))
                }
            }
            .safeAreaInset(edge: .bottom) {
                if isSelecting {
                    deleteButton
                } else {
                    newRecordingButton
                }
            }
            .navigationTitle(title)
            .navigationDestination(for: Recording.self) { SessionDetailView(recording: $0) }
            .toolbar { toolbar }
            .environment(\.editMode, $editMode)
            .onAppear(perform: refresh)
            .task(id: viewModel.sessions.map(\.objectID)) { await viewModel.loadSizes() }
            .onChange(of: viewModel.sessions) { _, sessions in
                selection.formIntersection(sessions.map(\.objectID))
                if sessions.isEmpty {
                    stopSelecting()
                }
            }
            .alert(deleteTitle, isPresented: $showingDeleteAlert) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive, action: deleteRecordings)
            } message: {
                Text(deleteMessage)
            }
        }
        .sheet(isPresented: $showingInfo) {
            InformationView()
        }
        .fullScreenCover(isPresented: $showingNewSession, onDismiss: refresh) {
            NewSessionView()
        }
    }

    private var isSelecting: Bool {
        return editMode.isEditing
    }

    private var title: String {
        guard isSelecting else { return "Recordings" }
        return selection.isEmpty ? "Select Recordings" : "\(selection.count) Selected"
    }

    private func row(_ recording: Recording) -> some View {
        // A link with a destination instead of a value would be greyed out while selecting.
        NavigationLink(value: recording) {
            SessionRow(session: recording, size: viewModel.sizes[recording.objectID])
        }
        .accessibilityIdentifier("recording")
        .listRowInsets(EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 16))
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // Without the destructive role, because that would remove the row before the user confirms.
            Button(action: { confirmDeleting([recording]) }) {
                Label("Delete", systemImage: "trash")
            }
            .tint(.red)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                Button(allSelected ? "Deselect All" : "Select All") {
                    selection = allSelected ? [] : Set(viewModel.sessions.map(\.objectID))
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", action: stopSelecting)
            }
        } else {
            if !viewModel.sessions.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Select") {
                        withAnimation { editMode = .active }
                    }
                }
            }
            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: { showingInfo = true }) {
                    Image(systemName: "info.circle")
                }
                .accessibilityLabel("About")
            }
        }
    }

    private var allSelected: Bool {
        return selection.count == viewModel.sessions.count
    }

    private var selectedRecordings: [Recording] {
        return viewModel.sessions.filter { selection.contains($0.objectID) }
    }

    private var deleteButton: some View {
        Button(action: { confirmDeleting(selectedRecordings) }) {
            HStack(spacing: 10) {
                Image(systemName: "trash")
                Text(deleteButtonTitle)
            }
            .font(.headline)
            .foregroundStyle(selection.isEmpty ? Color.secondary : Color.red)
            .padding(.leading, 22)
            .padding(.trailing, 26)
            .frame(height: 56)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glass(in: Capsule(), interactive: true)
        .disabled(selection.isEmpty)
        .padding(.bottom, 8)
    }

    private var deleteButtonTitle: String {
        guard !selection.isEmpty else { return "Delete" }
        let size = viewModel.totalSize(selectedRecordings).map { " · \($0.fileSizeText)" } ?? ""
        return "Delete \(selection.count)\(size)"
    }

    private var deleteTitle: String {
        return recordingsToDelete.count > 1 ? "Delete \(recordingsToDelete.count) recordings?" : "Delete this recording?"
    }

    private var deleteMessage: String {
        let frees = viewModel.totalSize(recordingsToDelete).map { "This frees \($0.fileSizeText). " } ?? ""
        return frees + (recordingsToDelete.count > 1
            ? "The videos and all their scan data are removed from this iPhone."
            : "The video and all its scan data are removed from this iPhone.")
    }

    private func confirmDeleting(_ recordings: [Recording]) {
        recordingsToDelete = recordings
        showingDeleteAlert = true
    }

    private func deleteRecordings() {
        withAnimation {
            viewModel.delete(recordingsToDelete)
            stopSelecting()
        }
    }

    private func stopSelecting() {
        withAnimation { editMode = .inactive }
        selection = []
    }

    private var newRecordingButton: some View {
        Button(action: { showingNewSession = true }) {
            HStack(spacing: 12) {
                Circle().fill(Color.red).frame(width: 22, height: 22)
                Text("New Recording").font(.headline)
            }
            .padding(.leading, 20)
            .padding(.trailing, 26)
            .frame(height: 56)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glass(in: Capsule(), interactive: true)
        .padding(.bottom, 8)
    }

    private func refresh() {
        viewModel.fetchSessions()
        let delegate = UIApplication.shared.delegate as? AppDelegate
        delegate?.appDaemon?.removeDeletedEntries()
    }

    private func dayTitle(_ day: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: day)
    }
}

struct SessionList_Previews: PreviewProvider {
    static var previews: some View {
        SessionList()
    }
}
