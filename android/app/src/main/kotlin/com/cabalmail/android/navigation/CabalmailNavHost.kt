package com.cabalmail.android.navigation

import android.net.Uri
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.Email
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.adaptive.currentWindowAdaptiveInfo
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteScaffold
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteScaffoldDefaults
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteType
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavDestination.Companion.hierarchy
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.NavHostController
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import androidx.window.core.layout.WindowWidthSizeClass
import com.cabalmail.android.AppContainer
import com.cabalmail.android.R
import com.cabalmail.android.Shortcut
import com.cabalmail.android.notifications.NewMailSync
import com.cabalmail.android.notifications.PushRegistrar
import com.cabalmail.android.reading.ReadingPositionKey
import com.cabalmail.android.ui.addresses.AddressesScreen
import com.cabalmail.android.ui.addresses.AddressesViewModel
import com.cabalmail.android.ui.admin.UserDetailScreen
import com.cabalmail.android.ui.admin.UsersScreen
import com.cabalmail.android.ui.admin.UsersViewModel
import com.cabalmail.android.ui.agents.AgentDetailScreen
import com.cabalmail.android.ui.agents.AgentFoldersScreen
import com.cabalmail.android.ui.agents.AgentsScreen
import com.cabalmail.android.ui.agents.AgentsViewModel
import com.cabalmail.android.ui.agents.ConnectClaudeAiScreen
import com.cabalmail.android.ui.agents.ConnectTokenAgentScreen
import com.cabalmail.android.ui.compose.ComposeLaunch
import com.cabalmail.android.ui.compose.ComposeScreen
import com.cabalmail.android.ui.compose.ComposeViewModel
import com.cabalmail.android.ui.feeds.FeedItemDetailScreen
import com.cabalmail.android.ui.feeds.FeedItemDetailViewModel
import com.cabalmail.android.ui.feeds.FeedItemListScreen
import com.cabalmail.android.ui.feeds.FeedItemListViewModel
import com.cabalmail.android.ui.feeds.FeedListDetailScreen
import com.cabalmail.android.ui.feeds.FeedListScreen
import com.cabalmail.android.ui.feeds.FeedManagementSheets
import com.cabalmail.android.ui.feeds.FeedManagementViewModel
import com.cabalmail.android.ui.feeds.FeedPane
import com.cabalmail.android.ui.feeds.FeedRoutes
import com.cabalmail.android.ui.feeds.FeedScopeSwitchMenu
import com.cabalmail.android.ui.feeds.FeedsViewModel
import com.cabalmail.android.ui.feeds.scopeTitle
import com.cabalmail.android.ui.flagged.FlaggedListDetailScreen
import com.cabalmail.android.ui.flagged.FlaggedRoutes
import com.cabalmail.android.ui.flagged.FlaggedScreen
import com.cabalmail.android.ui.flagged.FlaggedViewModel
import com.cabalmail.android.ui.folders.FoldersAdminScreen
import com.cabalmail.android.ui.folders.FoldersAdminViewModel
import com.cabalmail.android.ui.mail.FolderListScreen
import com.cabalmail.android.ui.mail.FolderPane
import com.cabalmail.android.ui.mail.FolderSections
import com.cabalmail.android.ui.mail.FoldersViewModel
import com.cabalmail.android.ui.mail.MailListDetailScreen
import com.cabalmail.android.ui.mail.MessageDetailScreen
import com.cabalmail.android.ui.mail.MessageDetailViewModel
import com.cabalmail.android.ui.mail.MessageListScreen
import com.cabalmail.android.ui.mail.MessageListViewModel
import com.cabalmail.android.ui.mail.SearchMedium
import com.cabalmail.android.ui.mail.SearchRoutes
import com.cabalmail.android.ui.mail.SearchScreen
import com.cabalmail.android.ui.mail.SearchViewModel
import com.cabalmail.android.ui.mail.disposeAdvanceTarget
import com.cabalmail.android.ui.mail.fitsThreePanes
import com.cabalmail.android.ui.mail.folderListFilter
import com.cabalmail.android.ui.rules.FeedRuleEditorScreen
import com.cabalmail.android.ui.rules.RuleEditorScreen
import com.cabalmail.android.ui.rules.RuleRowActions
import com.cabalmail.android.ui.rules.RulesScreen
import com.cabalmail.android.ui.rules.RulesViewModel
import com.cabalmail.android.ui.settings.RecoveryEmailScreen
import com.cabalmail.android.ui.settings.RecoveryEmailViewModel
import com.cabalmail.android.ui.settings.SettingsScreen
import com.cabalmail.android.ui.settings.SettingsViewModel
import com.cabalmail.android.ui.theme.ColorTokens
import com.cabalmail.kit.models.NavState
import com.cabalmail.kit.models.RssItemScope
import com.cabalmail.kit.rss.RssStore
import kotlinx.coroutines.launch

/**
 * The top-level destinations (plan §7.1): a bottom `NavigationBar` on
 * phones, a `NavigationRail` from medium widths up — chosen by
 * [NavigationSuiteScaffold] from the window size class.
 */
enum class TopLevel(
    val route: String,
    val labelRes: Int,
    /** A core-set glyph, or null when the icon is a vendored drawable ([iconRes]). */
    val icon: ImageVector?,
    val iconRes: Int? = null,
) {
    MAIL("folders", R.string.nav_mail, Icons.Default.Email),
    FEEDS(FeedRoutes.HUB, R.string.nav_feeds, null, R.drawable.ic_rss_feed),
    ADDRESSES("addresses", R.string.addresses_title, Icons.Default.Person),
    FOLDERS("folders_admin", R.string.nav_folders, Icons.AutoMirrored.Filled.List),
    SETTINGS("settings", R.string.settings_title, Icons.Default.Settings),
}

/**
 * Routes that belong to the Mail tab even though they are nested. The
 * Flagged view is one when it was opened from the folder list; opened from
 * the feed tree it is one of [FEED_ROUTES]. Search is the same: one screen
 * behind a route on each side.
 */
private val MAIL_ROUTES =
    setOf(
        "folders",
        "messages/{folder}?uid={uid}",
        SearchRoutes.FROM_MAIL,
        "message/{folder}/{uid}",
        FlaggedRoutes.FROM_MAIL,
    )

/** Settings › Agents' connect screens, pushed over Settings like a user's page. */
private const val AGENTS_CONNECT_TOKEN_ROUTE = "agents-connect-token"
private const val AGENTS_CONNECT_CLAUDE_AI_ROUTE = "agents-connect-claude-ai"

/** Routes that belong to the Feeds tab. */
private val FEED_ROUTES = FeedRoutes.ALL + FlaggedRoutes.FROM_FEEDS + SearchRoutes.FROM_FEEDS

/**
 * Navigation shell: the suite (bar / rail), the graph, and the app-wide
 * overlays (offline banner, unsent-draft prompt). Folder paths ride as
 * encoded route arguments (they may contain `/`).
 */
@Composable
fun CabalmailNavHost(
    container: AppContainer,
    onSignOut: () -> Unit,
) {
    val navController = rememberNavController()
    val scope = rememberCoroutineScope()
    val backStackEntry by navController.currentBackStackEntryAsState()
    val currentRoute = backStackEntry?.destination?.route
    val adaptiveInfo = currentWindowAdaptiveInfo()
    val compactWidth = adaptiveInfo.windowSizeClass.windowWidthSizeClass == WindowWidthSizeClass.COMPACT

    // Every compose entry stages a seed draft in the local buffer first and
    // navigates by id (see ComposeLaunch).
    val openCompose: (String) -> Unit = { draftId -> navController.navigate("compose/$draftId") }
    val composeNew: () -> Unit = {
        scope.launch { openCompose(ComposeLaunch.stage(container, ComposeLaunch.blank(container))) }
    }

    // Preferences (plan §6.3): the synced subset is re-pulled on every
    // launch so web/Apple changes apply here (server wins).
    val context = LocalContext.current
    LaunchedEffect(Unit) {
        container.preferences.refreshFromServer()
        // Keep the background sync scheduled to match the preference (a
        // fresh install or a cleared WorkManager DB would otherwise drift).
        NewMailSync.schedule(context, container.preferences.current().notificationsEnabled)
        // Re-assert the push registration every launch, like the Apple
        // client: /push_register is an idempotent upsert, and this is what
        // heals reinstalls and missed token rotations. Quiet no-op when
        // push is unavailable or the user has not opted in.
        PushRegistrar.register(container)
    }

    // Ctrl+N from anywhere but an open compose (plan §7.2).
    LaunchedEffect(Unit) {
        container.shortcuts.events.collect { shortcut ->
            if (shortcut == Shortcut.COMPOSE &&
                navController.currentBackStackEntry?.destination?.route != "compose/{draftId}"
            ) {
                composeNew()
            }
        }
    }

    // Shared content (ACTION_SEND) lands in a fresh compose, once.
    LaunchedEffect(Unit) {
        container.shareIntake.pending.collect { pending ->
            if (pending != null) {
                val content = container.shareIntake.consume() ?: return@collect
                val draft = ComposeLaunch.fromShare(container, content)
                openCompose(ComposeLaunch.stage(container, draft))
            }
        }
    }

    // A local draft left behind by a kill mid-compose (or a close whose
    // server save failed) is offered once per launch, like the resume
    // cursor — never opened unbidden. Hosted here rather than on the folder
    // screen because a same-install resume cursor may land elsewhere.
    val snackbarHostState = remember { SnackbarHostState() }
    val localDraftMessage = stringResource(R.string.local_draft_prompt)
    val localDraftAction = stringResource(R.string.local_draft_resume)
    LaunchedEffect(Unit) {
        if (container.launchOneShotsDone) {
            return@LaunchedEffect
        }
        container.launchOneShotsDone = true
        container.sendQueue.flush()
        container.draftStore.pruneEmpty()
        val unsent = container.draftStore.list().firstOrNull { it.queuedMessageId == null }
        val draftId = unsent?.id ?: return@LaunchedEffect
        val result =
            snackbarHostState.showSnackbar(
                message = localDraftMessage,
                actionLabel = localDraftAction,
                withDismissAction = true,
                duration = SnackbarDuration.Indefinite,
            )
        if (result == SnackbarResult.ActionPerformed) {
            openCompose(draftId)
        }
    }

    // Notification taps (plan §7.3) open the message: in the pane on wide
    // windows, pushed on phones.
    LaunchedEffect(Unit) {
        container.openIntake.pending.collect { pending ->
            if (pending != null) {
                val request = container.openIntake.consume() ?: return@collect
                navController.openCursor(NavState(folder = request.folder, uid = request.uid), compactWidth)
            }
        }
    }

    // Outbox (plan §7.4): outcomes surface here (the launch flush is above).
    LaunchedEffect(Unit) {
        container.sendQueue.notices.collect { notice -> snackbarHostState.showSnackbar(notice) }
    }

    // The suite shows on top-level destinations; on phones it hides inside
    // nested mail screens (list / reader / compose / search) to give the
    // content the full height, while the rail stays put on wider windows.
    val topLevel = TopLevel.entries.any { it.route == currentRoute }
    val layoutType =
        if (topLevel || !compactWidth) {
            NavigationSuiteScaffoldDefaults.calculateFromAdaptiveInfo(adaptiveInfo)
        } else {
            NavigationSuiteType.None
        }
    val online by container.connectivity.online.collectAsState()

    NavigationSuiteScaffold(
        layoutType = layoutType,
        navigationSuiteItems = {
            TopLevel.entries.forEach { destination ->
                val selected =
                    backStackEntry?.destination?.hierarchy?.any { it.route == destination.route } == true ||
                        (destination == TopLevel.MAIL && currentRoute in MAIL_ROUTES) ||
                        (destination == TopLevel.FEEDS && currentRoute in FEED_ROUTES)
                item(
                    selected = selected,
                    onClick = {
                        navController.navigate(destination.route) {
                            popUpTo(navController.graph.findStartDestination().id) { saveState = true }
                            launchSingleTop = true
                            restoreState = true
                        }
                    },
                    icon = {
                        val vector = destination.icon
                        if (vector != null) {
                            Icon(vector, contentDescription = null)
                        } else {
                            Icon(
                                painterResource(destination.iconRes ?: R.drawable.ic_rss_feed),
                                contentDescription = null,
                            )
                        }
                    },
                    label = { Text(stringResource(destination.labelRes)) },
                )
            }
        },
    ) {
        Box(modifier = Modifier.fillMaxSize()) {
            Column(modifier = Modifier.fillMaxSize()) {
                if (!online) {
                    OfflineBanner()
                }
                // The banner already sits under the status bar; tell the
                // screens' Scaffolds not to pad for it a second time.
                // BoxWithConstraints so the launch destination below can ask
                // the same question MailListDetailScreen does, on the same
                // width: the mail content area beside the rail.
                BoxWithConstraints(
                    modifier =
                        Modifier
                            .weight(1f)
                            .then(if (!online) Modifier.consumeWindowInsets(WindowInsets.statusBars) else Modifier),
                ) {
                    // Phones launch straight into INBOX with the folder list
                    // beneath it on the back stack, and windows wide enough
                    // for the three-pane mail view do too — their folder
                    // list rides along as the leading pane. Medium widths
                    // (list | detail, no folder pane) keep the folder list
                    // as the hub, since there it is otherwise only reachable
                    // by backing out. Process-scoped (like the one-shots
                    // above) so an activity recreation doesn't push a second
                    // copy onto the restored stack, and consumed even when
                    // staying on the hub so a later resize doesn't yank
                    // mid-session.
                    // Launch landing (resume-session plan, Phase B): where
                    // this install left off, restored silently from the
                    // local session record — the Feeds destination and the
                    // saved scope and item, or the saved mail folder and
                    // message — with INBOX as the mail default. Reachability
                    // is local: the feed scope and item against the store,
                    // the message against the envelope cache. Process-scoped
                    // like the one-shots above so an activity recreation
                    // does not re-land.
                    val launchIntoInbox = compactWidth || fitsThreePanes(maxWidth)
                    LaunchedEffect(Unit) {
                        if (!container.launchDestinationDone) {
                            container.launchDestinationDone = true
                            navController.restoreLaunchSession(container, compactWidth, launchIntoInbox)
                        }
                    }

                    // Cross-device cursor (plan §4.5): only a cursor written
                    // by ANOTHER install, newer than the last one offered
                    // here, and not the place this install is already at,
                    // earns a prompt — hosted on the app-wide snackbar (like
                    // the unsent-draft prompt) so it shows over the launch
                    // view too. This install's own cursor is never applied:
                    // the local session above has already restored it.
                    // Composed after the launch destination so its navigation
                    // lands on top of the launch view, not under it.
                    val resumeMessage = stringResource(R.string.resume_prompt)
                    val resumeMessageIn = stringResource(R.string.resume_prompt_in)
                    val resumeAction = stringResource(R.string.resume_action)
                    LaunchedEffect(Unit) {
                        val cursor = container.navCursor.restoreOnce() ?: return@LaunchedEffect
                        val offer =
                            ForeignCursorPolicy.shouldOffer(
                                cursor = cursor.state,
                                localClientId = container.navCursor.localClientId(),
                                offeredWatermark = container.navCursor.offeredWatermark(),
                                session = container.resumeSession.launchSnapshot(),
                            )
                        if (!offer) return@LaunchedEffect
                        cursor.state.updatedAt?.let { container.navCursor.markOffered(it) }
                        // Say where Resume lands: the folder, or the feed
                        // behind the item (#1931). An unresolvable feed
                        // keeps the unnamed sentence. Both halves fall back
                        // to the server, because a launch that has not been
                        // to Feeds has neither the item nor the catalogue
                        // locally (#2109).
                        val destination =
                            ResumeDestination.name(
                                cursor = cursor.state,
                                store = container.rssStore,
                                fetchItem = { feedId, sortKey ->
                                    runCatching { container.requireApi().getItem(feedId, sortKey) }.getOrNull()
                                },
                                fetchSubscription = { feedId ->
                                    runCatching {
                                        container.requireApi().listSubscriptions().subscriptions
                                    }.getOrNull()?.firstOrNull { it.feedId == feedId }
                                },
                            )
                        val result =
                            snackbarHostState.showSnackbar(
                                message = destination?.let { resumeMessageIn.format(it) } ?: resumeMessage,
                                actionLabel = resumeAction,
                                withDismissAction = true,
                                duration = SnackbarDuration.Indefinite,
                            )
                        if (result == SnackbarResult.ActionPerformed) {
                            navController.openForeignCursor(container, cursor.state, compactWidth)
                        }
                    }

                    // The section the user is in, for the next cold launch.
                    // Mail and Feeds each record their own position from
                    // their view models; only the section moves here.
                    LaunchedEffect(currentRoute) {
                        when (currentRoute) {
                            in FEED_ROUTES -> container.resumeSession.noteSection(ResumeSection.FEEDS)
                            in MAIL_ROUTES -> container.resumeSession.noteSection(ResumeSection.MAIL)
                            else -> Unit
                        }
                    }

                    MailNavGraph(
                        navController = navController,
                        container = container,
                        compactWidth = compactWidth,
                        onSignOut = onSignOut,
                        composeNew = composeNew,
                        openCompose = openCompose,
                    )
                }
            }
            // Sits above the compose FAB / reader bottom bar rather than over them.
            SnackbarHost(
                hostState = snackbarHostState,
                modifier =
                    Modifier
                        .align(Alignment.BottomCenter)
                        .navigationBarsPadding()
                        .padding(bottom = 88.dp),
            )
        }
    }
}

/** Plan §7.4: a slim strip while there is no validated internet path. */
@Composable
private fun OfflineBanner() {
    Surface(
        color = ColorTokens.warningWash(),
        contentColor = ColorTokens.warningFg(),
        modifier = Modifier.fillMaxWidth().statusBarsPadding(),
    ) {
        Text(
            text = stringResource(R.string.offline_banner),
            style = MaterialTheme.typography.labelMedium,
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
        )
    }
}

@Composable
private fun MailNavGraph(
    navController: NavHostController,
    container: AppContainer,
    compactWidth: Boolean,
    onSignOut: () -> Unit,
    composeNew: () -> Unit,
    openCompose: (String) -> Unit,
) {
    NavHost(navController = navController, startDestination = "folders") {
        composable("folders") {
            val viewModel: FoldersViewModel =
                viewModel(factory = FoldersViewModel.factory(container))
            val state by viewModel.state.collectAsState()
            val preferences by container.preferences.preferences.collectAsState()
            FolderListScreen(
                state = state,
                countDisplay = preferences.folderCountDisplay,
                filter = preferences.folderListFilter,
                onFilter = viewModel::setFilter,
                onRefresh = viewModel::refresh,
                onPoll = viewModel::poll,
                onOpenFolder = { folder ->
                    navController.navigate("messages/${Uri.encode(folder)}")
                },
                onOpenSearch = { navController.navigate(SearchRoutes.fromMail(null, SearchMedium.MAIL)) },
                onEmptyTrash = viewModel::emptyTrash,
                onMarkAllRead = viewModel::markAllRead,
                onCompose = composeNew,
                onOpenFlagged = { navController.navigate(FlaggedRoutes.FROM_MAIL) { launchSingleTop = true } },
            )
        }

        composable(
            route = "messages/{folder}?uid={uid}",
            arguments =
                listOf(
                    navArgument("folder") { type = NavType.StringType },
                    // A message to preselect in the detail pane on wide
                    // windows (resume cursor); ignored on phones.
                    navArgument("uid") {
                        type = NavType.LongType
                        defaultValue = -1L
                    },
                ),
        ) { entry ->
            val folder = Uri.decode(entry.arguments?.getString("folder").orEmpty())
            val initialUid = entry.arguments?.getLong("uid")?.takeIf { it > 0 }
            val viewModel: MessageListViewModel =
                viewModel(factory = MessageListViewModel.factory(container, folder))
            val state by viewModel.state.collectAsState()
            // The folder list behind the title's folder-switch menu (and the
            // wide-window folder pane), scoped to the "folders" hub entry —
            // always beneath us, it is the start destination — so the list
            // and its statuses survive folder switches.
            val foldersOwner =
                remember(entry) {
                    runCatching {
                        navController.getBackStackEntry("folders")
                    }.getOrNull() ?: entry
                }
            val foldersViewModel: FoldersViewModel =
                viewModel(
                    viewModelStoreOwner = foldersOwner,
                    factory = FoldersViewModel.factory(container),
                )
            val foldersState by foldersViewModel.state.collectAsState()
            val folderMenu =
                foldersState.folders?.let { FolderSections.switchMenu(it, foldersState.subscribed) }
            // Swap the list in place: pop the current messages entry rather
            // than stacking one per visited folder.
            val switchFolder: (String) -> Unit = { target ->
                if (target != folder) {
                    navController.navigate("messages/${Uri.encode(target)}") {
                        popUpTo(MAIL_HUB_ROUTE)
                        launchSingleTop = true
                    }
                }
            }
            if (compactWidth) {
                val config by container.configService.config.collectAsState()
                MessageListScreen(
                    folder = folder,
                    state = state,
                    viewModel = viewModel,
                    bimiLookup = container.bimiLookup,
                    mailDomains = config?.mailDomains.orEmpty(),
                    onOpenMessage = { envelope ->
                        navController.navigate("message/${Uri.encode(folder)}/${envelope.id}")
                    },
                    onOpenSearch = { navController.navigate(SearchRoutes.fromMail(folder, SearchMedium.MAIL)) },
                    onBack = { navController.popBackStack() },
                    onCompose = composeNew,
                    folderMenu = folderMenu,
                    onSwitchFolder = switchFolder,
                    // The folder list owns the call so its badge drops at once
                    // and this list is told to refetch (see markAllRead).
                    onMarkAllRead = { foldersViewModel.markAllRead(folder) },
                )
            } else {
                // Tablet / foldable / landscape phone (plan §7.2): list |
                // detail side by side, the folder pane leading when it fits.
                MailListDetailScreen(
                    container = container,
                    folder = folder,
                    listViewModel = viewModel,
                    listState = state,
                    initialUid = initialUid,
                    onOpenSearch = { navController.navigate(SearchRoutes.fromMail(folder, SearchMedium.MAIL)) },
                    onBack = { navController.popBackStack() },
                    onCompose = composeNew,
                    openCompose = openCompose,
                    folderMenu = folderMenu,
                    onSwitchFolder = switchFolder,
                    onMarkAllRead = { foldersViewModel.markAllRead(folder) },
                    folderPane = {
                        val preferences by container.preferences.preferences.collectAsState()
                        FolderPane(
                            state = foldersState,
                            countDisplay = preferences.folderCountDisplay,
                            filter = preferences.folderListFilter,
                            onFilter = foldersViewModel::setFilter,
                            selectedFolder = folder,
                            onOpenFolder = switchFolder,
                            onEmptyTrash = foldersViewModel::emptyTrash,
                            onMarkAllRead = foldersViewModel::markAllRead,
                            onPoll = foldersViewModel::poll,
                            scroll = foldersViewModel.paneScroll,
                            onScrollChange = { foldersViewModel.paneScroll = it },
                            onOpenFlagged = {
                                navController.navigate(FlaggedRoutes.FROM_MAIL) { launchSingleTop = true }
                            },
                        )
                    },
                )
            }
        }

        // Search from Mail's doors; the feed lists' door is in the feeds
        // graph. One screen behind both.
        composable(
            route = SearchRoutes.FROM_MAIL,
            arguments =
                listOf(
                    navArgument("folder") {
                        type = NavType.StringType
                        nullable = true
                        defaultValue = null
                    },
                    navArgument("front") {
                        type = NavType.StringType
                        nullable = true
                        defaultValue = null
                    },
                ),
        ) { entry ->
            SearchDestination(
                navController = navController,
                container = container,
                folder = entry.arguments?.getString("folder")?.let(Uri::decode),
                front = SearchMedium.fromToken(entry.arguments?.getString("front"), fallback = SearchMedium.MAIL),
            )
        }

        composable(
            route = "message/{folder}/{uid}",
            arguments =
                listOf(
                    navArgument("folder") { type = NavType.StringType },
                    navArgument("uid") { type = NavType.LongType },
                ),
        ) { entry ->
            val folder = Uri.decode(entry.arguments?.getString("folder").orEmpty())
            val uid = entry.arguments?.getLong("uid") ?: 0L
            val viewModel: MessageDetailViewModel =
                viewModel(factory = MessageDetailViewModel.factory(container, folder, uid))
            val state by viewModel.state.collectAsState()
            // The list entry below owns the window the after-dispose advance
            // walks; a reader opened from search (or a mismatched folder)
            // has no such context and disposes fall back to popping.
            val listEntry =
                remember(entry) {
                    runCatching {
                        navController.getBackStackEntry("messages/{folder}?uid={uid}")
                    }.getOrNull()?.takeIf { candidate ->
                        Uri.decode(candidate.arguments?.getString("folder").orEmpty()) == folder
                    }
                }
            val listViewModel: MessageListViewModel? =
                listEntry?.let { owner ->
                    viewModel(
                        viewModelStoreOwner = owner,
                        factory = MessageListViewModel.factory(container, folder),
                    )
                }
            MessageDetailScreen(
                state = state,
                viewModel = viewModel,
                bimiLookup = container.bimiLookup,
                onBack = { navController.popBackStack() },
                onCompose = { draftId, replaceMessage ->
                    if (replaceMessage) {
                        navController.popBackStack()
                    }
                    openCompose(draftId)
                },
                computeAdvance =
                    listViewModel?.let { list ->
                        { disposedUid, advance ->
                            disposeAdvanceTarget(list.state.value.filteredRows, disposedUid, advance)?.id
                        }
                    },
                onOpenMessage = { target ->
                    navController.navigate("message/${Uri.encode(folder)}/$target") {
                        popUpTo("message/{folder}/{uid}") { inclusive = true }
                    }
                },
            )
        }

        // The Flagged view from Mail's door; the feed tree's door is in
        // the feeds graph. One screen behind both.
        composable(FlaggedRoutes.FROM_MAIL) {
            FlaggedDestination(
                navController = navController,
                container = container,
                compactWidth = compactWidth,
                openCompose = openCompose,
                searchRoute = SearchRoutes.fromMail(null, SearchMedium.ALL),
            )
        }

        feedsGraph(navController, container, compactWidth, openCompose)

        composable("addresses") {
            val viewModel: AddressesViewModel =
                viewModel(factory = AddressesViewModel.factory(container))
            val state by viewModel.state.collectAsState()
            AddressesScreen(state = state, viewModel = viewModel, onBack = null)
        }

        composable("folders_admin") {
            val viewModel: FoldersAdminViewModel =
                viewModel(factory = FoldersAdminViewModel.factory(container))
            val state by viewModel.state.collectAsState()
            FoldersAdminScreen(state = state, viewModel = viewModel, onBack = null)
        }

        composable("settings") {
            val viewModel: SettingsViewModel =
                viewModel(factory = SettingsViewModel.factory(container))
            val state by viewModel.state.collectAsState()
            // Each time Settings is shown: a token refreshed since may have
            // gained or lost the admin group, which decides the Users category.
            LaunchedEffect(Unit) { viewModel.refreshAdminStatus() }
            val preferences by viewModel.preferences.collectAsState()
            val folderChoices by viewModel.folderChoices.collectAsState()
            SettingsScreen(
                state = state,
                preferences = preferences,
                onUpdate = viewModel::update,
                onPushChange = { enabled ->
                    if (enabled) viewModel.registerPush() else viewModel.deregisterPush()
                },
                folderChoices = folderChoices,
                onLoadFolderChoices = viewModel::loadFolderChoices,
                onPushFoldersChange = viewModel::updatePushFolders,
                rulesPane = { onBack ->
                    // Scoped to the settings back-stack entry (the enclosing
                    // destination), so the editor route below reaches the
                    // same instance — and its debounced whole-set save and
                    // version — via getBackStackEntry("settings").
                    val rulesViewModel: RulesViewModel =
                        viewModel(factory = RulesViewModel.factory(container))
                    val rulesState by rulesViewModel.state.collectAsState()
                    // Each visit to the pane, not only the view model's
                    // first load: the rows name each feed rule's feed.
                    LaunchedEffect(rulesViewModel) { rulesViewModel.refreshSubscriptions() }
                    RulesScreen(
                        state = rulesState,
                        onAdd = { template ->
                            val added =
                                if (template == null) rulesViewModel.add() else rulesViewModel.add(template)
                            added?.let { navController.navigate("rules/$it") }
                        },
                        mailRows =
                            RuleRowActions(
                                onOpen = { navController.navigate("rules/$it") },
                                onSetEnabled = rulesViewModel::setEnabled,
                                onMove = rulesViewModel::move,
                                onDuplicate = { rulesViewModel.duplicate(it) },
                                onDelete = rulesViewModel::delete,
                            ),
                        onAddFeed = { template ->
                            val added =
                                if (template == null) {
                                    rulesViewModel.addFeedRule()
                                } else {
                                    rulesViewModel.addFeedRule(template)
                                }
                            added?.let { navController.navigate("feedRules/$it") }
                        },
                        feedRows =
                            RuleRowActions(
                                onOpen = { navController.navigate("feedRules/$it") },
                                onSetEnabled = rulesViewModel::setFeedRuleEnabled,
                                onMove = rulesViewModel::moveFeedRule,
                                onDuplicate = { rulesViewModel.duplicateFeedRule(it) },
                                onDelete = rulesViewModel::deleteFeedRule,
                            ),
                        onReload = rulesViewModel::load,
                        onRetrySave = rulesViewModel::retrySave,
                        onBack = onBack,
                    )
                },
                usersPane = { onBack ->
                    // Scoped to the settings back-stack entry, like the rules
                    // pane, so the per-user route below shares the instance.
                    val usersViewModel: UsersViewModel =
                        viewModel(factory = UsersViewModel.factory(container))
                    val usersState by usersViewModel.state.collectAsState()
                    // A 403: this account isn't an admin (any more), whatever
                    // the token said; re-read so Settings drops Users.
                    LaunchedEffect(usersState.accessDenied) {
                        if (usersState.accessDenied) viewModel.refreshAdminStatus()
                    }
                    UsersScreen(
                        state = usersState,
                        onOpenUser = { navController.navigate("users/${Uri.encode(it)}") },
                        onReload = usersViewModel::load,
                        onDismissError = usersViewModel::clearActionError,
                        onBack = onBack,
                    )
                },
                agentsPane = { onBack ->
                    // Scoped to the settings back-stack entry, like the users
                    // pane, so the agent and connect routes below share it.
                    val agentsViewModel: AgentsViewModel =
                        viewModel(factory = AgentsViewModel.factory(container))
                    val agentsState by agentsViewModel.state.collectAsState()
                    AgentsScreen(
                        state = agentsState,
                        onSetEnabled = agentsViewModel::setEnabled,
                        onOpenAgent = { navController.navigate("agent/${Uri.encode(it)}") },
                        onConnectToken = { navController.navigate(AGENTS_CONNECT_TOKEN_ROUTE) },
                        onConnectClaudeAi = { navController.navigate(AGENTS_CONNECT_CLAUDE_AI_ROUTE) },
                        onReload = agentsViewModel::load,
                        onDismissError = agentsViewModel::clearActionError,
                        onBack = onBack,
                    )
                },
                onOpenRecoveryEmail = { navController.navigate("recovery-email") },
                onSignOut = onSignOut,
            )
        }

        composable("recovery-email") {
            val recoveryEmail: RecoveryEmailViewModel = viewModel(factory = RecoveryEmailViewModel.factory(container))
            RecoveryEmailScreen(viewModel = recoveryEmail, onBack = { navController.popBackStack() })
        }

        composable("users/{username}") { entry ->
            val parentEntry = remember(entry) { navController.getBackStackEntry("settings") }
            val viewModel: UsersViewModel =
                viewModel(parentEntry, factory = UsersViewModel.factory(container))
            val state by viewModel.state.collectAsState()
            UserDetailScreen(
                state = state,
                username = Uri.decode(entry.arguments?.getString("username").orEmpty()),
                onConfirm = viewModel::confirm,
                onSetEnabled = viewModel::setEnabled,
                onDelete = viewModel::delete,
                onSetAccess = viewModel::setAccess,
                onDismissError = viewModel::clearActionError,
                onBack = { navController.popBackStack() },
            )
        }

        composable("agent/{agentId}") { entry ->
            val parentEntry = remember(entry) { navController.getBackStackEntry("settings") }
            val viewModel: AgentsViewModel =
                viewModel(parentEntry, factory = AgentsViewModel.factory(container))
            val state by viewModel.state.collectAsState()
            AgentDetailScreen(
                state = state,
                agentId = Uri.decode(entry.arguments?.getString("agentId").orEmpty()),
                onRename = viewModel::rename,
                onSetAccess = viewModel::setAccess,
                onOpenFolders = { navController.navigate("agent/${Uri.encode(it)}/folders") },
                onRemove = viewModel::remove,
                onDismissError = viewModel::clearActionError,
                onBack = { navController.popBackStack() },
            )
        }

        composable("agent/{agentId}/folders") { entry ->
            val parentEntry = remember(entry) { navController.getBackStackEntry("settings") }
            val viewModel: AgentsViewModel =
                viewModel(parentEntry, factory = AgentsViewModel.factory(container))
            val state by viewModel.state.collectAsState()
            AgentFoldersScreen(
                state = state,
                agentId = Uri.decode(entry.arguments?.getString("agentId").orEmpty()),
                onLoadFolders = viewModel::loadMailboxFolders,
                onToggle = viewModel::toggleFolder,
                onDismissError = viewModel::clearActionError,
                onBack = { navController.popBackStack() },
            )
        }

        composable(AGENTS_CONNECT_TOKEN_ROUTE) { entry ->
            val parentEntry = remember(entry) { navController.getBackStackEntry("settings") }
            val viewModel: AgentsViewModel =
                viewModel(parentEntry, factory = AgentsViewModel.factory(container))
            val state by viewModel.state.collectAsState()
            ConnectTokenAgentScreen(
                state = state.connect,
                fallbackServerUrl = viewModel.mcpServerUrl,
                onCreate = viewModel::mintToken,
                onFinish = {
                    // Forget the token before leaving, so it is never shown twice.
                    viewModel.finishConnect()
                    navController.popBackStack()
                },
            )
        }

        composable(AGENTS_CONNECT_CLAUDE_AI_ROUTE) { entry ->
            val parentEntry = remember(entry) { navController.getBackStackEntry("settings") }
            val viewModel: AgentsViewModel =
                viewModel(parentEntry, factory = AgentsViewModel.factory(container))
            val state by viewModel.state.collectAsState()
            ConnectClaudeAiScreen(
                mcpServerUrl = viewModel.mcpServerUrl,
                oauthClientId = viewModel.oauthClientId,
                enabled = state.enabled,
                onBack = { navController.popBackStack() },
            )
        }

        composable("rules/{ruleId}") { entry ->
            // The editor shares the rules list's view model (and so its
            // debounced whole-set save and version): the list lives in the
            // settings destination's Rules pane, so scope to the "settings"
            // back-stack entry.
            val parentEntry = remember(entry) { navController.getBackStackEntry("settings") }
            val viewModel: RulesViewModel =
                viewModel(parentEntry, factory = RulesViewModel.factory(container))
            val state by viewModel.state.collectAsState()
            val preferences by container.preferences.preferences.collectAsState()
            RuleEditorScreen(
                state = state,
                ruleId = entry.arguments?.getString("ruleId").orEmpty(),
                onUpdate = viewModel::update,
                onCreateArchiveFolder = viewModel::createArchiveFolder,
                onReload = viewModel::load,
                onBack = { navController.popBackStack() },
                palette = preferences.flagPalette,
            )
        }

        composable("feedRules/{ruleId}") { entry ->
            // A feed rule's editor, on the same view model as the mail
            // rule's above: the two lists are one save under one version.
            val parentEntry = remember(entry) { navController.getBackStackEntry("settings") }
            val viewModel: RulesViewModel =
                viewModel(parentEntry, factory = RulesViewModel.factory(container))
            val state by viewModel.state.collectAsState()
            val preferences by container.preferences.preferences.collectAsState()
            // The Feed picker offers the feeds as they are now, not as they
            // were when Settings was first opened in this run of the app.
            LaunchedEffect(viewModel) { viewModel.refreshSubscriptions() }
            FeedRuleEditorScreen(
                state = state,
                ruleId = entry.arguments?.getString("ruleId").orEmpty(),
                onUpdate = viewModel::updateFeedRule,
                onReload = viewModel::load,
                onBack = { navController.popBackStack() },
                palette = preferences.flagPalette,
            )
        }

        composable(
            route = "compose/{draftId}",
            arguments = listOf(navArgument("draftId") { type = NavType.StringType }),
        ) { entry ->
            val draftId = entry.arguments?.getString("draftId").orEmpty()
            val viewModel: ComposeViewModel =
                viewModel(factory = ComposeViewModel.factory(container, draftId))
            val state by viewModel.state.collectAsState()
            ComposeScreen(
                state = state,
                viewModel = viewModel,
                onDismiss = { navController.popBackStack() },
            )
        }
    }
}

/**
 * The Flagged view, behind either door (`FlaggedRoutes`): flagged mail and
 * flagged feed items in one list. On a phone a row opens its medium's own
 * reader over the list; on a wide window the list and the open item sit
 * side by side. Either way the reader records the resume position it
 * always records; the view itself is not one, so a cold launch lands on
 * the list the door is in.
 */
@Composable
private fun FlaggedDestination(
    navController: NavHostController,
    container: AppContainer,
    compactWidth: Boolean,
    openCompose: (String) -> Unit,
    /** Search as this door reaches it: on the door's side, opening on All, since the view is neither medium's. */
    searchRoute: String,
) {
    val viewModel: FlaggedViewModel = viewModel(factory = FlaggedViewModel.factory(container))
    val state by viewModel.state.collectAsState()
    val openSearch = { navController.navigate(searchRoute) }
    if (!compactWidth) {
        FlaggedListDetailScreen(
            container = container,
            state = state,
            viewModel = viewModel,
            onBack = { navController.popBackStack() },
            openCompose = openCompose,
            onOpenSearch = openSearch,
        )
        return
    }
    val config by container.configService.config.collectAsState()
    val online by container.connectivity.online.collectAsState()
    FlaggedScreen(
        state = state,
        viewModel = viewModel,
        online = online,
        bimiLookup = container.bimiLookup,
        mailDomains = config?.mailDomains.orEmpty(),
        onOpenMessage = { envelope ->
            // Rows span folders; each carries its own.
            envelope.folder?.let { source ->
                navController.navigate("message/${Uri.encode(source)}/${envelope.id}")
            }
        },
        onOpenItem = { item -> navController.navigate(FeedRoutes.item(item.feedId, item.sortKey)) },
        onBack = { navController.popBackStack() },
        onOpenSearch = openSearch,
    )
}

/**
 * Search, behind either door (`SearchRoutes`): mail and the feeds under one
 * field, with the control that says which. It is the phone's shape at
 * every width: a result opens its medium's own reader over the results,
 * and Back returns to them as they were.
 */
@Composable
private fun SearchDestination(
    navController: NavHostController,
    container: AppContainer,
    /** The folder the search was opened over, which the filter sheet can restrict it to. */
    folder: String?,
    /** The scope it opens on. */
    front: SearchMedium,
) {
    val viewModel: SearchViewModel =
        viewModel(factory = SearchViewModel.factory(container, folder, front))
    val state by viewModel.state.collectAsState()
    val config by container.configService.config.collectAsState()
    val online by container.connectivity.online.collectAsState()
    SearchScreen(
        state = state,
        viewModel = viewModel,
        online = online,
        bimiLookup = container.bimiLookup,
        mailDomains = config?.mailDomains.orEmpty(),
        onOpenMessage = { envelope ->
            // Search rows carry their source folder; route there.
            envelope.folder?.let { source ->
                navController.navigate("message/${Uri.encode(source)}/${envelope.id}")
            }
        },
        onOpenItem = { item -> navController.navigate(FeedRoutes.item(item.feedId, item.sortKey)) },
        onBack = { navController.popBackStack() },
    )
}

/**
 * The launch restore (resume-session plan, Phase B). Reads the session
 * snapshot, verifies the saved position against the local caches, and
 * navigates the ladder `LaunchDestination` lays out: a feeds session
 * switches to the Feeds destination then opens the scope (and item); a mail
 * session opens the folder (and message); nothing saved lands on INBOX
 * where a launch used to.
 */
private suspend fun NavHostController.restoreLaunchSession(
    container: AppContainer,
    compactWidth: Boolean,
    launchIntoInbox: Boolean,
) {
    val session = container.resumeSession.launchSnapshot()
    if (session?.section == ResumeSection.FEEDS) {
        navigate(TopLevel.FEEDS.route) {
            popUpTo(graph.findStartDestination().id) { saveState = true }
            launchSingleTop = true
            restoreState = true
        }
        val saved =
            session.feedScope
                ?.let(RssItemScope::fromToken)
                ?.takeIf { container.rssStore.scopeExists(it) }
        val item =
            session.feedItemId
                ?.let(FeedRoutes::splitItemId)
                ?.let { (feedId, sortKey) -> runCatching { container.rssStore.item(feedId, sortKey) }.getOrNull() }
        val savedHoldsItem =
            saved != null &&
                item != null &&
                runCatching { item.feedId in container.rssStore.feedIds(saved) }.getOrDefault(false)
        // An item opened from the Flagged view has no scope list of its
        // own on record; it comes back under its feed's.
        val scope =
            LaunchDestination
                .feedScope(saved, savedNamed = session.feedScope != null, item, savedHoldsItem)
                ?.takeIf { it == saved || container.rssStore.scopeExists(it) }
        LaunchDestination.feedRoutes(scope, item, compactWidth).forEach { step ->
            navigate(step.route) {
                step.popUpTo?.let { popUpTo(it) }
                launchSingleTop = true
            }
        }
        return
    }
    val folder = session?.folder
    val uid = session?.uid
    val messageReachable =
        folder != null &&
            uid != null &&
            runCatching { container.envelopeCache.read(folder, listOf(uid))[uid] }.getOrNull() != null
    LaunchDestination.mailRoutes(session, compactWidth, launchIntoInbox, messageReachable).forEach { step ->
        navigate(step.route) {
            step.popUpTo?.let { popUpTo(it) }
            launchSingleTop = true
        }
    }
}

/**
 * Whether a saved scope still names something in the local catalog; a
 * departed one degrades to the feed tree.
 */
private suspend fun RssStore.scopeExists(scope: RssItemScope): Boolean =
    when (scope) {
        RssItemScope.All -> true
        is RssItemScope.Subscription -> {
            val row = runCatching { subscription(scope.subscriptionId) }.getOrNull()
            row != null
        }
        is RssItemScope.Folder -> {
            val folders = runCatching { folders() }.getOrDefault(emptyList())
            folders.any { it.folderId == scope.folderId }
        }
    }

/**
 * A tapped cross-device prompt (resume-session plan, Phase C). The cursor's
 * reading position is seeded into this install's position cache first, so
 * the reader restores it through its usual path; then a feed cursor opens
 * the Feeds destination, its scope, and its item (fetched from the server
 * and cached when this device has not synced it yet), and a mail cursor
 * opens its folder and message as before.
 */
private suspend fun NavHostController.openForeignCursor(
    container: AppContainer,
    state: NavState,
    compactWidth: Boolean,
) {
    val fraction = HandoffPosition.fraction(state)
    if (!state.isFeed) {
        val folder = state.folder
        val uid = state.uid
        if (fraction != null && folder != null && uid != null) {
            container.readingPositions.record(ReadingPositionKey.mail(state.messageId, folder, uid), fraction)
        }
        openCursor(state, compactWidth)
        return
    }
    val parts = state.rssItem?.let(FeedRoutes::splitItemId) ?: return
    val (feedId, sortKey) = parts
    val item =
        runCatching { container.rssStore.item(feedId, sortKey) }.getOrNull()
            ?: runCatching { container.requireApi().getItem(feedId, sortKey) }.getOrNull()?.also { fetched ->
                runCatching { container.rssStore.upsertItems(listOf(fetched)) }
            }
            ?: return
    if (fraction != null) container.readingPositions.record(ReadingPositionKey.feed(item.id), fraction)
    val scope =
        state.rssScope?.let(RssItemScope::fromToken)
            ?: item.subscriptionId.takeIf { it.isNotEmpty() }?.let { RssItemScope.Subscription(it) }
            ?: RssItemScope.All
    navigate(TopLevel.FEEDS.route) {
        popUpTo(graph.findStartDestination().id) { saveState = true }
        launchSingleTop = true
        restoreState = true
    }
    LaunchDestination.feedRoutes(scope, item, compactWidth).forEach { step ->
        navigate(step.route) {
            step.popUpTo?.let { popUpTo(it) }
            launchSingleTop = true
        }
    }
}

/**
 * Builds the back stack a stored cursor points at: folder → message on a
 * phone; on wide windows the list-detail view with the message selected.
 */
private fun NavHostController.openCursor(
    state: NavState,
    compactWidth: Boolean,
) {
    val folder = state.folder ?: return
    val plan = cursorNavigation(Uri.encode(folder), state.uid, compactWidth)
    // The target list may already be on top (the INBOX launch view, or the
    // list the user is looking at). Rewind to the hub rather than reusing
    // that entry: singleTop matches on the destination, and every folder
    // shares one — see CursorNavigation.
    navigate(plan.listRoute) {
        plan.popUpTo?.let { popUpTo(it) }
        launchSingleTop = true
    }
    plan.readerRoute?.let { navigate(it) }
}

/**
 * The Feeds tab (rss plan, phase 6b): the feed tree as the hub, one list
 * destination for every scope (folder, feed, or All Feeds — swapped in
 * place like the mail folders), and the item reader pushed on phones or
 * shown in the detail pane on wide windows. Scopes travel as their token
 * and items as `feedId` + `sortKey`, the identities the session record
 * will name.
 */
private fun androidx.navigation.NavGraphBuilder.feedsGraph(
    navController: NavHostController,
    container: AppContainer,
    compactWidth: Boolean,
    openCompose: (String) -> Unit,
) {
    val openScope: (RssItemScope) -> Unit = { scope ->
        navController.navigate(FeedRoutes.items(scope)) {
            popUpTo(FeedRoutes.HUB)
            launchSingleTop = true
        }
    }

    val openFlagged: () -> Unit = {
        navController.navigate(FlaggedRoutes.FROM_FEEDS) { launchSingleTop = true }
    }

    // Search from a feed screen opens on Feeds, the medium in front.
    val openSearch: () -> Unit = {
        navController.navigate(SearchRoutes.fromFeeds(SearchMedium.FEEDS))
    }

    composable(FeedRoutes.HUB) {
        // Back at the feed tree: the next cold launch opens here, not the
        // list that was popped (the section itself is recorded above).
        LaunchedEffect(Unit) { container.resumeSession.recordFeedScope(null) }
        val viewModel: FeedsViewModel = viewModel(factory = FeedsViewModel.factory(container))
        val management: FeedManagementViewModel = viewModel(factory = FeedManagementViewModel.factory(container))
        val state by viewModel.state.collectAsState()
        val preferences by container.preferences.preferences.collectAsState()
        val scope = rememberCoroutineScope()
        FeedListScreen(
            management = management,
            state = state,
            collapsed = preferences.feedCollapsedFolders,
            onToggleCollapsed = { folderId ->
                scope.launch {
                    container.preferences.update {
                        val set = it.feedCollapsedFolders
                        it.copy(feedCollapsedFolders = if (folderId in set) set - folderId else set + folderId)
                    }
                }
            },
            onSetCollapsed = { set ->
                scope.launch { container.preferences.update { it.copy(feedCollapsedFolders = set) } }
            },
            unreadOnly = preferences.feedFilterUnread,
            onUnreadOnly = { unreadOnly ->
                scope.launch { container.preferences.update { it.copy(feedFilterUnread = unreadOnly) } }
            },
            countDisplay = preferences.folderCountDisplay,
            onRefresh = viewModel::refresh,
            onPoll = viewModel::poll,
            onOpenScope = openScope,
            onOpenFlagged = openFlagged,
            onOpenSearch = openSearch,
        )
    }

    composable(FlaggedRoutes.FROM_FEEDS) {
        FlaggedDestination(
            navController = navController,
            container = container,
            compactWidth = compactWidth,
            openCompose = openCompose,
            searchRoute = SearchRoutes.fromFeeds(SearchMedium.ALL),
        )
    }

    composable(
        route = SearchRoutes.FROM_FEEDS,
        arguments =
            listOf(
                navArgument("front") {
                    type = NavType.StringType
                    nullable = true
                    defaultValue = null
                },
            ),
    ) { entry ->
        SearchDestination(
            navController = navController,
            container = container,
            folder = null,
            front = SearchMedium.fromToken(entry.arguments?.getString("front"), fallback = SearchMedium.FEEDS),
        )
    }

    composable(
        route = FeedRoutes.ITEMS,
        arguments =
            listOf(
                navArgument("scope") { type = NavType.StringType },
                navArgument("item") {
                    type = NavType.StringType
                    nullable = true
                    defaultValue = null
                },
            ),
    ) { entry ->
        val token = Uri.decode(entry.arguments?.getString("scope").orEmpty())
        val itemScope = RssItemScope.fromToken(token) ?: RssItemScope.All
        val initialItemId = entry.arguments?.getString("item")?.let(Uri::decode)
        val viewModel: FeedItemListViewModel =
            viewModel(key = token, factory = FeedItemListViewModel.factory(container, itemScope))
        val state by viewModel.state.collectAsState()
        // The feed tree behind the wide-window pane, scoped to the hub entry
        // so it survives scope switches.
        val hubOwner =
            remember(entry) { runCatching { navController.getBackStackEntry(FeedRoutes.HUB) }.getOrNull() ?: entry }
        val feedsViewModel: FeedsViewModel =
            viewModel(viewModelStoreOwner = hubOwner, factory = FeedsViewModel.factory(container))
        val management: FeedManagementViewModel =
            viewModel(viewModelStoreOwner = hubOwner, factory = FeedManagementViewModel.factory(container))
        val feedsState by feedsViewModel.state.collectAsState()
        val title = scopeTitle(itemScope, feedsState)
        // The scope menu behind the title; a pick swaps the list in place
        // through openScope, exactly as a tree tap does, so the resume
        // cursor and the back stack come out the same either way.
        val allFeedsTitle = stringResource(R.string.feeds_all)
        val scopeMenu =
            if (feedsState.hasLoaded) {
                FeedScopeSwitchMenu.rows(feedsState.folders, feedsState.subscriptions, allFeedsTitle)
            } else {
                null
            }
        val onSubscribed: (com.cabalmail.kit.models.RssSubscription) -> Unit = { sub ->
            openScope(RssItemScope.Subscription(sub.subscriptionId))
        }
        if (compactWidth) {
            val snackbarHostState = remember { androidx.compose.material3.SnackbarHostState() }
            androidx.compose.foundation.layout.Box(modifier = Modifier.fillMaxSize()) {
                FeedItemListScreen(
                    title = title,
                    state = state,
                    viewModel = viewModel,
                    onOpenItem = { item -> navController.navigate(FeedRoutes.item(item.feedId, item.sortKey)) },
                    onBack = { navController.popBackStack() },
                    onOpenSettings = state.subscription?.let { sub -> { management.openSettings(sub) } },
                    scopeMenu = scopeMenu,
                    onSwitchScope = openScope,
                    onOpenSearch = openSearch,
                )
                androidx.compose.material3.SnackbarHost(
                    hostState = snackbarHostState,
                    modifier = Modifier.align(Alignment.BottomCenter),
                )
            }
            FeedManagementSheets(
                viewModel = management,
                snackbarHostState = snackbarHostState,
                onSubscribed = onSubscribed,
                onUnsubscribed = { navController.popBackStack(FeedRoutes.HUB, inclusive = false) },
            )
        } else {
            val preferences by container.preferences.preferences.collectAsState()
            val scope = rememberCoroutineScope()
            FeedListDetailScreen(
                container = container,
                title = title,
                listViewModel = viewModel,
                listState = state,
                onBack = { navController.popBackStack() },
                initialItemId = initialItemId,
                management = management,
                onSubscribed = onSubscribed,
                onUnsubscribed = { navController.popBackStack(FeedRoutes.HUB, inclusive = false) },
                scopeMenu = scopeMenu,
                onSwitchScope = openScope,
                onOpenSearch = openSearch,
                feedPane = {
                    FeedPane(
                        state = feedsState,
                        collapsed = preferences.feedCollapsedFolders,
                        selectedScope = itemScope,
                        onToggleCollapsed = { folderId ->
                            scope.launch {
                                container.preferences.update {
                                    val set = it.feedCollapsedFolders
                                    it.copy(
                                        feedCollapsedFolders =
                                            if (folderId in
                                                set
                                            ) {
                                                set - folderId
                                            } else {
                                                set + folderId
                                            },
                                    )
                                }
                            }
                        },
                        onSetCollapsed = { set ->
                            scope.launch { container.preferences.update { it.copy(feedCollapsedFolders = set) } }
                        },
                        unreadOnly = preferences.feedFilterUnread,
                        onUnreadOnly = { unreadOnly ->
                            scope.launch { container.preferences.update { it.copy(feedFilterUnread = unreadOnly) } }
                        },
                        countDisplay = preferences.folderCountDisplay,
                        onOpenScope = openScope,
                        onPoll = feedsViewModel::poll,
                        management = management,
                        scroll = feedsViewModel.treeScroll,
                        onScrollChange = { feedsViewModel.treeScroll = it },
                        onOpenFlagged = openFlagged,
                    )
                },
            )
        }
    }

    composable(
        route = FeedRoutes.ITEM,
        arguments =
            listOf(
                navArgument("feedId") { type = NavType.StringType },
                navArgument("sortKey") { type = NavType.StringType },
            ),
    ) { entry ->
        val feedId = Uri.decode(entry.arguments?.getString("feedId").orEmpty())
        val sortKey = Uri.decode(entry.arguments?.getString("sortKey").orEmpty())
        val viewModel: FeedItemDetailViewModel =
            viewModel(factory = FeedItemDetailViewModel.factory(container, feedId, sortKey))
        val state by viewModel.state.collectAsState()
        val online by container.connectivity.online.collectAsState()
        FeedItemDetailScreen(
            state = state,
            viewModel = viewModel,
            online = online,
            onBack = { navController.popBackStack() },
        )
    }
}
