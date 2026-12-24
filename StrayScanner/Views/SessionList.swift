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

}

struct SessionList: View {
    @StateObject private var viewModel = SessionListViewModel()
    @State private var showingSettings = false
    @State private var showingNewSession = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(viewModel.sessionsByDay, id: \.day) { group in
                    Section {
                        ForEach(group.sessions, id: \.objectID) { recording in
                            NavigationLink(destination: SessionDetailView(recording: recording)) {
                                SessionRow(session: recording)
                            }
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
            .overlay {
                if viewModel.sessions.isEmpty {
                    ContentUnavailableView("No Recordings", systemImage: "cube.transparent",
                        description: Text("Record a session, and it will appear here."))
                }
            }
            .safeAreaInset(edge: .bottom) {
                newRecordingButton
            }
            .navigationTitle("Recordings")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: { showingSettings = true }) {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .onAppear(perform: refresh)
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView()
        }
        .fullScreenCover(isPresented: $showingNewSession, onDismiss: refresh) {
            NewSessionView()
        }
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
        .glassCapsule(interactive: true)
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
