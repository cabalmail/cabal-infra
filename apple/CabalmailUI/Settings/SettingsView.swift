import SwiftUI
import CabalmailKit

/// The settings surface for every platform: a category list with a detail
/// pane, System-Settings style.
///
/// Wide layouts (the macOS Settings window, the visionOS Settings tab) show
/// the categories in a leading column and the selected category's form in
/// the detail column. Narrow layouts (the iPhone Settings tab and the iPad
/// settings sheet, whose content is compact-width even on large iPads)
/// collapse to the category list alone; each category pushes as its own
/// screen with a back chevron.
///
/// The detail column carries its own `NavigationStack`, so pushes inside a
/// category (rule editor, folder picker, acknowledgements, debug log) work
/// on every platform — including the macOS Settings scene, which has no
/// stack of its own and used to need sheet workarounds for these.
///
/// Every knob binds directly to the `Preferences` instance hoisted at the
/// App level; the session's `PreferencesSyncCoordinator` pushes writes to
/// the server so they follow the Cabalmail account to the user's other
/// devices without any extra plumbing in these views.
public struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @State private var selection: SettingsCategory? = SettingsView.initialSelection(on: .current)

    public init() {}

    public var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            NavigationStack {
                detail
            }
        }
        .onChange(of: appState.isAdmin) { _, isAdmin in
            // Admin access went away while Users was open.
            if !isAdmin, selection == .users {
                selection = Self.initialSelection(on: .current)
            }
        }
    }

    private var sidebar: some View {
        List(SettingsCategory.listed(isAdmin: appState.isAdmin), selection: $selection) { category in
            // The title takes its font directly: the sidebar list ignores
            // one set on the row (`appFontWhenScaled`).
            Label {
                Text(category.title).appFontWhenScaled(.body)
            } icon: {
                Image(systemName: category.systemImage).appFontWhenScaled(.body)
            }
        }
        .navigationTitle("Settings")
        #if os(macOS)
        .navigationSplitViewColumnWidth(min: 190, ideal: 200)
        #else
        .settingsSheetDoneButton()
        // In the compact Settings tab the Cabalmail mark stands in for the
        // title, as on the Mail tab; the iPad sheet keeps the text (see
        // `SidebarBranding.swift`).
        .compactBrandMarkTitle(accessibilityTitle: "Settings")
        #endif
    }

    @ViewBuilder
    private var detail: some View {
        if let selection {
            SettingsCategoryDetail(category: selection)
                .settingsSheetDoneButton()
        } else {
            Text("Select a category")
                .foregroundStyle(.secondary)
        }
    }

    /// macOS and visionOS open wide enough for both columns, so they land on
    /// Account instead of an empty detail pane. iOS (the iPhone tab and the
    /// iPad sheet) collapses to the list; a preselected category there would
    /// skip past the list straight onto a detail screen. A host read rather
    /// than the environment's layout: this seeds `@State`, before there is
    /// an environment to read.
    static func initialSelection(on host: HostPlatform) -> SettingsCategory? {
        host.settingsOpensBothColumns ? .account : nil
    }
}

/// The selectable settings categories, in presentation order.
enum SettingsCategory: CaseIterable, Identifiable, Hashable {
    case account, reading, composing, rules, flags, actions, agents, notifications
    case appearance, diagnostics, users, about

    var id: Self { self }

    /// Categories present on this platform. Push ships on iOS and macOS only
    /// (the visionOS build has no PushRegistrar), so visionOS has no
    /// Notifications category — same condition that compiles out
    /// `NotificationSettingsSection`.
    static var available: [SettingsCategory] {
        #if os(iOS) || os(macOS)
        allCases
        #else
        allCases.filter { $0 != .notifications }
        #endif
    }

    /// The categories to list for this session: `available`, with Users
    /// only for an administrator. Users is the admin's view of the user
    /// pool; the server refuses its calls to anyone else regardless.
    static func listed(isAdmin: Bool) -> [SettingsCategory] {
        available.filter { $0 != .users || isAdmin }
    }

    var title: String {
        switch self {
        case .account: "Account"
        case .reading: "Reading"
        case .composing: "Composing"
        case .rules: "Rules"
        case .flags: "Flags"
        case .actions: "Actions"
        case .agents: "Agents"
        case .notifications: "Notifications"
        case .appearance: "Appearance"
        case .diagnostics: "Diagnostics"
        case .users: "Users"
        case .about: "About"
        }
    }

    var systemImage: String {
        switch self {
        case .account: "person.crop.circle"
        case .reading: "envelope.open"
        case .composing: "square.and.pencil"
        case .rules: "list.bullet.rectangle"
        case .flags: "flag"
        case .actions: "archivebox"
        case .agents: "sparkles"
        case .notifications: "bell.badge"
        case .appearance: "paintbrush"
        case .diagnostics: "wrench.and.screwdriver"
        case .users: "person.2"
        case .about: "info.circle"
        }
    }
}

/// Routes a category to its detail screen. Rules goes straight to the rules
/// list — the category row *is* the entry point, with no launcher row in
/// between. Each destination names itself via `navigationTitle` so the
/// collapsed (narrow) presentation titles the pushed screen.
private struct SettingsCategoryDetail: View {
    let category: SettingsCategory

    var body: some View {
        switch category {
        case .account: AccountSettingsView()
        case .reading: ReadingSettingsView()
        case .composing: ComposingSettingsView()
        case .rules: RulesView()
        case .flags: FlagPaletteSettingsView()
        case .actions: ActionsSettingsView()
        case .agents: AgentsView()
        case .notifications:
            #if os(iOS) || os(macOS)
            NotificationsSettingsView()
            #endif
        case .appearance: AppearanceSettingsView()
        case .diagnostics: DiagnosticsSettingsView()
        case .users: UsersView()
        case .about: AboutSettingsView()
        }
    }
}

/// Shared chrome for the category detail screens: a `Form` with the grouped
/// (System-Settings card) style on macOS and an inline title on iOS /
/// visionOS, so drilled-in screens read as sub-pages of Settings.
struct SettingsForm<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        Form { content }
            .navigationTitle(title)
            .groupedFormStyleOnMac()
            .inlineNavigationTitle()
    }
}

// MARK: - Account

private struct AccountSettingsView: View {
    @Environment(AppState.self) private var appState
    @State private var signOutInFlight = false

    var body: some View {
        SettingsForm(title: "Account") {
            Section {
                LabeledContent("Signed in as") {
                    Text(appState.lastUsername.isEmpty ? "—" : appState.lastUsername)
                        .foregroundStyle(.secondary)
                }
                if !appState.controlDomain.isEmpty {
                    LabeledContent("Server") {
                        Text(appState.controlDomain)
                            .foregroundStyle(.secondary)
                    }
                }
                NavigationLink {
                    RecoveryEmailSettingsView()
                } label: {
                    Text("Recovery Email")
                }
                .accessibilityIdentifier("settings.recoveryEmail")
                Button(role: .destructive) {
                    Task {
                        signOutInFlight = true
                        defer { signOutInFlight = false }
                        await appState.signOut()
                    }
                } label: {
                    HStack {
                        Text("Sign Out")
                        Spacer()
                        if signOutInFlight {
                            ProgressView()
                        }
                    }
                }
                .disabled(signOutInFlight)
            }
        }
    }
}

// MARK: - Reading

private struct ReadingSettingsView: View {
    @Environment(Preferences.self) private var preferences

    var body: some View {
        @Bindable var preferences = preferences
        SettingsForm(title: "Reading") {
            // Mail and feeds side by side: the feed reader is part of the
            // app, not a bolt-on with its own category. Each surface keeps
            // its own mark-as-read key so the two habits can differ.
            // Folder counts governs both media's badges (cross-media plan,
            // Phase 1), so it sits above the two sections rather than
            // under one of them.
            Section {
                Picker("Folder counts", selection: $preferences.folderCountDisplay) {
                    Text("Unread").tag(FolderCountDisplay.unread)
                    Text("Total").tag(FolderCountDisplay.total)
                    Text("Unread / total").tag(FolderCountDisplay.both)
                }
            } footer: {
                FormSectionFooter {
                    Text("Badges on mail folders and feeds alike.")
                        .sectionFooter()
                }
            }
            Section(formHeader: "Email messages") {
                Picker("Mark as read", selection: $preferences.markAsRead) {
                    Text("Manual").tag(MarkAsReadBehavior.manual)
                    Text("On open").tag(MarkAsReadBehavior.onOpen)
                }
                Picker("Load remote content", selection: $preferences.loadRemoteContent) {
                    Text("Off").tag(LoadRemoteContentPolicy.off)
                    Text("Ask").tag(LoadRemoteContentPolicy.ask)
                    Text("Always").tag(LoadRemoteContentPolicy.always)
                }
                Picker("Default view", selection: $preferences.defaultBodyRenderMode) {
                    Text("Original").tag(BodyRenderMode.original)
                    Text("Reader").tag(BodyRenderMode.reader)
                }
            }
            Section(formHeader: "Feed items") {
                Picker("Mark as read", selection: $preferences.rssMarkAsRead) {
                    Text("Manual").tag(MarkAsReadBehavior.manual)
                    Text("On open").tag(MarkAsReadBehavior.onOpen)
                }
            }
        }
    }
}

// MARK: - Appearance

private struct AppearanceSettingsView: View {
    @Environment(Preferences.self) private var preferences

    var body: some View {
        @Bindable var preferences = preferences
        // Device-wide, not a synced preference (`AppTextSize`).
        @Bindable var textSizes = AppTextSizeStore.shared
        SettingsForm(title: "Appearance") {
            Section {
                // The row label is the only thing naming this control on iOS
                // (a segmented picker drops its own title there), and
                // VoiceOver reads the segments bare — so the title stays on
                // the `Picker` while `LabeledContent` supplies the visible
                // label. Same split `ComposerBody` and `MessageSourceSheet`
                // already make.
                LabeledContent("Theme") {
                    Picker("Theme", selection: $preferences.theme) {
                        Text("System").tag(AppTheme.system)
                        Text("Light").tag(AppTheme.light)
                        Text("Dark").tag(AppTheme.dark)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }
            if HostPlatform.current.offersAppTextSize {
                Section {
                    Picker("Message text", selection: $textSizes.content) {
                        ForEach(AppTextSize.allCases) { size in
                            Text(size.title).tag(size)
                        }
                    }
                } footer: {
                    FormSectionFooter {
                        Text("Message bodies, feed articles and the composer. "
                            + "The View menu's Larger and Smaller Message Text (⌘+ and ⌘−) change it too.")
                    }
                }
                Section {
                    Picker("Interface text", selection: $textSizes.interface) {
                        ForEach(AppTextSize.allCases) { size in
                            Text(size.title).tag(size)
                        }
                    }
                } footer: {
                    FormSectionFooter {
                        Text("Everything else the app draws: lists, the sidebar, headers and settings. "
                            + "Each keeps its size relative to the others. Menus and the toolbar follow the system.")
                    }
                }
            }
        }
    }
}

// MARK: - Diagnostics

private struct DiagnosticsSettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(Preferences.self) private var preferences

    var body: some View {
        SettingsForm(title: "Diagnostics") {
            Section {
                Toggle("Crash reports", isOn: Binding(
                    get: { preferences.crashReportingEnabled },
                    set: { newValue in
                        preferences.crashReportingEnabled = newValue
                        // Flip the live subscription immediately so turning
                        // it on during a repro session captures the next
                        // hang / crash without a relaunch.
                        appState.client?.setCrashReportingEnabled(newValue)
                    }
                ))
                NavigationLink {
                    DebugLogView()
                } label: {
                    Label("Debug Log", systemImage: "doc.text.magnifyingglass")
                }
            }
        }
    }
}
