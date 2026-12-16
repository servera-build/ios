import SwiftUI

/// One installation's projects, laid out as the dashboard's Projects page: cards in as many columns
/// as the window holds (one on an iPhone, more on an iPad or an unfolded iPhone Duo), starred first.
struct InstallationView: View {
    let installation: Installation
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var projects: [ProjectSummary]?
    @State private var failure: String?
    @State private var query = ""
    @State private var addingAnother = false
    @State private var confirmUnpair = false
    @State private var offered: PairingLink?
    @State private var path: [ProjectSummary] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                content
                    .padding(.horizontal, sizeClass == .regular ? 32 : 16)
                    .padding(.bottom, 32)
                    .frame(maxWidth: 1240)
                    .frame(maxWidth: .infinity)
            }
            .background(Theme.bg)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.bg, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { switcher }
                ToolbarItem(placement: .topBarTrailing) { account }
            }
            .navigationDestination(for: ProjectSummary.self) { project in
                ProjectScreen(installation: installation, project: project)
            }
            .refreshable { await load() }
            .onChange(of: model.destination, initial: true) { follow() }
            .onChange(of: projects) { follow() }
            .task {
                // Keep the glance current while it is on screen.
                while !Task.isCancelled {
                    await load()
                    try? await Task.sleep(for: .seconds(15))
                }
            }
        }
        .tint(Theme.fg)
        .sheet(isPresented: $addingAnother) {
            WelcomeView(onLink: { link in
                addingAnother = false
                offered = link
            })
        }
        .sheet(item: $offered) { link in
            ConnectSheet(link: link)
        }
        .confirmationDialog("Unpair from \(installation.title)?", isPresented: $confirmUnpair, titleVisibility: .visible) {
            Button("Unpair", role: .destructive) {
                Task { await model.unpair(installation) }
            }
        } message: {
            Text("Connect again with a new code from the dashboard.")
        }
    }

    @ViewBuilder
    private var content: some View {
        if let projects {
            header(count: projects.count, failing: projects.filter { $0.failing > 0 }.count)
            if projects.isEmpty {
                ScreenMessage(title: "No projects yet", detail: "Projects made on the dashboard show here.")
                    .padding(.top, 80)
            } else {
                let shown = filtered(projects)
                let starred = shown.filter { $0.favorite == true }
                let others = shown.filter { $0.favorite != true }
                if shown.isEmpty {
                    ScreenMessage(title: "No match", detail: "No project is named like “\(query)”.")
                        .padding(.top, 60)
                } else if starred.isEmpty || others.isEmpty {
                    grid(shown)
                } else {
                    group("Favorites", starred)
                    group("Projects", others).padding(.top, 28)
                }
            }
        } else if let failure {
            header(count: nil, failing: 0)
            ScreenMessage(title: "Not loaded", detail: failure, action: ("Try Again", { Task { await load() } }))
                .padding(.top, 80)
        } else {
            header(count: nil, failing: 0)
            columns {
                ForEach(0..<3, id: \.self) { _ in ProjectCardSkeleton() }
            }
        }
    }

    private func header(count: Int?, failing: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Projects")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(Theme.fg)
                if let count {
                    Text("\(count)")
                        .font(.title.weight(.medium))
                        .foregroundStyle(Theme.fgSubtle)
                }
                Spacer()
                if failing > 0 {
                    HStack(spacing: 6) {
                        Circle().fill(Theme.danger).frame(width: 7, height: 7)
                        Text("\(failing) failing")
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.fgMuted)
                }
            }
            if let count, count > 4 { search }
        }
        .padding(.top, 8)
        .padding(.bottom, 20)
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.fgSubtle)
            TextField("Filter projects", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(Theme.fg)
            if !query.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(Theme.fgSubtle)
            }
        }
        .font(.body)
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(Theme.surface2, in: .rect(cornerRadius: Theme.control))
        .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
        .frame(maxWidth: sizeClass == .regular ? 320 : .infinity, alignment: .leading)
    }

    private func group(_ title: String, _ projects: [ProjectSummary]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.fgMuted)
                .padding(.horizontal, 4)
            grid(projects)
        }
    }

    private func grid(_ projects: [ProjectSummary]) -> some View {
        columns {
            ForEach(projects) { project in
                NavigationLink(value: project) {
                    ProjectCard(project: project, installation: installation) { toggleStar(project) }
                }
                .buttonStyle(PressableStyle())
            }
        }
    }

    private func columns<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 20, alignment: .top)],
                  spacing: sizeClass == .regular ? 20 : 14, content: content)
    }

    /// The installation, as the dashboard's bar shows the workspace: the mark and its name, a menu
    /// to switch to another or connect one more.
    private var switcher: some View {
        Menu {
            ForEach(model.installations) { other in
                Button {
                    model.select(other.id)
                } label: {
                    if other.id == installation.id {
                        Label(other.title, systemImage: "checkmark")
                    } else {
                        Text(other.title)
                    }
                }
            }
            Divider()
            Button("Connect Another", systemImage: "plus") { addingAnother = true }
        } label: {
            HStack(spacing: 10) {
                Mark(motion: .still)
                    .frame(width: 22, height: 22)
                    .foregroundStyle(Theme.fg)
                Rectangle().fill(Theme.borderStrong).frame(width: 1, height: 18)
                Text(installation.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.fgSubtle)
            }
            .fixedSize()
        }
        .accessibilityLabel("Installation \(installation.title)")
    }

    /// The person, as a round initial: who is signed in here, and unpairing.
    private var account: some View {
        Menu {
            Section("\(installation.userName) · \(installation.userEmail)") {
                Button("Unpair", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { confirmUnpair = true }
            }
        } label: {
            Text(String(installation.userName.prefix(1)).uppercased())
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.accentFg)
                .frame(width: 30, height: 30)
                .background(Theme.accent, in: .circle)
        }
        .accessibilityLabel("Account")
    }

    private func filtered(_ projects: [ProjectSummary]) -> [ProjectSummary] {
        let sorted = projects.sorted { $0.lastActivity > $1.lastActivity }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return sorted }
        return sorted.filter { $0.name.localizedCaseInsensitiveContains(q) || ($0.description ?? "").localizedCaseInsensitiveContains(q) }
    }

    private func toggleStar(_ project: ProjectSummary) {
        guard let index = projects?.firstIndex(where: { $0.id == project.id }) else { return }
        let on = !(project.favorite ?? false)
        withAnimation(.snappy) { projects?[index].favorite = on }
        Task {
            do {
                let path = "/projects/\(project.id.uuidString)/favorite"
                if on { try await installation.client().put(path) } else { try await installation.client().delete(path) }
            } catch {
                if let index = projects?.firstIndex(where: { $0.id == project.id }) {
                    withAnimation(.snappy) { projects?[index].favorite = !on }
                }
            }
        }
    }

    /// A notification or link names a project here: open it, once the projects are known. The
    /// project takes the rest of the way.
    private func follow() {
        guard let destination = model.destination, destination.installationID == installation.id else { return }
        guard let id = destination.projectID else { model.destination = nil; path = []; return }
        guard let projects else { return }
        guard let project = projects.first(where: { $0.id == id }) else { model.destination = nil; return }
        if path.first?.id != id { path = [project] }
    }

    private func load() async {
        do {
            let loaded: [ProjectSummary] = try await installation.client().get("/projects")
            projects = loaded
            failure = nil
        } catch let error as APIError where error.signedOut {
            // Unpaired from the dashboard: this installation is gone from the app too.
            model.forget(installation.id)
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            if projects == nil { failure = error.localizedDescription }
        }
    }
}
