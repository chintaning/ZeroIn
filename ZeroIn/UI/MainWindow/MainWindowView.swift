import SwiftData
import SwiftUI

enum SidebarDestination: Hashable {
    case today
    case allTasks
    case project(UUID)
    case history
}

private enum MainWindowSheet: Identifiable {
    case newProject
    case editProject(Project)
    case newTask

    var id: String {
        switch self {
        case .newProject: return "newProject"
        case .editProject(let project): return "editProject-\(project.id.uuidString)"
        case .newTask: return "newTask"
        }
    }
}

struct MainWindowView: View {
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme

    @Query(sort: [SortDescriptor(\Project.sortOrder), SortDescriptor(\Project.createdAt)])
    private var projects: [Project]

    @Query(filter: #Predicate<TaskItem> { !$0.isCompleted })
    private var incompleteTasks: [TaskItem]

    @State private var selection: SidebarDestination? = .today
    @State private var selectedTask: TaskItem?
    @State private var isSidebarCollapsed = false
    @State private var activeSheet: MainWindowSheet?
    @State private var projectToDelete: Project?
    @State private var showArchivedSection = false

    private var activeProjects: [Project] {
        projects.filter { !$0.isArchived }
    }

    private var archivedProjects: [Project] {
        projects.filter { $0.isArchived }
    }

    private var todayCount: Int {
        incompleteTasks.filter { $0.isIncludedInToday }.count
    }

    private var isInspectorVisible: Binding<Bool> {
        Binding(
            get: { selectedTask != nil && selection != .history },
            set: { isPresented in
                if !isPresented {
                    selectedTask = nil
                }
            }
        )
    }

    var body: some View {
        ZStack(alignment: .leading) {
            AmbientBoardBackground()

            ZStack(alignment: .trailing) {
                detailContent
                    .id(selection)
                    .transition(.opacity.combined(with: .scale(scale: 0.992)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.leading, isSidebarCollapsed ? 74 : 244)
                    .ignoresSafeArea(.container, edges: .top)
                    .animation(.snappy(duration: 0.22), value: selection)
                    .animation(.snappy(duration: 0.22), value: isSidebarCollapsed)

                if let selectedTask, selection != .history {
                    Color.black.opacity(colorScheme == .dark ? 0.35 : 0.12)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(.snappy(duration: 0.2)) {
                                self.selectedTask = nil
                            }
                        }
                        .transition(.opacity)

                    TaskDetailView(task: selectedTask) {
                        withAnimation(.snappy(duration: 0.2)) {
                            self.selectedTask = nil
                        }
                    }
                    .frame(width: 340)
                    .frame(maxHeight: .infinity)
                    .background(ZeroInUI.cardSurface(for: colorScheme))
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(ZeroInUI.hairlineBorder)
                            .frame(width: 1)
                    }
                    .shadow(color: .black.opacity(0.16), radius: 14, x: -4)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.2), value: selectedTask?.id)

            Group {
                if isSidebarCollapsed {
                    collapsedSidebarPill
                        .padding(.leading, 12)
                        .padding(.top, 36)
                        .padding(.bottom, 12)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                } else {
                    sidebarContent
                        .frame(width: 222)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.08), radius: 14, y: 4)
                        .padding(.leading, 12)
                        .padding(.top, 36)
                        .padding(.bottom, 12)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
            }
            .zIndex(10)
        }
        .animation(.snappy(duration: 0.22), value: isSidebarCollapsed)
        .onChange(of: selection) { _, _ in
            selectedTask = nil
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .newProject:
                ProjectSheetView()
            case .editProject(let project):
                ProjectSheetView(project: project)
            case .newTask:
                let currentProject: Project? = {
                    if case .project(let id) = selection {
                        return projects.first(where: { $0.id == id })
                    }
                    return nil
                }()
                NewTaskSheetView(
                    defaultProject: currentProject,
                    defaultToday: selection == .today
                ) { created in
                    selectedTask = created
                }
            }
        }
        .background {
            // Keyboard shortcuts for Main Window
            Group {
                Button("") { activeSheet = .newTask }
                    .keyboardShortcut("n", modifiers: .command)
                Button("") {
                    withAnimation(.snappy(duration: 0.22)) {
                        isSidebarCollapsed.toggle()
                    }
                }
                .keyboardShortcut("\\", modifiers: .command)
            }
            .opacity(0)
            .allowsHitTesting(false)
        }
        .onKeyPress(.space) {
            if NSApp.keyWindow?.firstResponder is NSTextView {
                return .ignored
            }
            guard let selectedTask else { return .ignored }
            timerEngine.toggle(task: selectedTask)
            return .handled
        }
        .confirmationDialog(
            "Delete Project \"\(projectToDelete?.name ?? "")\"?",
            isPresented: Binding(
                get: { projectToDelete != nil },
                set: { if !$0 { projectToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Project", role: .destructive) {
                if let projectToDelete {
                    if selection == .project(projectToDelete.id) {
                        selection = .today
                    }
                    timerEngine.deleteProject(projectToDelete)
                    self.projectToDelete = nil
                }
            }
            Button("Cancel", role: .cancel) {
                projectToDelete = nil
            }
        } message: {
            Text("Tasks in this project will be kept in All Tasks as unassigned rather than deleted.")
        }
    }

    private var sidebarContent: some View {
        VStack(spacing: 0) {
            brandHeader
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        sidebarPillButton(
                            title: "Today",
                            systemImage: "star.fill",
                            iconColor: .secondary,
                            count: todayCount,
                            destination: .today
                        )

                        sidebarPillButton(
                            title: "All Tasks",
                            systemImage: "rectangle.3.group",
                            iconColor: .secondary,
                            count: incompleteTasks.count,
                            destination: .allTasks
                        )

                        sidebarPillButton(
                            title: "History & Log",
                            systemImage: "clock.arrow.circlepath",
                            iconColor: .secondary,
                            count: 0,
                            destination: .history
                        )
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("PROJECTS")
                                .font(.caption2.weight(.bold))
                                .tracking(0.8)
                                .foregroundStyle(.tertiary)
                            Spacer()
                            Button {
                                activeSheet = .newProject
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, height: 28)
                                    .background(Circle().fill(Color.primary.opacity(0.08)))
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help("New Project")
                        }
                        .padding(.horizontal, 10)

                        ForEach(activeProjects) { project in
                            projectPillButton(project)
                        }

                        Button {
                            activeSheet = .newProject
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "plus.circle")
                                    .font(.callout)
                                Text("New Project")
                                    .font(.callout)
                            }
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .contentShape(Capsule())
                    }

                    if !archivedProjects.isEmpty {
                        DisclosureGroup("Archived", isExpanded: $showArchivedSection) {
                            VStack(spacing: 4) {
                                ForEach(archivedProjects) { project in
                                    projectPillButton(project)
                                }
                            }
                            .padding(.top, 4)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }

            Divider()
                .opacity(0.45)

            themeSwitcherFooter
                .padding(12)
        }
        .background(ZeroInUI.sidebarSurface(for: colorScheme))
    }

    private var collapsedSidebarPill: some View {
        VStack(spacing: 10) {
            Button {
                withAnimation(.snappy(duration: 0.22)) {
                    isSidebarCollapsed = false
                }
            } label: {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Expand Sidebar")

            Divider()
                .frame(width: 24)
                .opacity(0.5)

            collapsedIconButton(
                systemImage: "star.fill",
                tint: .secondary,
                helpText: "Today",
                destination: .today
            )

            collapsedIconButton(
                systemImage: "rectangle.3.group",
                tint: .secondary,
                helpText: "All Tasks",
                destination: .allTasks
            )

            collapsedIconButton(
                systemImage: "clock.arrow.circlepath",
                tint: .secondary,
                helpText: "History & Log",
                destination: .history
            )

            if !activeProjects.isEmpty {
                Divider()
                    .frame(width: 24)
                    .opacity(0.5)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 8) {
                        ForEach(activeProjects) { project in
                            let dest = SidebarDestination.project(project.id)
                            let isSelected = selection == dest
                            Button {
                                selection = dest
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(Color(hex: project.colorHex))
                                        .frame(width: 12, height: 12)
                                    if isSelected {
                                        Circle()
                                            .strokeBorder(Color.primary, lineWidth: 2)
                                            .frame(width: 20, height: 20)
                                    }
                                }
                                .frame(width: 32, height: 32)
                                .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help(project.name)
                        }
                    }
                }
            }

            Button {
                activeSheet = .newProject
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.primary.opacity(0.06)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .contentShape(Circle())
            .help("New Project")

            Spacer(minLength: 0)

            Divider()
                .frame(width: 24)
                .opacity(0.5)

            Button {
                let modes = AppAppearanceMode.allCases
                if let idx = modes.firstIndex(of: themeManager.appearanceMode) {
                    themeManager.appearanceMode = modes[(idx + 1) % modes.count]
                }
            } label: {
                Image(systemName: themeManager.appearanceMode.symbolName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.primary.opacity(0.06)))
            }
            .buttonStyle(.plain)
            .help("Theme: \(themeManager.appearanceMode.label) (click to switch)")
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 9)
        .frame(width: 54)
        .background(
            Capsule()
                .fill(ZeroInUI.sidebarSurface(for: colorScheme))
        )
        .overlay(
            Capsule()
                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
        )
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.08), radius: 14, y: 4)
    }

    private func collapsedIconButton(
        systemImage: String,
        tint: Color,
        helpText: String,
        destination: SidebarDestination
    ) -> some View {
        let isSelected = selection == destination
        let pillFill: Color = colorScheme == .dark ? .white : Color(hex: "#111827")
        let selectedForeground: Color = colorScheme == .dark ? Color(hex: "#111827") : .white

        return Button {
            withAnimation(.snappy(duration: 0.2)) {
                selection = destination
            }
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isSelected ? selectedForeground : tint)
                .frame(width: 36, height: 36)
                .background(
                    Circle()
                        .fill(isSelected ? pillFill : Color.primary.opacity(0.02))
                )
                .contentShape(Circle())
                .animation(.snappy(duration: 0.18), value: isSelected)
        }
        .buttonStyle(.plain)
        .help(helpText)
    }

    private var brandHeader: some View {
        HStack(spacing: 9) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 26, height: 26)

            Text("ZeroIn")
                .font(.system(.headline, design: .rounded).weight(.bold))

            Spacer()
        }
    }

    private func sidebarPillButton(
        title: String,
        systemImage: String,
        iconColor: Color,
        count: Int,
        destination: SidebarDestination
    ) -> some View {
        let isSelected = selection == destination
        let pillFill: Color = colorScheme == .dark ? .white : Color(hex: "#111827")
        let selectedForeground: Color = colorScheme == .dark ? Color(hex: "#111827") : .white

        return Button {
            withAnimation(.snappy(duration: 0.2)) {
                selection = destination
            }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isSelected ? selectedForeground : iconColor)
                    .frame(width: 18)

                Text(title)
                    .font(.callout.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? selectedForeground : .primary)

                Spacer()

                if count > 0 {
                    Text("\(count)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .contentTransition(.numericText())
                        .foregroundStyle(isSelected ? selectedForeground.opacity(0.85) : .secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule()
                                .fill(isSelected ? selectedForeground.opacity(0.16) : Color.primary.opacity(0.06))
                        )
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(isSelected ? pillFill : Color.clear)
            )
            .contentShape(Capsule())
            .animation(.snappy(duration: 0.18), value: isSelected)
        }
        .buttonStyle(.plain)
    }

    private func projectPillButton(_ project: Project) -> some View {
        let destination = SidebarDestination.project(project.id)
        let isSelected = selection == destination
        let pillFill: Color = colorScheme == .dark ? .white : Color(hex: "#111827")
        let selectedForeground: Color = colorScheme == .dark ? Color(hex: "#111827") : .white
        let count = project.activeTasks.count

        return Button {
            selection = destination
        } label: {
            HStack(spacing: 9) {
                Circle()
                    .fill(Color(hex: project.colorHex))
                    .frame(width: 8, height: 8)
                    .frame(width: 18)

                Text(project.name)
                    .font(.callout.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? selectedForeground : .primary)
                    .lineLimit(1)

                Spacer()

                if count > 0 {
                    Text("\(count)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(isSelected ? selectedForeground.opacity(0.85) : .secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(isSelected ? pillFill : Color.clear)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Edit Project...") {
                activeSheet = .editProject(project)
            }
            Button(project.isArchived ? "Unarchive" : "Archive") {
                project.isArchived.toggle()
                timerEngine.saveContext()
            }
            Divider()
            Button("Delete Project", role: .destructive) {
                projectToDelete = project
            }
        }
    }

    private var themeSwitcherFooter: some View {
        HStack(spacing: 3) {
            ForEach(AppAppearanceMode.allCases) { mode in
                let isSelected = themeManager.appearanceMode == mode
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        themeManager.appearanceMode = mode
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: mode.symbolName)
                            .font(.system(size: 10, weight: .semibold))
                        Text(mode.label)
                            .font(.caption2.weight(isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        Capsule()
                            .fill(isSelected ? Color.primary.opacity(0.10) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            Capsule()
                .fill(Color.primary.opacity(0.05))
        )
    }

    @ViewBuilder
    private var detailContent: some View {
        let toggleAction: () -> Void = {
            withAnimation(.snappy(duration: 0.22)) {
                isSidebarCollapsed.toggle()
            }
        }

        switch selection {
        case .today:
            TaskListView(scope: .today, selectedTask: $selectedTask, onToggleSidebar: toggleAction)
        case .allTasks:
            TaskListView(scope: .allTasks, selectedTask: $selectedTask, onToggleSidebar: toggleAction)
        case .project(let id):
            if let project = projects.first(where: { $0.id == id }) {
                TaskListView(scope: .project(project), selectedTask: $selectedTask, onToggleSidebar: toggleAction)
            } else {
                TaskListView(scope: .today, selectedTask: $selectedTask, onToggleSidebar: toggleAction)
            }
        case .history:
            HistoryView(onToggleSidebar: toggleAction)
        case .none:
            TaskListView(scope: .today, selectedTask: $selectedTask, onToggleSidebar: toggleAction)
        }
    }
}
