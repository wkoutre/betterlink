import AppKit
import SwiftUI
import BetterlinkCore
import TabSyncCore

/// What a sidebar panel shows, like Arc's and Dia's sidebars: the Sidebar
/// Profile linked to its window's browser profile (its Favorites grid and
/// folders of saved links), then that window's other open tabs.
struct SidebarView: View {
    /// This window's sidebar. What it shows comes from `sidebar.look`, which
    /// changes only when this window's does: the tab sync itself isn't watched.
    @EnvironmentObject var sidebar: SidebarInstance
    private let tabs = TabsModel.shared
    private var pal: SidebarColors { SidebarColors(sidebar.palette) }
    /// For edits, and for what an action reads when it runs. Not watched:
    /// what this sidebar shows of the library comes from `sidebar.shelf`,
    /// which changes only when this window's does (#50).
    private let lib = SidebarLibraryModel.shared
    /// The tabs saved links hold (a saved link keeps its tab as it navigates).
    private let holds = SidebarHoldsModel.shared
    @State private var newURL = ""
    @State private var renaming: UUID?
    /// Where the ⚙'s menu opens.
    @State private var gearMenu = MenuAnchor()
    /// The open name field edits a saved link's address instead (Edit Address, #42).
    @State private var editingAddress = false
    /// The folder whose icon is being typed, and which kind.
    @State private var iconEditing: (id: UUID, kind: IconKind)?
    @State private var iconDraft = ""
    @FocusState private var iconFocused: Bool
    @State private var renamingProfile: UUID?
    /// The browser tab group whose name is being typed (its header's field).
    @State private var renamingGroup: Int?
    /// The open tab whose name field is showing (Rename Tab).
    @State private var renamingTab: Int?
    /// The header's own field: a folder or link rename may be open too (review F2).
    @State private var profileDraft = ""
    /// Naming a new Sidebar Profile in the header, for this browser profile.
    @State private var creatingProfileFor: ProfileRef?
    /// Why the name typed there can't be used yet.
    @State private var profileNameProblem: String?
    @FocusState private var profileNameFocused: Bool
    /// The row a drag is over, and where in it.
    @State private var dropTarget: DropTarget?
    /// The last delete, for Undo: which profile, what went and from where.
    /// The step the Undo bar offers, shown for a few seconds after a remove,
    /// an unsave or a close made here, while it is still the last step.
    @State private var undoShown: (step: UUID, notice: SidebarUndoNotice, at: Date)?
    /// Why the last Undo or Redo did nothing, at the bottom for a few seconds.
    @State private var undoProblem: (text: String, at: Date)?
    /// Folders with things in them waiting for their delete to be confirmed
    /// (`name`: the folder's, or how many things when several were picked).
    @State private var confirmDelete: (ids: [UUID], name: String)?
    /// The rows picked for one action on all of them: Command-click and
    /// Shift-click, as in Finder (SidebarSelection).
    @State private var selection = SidebarSelection()
    /// What is being dragged from the sidebar, so a row can refuse a drop
    /// that wouldn't move anything (a folder into itself, say).
    @State private var dragging: String?
    /// Which drag that is: one that ends nowhere clears only itself.
    @State private var dragCount = 0
    /// The row the arrow keys are on, while the list has the keyboard.
    @State private var cursor: SidebarRowID?
    /// The pointer is over the list: the list doesn't scroll by itself then (#38).
    @State private var pointerOverList = false
    /// The row under the pointer, for a middle-click (#45). A reference, so
    /// the pointer moving over rows never redraws the list.
    @State private var hovered = HoveredRow()
    /// Where each row is, for the one view over each list that opens a
    /// row's menu (`RowMenuCatcher`): the list, the Favorites, the icons.
    @State private var listMenuPlaces = RowMenuPlaces()
    @State private var favoriteMenuPlaces = RowMenuPlaces()
    @State private var compactMenuPlaces = RowMenuPlaces()
    @FocusState private var listFocused: Bool
    @FocusState private var newTabFocused: Bool
    /// How far the list is scrolled; only the New Tab row reads it (StickyRowStack).
    @State private var listScroll = ListScroll()
    /// Where the tab and group rows are, to scroll one into view under the held New Tab row.
    @State private var rowPlaces = RowPlaces()
    /// Where the saved rows and the tab rows are, for their lists' one drop target each (`ListDrop`).
    @State private var savedPlaces = DropPlaces()
    @State private var tabPlaces = DropPlaces()
    /// Gives the New Tab field the keyboard back after a drag swapped it out.
    @State private var dragFocus = DragFocus()
    @State private var confirmProfileDelete: SidebarProfile?
    /// The tabs Clear would close, while it asks.
    @State private var confirmClear: [BrowserTab]?
    @State private var draftName = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Every change the sidebar makes is animated, briefly: Motion.quick, or
    /// nothing when the viewer has Reduce Motion on.
    private func animate(_ body: () -> Void) {
        withAnimation(Motion.quick(reduceMotion), body)
    }

    /// Changes a Sidebar Profile, animated, as a step Undo can take back
    /// (named `label`, or after what changed).
    private func edit(_ id: UUID, label: String? = nil, _ change: (inout SidebarProfile) -> Void) {
        animate { lib.change(profile: id, undoable: true, label: label, change) }
    }

    /// Undo (or Redo, `forward`) of the last thing done in the sidebar, here
    /// or in any window's sidebar or by `betterlink sidebar`.
    private func turn(forward: Bool) {
        var done = SidebarLibraryModel.Turned()
        animate { done = lib.turn(forward: forward) }
        undoShown = nil
        if let problem = done.problem ?? (done.step == nil ? (forward ? "Nothing to redo." : "Nothing to undo.") : nil) {
            let now = Date()
            animate { undoProblem = (problem, now) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                if undoProblem?.at == now { animate { undoProblem = nil } }
            }
        }
    }

    /// Closes tabs from the sidebar: Undo opens them again, and the Undo bar offers it.
    private func closeTabs(_ list: [BrowserTab], in s: BrowserSession) {
        guard !list.isEmpty else { return }
        let was = lib.history.undo.last?.id
        tabs.close(list, in: s)
        // Only what this close recorded: a private window's tab or a page Undo
        // can't open again records nothing, and the bar must not offer the step before.
        guard let step = lib.history.undo.last, step.id != was, let closed = step.tabs else { return }
        offerUndo(step, .closed(closed.tabs))
    }

    private func closeTabs(_ tab: BrowserTab, in s: BrowserSession) { closeTabs([tab], in: s) }

    /// Opens or closes folders in this window's sidebar, animated. On screen
    /// at once; the file follows (`SidebarController.setOpen`).
    private func setOpen(_ change: SidebarOpenChange) {
        animate { sidebar.setOpen(change) }
    }
    @FocusState private var nameFocused: Bool

    var body: some View {
        let began = PerfTrace.began()
        let view = content
        PerfTrace.ended("SidebarView.body", began)
        return view
    }

    @ViewBuilder
    private var content: some View {
        let look = sidebar.look
        let profile = sidebar.shelf.profile
        // Which tab each saved link stands for, worked out again only when the tabs or links changed.
        let match = sidebar.resolved()
        let windowTabs = match?.window?.tabs ?? []
        let iconsToLearn = Self.iconsToLearn(profile, match)
        // Dragged narrower than the names fit: icons only (#51).
        let compact = sidebar.compact
        // The tab making sound, for the row at the bottom (#54).
        let playing = match == nil ? nil : TabMarks.playing(windowTabs.map { ($0.id, $0.audible, $0.muted) })
            .flatMap { id in windowTabs.first { $0.id == id } }
        VStack(alignment: .leading, spacing: 0) {
            if !compact {
                header(match: match, profile: profile, open: windowTabs)
                    // Another profile now: an open rename belonged to the last one.
                    .onChange(of: look.match?.profile?.ref) { creatingProfileFor = nil }
                    .onChange(of: profile?.id) { renamingProfile = nil; profileNameProblem = nil }
            }
            if !compact, profile?.isNoProfile == true, let known = match?.profile, creatingProfileFor == nil {
                // This browser profile (or Dia Space) shows no Sidebar Profile:
                // nothing is linked until the person chooses (Nick,
                // 2026-12-16), so say where, and with only one to choose
                // from, offer it here.
                VStack(alignment: .leading, spacing: DS.Space.space2) {
                    Text("Choose a Sidebar Profile from \(Image(systemName: "gearshape")) for Favorites and folders.")
                        .font(DS.TextStyle.caption)
                        .foregroundStyle(pal.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if sidebar.shelf.names.count == 1, let only = sidebar.shelf.names.first {
                        Button("Show \u{201C}\(only.name)\u{201D} Here") {
                            animate { lib.change(undoable: true) { $0.link(known.ref, to: only.id) } }
                        }
                        .controlSize(.small)
                        .accessibilityIdentifier("sidebar.showOnlyProfile")
                    }
                }
                .padding(.horizontal, DS.Space.space4)
                .padding(.bottom, DS.Space.space2)
                .accessibilityIdentifier("sidebar.noProfileHint")
            }
            if compact, let m = match, let profile {
                compactList(profile, m, windowTabs)
            } else if compact {
                // Under the title bar, as the header would be; nothing to show yet.
                Color.clear.frame(height: Self.titleBarHeight).background(PairDragArea(sidebar: sidebar))
                Spacer()
            } else if let m = match, let profile {
                let loose = windowTabs.filter { !m.links.claimed.contains($0.id) }
                let order = windowTabs.map { RowKey.Place(id: $0.id, pinned: $0.pinned) }
                // The loose tabs with Chrome's tab groups: a group's tabs under its header.
                let runs = TabGroupRuns.rows(loose, groups: m.window?.groups ?? [:])
                let rows = SidebarRows.visible(profile, active: m.activeLinks, tabRows: Self.tabRows(runs))
                // What several picked rows are, worked out once for this redraw: each of their menus shows it.
                let several = selection.count > 1 ? pickedThings(Now(profile: profile, match: m, rows: rows, current: nil)) : nil
                ScrollViewReader { scroller in
                    // The Favorites stay at the top while the folders and tabs
                    // scroll under them, as in Dia (`PinnedFavorites`).
                    PinnedTopLayout {
                        if !profile.favorites.isEmpty { pinnedFavorites(profile, m, windowTabs, several) }
                        ScrollView {
                            VStack(alignment: .leading, spacing: DS.Space.space2) {
                                // Not lazy: a LazyVStack makes the rows that come into view as a
                                // folder opens or closes where they end up, at once, over the rows
                                // still sliding. Every row of an open folder is built with the panel.
                                VStack(alignment: .leading, spacing: 1) {
                                    ForEach(profile.items) { item in
                                        node(item, depth: 0, profile, m, windowTabs, several).transition(Motion.reveal(reduceMotion))
                                    }
                                }
                                // One drop target for every saved row, not one each (`DropPlaces`).
                                .modifier(savedListDrop())
                                // A closed folder shows the active tab when it holds it,
                                // which comes and goes with tabs: animate it in place too (review F1).
                                .animation(Motion.quick(reduceMotion), value: windowTabs.map { [$0.id, $0.active ? 1 : 0] })
                                let end = SidebarProfile.Spot.items(parent: nil, index: profile.items.count)
                                // The New Tab row stays at the top once scrolled to it (#39).
                                StickyRowStack(scroll: listScroll, content: Self.listContent, rowHeight: DS.Size.sizeRow, spacing: DS.Space.space2) {
                                    // Saved rows dragged here go back to being tabs; a tab dragged here is saved.
                                    let unsaving = dragging.map(SidebarDrag.onlySaved) ?? false
                                    DropSwap(showing: unsaving || allowed(end, profile), height: DS.Size.sizeRow) {
                                        if unsaving {
                                            unsaveZone(gap: Self.firstLooseGap(loose, in: windowTabs), profile, m)
                                        } else {
                                            dropZone("Drag here to save", at: end, profile, windowTabs)
                                        }
                                    } line: {
                                        newTabField(m, clearing: TabClear.closing(windowTabs, claimed: m.links.claimed))
                                    }
                                    // Its field has its own menu: no row's, nor the list's.
                                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.listMenus)) } action: { [listMenuPlaces] in
                                        listMenuPlaces.excluded = $0
                                    }
                                } below: {
                                    // Not lazy either, for the same reason: closing a folder brings tab rows up from below.
                                    VStack(alignment: .leading, spacing: 1) {
                                        // Tabs that are open saved links show in their folder instead.
                                        ForEach(runs) { run in
                                            switch run {
                                            case .tab(let tab):
                                                looseTabRow(tab, indented: false, profile, m, windowTabs, order, several)
                                            case .group(let g, let inside):
                                                VStack(alignment: .leading, spacing: 1) {
                                                    groupRow(g, inside, profile, m)
                                                        .sidebarRow(SidebarRowID.group(g.id), in: rowPlaces, space: Self.listContent)
                                                    if !g.collapsed {
                                                        ForEach(inside) { tab in
                                                            looseTabRow(tab, indented: true, profile, m, windowTabs, order, several)
                                                        }
                                                    }
                                                }
                                                .clipped()
                                                .transition(Motion.reveal(reduceMotion))
                                            }
                                        }
                                    }
                                    // One drop target for every tab row, not one each (`DropPlaces`).
                                    .modifier(tabListDrop())
                                    // Tabs opening, closing, moving and switching animate in place,
                                    // and so does a group opening or closing.
                                    .animation(Motion.quick(reduceMotion), value: windowTabs.map { [$0.id, $0.active ? 1 : 0, $0.groupId] })
                                    .animation(Motion.quick(reduceMotion), value: Self.runKeys(runs))
                                }
                            }
                            // Where the New Tab row finds its place in the list (StickyRowStack).
                            .coordinateSpace(.named(Self.listContent))
                            .padding(.horizontal, DS.Space.space2)
                            .padding(.bottom, DS.Space.space4)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            // A right-click or Control-click on a row opens its menu, between the
                            // rows the list's own (`RowMenuCatcher`). Over the list's content, so
                            // a row's place there doesn't change as the list scrolls.
                            .coordinateSpace(.named(Self.listMenus))
                            .overlay {
                                RowMenuCatcher(places: listMenuPlaces, background: {
                                    (profile.isNoProfile ? [] : [.button("New Folder") { newFolder(in: nil, profile) }, .divider])
                                        + undoMenuItems()
                                }) { row in menuItems(for: row) }
                            }
                            // Behind the rows, not on the list: with the rows in plain VStacks, a Show Menu
                            // (AXShowMenu) on the view that holds them is the one VoiceOver opens on every row.
                            .background {
                                Color.clear
                                    .contentShape(Rectangle())
                                    // A double-click between or below the rows: a new tab, as in a tab strip (#45).
                                    .onTapGesture(count: 2) { focusNewTab() }
                            }
                        }
                        // How far the list is scrolled, for the New Tab row held at its top
                        // (StickyRowStack). Kept out of this view's state, so a scroll
                        // doesn't redraw the whole sidebar.
                        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, top in
                            listScroll.top = top
                        }
                        .onScrollGeometryChange(for: CGFloat.self) { $0.visibleRect.height } action: { _, h in
                            listScroll.visible = h
                        }
                    }
                    // A middle-click: closes the tab under the pointer, or opens the
                    // saved link under it behind the tab you are on (#45). SwiftUI
                    // has no middle-click, so a view over the list takes only those.
                    .overlay { MiddleClickCatcher { middleClick() } }
                    // No scroll bar on the list or on the Favorites, however macOS is set: with
                    // "Show scroll bars: Always", or a mouse plugged in, it took 17 pt of
                    // the width as soon as the list was long enough to scroll,
                    // and the Favorites went from five in a row to four.
                    // .never, not .hidden, which a mouse overrides.
                    .scrollIndicators(.never)
                    // One stop for the keyboard: the arrows move the cursor
                    // through the rows, Return opens, Delete closes or removes.
                    // Beside the rows, not around them: a container's focus is
                    // also on while a field inside it has the keyboard, and the
                    // keys typed there would act on the rows.
                    .background {
                        Color.clear
                            .focusable()
                            .focusEffectDisabled()
                            .focused($listFocused)
                            .onKeyPress(phases: [.down, .repeat]) { key($0, rows, profile, m) }
                            .accessibilityHidden(true)
                    }
                    .onChange(of: listFocused) { _, on in
                        cursor = on ? cursor ?? rows.first : nil
                    }
                    // The keyboard went elsewhere (a click in the browser, another
                    // app): the list lets go of it as Escape does, so no cursor
                    // ring stays on a row the keys no longer reach.
                    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
                        if listFocused, let panel = sidebar.shownPanel, (note.object as? NSWindow) === panel { listFocused = false }
                    }
                    .onChange(of: rows) { old, new in
                        cursor = SidebarRows.keep(cursor, from: old, to: new)
                        rowPlaces.keep(new)
                        keepDropPlaces(new)
                        listMenuPlaces.keep(Set(new))
                        favoriteMenuPlaces.keep(Set(new))
                        // A picked row that is gone (its tab closed, its folder closed over it) is no longer picked.
                        let kept = selection.kept(in: new)
                        if kept != selection { selection = kept }
                    }
                    .onChange(of: cursor) { _, c in if let c { reveal(c, scroller) } }
                    // The tab you are on changed (in the browser, by a shortcut, a
                    // link): its row comes into view, just enough to show it.
                    // Not while the pointer is over the list, which would move
                    // the rows from under it, nor while the keyboard is in them (#38).
                    .onChange(of: SidebarRows.current(in: rows, activeTab: windowTabs.first(where: \.active)?.id,
                                                      activeLinks: m.activeLinks)) { _, row in
                        guard let row, !pointerOverList, !listFocused else { return }
                        withAnimation(Motion.quick(reduceMotion)) { reveal(row, scroller) }
                    }
                    .onHover { pointerOverList = $0 }
                    .onAppear { watchUndoKeys(true) }
                    .onDisappear { watchUndoKeys(false) }
                }
            } else {
                emptyState(look)
                Spacer()
            }
            // At the bottom, below the list and not over it: the tab making
            // sound, what is picked with the actions on all of it, and Undo
            // for the last close or remove, for a few seconds. Over the list,
            // the rows showed through the bars' tint and the last ones were
            // hidden under them.
            bottomBars(compact: compact, playing: playing, match: match)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: sidebar.placedSide == .right ? .leading : .trailing) { ResizeHandle(sidebar: sidebar, edge: sidebar.edge) }
        // A shortcut worked: a moment's note over the rows, never taking a click.
        .overlay { ShortcutToastOverlay(model: sidebar.toast, compact: sidebar.compact) }
        // The drag is over, dropped or not: the New Tab field has the keyboard
        // again if it had it when the drag began.
        .onChange(of: dragging) { _, now in
            guard now == nil else { return }
            let owed = dragFocus.ended(hasKeyboard: newTabHasKeyboard)
            DragTrace.log("drag: ended, New Tab owed the keyboard \(owed) (\(newTabTrace))")
            // Not set here: the field may not be back yet (its onAppear sets it).
            if owed { retryNewTabFocus("drag ended") }
        }
        // A folder with things in it asks first (review F6), then offers Undo too.
        .confirmationDialog(confirmDelete.map { $0.ids.count == 1 ? "Delete \"\($0.name)\" and everything in it?"
                                                                  : "Delete \($0.name), with everything in the folders?" } ?? "",
                            isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button(confirmDelete?.ids.count == 1 ? "Delete Folder" : "Delete", role: .destructive) {
                if let d = confirmDelete, let p = profile {
                    deleteWithUndo(d.ids, d.name, p)
                    animate { selection.clear() }
                }
                confirmDelete = nil
            }
        }
        // A saved link with no icon (an imported one) takes its open tab's, once.
        .onChange(of: iconsToLearn, initial: true) { _, icons in
            if let p = profile, !icons.isEmpty { lib.change(profile: p.id) { $0.learnIcons(icons) } }
        }
        // Anything left on system colors (text fields, their placeholders,
        // the folder names) follows the palette: its text color by default and
        // a light or dark scheme matching the profile color (review F1).
        .foregroundStyle(pal.text)
        // And anything with no text style of its own (a row's symbol, the New
        // Tab plus) is body text, at the chosen text size.
        .font(DS.TextStyle.body)
        .modifier(SchemeOverride(scheme: pal.scheme))
        .environment(\.sidebarColors, pal)
    }

    // MARK: - Icons only

    /// The sidebar dragged narrower than its names fit (#51,
    /// `SidebarGeometry.compactWidth`): the Favorites in one column, then each
    /// saved item (a folder as its icon, its contents in a menu), then the
    /// window's other tabs, each as its icon. Drag the edge
    /// wider for the names again.
    private func compactList(_ p: SidebarProfile, _ m: Match, _ open: [BrowserTab]) -> some View {
        let loose = open.filter { !m.links.claimed.contains($0.id) }
        return VStack(spacing: 0) {
            // Under the browser's title bar, as the header is: dragging it moves the pair.
            Color.clear.frame(height: Self.titleBarHeight).background(PairDragArea(sidebar: sidebar))
            ScrollView {
                VStack(spacing: DS.Space.space1) {
                    ForEach(p.favorites) { link in compactLink(link, p, m) }
                    if !p.favorites.isEmpty, !p.items.isEmpty || !loose.isEmpty { compactDivider }
                    ForEach(p.items) { item in
                        switch item {
                        case .folder(let f): compactFolder(f, p, m)
                        case .link(let l): compactLink(l, p, m)
                        }
                    }
                    if !p.items.isEmpty, !loose.isEmpty { compactDivider }
                    ForEach(loose) { tab in compactTab(tab, p, m, open) }
                }
                .padding(.bottom, DS.Space.space4)
                .frame(maxWidth: .infinity)
                .animation(Motion.quick(reduceMotion), value: open.map { [$0.id, $0.active ? 1 : 0] })
                // A right-click or Control-click on an icon: its menu (`RowMenuCatcher`, as in the list).
                .coordinateSpace(.named(Self.compactMenus))
                .overlay { RowMenuCatcher(places: compactMenuPlaces) { row in menuItems(for: row, compact: true) } }
                .onChange(of: Self.compactRows(p, loose), initial: true) { _, rows in compactMenuPlaces.keep(Set(rows)) }
            }
            .scrollIndicators(.never)
        }
    }

    private var compactDivider: some View {
        Rectangle().fill(pal.textTertiary.opacity(0.3)).frame(width: DS.scaled(20), height: 1).padding(.vertical, DS.Space.space1)
    }

    /// One icon of the column: highlighted while its tab is the one in front.
    private func compactTile<Icon: View>(selected: Bool, open: Bool, help: String, action: @escaping () -> Void,
                                         @ViewBuilder label: () -> Icon) -> some View {
        Button(action: action) {
            label()
                .frame(width: DS.scaled(36), height: DS.scaled(32))
                .background(RoundedRectangle(cornerRadius: DS.Radius.radiusMd, style: .continuous)
                    .fill(selected ? pal.selected : open ? pal.hover.opacity(0.6) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .focusable(false)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func compactLink(_ link: SavedLink, _ p: SidebarProfile, _ m: Match) -> some View {
        let tab = m.tab(for: link)
        return compactTile(selected: tab?.active == true, open: tab != nil, help: link.title) {
            sidebar.openOrSwitch(link, m)
        } label: {
            SavedIcon(icons: [link.icon, tab?.favIconUrl], title: link.title, mark: link.mark)
        }
        .rowMenu(p.favorites.contains { $0.id == link.id } ? .favorite(link.id) : .link(link.id),
                 in: compactMenuPlaces, space: Self.compactMenus) { heldMenuItems(link, tab, p, m) }
    }

    /// A folder: a click lists what is in it in a menu, as the gear's does. A
    /// menu, not a popover: a popover is a window of the sidebar's, so it
    /// opened under the browser window the sidebar sits under (live, #51).
    private func compactFolder(_ f: SidebarFolder, _ p: SidebarProfile, _ m: Match) -> some View {
        let holdsActive = SidebarProfile.links(in: f.items).contains { m.activeLinks.contains($0.id) }
        return compactTile(selected: false, open: holdsActive, help: f.name) {
            FolderMenu.popUp(f, open: { sidebar.openOrSwitch($0, m) })
        } label: {
            FolderGlyph(icon: f.icon, color: f.color, expanded: false)
        }
    }

    private func compactTab(_ tab: BrowserTab, _ p: SidebarProfile, _ m: Match, _ open: [BrowserTab]) -> some View {
        let name = sidebar.title(of: tab).shown
        let shown = name.isEmpty ? tab.url : name
        return compactTile(selected: tab.active, open: false, help: TabMarks.hover(title: name, url: tab.url)) {
            tabs.activate(tab, in: m.session)
            sidebar.returnFocusToBrowser()
        } label: {
            SavedIcon(icons: [tab.favIconUrl], title: URL(string: tab.url)?.host() ?? shown)
                .overlay(alignment: .topLeading) { UnreadDot(title: sidebar.title(of: tab), active: tab.active) }
        }
        .overlay(alignment: .topTrailing) {
            TabSpeaker(tab: tab, name: shown, canMute: m.session.can(.mute), onTile: true) {
                tabs.setMuted(!tab.muted, tab, in: m.session)
            }
            .offset(x: 2, y: -2)
        }
        .rowMenu(.tab(tab.id), in: compactMenuPlaces, space: Self.compactMenus) { tabMenuItems(tab, p, m, open, renameable: false) }
    }

    // MARK: - Header

    /// The height of a window's title bar: the header starts below the browser
    /// window's traffic lights when bound on the left.
    private static let titleBarHeight = NSWindow.frameRect(forContentRect: .zero, styleMask: [.titled]).height

    private func header(match: Match?, profile: SidebarProfile?, open: [BrowserTab]) -> some View {
        // Until there is a Favorite, dropping one here makes the first.
        let first = profile.flatMap { $0.favorites.isEmpty && match != nil && allowed(.favorites(0), $0) ? $0 : nil }
        return DropSwap(showing: first != nil, height: DS.scaled(24)) {
            if let first { dropZone("Drag here for a Favorite", at: .favorites(0), first, open) }
        } line: {
            headerLine(match: match, profile: profile)
        }
        .padding(.horizontal, DS.Space.space4)
        .padding(.top, Self.titleBarHeight)
        .padding(.bottom, DS.Space.space2)
        // Like a window's title bar: dragging the header moves the browser window, and the sidebar with it.
        .background(PairDragArea(sidebar: sidebar))
        .confirmationDialog("Delete the Sidebar Profile \"\(confirmProfileDelete?.name ?? "")\"?",
                            isPresented: Binding(get: { confirmProfileDelete != nil }, set: { if !$0 { confirmProfileDelete = nil } })) {
            Button("Delete Sidebar Profile", role: .destructive) {
                if let p = confirmProfileDelete { animate { lib.change(undoable: true) { $0.removeProfile(p.id) } } }
                confirmProfileDelete = nil
            }
        } message: {
            Text("Its Favorites and folders are deleted with it. Browser Profiles that showed it show no Sidebar Profile until you choose one.")
        }
    }

    private func headerLine(match: Match?, profile: SidebarProfile?) -> some View {
        let known = match?.profile != nil
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: DS.Space.space1) { headerRow(match: match, profile: profile, known: known) }
            if let problem = profileNameProblem, creatingProfileFor != nil || renamingProfile != nil {
                // The sidebar's own colors: its tint can be any profile color.
                Label(problem, systemImage: "exclamationmark.circle").font(DS.TextStyle.caption).foregroundStyle(pal.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func headerRow(match: Match?, profile: SidebarProfile?, known: Bool) -> some View {
            if let ref = creatingProfileFor {
                TextField("New Sidebar Profile name", text: $profileDraft)
                    .textFieldStyle(.plain)
                    .scrollsWhileEditing()
                    .font(DS.TextStyle.headline)
                    .foregroundStyle(pal.text)
                    .focused($profileNameFocused)
                    .onAppear { profileNameFocused = true }
                    .onChange(of: profileDraft) { profileNameProblem = nil }
                    .onSubmit { createProfile(for: ref) }
                    .onExitCommand { creatingProfileFor = nil; profileNameProblem = nil }
                    .accessibilityLabel("New Sidebar Profile name")
            } else if let p = profile, renamingProfile == p.id {
                TextField("Name", text: $profileDraft)
                    .textFieldStyle(.plain)
                    .scrollsWhileEditing()
                    .font(DS.TextStyle.headline)
                    .foregroundStyle(pal.text)
                    .focused($profileNameFocused)
                    .onAppear { profileNameFocused = true }
                    .onChange(of: profileDraft) { profileNameProblem = nil }
                    .onSubmit { renameProfile(p.id) }
                    .onExitCommand { renamingProfile = nil; profileNameProblem = nil }
            } else {
                // No Sidebar Profile: said only once the browser profile is
                // known (until then the ⚙ waits too).
                Text(missingProfile ?? profile.map { $0.isNoProfile ? (known ? $0.name : "Sidebar") : $0.name } ?? "Sidebar")
                    .font(DS.TextStyle.headline)
                    .foregroundStyle(pal.text)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            // Needs no Browser Profile, so it works before the window's is known.
            Button { CommandBarPanel.shared.show(over: sidebar.browserFrame) } label: { headerIcon("magnifyingglass") }
                .buttonStyle(PressStyle())
                .help("Command Bar (\(SidebarController.shared.findShortcut.display))")
                .accessibilityLabel("Command Bar")
            // No Sidebar Profile: nothing to make a folder in, so no + (a
            // disabled one looked like the others, PressStyle doesn't dim).
            if profile?.isNoProfile != true, missingProfile == nil {
                Button { if let p = profile { newFolder(in: nil, p) } } label: { headerIcon("plus") }
                    .buttonStyle(PressStyle())
                    .disabled(match == nil || profile == nil)
                    .opacity(match == nil || profile == nil ? 0.4 : 1)
                    .help("New Folder")
                    .accessibilityLabel("New Folder")
            }
            // The Sidebar Profile's settings: which one this Browser Profile
            // shows, a new one, rename, delete, and the sidebar's settings page.
            // A profile without the extension has none to choose until it is
            // installed, which the sidebar's body offers: no greyed ⚙.
            if missingProfile == nil { profileMenuButton(match: match, profile: profile, known: known) }
    }

    /// The browser profile this window shows that has no copy of the Tabs
    /// extension (`SidebarLook.missingExtension`), else nil.
    private var missingProfile: String? {
        if case .missingExtension(let p) = sidebar.look { return p }
        if case .spaceWithoutExtension(let s) = sidebar.look { return s }
        return nil
    }

    /// The ⚙: the Sidebar Profile's menu, which AppKit builds when it opens
    /// (`RowMenuItem`), so its Theme submenu can hold controls that change
    /// the sidebar while the menu stays open.
    private func profileMenuButton(match: Match?, profile: SidebarProfile?, known: Bool) -> some View {
        Button {
            gearMenu.popUp(profileMenu(match: match, profile: profile))
        } label: {
            // Drawn like its neighbours, so it grows with the text size as they do.
            headerIcon("gearshape")
        }
        .buttonStyle(PressStyle())
        .background(MenuAnchorView(anchor: gearMenu))
        .disabled(!known)
        .opacity(known ? 1 : 0.4) // PressStyle doesn't dim a disabled button
        .help(known ? "Sidebar Profile settings" : "Waiting to learn this window's Browser Profile")
        .accessibilityLabel("Sidebar Profile settings")
    }

    private func headerIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(DS.TextStyle.body)
            .foregroundStyle(pal.textSecondary)
            .frame(width: DS.scaled(24), height: DS.scaled(24))
            .contentShape(Rectangle())
    }

    private func profileMenu(match: Match?, profile: SidebarProfile?) -> [RowMenuItem] {
        var items: [RowMenuItem] = []
        if let m = match, let known = m.profile {
            items.append(.header("Show for \(m.session.browser) · \(known.name)"))
            for sp in sidebar.shelf.names {
                items.append(.button(sp.name, checked: sp.id == profile?.id) {
                    animate { lib.change(undoable: true) { $0.link(known.ref, to: sp.id) } }
                })
            }
            // Only its tabs (`betterlink sidebar profiles unassign`).
            items.append(.button("None", checked: profile?.isNoProfile == true) {
                animate { lib.change(undoable: true) { $0.unlink(known.ref) } }
            })
            items.append(.divider)
            items.append(.button("New Sidebar Profile…") {
                renaming = nil; iconEditing = nil; renamingProfile = nil; profileNameProblem = nil
                profileDraft = ""; creatingProfileFor = known.ref
            })
        }
        if let p = profile, !p.isNoProfile {
            items.append(.divider)
            items.append(.button("Rename…") { renaming = nil; iconEditing = nil; profileDraft = p.name; renamingProfile = p.id })
            // Changed right here, with the sidebar showing each change
            // (`betterlink sidebar profiles theme` does the same).
            items.append(.menu("Theme", [
                .view { SidebarThemeMenuView(profile: p.id) },
                .divider,
                .button("More Theme Settings…") {
                    SidebarThemeFocus.shared.profile = p.id
                    SidebarThemeFocus.shared.reveal = true
                    BetterlinkWindow.open(.sidebar)
                },
            ]))
            items.append(.button("Delete…", enabled: sidebar.shelf.names.count > 1) { confirmProfileDelete = p })
        }
        items.append(.divider)
        items.append(.button("Sidebar Settings…") { BetterlinkWindow.open(.sidebar) })
        return items
    }

    private func renameProfile(_ id: UUID) {
        let name = profileDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        // Unchanged or emptied: nothing to do. A name another profile has stays open to change.
        if !name.isEmpty, lib.library.profiles.first(where: { $0.id == id })?.name != name {
            if let problem = lib.library.nameProblem(name, except: id) { profileNameProblem = problem; return }
            lib.change(profile: id, undoable: true) { $0.name = name }
        }
        profileNameProblem = nil
        renamingProfile = nil
    }

    /// Makes the Sidebar Profile named in the header and shows it for `ref`.
    private func createProfile(for ref: ProfileRef) {
        if let problem = lib.library.nameProblem(profileDraft) { profileNameProblem = problem; return }
        if !ProLicense.canAddSidebarProfile(count: lib.library.profiles.count, access: ProModel.shared.access) {
            profileNameProblem = ProLicense.refusal(.moreSidebarProfiles)
            return
        }
        animate { lib.change(undoable: true) { _ = $0.addProfile(named: profileDraft, showingFor: ref) } }
        profileNameProblem = nil
        creatingProfileFor = nil
    }

    // MARK: - Favorites

    /// The Favorites, held over the list (`PinnedTopLayout`). With none there
    /// is nothing here: the header turns into the place to drop the first.
    /// In a scroll view of their own, which scrolls only when they are taller
    /// than their share of the sidebar (`PinnedFavorites`), and bounces only then.
    private func pinnedFavorites(_ p: SidebarProfile, _ m: Match, _ open: [BrowserTab], _ several: Picked?) -> some View {
        ScrollView {
            favoritesGrid(p, m, open, several)
                .padding(.horizontal, DS.Space.space2)
                .padding(.bottom, DS.Space.space2)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// Somewhere to drop what is being dragged (see DropSwap).
    private func dropZone(_ text: String, at spot: SidebarProfile.Spot, _ p: SidebarProfile, _ open: [BrowserTab]) -> some View {
        Text(text)
            .font(DS.TextStyle.caption)
            .foregroundStyle(pal.textTertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: DS.Radius.radiusSm, style: .continuous)
                .strokeBorder(pal.textTertiary, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .contentShape(Rectangle())
            .onDrop(of: SidebarDrag.accepted, isTargeted: nil) { drop($0, at: spot, p, open) }
    }

    /// Where saved rows dropped on the New Tab row go among the window's
    /// tabs: before the first tab under it, or after the last tab when there
    /// is none. Never among the pinned tabs, which the browser keeps first.
    static func firstLooseGap(_ loose: [BrowserTab], in window: [BrowserTab]) -> Int {
        let pinned = window.filter(\.pinned).count
        let gap = loose.map(\.index).min() ?? ((window.map(\.index).max() ?? -1) + 1)
        return max(gap, pinned)
    }

    /// The New Tab row while saved rows are dragged: dropped here, they are
    /// no longer saved and stay (or open) as the window's tabs (`unsave`).
    private func unsaveZone(gap: Int, _ p: SidebarProfile, _ m: Match) -> some View {
        Text("Drag here to unsave")
            .font(DS.TextStyle.caption)
            .foregroundStyle(pal.textTertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: DS.Radius.radiusSm, style: .continuous)
                .strokeBorder(pal.textTertiary, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .contentShape(Rectangle())
            .onDrop(of: SidebarDrag.accepted, isTargeted: nil) { providers in
                guard let d = dragging, SidebarDrag.onlySaved(d) else { dragging = nil; return false }
                SidebarDrag.keys(from: providers) { keys in
                    dragging = nil
                    unsave(keys, gap: gap, p, m)
                }
                return true
            }
    }

    /// Saved rows dropped among the window's tabs: they are no longer saved,
    /// as in Arc and Dia. A saved link's open tab stays open and moves to
    /// `gap` (the browser's index: before the tab now there); a link with no
    /// tab opens there, behind the tab you are on. A folder does this for
    /// every link in it. Undo puts the saved rows back.
    private func unsave(_ dropped: [String], gap: Int, _ p: SidebarProfile, _ m: Match) {
        let ids = dropped.flatMap(SidebarDrag.keys(in:)).compactMap(Self.savedID)
        guard !ids.isEmpty else { return }
        var out: (removed: [SidebarProfile.Removed], links: [SavedLink]) = ([], [])
        let label = Self.unsaveLabel(ids, in: p)
        let was = lib.history.undo.last?.id
        edit(p.id, label: label) { out = $0.unsave(ids) }
        guard !out.removed.isEmpty else { return }
        // Which tab each link had, from the sidebar as it was before the drop.
        var seen = Set<Int>()
        let open = out.links.compactMap { m.tab(for: $0) }.filter { seen.insert($0.id).inserted }
        let closed = out.links.filter { m.tab(for: $0) == nil }
        if let window = m.window, m.session.can(.move) {
            let order = window.tabs.sorted { $0.index < $1.index }.map(\.id)
            for step in TabMove.steps(open.map(\.id), to: gap, in: order) {
                tabs.move(tab: step.tab, to: step.index, in: m.session, windowId: window.id)
            }
        }
        // The new tabs after the ones that moved, in the links' order.
        let first = gap - open.filter { $0.index < gap }.count + open.count
        for (i, l) in closed.enumerated() {
            tabs.openBehind(l.url, in: m.session, windowId: m.window?.id, at: first + i)
        }
        animate { selection.clear() }
        if let step = lib.history.undo.last, step.id != was { offerUndo(step, .unsaved(out.removed)) }
    }

    /// Unsave “Docs”, or Unsave 3 Items: what Undo names it.
    static func unsaveLabel(_ ids: [UUID], in p: SidebarProfile) -> String {
        let roots = p.roots(of: ids)
        guard roots.count == 1 else { return "Unsave \(roots.count) Items" }
        let name = p.folder(roots[0])?.name ?? p.savedLink(roots[0])?.title ?? ""
        return "Unsave \u{201C}\(name)\u{201D}"
    }

    /// A drop on a zone or on the Favorites' empty space. The keys arrive
    /// later, so whether it is taken is decided from what this sidebar is
    /// dragging: a drop that would move nothing (a folder onto the Favorites)
    /// is refused, and slides back. Not known here: a tab whose page is already
    /// a Favorite counts as taken and saves nothing, and a row dragged from
    /// another window's sidebar is taken as it was before.
    private func drop(_ providers: [NSItemProvider], at spot: SidebarProfile.Spot, _ p: SidebarProfile, _ open: [BrowserTab]) -> Bool {
        guard dragging == nil || allowed(spot, p) else {
            dragging = nil
            return false
        }
        SidebarDrag.keys(from: providers) { keys in
            dragging = nil
            apply(keys, at: spot, p, open)
        }
        return true
    }

    private func favoritesGrid(_ p: SidebarProfile, _ m: Match, _ open: [BrowserTab], _ several: Picked?) -> some View {
        // Not lazy: the list must be able to scroll to any tile (#122, TileGrid).
        TileGridLayout(minimum: DS.scaled(44), maximum: DS.scaled(64), spacing: 6) {
            ForEach(p.favorites) { link in
                let tab = m.tab(for: link)
                let isOpen = tab != nil
                let picked = selection.contains(.favorite(link.id))
                Button { click(.favorite(link.id)) { sidebar.openOrSwitch(link, m) } } label: {
                    SavedIcon(icons: [link.icon, tab?.favIconUrl], title: link.title, loading: tab?.isLoading ?? false, mark: link.mark)
                        .frame(maxWidth: .infinity, minHeight: DS.scaled(40))
                        .background(RoundedRectangle(cornerRadius: DS.Radius.radiusMd, style: .continuous)
                            .fill(isOpen || picked ? pal.selected : pal.hover.opacity(0.6)))
                        .modifier(FocusRing(on: isCursor(.favorite(link.id)), radius: DS.Radius.radiusMd))
                }
                .buttonStyle(PressStyle())
                // Not a Tab stop, as the rows aren't (`SidebarRow`).
                .focusable(false)
                // Picked with others for one action: a check on the tile's other corner.
                .overlay(alignment: .topLeading) {
                    if picked { PickedMark().offset(x: -2, y: -2).transition(Motion.pop(reduceMotion)) }
                }
                // Its tab plays sound (or is silenced): the speaker sits on the
                // tile's corner, a button of its own.
                .overlay(alignment: .topTrailing) {
                    if let tab {
                        TabSpeaker(tab: tab, name: link.title, canMute: m.session.can(.mute), onTile: true) {
                            tabs.setMuted(!tab.muted, tab, in: m.session)
                        }
                        .offset(x: 2, y: -2)
                    }
                }
                .id(SidebarRowID.favorite(link.id))
                .onHover { hovered.set(.favorite(link.id), $0) }
                .onDrag { drag(dragKey(.favorite(link.id))) }
                .modifier(dropRow(link.id, horizontal: true, canHold: false, p, open) { zone in
                    let i = p.favorites.firstIndex { $0.id == link.id } ?? p.favorites.count
                    return .favorites(zone == .before ? i : i + 1)
                })
                .transition(Motion.pop(reduceMotion))
                .help(link.title)
                .accessibilityLabel(isOpen ? "\(link.title), open" : link.title)
                .accessibilityAddTraits(picked ? .isSelected : [])
                .rowMenu(.favorite(link.id), in: favoriteMenuPlaces, space: Self.favoriteMenus) {
                    favoriteMenuItems(link, tab, picked, several, p, m)
                }
            }
        }
        // A right-click or Control-click on a Favorite: its menu (`RowMenuCatcher`, as in the list).
        .coordinateSpace(.named(Self.favoriteMenus))
        .overlay { RowMenuCatcher(places: favoriteMenuPlaces) { row in menuItems(for: row) } }
        .padding(.horizontal, DS.Space.space1)
        .animation(Motion.quick(reduceMotion), value: p.favorites.map(\.id))
        .animation(Motion.quick(reduceMotion), value: open.map(\.url))
        // Dropped on the grid's empty space: the end of the Favorites.
        .onDrop(of: SidebarDrag.accepted, isTargeted: nil) { drop($0, at: .favorites(p.favorites.count), p, open) }
    }

    // MARK: - Tab groups

    /// The keyboard's rows for the window's own tabs: each group's header,
    /// then its tabs unless it is collapsed.
    static func tabRows(_ runs: [TabGroupRuns.Row]) -> [SidebarRowID] {
        runs.flatMap { run -> [SidebarRowID] in
            switch run {
            case .tab(let t): return [.tab(t.id)]
            case .group(let g, let tabs): return [.group(g.id)] + (g.collapsed ? [] : tabs.map { .tab($0.id) })
            }
        }
    }

    /// What animates when it changes: the runs and whether each group is open.
    static func runKeys(_ runs: [TabGroupRuns.Row]) -> [String] {
        runs.map { run in
            if case .group(let g, _) = run { return run.id + (g.collapsed ? "-c" : "") }
            return run.id
        }
    }

    /// One of the window's own tabs, drawn again only when its `RowKey` changes.
    /// `indented`: it is in a tab group, under the group's header.
    @ViewBuilder
    private func looseTabRow(_ tab: BrowserTab, indented: Bool, _ profile: SidebarProfile, _ m: Match, _ windowTabs: [BrowserTab],
                             _ order: [RowKey.Place], _ several: Picked?) -> some View {
        if renamingTab == tab.id {
            tabNameField(tab, indented: indented, m)
        } else {
            plainTabRow(tab, indented: indented, profile, m, windowTabs, order, several)
        }
    }

    /// Rename Tab's field, in the row's place: Return keeps the name (empty
    /// shows the page's title again), Escape leaves it as it was.
    private func tabNameField(_ tab: BrowserTab, indented: Bool, _ m: Match) -> some View {
        SidebarRow(indent: indented ? Self.indent : 0, focused: true, editing: true, label: "Name for \(sidebar.title(of: tab).shown)") {
        } content: {
            SavedIcon(icons: [tab.favIconUrl], title: URL(string: tab.url)?.host() ?? tab.url)
            TextField(sidebar.current(tab).title.isEmpty ? "Name" : sidebar.current(tab).title, text: $draftName)
                .textFieldStyle(.plain)
                .scrollsWhileEditing()
                .foregroundStyle(pal.text)
                .font(DS.TextStyle.body)
                .focused($nameFocused)
                .onAppear { focusNameField() }
                .onSubmit {
                    TabNamesModel.shared.rename(sidebar.current(tab), to: draftName, in: m.session)
                    renamingTab = nil
                }
                .onExitCommand { renamingTab = nil }
        }
        .sidebarRow(SidebarRowID.tab(tab.id), in: rowPlaces, space: Self.listContent)
    }

    private func startTabRename(_ tab: BrowserTab) {
        renaming = nil
        renamingGroup = nil
        renamingProfile = nil
        iconEditing = nil
        draftName = sidebar.name(of: tab) ?? ""
        nameFocused = false
        renamingTab = tab.id
    }

    private func plainTabRow(_ tab: BrowserTab, indented: Bool, _ profile: SidebarProfile, _ m: Match, _ windowTabs: [BrowserTab],
                             _ order: [RowKey.Place], _ several: Picked?) -> some View {
        SkipUnchanged(key: rowKey(tab, profile, m, order, several, indented: indented)) {
            SidebarTabRow(tab: tab, title: sidebar.title(of: tab), canMute: m.session.can(.mute),
                          indent: indented ? Self.indent : 0,
                          focused: isCursor(.tab(tab.id)), picked: selection.contains(.tab(tab.id)),
                          hover: { [hovered] inside in hovered.set(.tab(tab.id), inside) }) {
                click(.tab(tab.id)) {
                    tabs.activate(tab, in: m.session)
                    sidebar.returnFocusToBrowser()
                }
            } close: {
                closeTabs(tab, in: m.session)
            } mute: {
                tabs.setMuted(!tab.muted, tab, in: m.session)
            }
            .onDrag { drag(dragKey(.tab(tab.id))) }
            // Drop a tab before or after another to reorder the window's tabs (`tabListDrop`).
            .dropPlace(Self.rowID(tab), in: tabPlaces, space: Self.tabList)
            .rowMenu(.tab(tab.id), in: listMenuPlaces, space: Self.listMenus) { tabRowMenuItems(tab, profile, m, windowTabs, several) }
        }
        .equatable()
        .sidebarRow(SidebarRowID.tab(tab.id), in: rowPlaces, space: Self.listContent)
        .transition(Motion.reveal(reduceMotion))
    }

    /// A tab group's header, in the group's color: a click collapses or
    /// expands it, in the browser too, as Chrome's own strip does.
    private func groupRow(_ g: TabGroup, _ inside: [BrowserTab], _ p: SidebarProfile, _ m: Match) -> some View {
        let label = TabGroupRuns.label(g, count: inside.count)
        return SidebarRow(focused: isCursor(.group(g.id)), editing: renamingGroup == g.id,
                          label: "Tab group \(label), \(g.collapsed ? "collapsed" : "expanded"), \(inside.count) \(inside.count == 1 ? "tab" : "tabs")") {
            tabs.setCollapsed(!g.collapsed, g, in: m.session)
        } content: {
            TabGroupGlyph(color: g.color, collapsed: g.collapsed)
            if renamingGroup == g.id {
                TextField("Name", text: $draftName)
                    .textFieldStyle(.plain)
                    .scrollsWhileEditing()
                    .foregroundStyle(pal.text)
                    .font(DS.TextStyle.body)
                    .focused($nameFocused)
                    .onAppear { focusNameField() }
                    .onSubmit { tabs.rename(g, to: draftName, in: m.session); renamingGroup = nil }
                    .onExitCommand { renamingGroup = nil }
            } else {
                Text(label).font(DS.TextStyle.body).lineLimit(1).foregroundStyle(pal.text)
                if g.collapsed, !g.title.isEmpty {
                    Text("\(inside.count)").font(DS.TextStyle.body).foregroundStyle(pal.textSecondary)
                }
            }
        }
        .rowMenu(.group(g.id), in: listMenuPlaces, space: Self.listMenus) { groupMenuItems(g, inside, p, m) }
    }

    private func groupMenuItems(_ g: TabGroup, _ inside: [BrowserTab], _ p: SidebarProfile, _ m: Match) -> [RowMenuItem] {
        var items: [RowMenuItem] = []
        if m.session.can(.updateGroup) {
            items.append(.button(g.collapsed ? "Expand Group" : "Collapse Group") { tabs.setCollapsed(!g.collapsed, g, in: m.session) })
            items.append(.button("Rename Group") { startGroupRename(g) })
            // A menu draws a symbol in one color: the swatch is a picture.
            items.append(.menu("Color", TabGroup.colors.map { c in
                .button(c == g.color ? "\(c.capitalized) ✓" : c.capitalized, image: dotImage(Color(hex: TabGroup.rgb(c)))) {
                    tabs.recolor(g, to: c, in: m.session)
                }
            }))
        }
        // The group's pages, saved as links: the tabs become the links' tabs
        // and show in the new folder from then on.
        if !p.isNoProfile { items.append(.button("Save Group as Folder") { saveGroupAsFolder(g, inside, p) }) }
        items.append(.button("Copy Links") { TabsModel.copy(inside.map(\.url).joined(separator: "\n")) })
        items.append(.divider)
        if m.session.can(.ungroup) { items.append(.button("Ungroup") { tabs.ungroup(inside, in: m.session) }) }
        items.append(.button("Close Group") { closeTabs(inside, in: m.session) })
        return items
    }

    private func startGroupRename(_ g: TabGroup) {
        renaming = nil
        renamingTab = nil
        renamingProfile = nil
        iconEditing = nil
        draftName = g.title
        nameFocused = false
        renamingGroup = g.id
    }

    /// A folder named after the group, holding a link for each of its tabs.
    private func saveGroupAsFolder(_ g: TabGroup, _ inside: [BrowserTab], _ p: SidebarProfile) {
        let links = inside.map { savedLink($0) }
        guard !links.isEmpty else { return }
        edit(p.id) { _ = $0.addFolder(TabGroupRuns.label(g, count: inside.count), holding: [], and: links) }
        for (t, l) in zip(inside, links) { holdIfSaved(t, l) }
    }

    /// The tab menu's Add to Group and Remove from Group.
    private func groupItems(_ tab: BrowserTab, _ m: Match) -> [RowMenuItem] {
        var items: [RowMenuItem] = []
        if m.session.can(.group) {
            let others = (m.window?.groups.values.sorted { $0.id < $1.id } ?? []).filter { $0.id != tab.groupId }
            items.append(.menu("Add to Group", [.button("New Group") { tabs.group([tab], into: nil, in: m.session) }, .divider]
                + others.map { g in
                    .button(TabGroupRuns.label(g, count: m.window?.tabs.filter { $0.groupId == g.id }.count ?? 0)) {
                        tabs.group([tab], into: g, in: m.session)
                    }
                }))
        }
        if tab.groupId != TabGroup.none, m.session.can(.ungroup) {
            items.append(.button("Remove from Group") { tabs.ungroup([tab], in: m.session) })
        }
        return items
    }

    // MARK: - Folders

    /// One saved item and, for an open folder, what is in it. Each row is
    /// drawn again only when what it shows changes (`SavedRowKey`): opening one
    /// folder used to draw every row on screen again, two or three times.
    private func node(_ item: SidebarItem, depth: Int, _ p: SidebarProfile, _ m: Match, _ open: [BrowserTab], _ several: Picked?) -> AnyView {
        // Counted at every depth, timed at the top one (which holds the rest).
        let began = PerfTrace.began()
        defer { PerfTrace.ended("node", began, timed: depth == 0) }
        switch item {
        case .folder(let f):
            return AnyView(VStack(alignment: .leading, spacing: 1) {
                SkipUnchanged(key: savedKey(.folder(id: f.id, name: f.name, icon: f.icon, color: f.color, expanded: f.expanded),
                                            depth: depth, tab: nil, away: false, p, m, several)) {
                    folderRow(f, depth: depth, p, m, open, several)
                }
                .equatable()
                .id(SidebarRowID.folder(f.id))
                if let editing = iconEditing, editing.id == f.id, editing.kind == .emoji {
                    emojiGrid(f.id, p, indent: CGFloat(depth) * Self.indent)
                        .transition(Motion.reveal(reduceMotion))
                }
                if f.expanded {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(f.items) { child in node(child, depth: depth + 1, p, m, open, several) }
                    }
                    .transition(Motion.reveal(reduceMotion))
                } else {
                    // Closed, it still shows the tab you are on when that tab is
                    // inside it, as Dia does; its other tabs fold away with it.
                    ForEach(SidebarRows.peek(f, active: m.activeLinks)) { l in
                        node(.link(l), depth: depth + 1, p, m, open, several).transition(Motion.reveal(reduceMotion))
                    }
                }
            }
            .clipped())
        case .link(let l):
            let tab = m.tab(for: l)
            // Like Arc: the link's tab has moved on to another page.
            let away = tab != nil && m.links.isAway(l.id)
            let row = SkipUnchanged(key: savedKey(.link(l), depth: depth, tab: tab, away: away, p, m, several)) {
                linkRow(l, depth: depth, tab: tab, away: away, p, m, open, several)
            }
            .equatable()
            .id(SidebarRowID.link(l.id))
            guard let editing = iconEditing, editing.id == l.id, editing.kind == .emoji else { return AnyView(row) }
            return AnyView(VStack(alignment: .leading, spacing: 1) {
                row
                emojiGrid(l.id, p, indent: CGFloat(depth) * Self.indent).transition(Motion.reveal(reduceMotion))
            })
        }
    }

    /// A folder's row. Drawn only when its `SavedRowKey` changes, so what it
    /// does must not depend on anything outside the key (see `savedKey`).
    private func folderRow(_ f: SidebarFolder, depth: Int, _ p: SidebarProfile, _ m: Match, _ open: [BrowserTab],
                           _ several: Picked?) -> some View {
        SidebarRow(indent: CGFloat(depth) * Self.indent, focused: isCursor(.folder(f.id)),
                   picked: selection.contains(.folder(f.id)),
                   editing: renaming == f.id || iconEditing?.id == f.id,
                   label: "Folder \(f.name), \(f.expanded ? "open" : "closed")") {
            // Command and Shift pick the folder; Option alone opens or closes every folder.
            click(.folder(f.id)) { toggleFolder(f, all: NSEvent.modifierFlags.contains(.option), p) }
        } content: {
            if let editing = iconEditing, editing.id == f.id {
                iconField(f.id, f.name, editing.kind, p) { icon in FolderGlyph(icon: icon, color: f.color, expanded: f.expanded) }
            } else {
                FolderGlyph(icon: f.icon, color: f.color, expanded: f.expanded)
                nameOrField(f.id, f.name, p)
            }
        }
        .onDrag { drag(dragKey(.folder(f.id))) }
        .dropPlace(f.id, in: savedPlaces, space: Self.savedList)
        .rowMenu(.folder(f.id), in: listMenuPlaces, space: Self.listMenus) { folderMenuItems(f, p, several) }
    }

    private func folderMenuItems(_ f: SidebarFolder, _ p: SidebarProfile, _ several: Picked?) -> [RowMenuItem] {
        if let several, selection.contains(.folder(f.id)) { return bulkMenuItems(several) }
        return [.button("New Folder Inside") { newFolder(in: f.id, p) },
                .button("Rename") { startRename(f.id, f.name) },
                iconMenuItem(f.id, f.icon, p),
                colorMenuItem(f, p)]
            + moveMenuItems(f.id, isFolder: true, inFavorites: false, p)
            // What is in it, as it is when chosen (the row isn't drawn
            // again for its links' tabs coming and going), #41.
            + [.divider,
               .button("Open All") { openAll(in: f.id) },
               .button("Close All Tabs") { closeAll(in: f.id) },
               .button("Copy All Links") { copyAll(in: f.id) },
               .divider,
               .button("Delete Folder") { deleteFolder(f, p) }]
    }

    /// A saved link's row, drawn only when its `SavedRowKey` changes.
    private func linkRow(_ l: SavedLink, depth: Int, tab: BrowserTab?, away: Bool, _ p: SidebarProfile, _ m: Match,
                         _ open: [BrowserTab], _ several: Picked?) -> some View {
        SidebarRow(indent: CGFloat(depth) * Self.indent, selected: tab?.active == true,
                   focused: isCursor(.link(l.id)), picked: selection.contains(.link(l.id)),
                   editing: renaming == l.id || iconEditing?.id == l.id,
                   hover: { [hovered] inside in hovered.set(.link(l.id), inside) },
                   label: tab == nil ? l.title : (away ? "\(l.title), open on another page" : "\(l.title), open")) {
            click(.link(l.id)) {
                // The window's tabs as they are now: another tab at its address
                // may have opened since the row was drawn.
                if let n = now(), let link = n.profile.savedLink(l.id) { sidebar.openOrSwitch(link, n.match) } else { sidebar.openOrSwitch(l, m) }
            }
        } content: {
            if let editing = iconEditing, editing.id == l.id {
                iconField(l.id, l.title, editing.kind, p) { icon in SavedIcon(icons: [tab?.favIconUrl, l.icon], title: l.title, mark: icon) }
            } else {
                SavedIcon(icons: [tab?.favIconUrl, l.icon], title: l.title, loading: tab?.isLoading ?? false, mark: l.mark)
                // Dim while closed, full strength while open.
                nameOrField(l.id, l.title, p)
                    .foregroundStyle(tab == nil ? pal.textSecondary : pal.text)
            }
            if away, let tab, renaming != l.id, iconEditing?.id != l.id {
                TabTitleText(title: sidebar.title(of: tab), url: tab.url, before: "/ ")
                    .font(DS.TextStyle.body).lineLimit(1)
                    .foregroundStyle(pal.textTertiary)
                    .layoutPriority(-1)
            }
        } trailing: {
            if let tab {
                TabSpeaker(tab: tab, name: l.title, canMute: m.session.can(.mute)) {
                    tabs.setMuted(!tab.muted, tab, in: m.session)
                }
            }
            if away, let tab, m.session.can(.navigate) {
                Button { backToSaved(l, tab, m) } label: { RowIcon("arrow.uturn.backward") }
                    .buttonStyle(PressStyle())
                    .foregroundStyle(pal.textSecondary)
                    .help("Back to \(l.title)")
                    .accessibilityLabel("Back to \(l.title)")
            }
        }
        .onDrag { drag(dragKey(.link(l.id))) }
        .dropPlace(l.id, in: savedPlaces, space: Self.savedList)
        .rowMenu(.link(l.id), in: listMenuPlaces, space: Self.listMenus) { linkRowMenuItems(l, tab, p, m, several) }
    }

    private func linkRowMenuItems(_ l: SavedLink, _ tab: BrowserTab?, _ p: SidebarProfile, _ m: Match, _ several: Picked?) -> [RowMenuItem] {
        if let several, selection.contains(.link(l.id)) { return bulkMenuItems(several) }
        return linkMenuItems(l, tab, p, m)
    }

    private func tabRowMenuItems(_ tab: BrowserTab, _ p: SidebarProfile, _ m: Match, _ open: [BrowserTab], _ several: Picked?) -> [RowMenuItem] {
        if let several, selection.contains(.tab(tab.id)) { return bulkMenuItems(several) }
        return tabMenuItems(tab, p, m, open)
    }

    private func favoriteMenuItems(_ link: SavedLink, _ tab: BrowserTab?, _ picked: Bool, _ several: Picked?, _ p: SidebarProfile,
                                   _ m: Match) -> [RowMenuItem] {
        if let several, picked { return bulkMenuItems(several) }
        return heldMenuItems(link, tab, p, m) + moveMenuItems(link.id, isFolder: false, inFavorites: true, p)
            + [.divider, .button("Remove from Favorites") { deleteWithUndo(link.id, link.title, p) }]
    }

    /// A saved link's menu: the same items, in the same order, as it had in SwiftUI.
    private func linkMenuItems(_ l: SavedLink, _ tab: BrowserTab?, _ p: SidebarProfile, _ m: Match) -> [RowMenuItem] {
        var items: [RowMenuItem] = [
            .button("Rename") { startRename(l.id, l.title) },
            .button("Edit Address…") { startRename(l.id, l.url); editingAddress = true },
            iconMenuItem(l.id, l.mark, p),
            .button("New Folder") { newFolder(in: p.parent(of: l.id), p) },
        ]
        items += heldMenuItems(l, tab, p, m)
        items += moveMenuItems(l.id, isFolder: false, inFavorites: false, p)
        items += [.divider, .button("Remove") { deleteWithUndo(l.id, l.title, p) }]
        return items
    }

    private func iconMenuItem(_ id: UUID, _ icon: FolderIcon?, _ p: SidebarProfile) -> RowMenuItem {
        var items: [RowMenuItem] = [
            .button("Choose Emoji…") { startIcon(id, icon, .emoji) },
            .button("Choose Symbol…") { startIcon(id, icon, .symbol) },
        ]
        if icon != nil { items += [.divider, .button("Remove Icon") { edit(p.id) { $0.setIcon(id, to: nil) } }] }
        return .menu("Icon", items)
    }

    private func heldMenuItems(_ l: SavedLink, _ tab: BrowserTab?, _ p: SidebarProfile, _ m: Match) -> [RowMenuItem] {
        var items: [RowMenuItem] = []
        if let tab {
            if m.links.isAway(l.id) {
                if m.session.can(.navigate) { items.append(.button("Back to Saved Page") { backToSaved(l, tab, m) }) }
                items.append(.button("Save This Page Here", enabled: !p.favoriteTaken(tab.url, for: l.id)) {
                    edit(p.id) { $0.repoint(l.id, to: tab.url, icon: tab.favIconUrl.hasPrefix("data:") ? tab.favIconUrl : nil) }
                    holds.hold(tab, for: l.id, in: m.session)
                })
            }
            if m.session.can(.mute) && (tab.audible || tab.muted) {
                items.append(.button(tab.muted ? "Unmute Tab" : "Mute Tab") { tabs.setMuted(!tab.muted, tab, in: m.session) })
            }
            items.append(.button("Close Tab") { closeTabs(tab, in: m.session) })
        }
        items.append(.button("Copy Link") { TabsModel.copy(l.url) })
        return items
    }

    /// What Undo calls moving a row: of two neighbours that change places,
    /// the history can't tell which one moved.
    private func moveLabel(_ id: UUID, _ p: SidebarProfile) -> String? {
        p.row(id).map { SidebarHistory.named("Move", [$0]) }
    }

    /// Move Up, Move Down and Move to, for a row's context menu.
    private func moveMenuItems(_ id: UUID, isFolder: Bool, inFavorites: Bool, _ p: SidebarProfile) -> [RowMenuItem] {
        let parent = inFavorites ? nil : p.parent(of: id)
        let list: [UUID] = inFavorites ? p.favorites.map(\.id) : p.children(of: parent).map(\.id)
        let i = list.firstIndex(of: id) ?? 0
        var to: [RowMenuItem] = []
        if !isFolder && !inFavorites {
            to.append(.button(p.favoritesFull ? Self.favoritesFullTitle : "Favorites", enabled: !p.favoritesFull) {
                edit(p.id) { $0.place(id, at: .favorites(p.favorites.count)) }
            })
        }
        if inFavorites || parent != nil {
            to.append(.button("Top Level") { edit(p.id) { $0.place(id, at: .items(parent: nil, index: p.items.count)) } })
        }
        let mine: Set<UUID> = isFolder ? Set(Self.folders(p.children(of: id), prefix: "").map(\.id) + [id]) : []
        for f in Self.folders(p.items, prefix: "") where !mine.contains(f.id) && f.id != parent {
            to.append(.button(f.label) { edit(p.id) { $0.place(id, at: .items(parent: f.id, index: p.children(of: f.id).count)) } })
        }
        return [
            .button("Move Up", enabled: i != 0) { edit(p.id, label: moveLabel(id, p)) { $0.place(id, at: inFavorites ? .favorites(i - 1) : .items(parent: parent, index: i - 1)) } },
            .button("Move Down", enabled: i < list.count - 1) { edit(p.id, label: moveLabel(id, p)) { $0.place(id, at: inFavorites ? .favorites(i + 2) : .items(parent: parent, index: i + 2)) } },
            .menu("Move to…", to),
        ]
    }

    /// Everything a saved row shows, and what its actions and menus use:
    /// the rest of the profile through `shape`, the browser session, and
    /// what is picked while this row is. Whatever a row comes to read must be
    /// added here.
    private func savedKey(_ item: SavedRowKey.Item, depth: Int, tab: BrowserTab?, away: Bool,
                          _ p: SidebarProfile, _ m: Match, _ several: Picked?) -> SavedRowKey {
        let id = item.id
        let row: SidebarRowID = item.isFolder ? .folder(id) : .link(id)
        var draft: String?
        if let editing = iconEditing, editing.id == id { draft = "\(editing.kind) \(iconDraft)" }
        let picked = selection.contains(row)
        return SavedRowKey(item: item, depth: depth, profile: p.id, shape: sidebar.shelf.shape, tab: tab, away: away,
                           session: m.session.socketPath, ops: m.session.ops, window: m.window?.id,
                           focused: isCursor(row), renaming: renaming == id, iconDraft: draft,
                           picked: picked ? selection : nil, pickedShown: picked ? several?.shown : nil,
                           palette: sidebar.palette, reduceMotion: reduceMotion, textSize: TextScale.shared.size)
    }

    @ViewBuilder
    private func nameOrField(_ id: UUID, _ name: String, _ p: SidebarProfile) -> some View {
        if renaming == id {
            TextField(editingAddress ? "Address" : "Name", text: $draftName)
                .textFieldStyle(.plain)
                .scrollsWhileEditing()
                .foregroundStyle(pal.text)
                .font(DS.TextStyle.body)
                .focused($nameFocused)
                .onAppear { focusNameField() }
                .onSubmit {
                    if editingAddress {
                        // Not an address, or another Favorite's: the field stays open to fix it.
                        guard let url = SavedLink.address(typed: draftName), !p.favoriteTaken(url, for: id) else { return NSSound.beep() }
                        // A new address gets the new page's icon when it is next open, not the old site's.
                        edit(p.id) { $0.repoint(id, to: url, icon: nil) }
                    } else {
                        edit(p.id) { $0.rename(id, to: draftName) }
                    }
                    renaming = nil
                }
                .onExitCommand { renaming = nil }
        } else {
            Text(name).font(DS.TextStyle.body).lineLimit(1) // color: the caller's, else the sidebar's default
        }
    }

    private func startRename(_ id: UUID, _ name: String) {
        renamingTab = nil
        renamingProfile = nil
        iconEditing = nil
        editingAddress = false
        draftName = name
        // Unset first: SwiftUI moves the keyboard only when the focus changes.
        nameFocused = false
        renaming = id
    }

    /// Gives the name field the keyboard as it opens. Opened from a menu
    /// (Rename, New Folder, New Folder with Selection) it was seen on screen
    /// to take typing only after a click, as the icon field was, so it is
    /// tried the same way: again a turn later and once the menu has closed,
    /// making the panel key when it isn't. The browser stays the active app.
    private func focusNameField() {
        func attempt(last: Bool) {
            guard renaming != nil || renamingGroup != nil || renamingTab != nil else { return }
            if let panel = sidebar.shownPanel, !panel.isKeyWindow { panel.makeKey() }
            if !nameFocused {
                nameFocused = true
            } else if last, !(sidebar.shownPanel?.firstResponder is NSTextView) {
                // Set, and it did not take: SwiftUI moves the focus only on a change.
                nameFocused = false
                DispatchQueue.main.async { nameFocused = true }
            }
        }
        attempt(last: false)
        DispatchQueue.main.async { attempt(last: false) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { attempt(last: true) }
    }

    // MARK: - Folder icons

    enum IconKind { case emoji, symbol }

    /// Icon in a folder's or saved link's menu: an emoji, a built-in symbol,
    /// or the folder glyph (the site's icon, for a link) again. Each is typed
    /// in the row, as a rename is.
    /// Color in a folder's menu: Chrome's tab group colors, on its glyph.
    private func colorMenuItem(_ f: SidebarFolder, _ p: SidebarProfile) -> RowMenuItem {
        // A menu draws a symbol in one color: the swatch is a picture.
        var items: [RowMenuItem] = FolderColor.names.map { c in
            .button(c == f.color ? "\(c.capitalized) ✓" : c.capitalized, image: dotImage(Color(hex: TabGroup.rgb(c)))) {
                edit(p.id) { $0.setColor(f.id, to: c) }
            }
        }
        if f.color != nil { items += [.divider, .button("No Color") { edit(p.id) { $0.setColor(f.id, to: nil) } }] }
        return .menu("Color", items)
    }

    private func startIcon(_ id: UUID, _ icon: FolderIcon?, _ kind: IconKind) {
        renaming = nil
        renamingProfile = nil
        // A symbol's name starts as the one it has, to change a little; an
        // emoji starts empty, so the one typed is the only one there.
        if kind == .symbol, case .symbol(let name)? = icon { iconDraft = name } else { iconDraft = "" }
        // Unset first: SwiftUI moves the keyboard only when the focus changes,
        // and a field left from the last icon may still count as focused.
        iconFocused = false
        animate { iconEditing = (id, kind) }
    }

    private func endIcon() {
        iconFocused = false
        animate { iconEditing = nil }
    }

    /// Gives the icon field the keyboard as it opens, as Rename's field takes
    /// it. Opened from the Icon submenu, the first try was seen to miss (on
    /// screen, typing reached the field only after a click), so it is tried
    /// again a turn later and once the menu has closed, making the panel key
    /// when it isn't. The panel never activates betterlink, so the browser
    /// stays the active app.
    private func focusIconField() {
        func attempt(last: Bool) {
            guard iconEditing != nil else { return }
            if let panel = sidebar.shownPanel, !panel.isKeyWindow { panel.makeKey() }
            if !iconFocused {
                iconFocused = true
            } else if last, !(sidebar.shownPanel?.firstResponder is NSTextView) {
                // Set, and it did not take: SwiftUI moves the focus only on a change.
                iconFocused = false
                DispatchQueue.main.async { iconFocused = true }
            }
        }
        attempt(last: false)
        DispatchQueue.main.async { attempt(last: false) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { attempt(last: true) }
    }

    /// What `iconDraft` would set, or nil while it isn't one yet.
    private func draftIcon(_ kind: IconKind) -> FolderIcon? {
        switch kind {
        case .emoji: return try? FolderIcon.checkedEmoji(iconDraft)
        case .symbol: return try? FolderIcon.checkedSymbol(iconDraft, exists: SymbolCheck.exists)
        }
    }

    /// The row while its icon is typed: a preview where the icon goes, then
    /// the field. An emoji is set as soon as one is typed or pasted, or
    /// clicked in the grid below the row; a symbol's name is set with Return,
    /// once the preview shows it. Esc leaves the icon as it was.
    @ViewBuilder
    private func iconField<Preview: View>(_ id: UUID, _ name: String, _ kind: IconKind, _ p: SidebarProfile,
                                          @ViewBuilder preview: (FolderIcon) -> Preview) -> some View {
        let draft = draftIcon(kind)
        Group {
            if let draft { preview(draft) }
            else {
                Image(systemName: "questionmark.square.dashed").foregroundStyle(pal.textTertiary).frame(width: DS.scaled(16))
                    .accessibilityHidden(true)
            }
        }
        TextField(kind == .emoji ? "Emoji" : "Symbol name, such as star.fill", text: $iconDraft)
            .textFieldStyle(.plain)
            .scrollsWhileEditing()
            .foregroundStyle(pal.text)
            .font(DS.TextStyle.body)
            .focused($iconFocused)
            .accessibilityLabel(kind == .emoji ? "Emoji for \(name)" : "Symbol name for \(name)")
            // A field of its own for each kind, so switching kinds opens it afresh.
            .id(kind)
            .onAppear { focusIconField() }
            .onChange(of: iconDraft) { _, _ in
                if kind == .emoji, let icon = draftIcon(.emoji) { setIcon(id, icon, p) }
            }
            .onSubmit {
                if let icon = draftIcon(kind) { setIcon(id, icon, p) } else { NSSound.beep() }
            }
            .onExitCommand { endIcon() }
    }

    /// Under a row choosing an emoji: common ones to click. The Mac's emoji
    /// picker opens only for the active app's field, and this panel never
    /// makes betterlink the active app (opening it brought another app
    /// forward instead), so the sidebar offers its own; any other emoji can
    /// be typed or pasted into the field.
    private func emojiGrid(_ id: UUID, _ p: SidebarProfile, indent: CGFloat) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: DS.scaled(26), maximum: DS.scaled(30)), spacing: 2)], spacing: 2) {
            ForEach(FolderIcon.suggestedEmoji, id: \.self) { e in
                Button { setIcon(id, .emoji(e), p) } label: {
                    Text(e).font(DS.TextStyle.body).frame(width: DS.scaled(26), height: DS.scaled(26)).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .help(e)
                .accessibilityLabel(e)
            }
        }
        .padding(.leading, DS.Space.space2 + indent)
        .padding(.trailing, DS.Space.space2)
        .padding(.vertical, DS.Space.space1)
    }

    private func setIcon(_ id: UUID, _ icon: FolderIcon, _ p: SidebarProfile) {
        edit(p.id) { $0.setIcon(id, to: icon) }
        endIcon()
    }

    private func newFolder(in parent: UUID?, _ p: SidebarProfile) {
        var made: UUID?
        edit(p.id) { made = $0.addFolder("New Folder", in: parent) }
        if let made { startRename(made, "New Folder") }
    }

    private func deleteFolder(_ f: SidebarFolder, _ p: SidebarProfile) {
        if f.items.isEmpty { deleteWithUndo(f.id, f.name, p) } else { confirmDelete = ([f.id], f.name) }
    }

    /// How far each level of folders is set in.
    private static let indent: CGFloat = DS.Space.space4

    // MARK: - Unchanged rows

    private func rowKey(_ tab: BrowserTab, _ p: SidebarProfile, _ m: Match, _ order: [RowKey.Place], _ several: Picked?,
                        indented: Bool) -> RowKey {
        RowKey(tab: tab, indented: indented, groups: m.window?.groups ?? [:], order: order, claimed: m.links.claimed, session: m.session.socketPath, ops: m.session.ops,
                      window: m.window?.id, profile: p.id, shape: sidebar.shelf.shape, focused: isCursor(.tab(tab.id)),
                      picked: selection.contains(.tab(tab.id)) ? selection : nil,
                      pickedShown: selection.contains(.tab(tab.id)) ? several?.shown : nil,
                      palette: sidebar.palette,
                      reduceMotion: reduceMotion, textSize: TextScale.shared.size)
    }

    // MARK: - Keyboard

    private func isCursor(_ row: SidebarRowID) -> Bool { listFocused && cursor == row }

    private func key(_ press: KeyPress, _ rows: [SidebarRowID], _ p: SidebarProfile, _ m: Match) -> KeyPress.Result {
        guard listFocused, press.modifiers.isDisjoint(with: [.command, .control]) else { return .ignored }
        // Option-Left and Option-Right close and open every folder, as Option-click does.
        if press.modifiers.contains(.option) {
            guard press.key == .leftArrow || press.key == .rightArrow else { return .ignored }
            setOpen(.all(profile: p.id, open: press.key == .rightArrow))
            return .handled
        }
        switch press.key {
        case .downArrow, .upArrow:
            let to = SidebarRows.move(cursor, by: press.key == .downArrow ? 1 : -1, in: rows)
            // With Shift, the rows passed over are picked, as in Finder: the
            // range starts at the row the cursor was on.
            if press.modifiers.contains(.shift), let to {
                animate {
                    if selection.isEmpty, let from = cursor { selection.click(from) }
                    selection.extend(to: to, current: nil, in: rows)
                }
            } else if !selection.isEmpty, let to {
                // A plain arrow picks nothing again, as in Finder; a range would start at the cursor.
                animate { selection.click(to) }
            }
            cursor = to
        case .leftArrow, .rightArrow:
            let opening = press.key == .rightArrow
            switch cursor {
            case .folder(let id)?:
                if case .folder(let f)? = SidebarProfile.find(id, in: p.items), f.expanded != opening {
                    setOpen(.folder(profile: p.id, id: id, open: opening))
                }
            case .favorite?: cursor = SidebarRows.move(cursor, by: opening ? 1 : -1, in: rows)
            case .group(let id)?:
                if let g = m.window?.groups[id], g.collapsed == opening { tabs.setCollapsed(!opening, g, in: m.session) }
            default: return .ignored
            }
        case .escape:
            // First what is picked, then the keyboard.
            if !selection.isEmpty { animate { selection.clear() }; return .handled }
            listFocused = false
            sidebar.returnFocusToBrowser()
        // Held down, these must not open or close row after row.
        case .return where press.phase == .down: openCursor(p, m)
        // The Delete key types U+007F; KeyEquivalent.delete is U+0008.
        case .delete where press.phase == .down, "\u{7F}" where press.phase == .down, .deleteForward where press.phase == .down:
            if selection.count > 1 { bulkDelete() } else { deleteCursor(p, m) }
        default: return .ignored
        }
        return .handled
    }

    /// Opens or closes a folder. With Option held (`all`), every folder in the
    /// Sidebar Profile goes the way this one goes, as in Finder and Dia.
    private func toggleFolder(_ f: SidebarFolder, all: Bool, _ p: SidebarProfile) {
        // Where it ends up, from what the click was made on: the other state
        // of the folder as it shows, never "toggle", which a save could apply twice.
        PerfTrace.span("toggleFolder") {
            setOpen(all ? .all(profile: p.id, open: !f.expanded) : .folder(profile: p.id, id: f.id, open: !f.expanded))
        }
    }

    private func openCursor(_ p: SidebarProfile, _ m: Match) {
        switch cursor {
        case .folder(let id)?:
            if let f = p.folder(id) { setOpen(.folder(profile: p.id, id: id, open: !f.expanded)) }
        case .favorite(let id)?, .link(let id)?:
            listFocused = false
            if let l = p.savedLink(id) { sidebar.openOrSwitch(l, m) }
        case .tab(let id)?:
            listFocused = false
            if let t = m.byId[id] { tabs.activate(t, in: m.session); sidebar.returnFocusToBrowser() }
        case .group(let id)?:
            if let g = m.window?.groups[id] { tabs.setCollapsed(!g.collapsed, g, in: m.session) }
        case nil: break
        }
    }

    /// Closes the row's tab; a saved link with none is removed, and a folder deleted.
    private func deleteCursor(_ p: SidebarProfile, _ m: Match) {
        switch cursor {
        case .folder(let id)?: if case .folder(let f)? = SidebarProfile.find(id, in: p.items) { deleteFolder(f, p) }
        case .favorite(let id)?, .link(let id)?:
            guard let l = p.savedLink(id) else { return }
            if let t = m.tab(for: l) { closeTabs(t, in: m.session) } else { deleteWithUndo(id, l.title, p) }
        case .tab(let id)?: if let t = m.byId[id] { closeTabs(t, in: m.session) }
        // A group's header: the browser's Close Group.
        case .group(let id)?: closeTabs(m.window?.tabs.filter { $0.groupId == id } ?? [], in: m.session)
        case nil: break
        }
    }

    // MARK: - Several rows at once

    /// The sidebar as it is this moment. A click, a menu and a drag read it
    /// when they run: a tab's row keeps its closures while it isn't drawn
    /// again (SkipUnchanged), and what they saw then may be gone.
    private struct Now {
        var profile: SidebarProfile
        var match: Match
        /// The rows on screen, top to bottom.
        var rows: [SidebarRowID]
        /// The row of the tab the window shows.
        var current: SidebarRowID?
    }

    /// A row's menu, built when it opens from the sidebar as it is now (`Now`),
    /// as the row would build it: the rows' own closures are kept while a row
    /// isn't drawn again (SkipUnchanged), so what they saw may be gone. In the
    /// icons, a link's or a tab's shorter menu, and none for a folder.
    private func menuItems(for row: SidebarRowID, compact: Bool = false) -> [RowMenuItem]? {
        guard let n = now() else { return nil }
        let p = n.profile, m = n.match, open = m.window?.tabs ?? []
        let several = selection.count > 1 ? pickedThings(n) : nil
        switch row {
        case .link(let id):
            guard let l = p.savedLink(id) else { return nil }
            let tab = m.tab(for: l)
            return compact ? heldMenuItems(l, tab, p, m) : linkRowMenuItems(l, tab, p, m, several)
        case .favorite(let id):
            guard let l = p.savedLink(id) else { return nil }
            let tab = m.tab(for: l)
            return compact ? heldMenuItems(l, tab, p, m)
                : favoriteMenuItems(l, tab, selection.contains(.favorite(id)), several, p, m)
        case .folder(let id):
            guard !compact, let f = p.folder(id) else { return nil }
            return folderMenuItems(f, p, several)
        case .tab(let id):
            guard let t = m.byId[id] else { return nil }
            return compact ? tabMenuItems(t, p, m, open, renameable: false) : tabRowMenuItems(t, p, m, open, several)
        case .group(let id):
            let loose = open.filter { !m.links.claimed.contains($0.id) }
            for case .group(let g, let inside) in TabGroupRuns.rows(loose, groups: m.window?.groups ?? [:]) where g.id == id {
                return groupMenuItems(g, inside, p, m)
            }
            return nil
        }
    }

    /// The rows the icons show, for forgetting the places of those gone.
    private static func compactRows(_ p: SidebarProfile, _ loose: [BrowserTab]) -> [SidebarRowID] {
        p.favorites.map { .favorite($0.id) }
            + p.items.compactMap { if case .link(let l) = $0 { .link(l.id) } else { nil } }
            + loose.map { .tab($0.id) }
    }

    /// A middle-click on the list, acting on the row under the pointer.
    private func middleClick() {
        guard let row = hovered.row, let n = now() else { return }
        switch row {
        case .tab(let id):
            if let t = n.match.byId[id] { closeTabs(t, in: n.match.session) }
        case .link(let id), .favorite(let id):
            if let l = n.profile.savedLink(id) { sidebar.openBehind(l, n.match) }
        case .folder, .group:
            break
        }
    }

    /// The New Tab field takes the keyboard, its panel made key for it.
    private func focusNewTab() {
        if let panel = sidebar.panel, !panel.isKeyWindow { panel.makeKey() }
        listFocused = false
        newTabFocused = true
    }

    /// A folder's saved links, its inner folders' too, and the sidebar as it is now.
    private func folderLinks(_ id: UUID) -> (Now, [SavedLink])? {
        guard let n = now(), let f = n.profile.folder(id) else { return nil }
        return (n, SidebarProfile.links(in: f.items))
    }

    /// Open All: every link in the folder without a tab gets one, each held
    /// by its link as a single click's is.
    private func openAll(in id: UUID) {
        guard let found = folderLinks(id) else { return }
        let (n, links) = found
        for l in links where n.match.tab(for: l) == nil {
            tabs.open(l, in: n.match.session, windowId: n.match.window?.id)
        }
        sidebar.returnFocusToBrowser()
    }

    /// Close All Tabs: the folder's links' tabs in this window close; the links stay.
    private func closeAll(in id: UUID) {
        guard let found = folderLinks(id) else { return }
        let (n, links) = found
        let open = links.compactMap { n.match.tab(for: $0) }
        if !open.isEmpty { closeTabs(open, in: n.match.session) }
    }

    /// Copy All Links: the addresses, one to a line, in the folder's order.
    private func copyAll(in id: UUID) {
        guard let links = folderLinks(id)?.1, !links.isEmpty else { return }
        TabsModel.copy(links.map(\.url).joined(separator: "\n"))
    }

    private func now() -> Now? {
        guard let profile = sidebar.shelf.profile, let m = sidebar.resolved() else { return nil }
        let open = m.window?.tabs ?? []
        let runs = TabGroupRuns.rows(open.filter { !m.links.claimed.contains($0.id) }, groups: m.window?.groups ?? [:])
        let rows = SidebarRows.visible(profile, active: m.activeLinks, tabRows: Self.tabRows(runs))
        let current = SidebarRows.current(in: rows, activeTab: open.first(where: \.active)?.id, activeLinks: m.activeLinks)
        return Now(profile: profile, match: m, rows: rows, current: current)
    }

    /// A click on a row. Plain, it does what the row does (`plain`) and
    /// nothing stays picked. With Command held the row joins the picked rows
    /// or leaves them; with Shift every row from the one last clicked to
    /// this one is picked, as in Finder. Neither opens anything.
    private func click(_ row: SidebarRowID, plain: () -> Void) {
        // The keys held as the click arrived, and the keys held now.
        let keys = NSEvent.modifierFlags.union(NSApp.currentEvent?.modifierFlags ?? [])
        guard keys.contains(.command) || keys.contains(.shift) else {
            if !selection.isEmpty { animate { selection.click(row) } } else { selection.click(row) }
            plain()
            return
        }
        guard let n = now() else { return }
        animate {
            if keys.contains(.command) {
                selection.toggle(row, current: n.current, in: n.rows)
            } else {
                selection.extend(to: row, current: n.current, in: n.rows)
            }
        }
        // Picked rows are for the keys that act on them (Delete closes their
        // tabs): the list takes the keyboard, as the New Tab field does when
        // clicked, from the browser that still had it. The panel never
        // activates betterlink, so the browser stays the active app; Escape
        // or a click in the browser gives the keyboard back.
        if !selection.isEmpty { takeKeyboard(at: row) }
    }

    /// The list has the keyboard, its cursor on `row`.
    private func takeKeyboard(at row: SidebarRowID) {
        if let panel = sidebar.shownPanel, !panel.isKeyWindow { panel.makeKey() }
        cursor = row
        newTabFocused = false
        // A turn later: SwiftUI moves the focus only once the panel is key.
        DispatchQueue.main.async { listFocused = true }
    }

    /// What is picked, for the menu on all of it: the tabs open behind it
    /// (the picked tabs themselves and the tabs of the picked saved links)
    /// and the picked saved links that are closed.
    private struct Picked {
        var now: Now
        var parts: SidebarSelection.Parts
        var open: [BrowserTab]
        var closed: [SavedLink]

        /// What the menu shows of other rows, for a tab's row that is only
        /// drawn again when its key changes (RowKey).
        var shown: [Int] {
            [parts.tabs.count, parts.saved.count, parts.links.count, open.count, closed.count, open.contains { !$0.muted } ? 1 : 0]
        }
    }

    private func pickedThings(_ n: Now) -> Picked {
        let parts = selection.parts(in: n.rows, of: n.profile)
        let open = parts.tabs.compactMap { n.match.byId[$0] } + parts.links.compactMap { n.match.tab(for: $0) }
        return Picked(now: n, parts: parts, open: open, closed: parts.links.filter { n.match.tab(for: $0) == nil })
    }

    /// A menu item that would add a Favorite while there are `maxFavorites`: says why it is off.
    static let favoritesFullTitle = "Favorites Are Full (\(SidebarProfile.maxFavorites))"

    /// The bar's height with its margins: the list leaves this much room below its last row.
    /// The list's content, where the New Tab row held at its top finds its place (#39).
    private static let listContent = "sidebar.list"
    /// The saved rows' list and the tab rows' list, where their rows' places are kept (`DropPlaces`).
    private static let savedList = "sidebar.saved"
    private static let listMenus = "sidebar.menus.list"
    private static let favoriteMenus = "sidebar.menus.favorites"
    private static let compactMenus = "sidebar.menus.icons"
    private static let tabList = "sidebar.tabs"
    /// Room left above a tab or group row scrolled into view, for the New Tab row held over it.
    private static var newTabClearance: CGFloat { DS.Size.sizeRow + DS.Space.space2 }

    /// Scrolls the list just enough to show `row`, and a tab or group row
    /// scrolled to from below the top lands under the held New Tab row, not
    /// behind it (#39).
    private func reveal(_ row: SidebarRowID, _ scroller: ScrollViewProxy) {
        if let frame = rowPlaces.frames[row],
           let anchor = StickyRowStack<EmptyView, EmptyView>.anchor(for: frame, scrolledTo: listScroll.top,
                                                                     visible: listScroll.visible, clearance: Self.newTabClearance) {
            scroller.scrollTo(row, anchor: anchor)
        } else {
            scroller.scrollTo(row)
        }
    }

    private static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }

    /// At the bottom while rows are picked: how many, the actions on all of
    /// them, and a way to pick nothing again.
    /// The tab making sound (or muted while it would), named at the bottom
    /// as Arc's mini player is: a click goes to it, the speaker mutes it.
    /// Play and pause would need the page itself, which the extension never reads.
    private func soundBar(_ tab: BrowserTab, _ m: Match) -> some View {
        let name = sidebar.title(of: tab).shown.isEmpty ? tab.url : sidebar.title(of: tab).shown
        return HStack(spacing: DS.Space.space2) {
            Button {
                tabs.activate(tab, in: m.session)
                sidebar.returnFocusToBrowser()
            } label: {
                HStack(spacing: DS.Space.space2) {
                    SavedIcon(icons: [tab.favIconUrl], title: URL(string: tab.url)?.host() ?? name)
                    Text(name).lineLimit(1).foregroundStyle(pal.text)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help(tab.active ? name : "Go to \(name)")
            .accessibilityLabel(tab.muted ? "\(name), muted" : "\(name), playing sound")
            TabSpeaker(tab: tab, name: name, canMute: m.session.can(.mute)) {
                tabs.setMuted(!tab.muted, tab, in: m.session)
            }
        }
        .font(DS.TextStyle.caption)
        .padding(.leading, DS.Space.space3)
        .padding(.trailing, DS.Space.space1)
        .padding(.vertical, DS.Space.space1)
        .background(RoundedRectangle(cornerRadius: DS.Radius.radiusMd, style: .continuous).fill(pal.hover))
        .padding(.horizontal, DS.Space.space2)
        .padding(.top, DS.Space.space2)
        .transition(Motion.reveal(reduceMotion))
    }

    private func selectionBar(_ n: Now) -> some View {
        HStack(spacing: DS.Space.space2) {
            Text("\(selection.count) selected").lineLimit(1).foregroundStyle(pal.textSecondary)
            Spacer(minLength: 0)
            Menu {
                RowMenuContent(items: bulkMenuItems(pickedThings(n)))
            } label: {
                Text("Actions").fontWeight(.semibold).foregroundStyle(pal.text)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("What to do with the selected rows")
            .accessibilityLabel("Actions for the selected rows")
            Button { animate { selection.clear() } } label: { RowIcon("xmark") }
                .buttonStyle(PressStyle())
                .foregroundStyle(pal.textSecondary)
                .help("Deselect All")
                .accessibilityLabel("Deselect All")
        }
        .font(DS.TextStyle.caption)
        .padding(.leading, DS.Space.space3)
        .padding(.trailing, DS.Space.space1)
        .padding(.vertical, DS.Space.space1)
        .background(RoundedRectangle(cornerRadius: DS.Radius.radiusMd, style: .continuous).fill(pal.hover))
        .padding(DS.Space.space2)
        .transition(Motion.reveal(reduceMotion))
    }

    /// The menu for several picked rows, on any of them and in the bar at
    /// the bottom. Each action works out what is picked again when it runs.
    private func bulkMenuItems(_ picked: Picked) -> [RowMenuItem] {
        let parts = picked.parts, open = picked.open, closed = picked.closed
        let p = picked.now.profile, s = picked.now.match.session
        // Folders stay out of the grid, and so does what is a Favorite already.
        let favorites = Set(p.favorites.map(\.id))
        let canFavorite = !parts.tabs.isEmpty || parts.saved.contains { !favorites.contains($0) && p.folder($0) == nil }
        // Not into a picked folder or one inside it.
        let inside: Set<UUID> = Set(parts.saved.flatMap { id -> [UUID] in [id] + Self.folders(p.children(of: id), prefix: "").map(\.id) })
        var items: [RowMenuItem] = []
        // Nothing is saved for a browser profile showing no Sidebar Profile.
        if !p.isNoProfile {
            items.append(.button(p.favoritesFull ? Self.favoritesFullTitle : "Add to Favorites", enabled: canFavorite && !p.favoritesFull) {
                bulkPlace(at: .favorites(.max))
            })
            items.append(.menu(parts.saved.isEmpty ? "Save to Folder" : "Move to Folder",
                               Self.folders(p.items, prefix: "").filter { !inside.contains($0.id) }.map { f in
                                   .button(f.label) { bulkPlace(at: .items(parent: f.id, index: .max)) }
                               } + [.divider, .button("Top Level") { bulkPlace(at: .items(parent: nil, index: .max)) }]))
            items.append(.button("New Folder with Selection") { bulkNewFolder() })
            items.append(.divider)
        }
        if !closed.isEmpty {
            items.append(.button("Open \(Self.count(closed.count, "Link", "Links"))") { bulkOpen() })
        }
        items.append(.button("Copy \(Self.count(parts.tabs.count + parts.links.count, "Link", "Links"))",
                             enabled: !(parts.tabs.isEmpty && parts.links.isEmpty)) { bulkCopy() })
        if !open.isEmpty {
            if s.can(.reload) { items.append(.button("Reload \(Self.count(open.count, "Tab", "Tabs"))") { bulkReload() }) }
            if s.can(.mute) {
                // Mute while any of them can still be heard.
                let mute = open.contains { !$0.muted }
                items.append(.button((mute ? "Mute " : "Unmute ") + Self.count(open.count, "Tab", "Tabs")) { bulkMute() })
            }
        }
        items.append(.divider)
        if !open.isEmpty {
            items.append(.button("Close \(Self.count(open.count, "Tab", "Tabs"))") { bulkClose() })
        }
        if !parts.saved.isEmpty {
            items.append(.button("Remove \(Self.count(parts.saved.count, "Saved Item", "Saved Items"))") { bulkRemove() })
        }
        items.append(.divider)
        items.append(.button("Deselect All") { animate { selection.clear() } })
        return items
    }

    /// Puts everything picked at `spot`: the Favorites, saved links and
    /// folders move there together, and the tabs are saved after them, each
    /// keeping its tab as a single save does.
    private func bulkPlace(at spot: SidebarProfile.Spot) {
        guard let n = now() else { return }
        let parts = selection.parts(in: n.rows, of: n.profile)
        let saving = parts.tabs.compactMap { n.match.byId[$0] }
        let links = saving.map { savedLink($0) }
        // Adding to Favorites leaves the ones already there where they are.
        var moving = parts.saved
        if case .favorites = spot { moving.removeAll { id in n.profile.favorites.contains { $0.id == id } } }
        edit(n.profile.id) { $0.place(moving, adding: links, at: spot) }
        for (t, l) in zip(saving, links) { holdIfSaved(t, l) }
        animate { selection.clear() }
    }

    /// Finder's New Folder with Selection: a folder where the first picked
    /// saved thing was, holding everything picked, its name ready to type.
    private func bulkNewFolder() {
        guard let n = now() else { return }
        let parts = selection.parts(in: n.rows, of: n.profile)
        guard !parts.isEmpty else { return }
        let saving = parts.tabs.compactMap { n.match.byId[$0] }
        let links = saving.map { savedLink($0) }
        var made: UUID?
        edit(n.profile.id) { made = $0.addFolder("New Folder", holding: parts.saved, and: links) }
        for (t, l) in zip(saving, links) { holdIfSaved(t, l) }
        animate { selection.clear() }
        if let made { startRename(made, "New Folder") }
    }

    private func bulkOpen() {
        guard let n = now() else { return }
        for l in pickedThings(n).closed { tabs.open(l, in: n.match.session, windowId: n.match.window?.id) }
        animate { selection.clear() }
        sidebar.returnFocusToBrowser()
    }

    /// The addresses, one to a line: the picked tabs', then the saved links'.
    private func bulkCopy() {
        guard let n = now() else { return }
        let parts = selection.parts(in: n.rows, of: n.profile)
        let urls = parts.tabs.compactMap { n.match.byId[$0]?.url } + parts.links.map(\.url)
        if !urls.isEmpty { TabsModel.copy(urls.joined(separator: "\n")) }
    }

    private func bulkReload() {
        guard let n = now() else { return }
        for t in pickedThings(n).open { tabs.reload(t, in: n.match.session) }
    }

    /// Mutes them while any can still be heard, else lets them all be heard
    /// again: decided now, not when the menu was drawn.
    private func bulkMute() {
        guard let n = now() else { return }
        let open = pickedThings(n).open
        let muted = open.contains { !$0.muted }
        for t in open { tabs.setMuted(muted, t, in: n.match.session) }
    }

    /// Closes the tabs behind what is picked. The saved links stay saved.
    private func bulkClose() {
        guard let n = now() else { return }
        closeTabs(pickedThings(n).open, in: n.match.session)
        animate { selection.clear() }
    }

    /// Removes the picked Favorites, saved links and folders, with one Undo
    /// for all of them. Folders with things in them ask first, as one does.
    private func bulkRemove() {
        guard let n = now() else { return }
        let parts = selection.parts(in: n.rows, of: n.profile)
        guard !parts.saved.isEmpty else { return }
        // One saved thing among the picked rows goes by its own name, as a single delete does.
        var label = Self.count(parts.saved.count, "item", "items")
        if parts.saved.count == 1, let id = parts.saved.first {
            label = n.profile.folder(id)?.name ?? n.profile.allLinks.first { $0.id == id }?.title ?? label
        }
        if parts.hasFullFolder {
            confirmDelete = (parts.saved, label)
        } else {
            deleteWithUndo(parts.saved, label, n.profile)
            animate { selection.clear() }
        }
    }

    /// The Delete key with several rows picked: closes the tabs behind them,
    /// as it does for one row; with none of them open, removes the saved ones.
    private func bulkDelete() {
        guard let n = now() else { return }
        if pickedThings(n).open.isEmpty { bulkRemove() } else { bulkClose() }
    }

    // MARK: - Drag and drop

    static func savedKey(_ id: UUID) -> String { SidebarDrag.savedPrefix + id.uuidString }
    static func savedID(_ key: String) -> UUID? {
        key.hasPrefix(SidebarDrag.savedPrefix) ? UUID(uuidString: String(key.dropFirst(SidebarDrag.savedPrefix.count))) : nil
    }

    /// Whether what this sidebar is dragging may land at `spot`: only moves
    /// that would happen (review F4). False while it drags nothing, so the
    /// drop zones stay hidden.
    private func allowed(_ spot: SidebarProfile.Spot, _ p: SidebarProfile) -> Bool {
        guard !p.isNoProfile, let key = dragging else { return false }
        let keys = SidebarDrag.keys(in: key)
        // Several picked rows dragged as one: when any of them would land.
        if keys.count > 1 {
            if keys.contains(where: { $0.hasPrefix(tabKeyPrefix) }) { return true }
            var after = p
            return !after.place(keys.compactMap(Self.savedID), at: spot).isEmpty
        }
        if let id = Self.savedID(key) { return p.canPlace(id, at: spot) }
        return key.hasPrefix(tabKeyPrefix)
    }

    /// What a drag of `row` carries: every picked row when it is one of
    /// several picked (they move together, as files do in Finder), else itself.
    private func dragKey(_ row: SidebarRowID) -> String {
        guard selection.count > 1, selection.contains(row), let n = now() else { return key(for: row) }
        return SidebarDrag.joined(selection.ordered(in: n.rows).map(key(for:)))
    }

    private func key(for row: SidebarRowID) -> String {
        switch row {
        case .favorite(let id), .folder(let id), .link(let id): return Self.savedKey(id)
        case .tab(let id): return tabKeyPrefix + String(id)
        // A group's header is never dragged; it has a key all the same.
        case .group(let id): return "betterlink-group:\(sidebar.window.id):\(id)"
        }
    }

    /// Starts a drag of `key`, remembering it for the drop targets.
    private func drag(_ key: String) -> NSItemProvider {
        let had = newTabHasKeyboard
        let caret = had ? newTabEditor.map { NSMaxRange($0.selectedRange()) } : nil
        DragTrace.log("drag: began \(key.prefix { $0 != ":" }), New Tab had the keyboard \(had), caret \(caret.map(String.init) ?? "none") (\(newTabTrace))")
        dragFocus.began(focused: had, caret: caret)
        animate { dragging = key }
        dragCount += 1
        let mine = dragCount
        // SwiftUI says nothing about a drag dropped elsewhere or cancelled: the
        // mouse button coming up ends it, a moment later so a drop lands first.
        Task { @MainActor in
            while NSEvent.pressedMouseButtons & 1 != 0 { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .milliseconds(300))
            if dragCount == mine, dragging != nil { animate { dragging = nil } }
        }
        return SidebarDrag.provider(for: key)
    }

    /// Where `zone` of the row for `id` puts what is dropped there.
    private func spot(for id: UUID, _ zone: DropZone, _ p: SidebarProfile) -> SidebarProfile.Spot {
        if zone == .into { return .items(parent: id, index: p.children(of: id).count) }
        let parent = p.parent(of: id)
        let i = p.children(of: parent).firstIndex { $0.id == id } ?? p.children(of: parent).count
        return .items(parent: parent, index: zone == .before ? i : i + 1)
    }

    /// Makes a row a drop target with an insertion line.
    private func dropRow(_ id: UUID, horizontal: Bool = false, canHold: Bool, _ p: SidebarProfile, _ open: [BrowserTab],
                         spot: @escaping (DropZone) -> SidebarProfile.Spot) -> some ViewModifier {
        DropRowModifier(id: id, horizontal: horizontal, canHold: canHold, color: pal.accent, target: $dropTarget,
                        // A drag from outside this sidebar (`dragging` nil) is a link
                        // from a page or another app, which can be saved anywhere; one
                        // that turns out to hold no web address saves nothing.
                        allowed: { zone in dragging == nil || allowed(spot(zone), p) }) { keys, zone in
            dragging = nil
            // The tabs as they are now: the row may have been drawn before the dragged one opened.
            _ = apply(keys, at: spot(zone), p, now()?.match.window?.tabs ?? open)
        }
    }

    /// The saved rows as one drop target. Each row only keeps its place
    /// (`dropPlace`); the row under the drag, and where it would land, are
    /// worked out from the profile as it is when the drag moves.
    private func savedListDrop() -> some ViewModifier {
        ListDropModifier(places: savedPlaces, space: Self.savedList, color: pal.accent, target: $dropTarget,
                         // Folders take what lands on their middle; links only go before or after.
                         canHold: { id in sidebar.shelf.profile?.folder(id) != nil },
                         // A drag from outside this sidebar (`dragging` nil) is a link
                         // from a page or another app, which can be saved anywhere; one
                         // that turns out to hold no web address saves nothing.
                         allowed: { id, zone in
                             guard let p = sidebar.shelf.profile else { return false }
                             return dragging == nil || allowed(spot(for: id, zone, p), p)
                         }) { keys, id, zone in
            dragging = nil
            guard let p = sidebar.shelf.profile else { return }
            // The tabs as they are now: the row may have been drawn before the dragged one opened.
            _ = apply(keys, at: spot(for: id, zone, p), p, sidebar.resolved()?.window?.tabs ?? [])
        }
    }

    /// Dropped keys, in order: a tab is saved there, a favorite, saved link
    /// or folder moves there.
    @discardableResult
    private func apply(_ dropped: [String], at spot: SidebarProfile.Spot, _ p: SidebarProfile, _ open: [BrowserTab]) -> Bool {
        let keys = dropped.flatMap(SidebarDrag.keys(in:))
        // Several picked rows dropped as one: the saved ones move there
        // together, and the tabs are saved after them.
        if keys.count > 1 {
            let saving = keys.compactMap { tab(forDragKey: $0, in: open) }
            let links = saving.map { savedLink($0) }
            let outside = keys.compactMap(SidebarDrag.link(fromKey:))
            var placed: [UUID] = []
            edit(p.id) { placed = $0.place(keys.compactMap(Self.savedID), adding: links + outside, at: spot) }
            for (t, l) in zip(saving, links) { holdIfSaved(t, l) }
            if !placed.isEmpty { animate { selection.clear() } }
            return !placed.isEmpty
        }
        var did = false
        var next = spot
        for k in keys {
            var changed = false
            if let t = tab(forDragKey: k, in: open) {
                let at = next, link = savedLink(t)
                edit(p.id) { let before = $0; $0.insert(link, at: at); changed = $0 != before }
                if changed { holdIfSaved(t, link) }
            } else if let id = Self.savedID(k) {
                let at = next
                edit(p.id, label: moveLabel(id, p)) { let before = $0; $0.place(id, at: at); changed = $0 != before }
            } else if let link = SidebarDrag.link(fromKey: k) {
                // A link dragged in from a page or another app.
                let at = next
                edit(p.id) { let before = $0; $0.insert(link, at: at); changed = $0 != before }
            }
            guard changed else { continue }
            did = true
            // Several at once keep their order.
            switch next {
            case .favorites(let i): next = .favorites(i + 1)
            case .items(let parent, let i): next = .items(parent: parent, index: i + 1)
            }
        }
        return did
    }

    /// Deletes at once and offers Undo for a few seconds.
    private func deleteWithUndo(_ id: UUID, _ label: String, _ p: SidebarProfile) {
        deleteWithUndo([id], label, p)
    }

    /// Several deleted at once come back with one Undo.
    private func deleteWithUndo(_ ids: [UUID], _ label: String, _ p: SidebarProfile) {
        var removed: [SidebarProfile.Removed] = []
        let was = lib.history.undo.last?.id
        edit(p.id) { removed = $0.take(ids) }
        if !removed.isEmpty, let step = lib.history.undo.last, step.id != was { offerUndo(step, .removed(removed)) }
    }

    /// The Undo bar, for a few seconds, for the step just recorded, saying
    /// what happened (`SidebarUndoNotice`), not the menu's "Close …".
    private func offerUndo(_ step: SidebarHistory.Step, _ notice: SidebarUndoNotice) {
        let now = Date()
        withAnimation(Motion.quick(reduceMotion)) { undoShown = (step.id, notice, now) }
        // VoiceOver hears it too: the bar comes without the keyboard going to it.
        AccessibilityNotification.Announcement(notice.spoken).post()
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            if undoShown?.at == now { withAnimation(Motion.quick(reduceMotion)) { undoShown = nil } }
        }
    }

    /// Why Undo or Redo did nothing, where the Undo bar shows.
    private func undoNote(_ text: String) -> some View {
        Text(text)
            .font(DS.TextStyle.caption)
            .foregroundStyle(pal.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DS.Space.space3)
            .padding(.vertical, DS.Space.space2)
            .background(RoundedRectangle(cornerRadius: DS.Radius.radiusMd, style: .continuous).fill(pal.hover))
            .padding(DS.Space.space2)
            .transition(Motion.reveal(reduceMotion))
    }

    /// The bars under the list, in this order from the top. Each takes its
    /// own room, so the list ends above them.
    @ViewBuilder
    private func bottomBars(compact: Bool, playing: BrowserTab?, match: Match?) -> some View {
        VStack(spacing: 0) {
            // Icons only shows the speaker on the tab's own icon; the row would not fit.
            if !compact, let playing, let m = match { soundBar(playing, m) }
            if !selection.isEmpty, let n = now() { selectionBar(n) }
            if let problem = undoProblem {
                undoNote(problem.text)
            } else if let shown = undoShown, let step = lib.history.undo.last, step.id == shown.step {
                if compact { compactUndoButton(shown.notice) } else { undoBar(shown.notice) }
            }
        }
    }

    /// What was just done, by name, and the button that takes it back: Tab
    /// closed, then the tab's title on a line of its own, so the name keeps
    /// the bar's whole width.
    private func undoBar(_ notice: SidebarUndoNotice) -> some View {
        HStack(spacing: DS.Space.space2) {
            VStack(alignment: .leading, spacing: 1) {
                Text(notice.headline)
                    .font(DS.TextStyle.caption)
                    .foregroundStyle(pal.text)
                    .lineLimit(1)
                if let detail = notice.detail {
                    Text(detail)
                        .font(DS.TextStyle.caption)
                        .fontWeight(.regular)
                        .foregroundStyle(pal.textSecondary)
                        // Cut at the end, as the tab's own row is.
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .help(notice.spoken)
            Button { turn(forward: false) } label: {
                Text("Undo")
                    .font(DS.TextStyle.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(pal.text)
                    .padding(.horizontal, DS.Space.space2)
                    .padding(.vertical, DS.Space.space1)
                    .background(Capsule(style: .continuous).fill(pal.selected))
                    .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
            .focusable(false)
            .fixedSize()
            .help("Undo")
            .accessibilityLabel("Undo \(notice.spoken)")
        }
        .padding(.leading, DS.Space.space3)
        .padding(.trailing, DS.Space.space2)
        .padding(.vertical, DS.Space.space2)
        .background(RoundedRectangle(cornerRadius: DS.Radius.radiusMd, style: .continuous).fill(pal.hover))
        .padding(DS.Space.space2)
        .transition(Motion.reveal(reduceMotion))
    }

    /// Icons only: the sidebar is too narrow for words, so Undo is its symbol,
    /// with what it takes back in its tooltip and for VoiceOver.
    private func compactUndoButton(_ notice: SidebarUndoNotice) -> some View {
        Button { turn(forward: false) } label: { RowIcon("arrow.uturn.backward") }
            .buttonStyle(PressStyle())
            .foregroundStyle(pal.text)
            .frame(maxWidth: .infinity)
            .padding(.vertical, DS.Space.space1)
            .background(RoundedRectangle(cornerRadius: DS.Radius.radiusMd, style: .continuous).fill(pal.hover))
            .padding(DS.Space.space2)
            .help("Undo: \(notice.spoken)")
            .accessibilityLabel("Undo \(notice.spoken)")
            .transition(Motion.reveal(reduceMotion))
    }

    // MARK: - Tabs

    private func newTabField(_ m: Match, clearing: [BrowserTab]) -> some View {
        HStack(spacing: DS.Space.space2) {
            Image(systemName: "plus").foregroundStyle(pal.textTertiary)
            TextField("New Tab", text: $newURL)
                .textFieldStyle(.plain)
                .scrollsWhileEditing()
                .foregroundStyle(pal.text)
                .font(DS.TextStyle.body)
                // The field AppKit draws keeps the font it was made with for
                // what is typed, though the placeholder follows: a new text
                // size makes a new field. What was typed stays (newURL).
                .id(TextScale.shared.size)
                .focused($newTabFocused)
                // Back from being a drop zone (DropSwap): the keyboard it had
                // before the drag, now that it is there to take it.
                .onAppear {
                    let owed = dragFocus.fieldAppeared()
                    DragTrace.log("new tab: appeared, owed the keyboard \(owed) (\(newTabTrace))")
                    if owed { giveNewTabTheKeyboard("field appeared"); retryNewTabFocus("field appeared") }
                }
                // Down from the field is the way into the rows. The field
                // editor takes the arrows before onKeyPress, so watch for it.
                .onChange(of: newTabFocused) { _, on in
                    DragTrace.log("new tab: focused \(on)")
                    watchDownKey(on)
                    // Back after a drag: its caret too, once the field editor is in.
                    if on, dragFocus.owes { DispatchQueue.main.async { giveNewTabTheKeyboard("focused") } }
                }
                .onDisappear { watchDownKey(false) }
                .onSubmit {
                    guard !newURL.isEmpty else { return }
                    tabs.open(newURL, in: m.session, windowId: m.window?.id)
                    newURL = ""
                    sidebar.returnFocusToBrowser()
                }
            // Clear: closes the tabs below, after asking (`betterlink tabs clear`).
            if !clearing.isEmpty {
                Button("Clear") { confirmClear = clearing }
                    .buttonStyle(.plain)
                    .font(DS.TextStyle.caption)
                    .foregroundStyle(pal.textTertiary)
                    .help("Close the tabs below, except the one you are on and pinned tabs")
                    .accessibilityLabel("Clear the tabs below")
            }
        }
        .padding(.horizontal, DS.Space.space2)
        .frame(minHeight: DS.Size.sizeRow)
        .confirmationDialog(confirmClear.map { $0.count == 1 ? "Close 1 tab?" : "Close \($0.count) tabs?" } ?? "",
                            isPresented: Binding(get: { confirmClear != nil }, set: { if !$0 { confirmClear = nil } })) {
            Button("Close Tabs", role: .destructive) {
                // The tabs as they are now: one switched to, pinned or saved
                // since the question came up stays.
                if let asked = confirmClear, let now = sidebar.resolved(), now.session.id == m.session.id {
                    closeTabs(TabClear.confirmed(asked, now: now.window?.tabs ?? [], claimed: now.links.claimed), in: now.session)
                }
                confirmClear = nil
            }
        } message: {
            Text("The tab you are on, pinned tabs and saved links' tabs stay open.")
        }
    }

    /// The New Tab field really has the keyboard: it is being edited in its
    /// panel, and the panel is the key window. (The focus state alone also
    /// holds a focus that was set and did not take.)
    private var newTabHasKeyboard: Bool {
        guard newTabFocused, let panel = sidebar.shownPanel, panel.isKeyWindow else { return false }
        return newTabEditor != nil
    }

    /// The field editor of the field being edited in this panel.
    private var newTabEditor: NSTextView? {
        (sidebar.shownPanel?.firstResponder as? NSTextView).flatMap { $0.isFieldEditor ? $0 : nil }
    }

    /// For trace.log (BETTERLINK_TRACE=1).
    private var newTabTrace: String {
        let panel = sidebar.shownPanel
        return "focused \(newTabFocused), panel key \(panel?.isKeyWindow ?? false), first responder \(panel?.firstResponder.map { String(describing: type(of: $0)) } ?? "none")"
    }

    /// Gives the New Tab field the keyboard it had when a drag began
    /// (DragFocus). `last`: the last try, whatever comes of it.
    private func giveNewTabTheKeyboard(_ when: String, last: Bool = false) {
        guard dragFocus.owes else { return }
        let before = newTabTrace
        var did = "has the keyboard"
        if newTabHasKeyboard, let editor = newTabEditor {
            // The text as it was, so typing goes on (DragFocus.caret). Only
            // here, never when the field is clicked into: nothing is owed then.
            let now = editor.selectedRange(), length = editor.string.utf16.count
            let caret = dragFocus.caret(selected: now.location..<NSMaxRange(now), length: length)
            if let caret {
                editor.setSelectedRange(NSRange(location: caret, length: 0))
                DragTrace.log("new tab: caret put back at \(caret) of \(length)")
            }
            // Selected otherwise: looked at again until the last try.
            if caret != nil || last { dragFocus.settle() }
        } else {
            did = last ? "gave up" : "focus on its way"
            // It had the keyboard, so its panel was the key window: again now
            // (the panel never activates betterlink, so nothing else changes).
            if let panel = sidebar.shownPanel, !panel.isKeyWindow { panel.makeKey(); did = "panel made key" }
            if !newTabFocused {
                newTabFocused = true
                did = "focus set"
            } else if last, !newTabHasKeyboard {
                // Set, and it did not take: SwiftUI moves the focus only on a change.
                newTabFocused = false
                DispatchQueue.main.async { newTabFocused = true }
                did = "focus set again"
            }
            if last { dragFocus.settle() }
        }
        DragTrace.log("new tab: keyboard, \(when): \(did) (\(before))")
    }

    /// Looks again a turn of the run loop later, and once more when the swap
    /// back has settled: SwiftUI takes a focus only once the field is in the
    /// window, which can be after it is first seen.
    private func retryNewTabFocus(_ when: String) {
        DispatchQueue.main.async { giveNewTabTheKeyboard("\(when), next turn") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { giveNewTabTheKeyboard("\(when), settled", last: true) }
    }

    /// Undo and Redo as menu items, named for what they would do.
    private func undoMenuItems() -> [RowMenuItem] {
        let h = lib.history
        return [.button(h.undo.last.map { "Undo \($0.label)" } ?? "Undo", enabled: !h.undo.isEmpty) { turn(forward: false) },
                .button(h.redo.last.map { "Redo \($0.label)" } ?? "Redo", enabled: !h.redo.isEmpty) { turn(forward: true) }]
    }

    /// ⌘Z undoes and ⇧⌘Z redoes the sidebar's last step while this sidebar
    /// has the keyboard (picked rows, the list, a click that made it key),
    /// except in a text field, whose own Undo it is. With the browser in
    /// front, the Undo shortcut on the Sidebar page does it (⌃⌥Z).
    private func watchUndoKeys(_ on: Bool) {
        // Held by the sidebar, which takes it down when its window goes (`setKeyMonitor`).
        sidebar.setKeyMonitor("undo", nil)
        guard on else { return }
        sidebar.setKeyMonitor("undo", NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            let mods = e.modifierFlags.intersection([.command, .control, .option, .shift])
            guard mods == .command || mods == [.command, .shift], e.charactersIgnoringModifiers?.lowercased() == "z",
                  let panel = sidebar.shownPanel, e.window === panel, !(panel.firstResponder is NSText) else { return e }
            turn(forward: mods.contains(.shift))
            return nil
        })
    }

    private func watchDownKey(_ on: Bool) {
        sidebar.setKeyMonitor("down", nil)
        guard on else { return }
        sidebar.setKeyMonitor("down", NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            // Only this panel's own field (other windows have theirs), and not
            // while an input method is choosing among candidates.
            guard e.specialKey == .downArrow, let panel = sidebar.shownPanel, e.window === panel,
                  (e.window?.firstResponder as? NSTextView)?.hasMarkedText() == false,
                  e.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]) else { return e }
            listFocused = true
            return nil
        })
    }

    private func tabMenuItems(_ tab: BrowserTab, _ p: SidebarProfile, _ m: Match, _ open: [BrowserTab], renameable: Bool = true) -> [RowMenuItem] {
        var items: [RowMenuItem] = []
        // Nothing is saved for a browser profile showing no Sidebar Profile.
        if !p.isNoProfile {
            items.append(.button(p.favoritesFull ? Self.favoritesFullTitle : "Add to Favorites", enabled: !p.favoritesFull) {
                save(tab, p) { $0.addFavorite($1) }
            })
            items.append(.menu("Save to Folder", Self.folders(p.items, prefix: "").map { f in
                .button(f.label) { save(tab, p) { $0.addLink($1, in: f.id) } }
            } + [.button("New Folder…") {
                var made: UUID?
                save(tab, p) {
                    made = $0.addFolder("New Folder")
                    if let made { $0.addLink($1, in: made) }
                }
                if let made { startRename(made, "New Folder") }
            }]))
            items.append(.divider)
        }
        // What the browser's own tab strip offers, for when the sidebar stands
        // in for it. Each shows only when the installed extension can do it.
        items.append(.button("Copy Link") { TabsModel.copy(tab.url) })
        // Without utm_, fbclid and the like (`CleanLink`), as the Copy Clean Link shortcut does.
        items.append(.button("Copy Clean Link") { TabsModel.copyClean(tab.url) })
        // A name of yours in place of the page's title, until the tab closes.
        // In the list only: a tile has no room for the field.
        if renameable, !m.incognito {
            items.append(.button("Rename Tab…") { startTabRename(tab) })
            if sidebar.name(of: tab) != nil {
                items.append(.button("Show Page Title") { TabNamesModel.shared.rename(sidebar.current(tab), to: "", in: m.session) })
            }
        }
        if m.session.can(.reload) { items.append(.button("Reload") { tabs.reload(tab, in: m.session) }) }
        if m.session.can(.duplicate) { items.append(.button("Duplicate") { tabs.duplicate(tab, in: m.session) }) }
        if m.session.can(.mute) {
            items.append(.button(tab.muted ? "Unmute Tab" : "Mute Tab") { tabs.setMuted(!tab.muted, tab, in: m.session) })
        }
        if m.session.can(.newWindow), open.count > 1 {
            items.append(.button("Move to New Window") { tabs.moveToNewWindow(tab, in: m.session) })
        }
        items += groupItems(tab, m)
        // Another browser profile or browser: the page opens there and the
        // tab closes here once it has. Never out of a private window.
        if TabTransfer.canSend(tab.url), !m.incognito {
            items.append(.button("Send to Another Profile…") {
                // After this menu has closed, so the next one can open.
                DispatchQueue.main.async { SendTabMenu.popUp(sidebar.current(tab), from: m.session, incognito: m.incognito) }
            })
        }
        items.append(.divider)
        items.append(.button("Close Tab") { closeTabs(tab, in: m.session) })
        // Only the plain tabs: a saved link's tab is closed from its link.
        let loose = open.filter { !m.links.claimed.contains($0.id) }
        let below = Array(loose.drop { $0.id != tab.id }.dropFirst())
        items.append(.button("Close Other Tabs", enabled: loose.count >= 2) { closeTabs(loose.filter { $0.id != tab.id }, in: m.session) })
        items.append(.button("Close Tabs Below", enabled: !below.isEmpty) { closeTabs(below, in: m.session) })
        return items
    }


    /// Sends a link's tab back to the page the link saves.
    private func backToSaved(_ l: SavedLink, _ tab: BrowserTab, _ m: Match) {
        tabs.navigate(tab, to: l.url, in: m.session)
        sidebar.returnFocusToBrowser()
    }

    /// Saves a tab as a new link and makes it that link's tab.
    private func save(_ tab: BrowserTab, _ p: SidebarProfile, _ add: (inout SidebarProfile, SavedLink) -> Void) {
        let link = savedLink(tab)
        edit(p.id) { add(&$0, link) }
        holdIfSaved(tab, link)
    }

    /// After a save: the tab it came from is the new link's tab from now on
    /// (nothing when the save was refused, such as a Favorite already there).
    private func holdIfSaved(_ tab: BrowserTab, _ link: SavedLink) {
        guard lib.library.allLinkIDs.contains(link.id), let s = sidebar.look.match?.session else { return }
        holds.hold(tab, for: link.id, in: s)
    }

    // MARK: - Helpers

    struct FolderChoice: Identifiable { var id: UUID; var label: String }

    static func folders(_ items: [SidebarItem], prefix: String) -> [FolderChoice] {
        items.flatMap { item -> [FolderChoice] in
            guard case .folder(let f) = item else { return [] }
            return [FolderChoice(id: f.id, label: prefix + f.name)] + folders(f.items, prefix: prefix + f.name + " › ")
        }
    }

    /// A link to the tab's page, titled with the name you gave the tab, else the page's title.
    static func saved(_ t: BrowserTab, name: String? = nil) -> SavedLink {
        SavedLink(title: name ?? (t.title.isEmpty ? t.url : t.title), url: t.url, icon: t.favIconUrl.hasPrefix("data:") ? t.favIconUrl : nil)
    }

    private func savedLink(_ tab: BrowserTab) -> SavedLink { Self.saved(sidebar.current(tab), name: sidebar.name(of: tab)) }

    /// What a dragged tab is known by. It names the window too: a tab dropped
    /// on another window's sidebar is not that window's, and two browsers
    /// number their tabs alike.
    private var tabKeyPrefix: String { "betterlink-tab:\(sidebar.window.id):" }

    /// A stable row id for a tab, for the drop line.
    static func rowID(_ t: BrowserTab) -> UUID { rowID(tabId: t.id) }
    static func rowID(tabId: Int) -> UUID {
        UUID(uuidString: String(format: "7AB00000-0000-0000-0000-%012llX", UInt64(UInt32(truncatingIfNeeded: tabId)))) ?? UUID()
    }

    /// The tab rows as one drop target: another tab of this window dropped
    /// before or after a row moves there in the browser. Each row only keeps
    /// its place (`dropPlace`); what is under the drag is worked out as it
    /// moves, from the window's tabs as they are then.
    private func tabListDrop() -> some ViewModifier {
        func under(_ id: UUID) -> (tab: BrowserTab, match: Match)? {
            guard let m = sidebar.resolved(), let t = m.window?.tabs.first(where: { Self.rowID($0) == id }) else { return nil }
            return (t, m)
        }
        return ListDropModifier(places: tabPlaces, space: Self.tabList, color: pal.accent, target: $dropTarget,
                                canHold: { _ in false },
                                allowed: { id, zone in
                                    // A link from outside the sidebar opens as a new tab.
                                    if dragging == nil { return true }
                                    // Saved rows go back to being tabs, there (`unsave`).
                                    if let d = dragging, SidebarDrag.onlySaved(d) { return true }
                                    // Chrome keeps pinned tabs first: no drop across that line (review F1).
                                    guard let hit = under(id), hit.match.session.can(.move),
                                          let t = dragging.flatMap({ tab(forDragKey: $0, in: hit.match.window?.tabs ?? []) }),
                                          t.pinned == hit.tab.pinned else { return false }
                                    return TabMove.index(moving: t.index, nextTo: hit.tab.index, after: zone == .after) != nil
                                }) { keys, id, zone in
            dragging = nil
            guard let hit = under(id) else { return }
            let target = hit.tab, m = hit.match
            let open = m.window?.tabs ?? []
            let all = keys.flatMap(SidebarDrag.keys(in:))
            if !all.isEmpty, all.allSatisfy({ $0.hasPrefix(SidebarDrag.savedPrefix) }), let n = now() {
                unsave(all, gap: zone == .after ? target.index + 1 : target.index, n.profile, n.match)
                return
            }
            let outside = all.compactMap(SidebarDrag.link(fromKey:))
            if !outside.isEmpty {
                for l in outside { tabs.open(l.url, in: m.session, windowId: m.window?.id) }
                return
            }
            guard let t = keys.lazy.compactMap({ tab(forDragKey: $0, in: open) }).first,
                  let to = TabMove.index(moving: t.index, nextTo: target.index, after: zone == .after) else { return }
            tabs.move(t, to: to, in: m.session, windowId: m.window?.id)
        }
    }

    /// Forgets the places of rows no longer on screen (`DropPlaces.keep`).
    private func keepDropPlaces(_ rows: [SidebarRowID]) {
        var saved = Set<UUID>(), tabs = Set<UUID>()
        for r in rows {
            switch r {
            case .folder(let id), .link(let id): saved.insert(id)
            case .tab(let t): tabs.insert(Self.rowID(tabId: t))
            case .favorite, .group: break
            }
        }
        savedPlaces.keep(saved)
        tabPlaces.keep(tabs)
    }

    private func tab(forDragKey k: String, in tabs: [BrowserTab]) -> BrowserTab? {
        guard k.hasPrefix(tabKeyPrefix), let id = Int(k.dropFirst(tabKeyPrefix.count)) else { return nil }
        return tabs.first { $0.id == id }
    }

    /// One line saying why there are no tabs, and a way to the settings.
    @ViewBuilder
    private func emptyState(_ look: SidebarLook) -> some View {
        if case .missingExtension(let p) = look {
            missingExtensionState(p)
        } else if case .spaceWithoutExtension(let s) = look {
            missingExtensionState(s, space: true)
        } else if case .waitingForTabs(let p, let stall) = look {
            WaitingForTabsNote(app: sidebar.window.target.appName, profile: p, stall: stall)
        } else if let text = emptyText(look) {
            VStack(alignment: .leading, spacing: DS.Space.space3) {
                Text(text)
                    .font(DS.TextStyle.caption)
                    .foregroundStyle(pal.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                // A Chromium browser gets the guided setup; Safari's is its row
                // on the Sidebar page.
                let target = sidebar.window.target
                if Browser.known.contains(where: { $0.bundleId == target.bundleId && $0.hostFolder != nil }) {
                    Button("Set Up Tabs…") { TabsModel.shared.showSetupGuide(bundleId: target.bundleId) }
                        .buttonStyle(.dsSecondary)
                } else {
                    Button("Open betterlink") { BetterlinkWindow.open(.sidebar) }
                        .buttonStyle(.dsSecondary)
                }
            }
            .padding(DS.Space.space4)
        }
    }

    /// A browser profile without the Tabs extension (Dia shows every profile
    /// in its one window): says so, and installs it there. The button opens
    /// the browser's Extensions page in the profile on screen with the
    /// extension's folder in Finder beside it (`tabs extension --open`), and
    /// the steps say what to do on the page.
    /// `space`: `profile` is a Dia Space whose profile Dia doesn't name; the
    /// Extensions page opens in the profile on screen, which is that one.
    private func missingExtensionState(_ profile: String, space: Bool = false) -> some View {
        let browser = Browser.known.first { $0.bundleId == sidebar.window.target.bundleId }
        let app = sidebar.window.target.appName
        let folder = (ExtensionCopy.folder.path as NSString).abbreviatingWithTildeInPath
        return VStack(alignment: .leading, spacing: DS.Space.space3) {
            Text(space ? "The Tabs extension isn't installed in the \(app) profile the “\(profile)” space runs on."
                       : "The Tabs extension isn't installed in \(app)'s “\(profile)” profile.")
                .font(DS.TextStyle.body)
                .foregroundStyle(pal.text)
                .fixedSize(horizontal: false, vertical: true)
            Button(space ? "Install Here…" : "Install in \(profile)…") {
                if let browser { TabsModel.shared.openExtensionsPage(in: browser) } else { BetterlinkWindow.open(.sidebar) }
            }
            .buttonStyle(.dsSecondary)
            .accessibilityIdentifier("sidebar.installExtension")
            VStack(alignment: .leading, spacing: DS.Space.space2) {
                step(1, "Turn on Developer mode at the top right of the Extensions page.")
                step(2, "Drag the extension folder from Finder onto the page. Or click Load unpacked, press ⌘⇧G and paste:")
                Text(folder)
                    .font(DS.TextStyle.caption.monospaced())
                    .foregroundStyle(pal.textSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, DS.Space.space4)
                step(3, "Leave Developer mode on. This sidebar fills in once the extension connects.")
            }
        }
        .padding(DS.Space.space4)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.space2) {
            Text("\(n).").monospacedDigit()
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(DS.TextStyle.caption)
        .foregroundStyle(pal.textSecondary)
    }

    private func emptyText(_ look: SidebarLook) -> String? {
        switch look {
        case .window, .connecting, .missingExtension, .spaceWithoutExtension, .waitingForTabs: return nil
        case .unseen: return "betterlink can't see this window's tabs."
        case .notConnected: return "Tabs aren't set up for \(sidebar.window.target.appName)."
        }
    }

    /// Inline icons of open tabs for saved links that have none yet. Not from
    /// a private window, and not from a tab that has moved on to another page.
    static func iconsToLearn(_ p: SidebarProfile?, _ m: Match?) -> [UUID: String] {
        guard let p, let m, !m.incognito, !m.links.tabs.isEmpty else { return [:] }
        var have: [UUID: String] = [:]
        for (link, tab) in m.links.tabs where !m.links.isAway(link) {
            if let icon = m.byId[tab]?.favIconUrl, icon.hasPrefix("data:image/") { have[link] = icon }
        }
        return p.iconsToLearn(from: have)
    }

    typealias Match = SidebarLook.Match
}

#if DEBUG
extension SidebarView {
    /// For the layout test: the sidebar as it is while `key` is dragged.
    init(dragging key: String?) {
        self.init()
        _dragging = State(initialValue: key)
    }
}
#endif

/// A window whose profile's copy of the Tabs extension said hello and sent
/// no tabs (`SidebarLook.waitingForTabs`): says what it waits for instead of
/// a blank sidebar. Shown only after `delay`: a copy that just connected
/// sends its tabs within milliseconds, and the note must not flash then.
struct WaitingForTabsNote: View {
    let app: String
    let profile: String?
    let stall: BrowserCall?
    static let delay: Duration = .seconds(1.5)
    @State private var due = false
    @Environment(\.sidebarColors) private var pal

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.space2) {
            if due || stall != nil {
                Text(Self.text(app: app, profile: profile, stall: stall, now: Date()))
                    .font(DS.TextStyle.caption)
                    .foregroundStyle(pal.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sidebar.waitingForTabs")
            }
        }
        .padding(DS.Space.space4)
        .task { try? await Task.sleep(for: Self.delay); due = true }
    }

    /// What the note says.
    static func text(app: String, profile: String?, stall: BrowserCall?, now: Date) -> String {
        let whose = profile.map { "\(app)'s \u{201C}\($0)\u{201D} profile" } ?? app
        guard let stall else { return "Waiting for the Tabs extension in \(whose) to send its tabs." }
        let waited = max(0, now.timeIntervalSince1970 - stall.since / 1000)
        let f = DateComponentsFormatter()
        f.unitsStyle = .full
        f.maximumUnitCount = 1
        f.allowedUnits = waited < 60 ? [.second] : waited < 3600 ? [.minute] : waited < 86400 ? [.hour] : [.day]
        let span = f.string(from: waited) ?? ""
        return "No tabs from \(whose) yet: \(app) hasn't answered the Tabs extension's request for them (\(stall.step)) for \(span)."
    }
}

private struct SidebarTabRow: View {
    let tab: BrowserTab
    /// What it shows of the tab's title: new titles alone come through it
    /// without the row being made again (`SidebarInstance.show`).
    @ObservedObject var title: TabTitle
    /// Whether the installed extension can mute: the speaker is a button then.
    let canMute: Bool
    /// In a tab group: under its header.
    var indent: CGFloat = 0
    let focused: Bool
    /// Picked with other rows for one action on all of them.
    let picked: Bool
    /// Told when the pointer comes and goes (the sidebar's middle-click).
    var hover: ((Bool) -> Void)? = nil
    let activate: () -> Void
    let close: () -> Void
    let mute: () -> Void
    @State private var hovering = false

    @Environment(\.sidebarColors) private var pal
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let name = title.shown
        let shown = name.isEmpty ? tab.url : name
        SidebarRow(indent: indent, selected: tab.active, focused: focused, picked: picked,
                   hover: { hovering = $0; hover?($0) }, label: shown, action: activate) {
            SavedIcon(icons: [tab.favIconUrl], title: URL(string: tab.url)?.host() ?? shown, loading: tab.isLoading)
                .overlay(alignment: .topLeading) { UnreadDot(title: title, active: tab.active) }
            Text(shown)
                .font(DS.TextStyle.body)
                .lineLimit(1)
                .foregroundStyle(pal.text)
        } trailing: {
            // The close button comes in to the left of the speaker, so the
            // speaker never moves under the pointer and a click meant to
            // mute can't close the tab.
            if hovering || focused {
                Button(action: close) { RowIcon("xmark") }
                    .buttonStyle(PressStyle())
                    .foregroundStyle(pal.textSecondary)
                    .help("Close tab")
                    .accessibilityLabel("Close \(name)")
                    .transition(.opacity)
            }
            TabSpeaker(tab: tab, name: name, canMute: canMute, mute: mute)
        }
        .animation(Motion.hover(reduceMotion), value: hovering)
        // A long title is cut off: resting on the row shows it whole, with its site.
        .help(TabMarks.hover(title: name, url: tab.url))
        .accessibilityValue(title.unread && !tab.active ? "Changed" : "")
        .accessibilityAction(named: Text("Close")) { close() }
    }
}

/// The speaker of a tab that plays sound or is silenced: a button that mutes
/// and unmutes it when the installed extension can, else only a sign. Shown on
/// open tabs, saved links and Favorites alike; nothing while the tab is quiet.
private struct TabSpeaker: View {
    let tab: BrowserTab
    let name: String
    let canMute: Bool
    /// On a Favorite's tile: on a small disc of its own, in the text color,
    /// so it reads on the tile whatever the tile's color.
    var onTile = false
    let mute: () -> Void

    @Environment(\.sidebarColors) private var pal

    var body: some View {
        if tab.audible || tab.muted {
            let speaker = RowIcon(tab.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .background { if onTile { Circle().fill(.regularMaterial).frame(width: DS.scaled(18), height: DS.scaled(18)) } }
            if canMute {
                Button(action: mute) { speaker }
                    .buttonStyle(PressStyle())
                    .foregroundStyle(onTile ? pal.text : pal.textTertiary)
                    .help(tab.muted ? "Unmute tab" : "Mute tab")
                    .accessibilityLabel(tab.muted ? "Unmute \(name)" : "Mute \(name)")
            } else {
                speaker.foregroundStyle(onTile ? pal.text : pal.textTertiary)
                    .accessibilityLabel(tab.muted ? "Muted" : "Playing sound")
            }
        }
    }
}

/// Everything a tab's row shows or its actions use. Another tab's title is not
/// in it: with many busy tabs, only the rows that changed are drawn again.
/// Whatever the row's closures come to read must be added here, or they would
/// act on what it was when the row was last drawn. Its own title is in it too,
/// but new titles alone reach the row through `TabTitle` without a new look,
/// and what a row's actions take of the title is read when they run
/// (`SidebarInstance.current`).
private struct RowKey: Equatable {
    struct Place: Equatable { var id: Int; var pinned: Bool }
    var tab: BrowserTab
    /// Under a tab group's header.
    var indented: Bool
    /// The window's tab groups, which its menu's Add to Group lists.
    var groups: [Int: TabGroup]
    var order: [Place]
    var claimed: Set<Int>
    var session: String
    var ops: Set<String>
    var window: Int?
    /// The Sidebar Profile its menu saves to, and the folders it lists
    /// (`SidebarShelf.shape`), not the whole profile: comparing every
    /// saved link and its icon for each tab row was a good part of a click.
    var profile: UUID
    var shape: Int
    var focused: Bool
    /// What is picked, while this row is: its menu is then the one for all of it.
    var picked: SidebarSelection?
    /// What that menu says of the other picked rows (how many, open, heard).
    var pickedShown: [Int]?
    var palette: SidebarPalette?
    var reduceMotion: Bool
    /// A row is drawn again at a new text size (General › Text size).
    var textSize: TextSize
}

/// Everything a saved link's or folder's row shows or its actions use (see
/// `SidebarView.savedKey`). A folder's contents are not in it: each of its
/// rows has a key of its own, and where things sit is in `shape`.
private struct SavedRowKey: Equatable {
    enum Item: Equatable {
        case folder(id: UUID, name: String, icon: FolderIcon?, color: String?, expanded: Bool)
        case link(SavedLink)
        var id: UUID {
            switch self {
            case .folder(let id, _, _, _, _): return id
            case .link(let l): return l.id
            }
        }
        var isFolder: Bool { if case .folder = self { return true }; return false }
    }
    var item: Item
    var depth: Int
    var profile: UUID
    var shape: Int
    var tab: BrowserTab?
    var away: Bool
    var session: String
    var ops: Set<String>
    var window: Int?
    var focused: Bool
    var renaming: Bool
    var iconDraft: String?
    /// What is picked, while this row is: its menu is then the one for all of it.
    var picked: SidebarSelection?
    var pickedShown: [Int]?
    var palette: SidebarPalette?
    var reduceMotion: Bool
    var textSize: TextSize
}

/// A tab's title, as `TabTitle` has it now, after `before`; its address
/// while it has none.
private struct TabTitleText: View {
    @ObservedObject var title: TabTitle
    let url: String
    var before = ""
    var body: some View { Text(before + (title.shown.isEmpty ? url : title.shown)) }
}

/// Draws its content again only when `key` changes.
private struct SkipUnchanged<Key: Equatable, Content: View>: View, Equatable {
    let key: Key
    @ViewBuilder let content: () -> Content
    nonisolated static func == (a: Self, b: Self) -> Bool { a.key == b.key }
    var body: some View { content() }
}

/// A row's small button: a 20 pt target beside standard text.
private struct RowIcon: View {
    let symbol: String
    init(_ symbol: String) { self.symbol = symbol }
    var body: some View {
        Image(systemName: symbol).font(DS.TextStyle.caption).frame(width: DS.scaled(20), height: DS.scaled(20)).contentShape(Rectangle())
    }
}

/// What a folder's row shows before its name: its icon when it has one, in
/// place of the folder glyph, else the glyph (filled while open). A symbol
/// this Mac doesn't draw (synced from a newer macOS) and a kind this
/// betterlink doesn't know show the glyph.
/// A tab group's mark: a rounded square in the group's Chrome color, ringed
/// in the text color so a grey or yellow group still reads on any tint.
/// Filled when expanded, hollow when collapsed.
private struct TabGroupGlyph: View {
    let color: String
    let collapsed: Bool
    @Environment(\.sidebarColors) private var pal

    var body: some View {
        let c = Color(hex: TabGroup.rgb(color))
        RoundedRectangle(cornerRadius: DS.scaled(3), style: .continuous)
            .fill(collapsed ? c.opacity(0.35) : c)
            .overlay {
                RoundedRectangle(cornerRadius: DS.scaled(3), style: .continuous)
                    .strokeBorder(collapsed ? c : pal.text.opacity(0.25), lineWidth: 1)
            }
            .frame(width: DS.scaled(12), height: DS.scaled(12))
            .frame(width: DS.scaled(16))
            .accessibilityHidden(true)
    }
}

private struct FolderGlyph: View {
    let icon: FolderIcon?
    /// Its color (`FolderColor`), on the symbol or the folder glyph; an emoji keeps its own.
    var color: String?
    let expanded: Bool
    @Environment(\.sidebarColors) private var pal
    @Environment(\.colorScheme) private var scheme

    /// The folder's color as dark or light as reads on this sidebar, else the usual.
    private var tint: Color {
        guard let c = FolderColor.shown(color, palette: pal.palette, dark: scheme == .dark) else { return pal.textSecondary }
        return Color(.sRGB, red: c.r, green: c.g, blue: c.b)
    }

    var body: some View {
        Group {
            switch icon {
            case .emoji(let e)?:
                Text(e).font(DS.TextStyle.body).lineLimit(1).minimumScaleFactor(0.5)
            case .symbol(let name)? where SymbolCheck.exists(name):
                Image(systemName: name).foregroundStyle(tint)
            default:
                Image(systemName: expanded ? "folder.fill" : "folder").foregroundStyle(tint)
            }
        }
        .frame(width: DS.scaled(16))
        .accessibilityHidden(true)
    }
}

/// One row of the sidebar: a button, with its own small buttons after it.
private struct SidebarRow<Content: View, Trailing: View>: View {
    var indent: CGFloat = 0
    var selected = false
    var focused = false
    /// Picked with other rows for one action on all of them (SidebarSelection).
    var picked = false
    /// Its name is being typed: the row is not a button meanwhile.
    var editing = false
    /// Told when the pointer comes and goes, from the row's one hover region
    /// (`RowStyle`): each hover region is walked on every frame while rows move.
    var hover: ((Bool) -> Void)? = nil
    let label: String
    let action: () -> Void
    @ViewBuilder let content: Content
    @ViewBuilder let trailing: Trailing
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = PerfTrace.count("SidebarRow.body")
        let inside = HStack(spacing: DS.Space.space2) { content }
            .padding(.leading, DS.Space.space2 + indent)
            .frame(maxWidth: .infinity, minHeight: DS.Size.sizeRow, alignment: .leading)
            .contentShape(Rectangle())
        HStack(spacing: 2) {
            if editing {
                inside
            } else {
                Button(action: action) { inside }
                    .buttonStyle(.plain)
                    // Not a stop for Tab: the keyboard's way into the rows is
                    // the list's one stop and its arrow keys, with Full
                    // Keyboard Access too. With every row in the key-view
                    // loop, AppKit rebuilt that loop on each layout, nearly a
                    // fifth of the main thread while a folder opened.
                    // VoiceOver still finds and presses every row.
                    .focusable(false)
                    .accessibilityLabel(label)
                    .accessibilityAddTraits(selected || picked ? .isSelected : [])
            }
            trailing
            // A check, not a color alone: the tab you are on has the same fill.
            if picked { PickedMark().transition(Motion.pop(reduceMotion)) }
        }
        .padding(.trailing, DS.Space.space1)
        .rowStyle(selected: selected || picked, focused: focused, hover: hover)
    }
}

private extension SidebarRow where Trailing == EmptyView {
    init(indent: CGFloat = 0, selected: Bool = false, focused: Bool = false, picked: Bool = false, editing: Bool = false,
         hover: ((Bool) -> Void)? = nil, label: String, action: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.init(indent: indent, selected: selected, focused: focused, picked: picked, editing: editing, hover: hover, label: label,
                  action: action, content: content, trailing: { EmptyView() })
    }
}

private struct RowStyle: ViewModifier {
    var selected: Bool
    var focused: Bool
    var hover: ((Bool) -> Void)?
    @Environment(\.sidebarColors) private var pal
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: DS.Radius.radiusSm, style: .continuous)
                .fill(selected ? pal.selected : (hovering ? pal.hover : .clear)))
            .modifier(FocusRing(on: focused, radius: DS.Radius.radiusSm))
            .animation(Motion.hover(reduceMotion), value: hovering)
            .animation(Motion.quick(reduceMotion), value: selected)
            .onHover { hovering = $0; hover?($0) }
    }
}

/// On a row or a Favorite picked with others for one action on all of them.
private struct PickedMark: View {
    @Environment(\.sidebarColors) private var pal
    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(DS.TextStyle.caption)
            .foregroundStyle(pal.text)
            .frame(width: DS.scaled(20), height: DS.scaled(20))
            .accessibilityHidden(true)
    }
}

/// The keyboard's place, drawn around a row or a Favorite.
private struct FocusRing: ViewModifier {
    var on: Bool
    var radius: CGFloat
    @Environment(\.sidebarColors) private var pal
    func body(content: Content) -> some View {
        content.overlay {
            // Drawn only: a shape takes the clicks over its whole inside, ring
            // or not, so the row the keyboard was on ignored the mouse (#112).
            if on { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(pal.focus, lineWidth: 2).allowsHitTesting(false) }
        }
    }
}

/// The edge between the sidebar and the browser window: drag it to resize.
private struct ResizeHandle: View {
    let sidebar: SidebarInstance
    /// Watched here alone: the sidebar isn't redrawn as its width changes.
    @ObservedObject var edge: SidebarEdgeWidth

    var body: some View {
        ResizeHandleView(sidebar: sidebar)
            .frame(width: 8)
            .accessibilityElement()
            .accessibilityLabel("Sidebar width")
            .accessibilityValue("\(Int(edge.width)) points")
            .accessibilityAdjustableAction { direction in
                sidebar.nudge(by: direction == .increment ? 10 : -10)
            }
    }
}

/// AppKit, not a SwiftUI gesture: the first press on a panel without the
/// keyboard must already drag, and dragging must not take the keyboard.
private struct ResizeHandleView: NSViewRepresentable {
    let sidebar: SidebarInstance
    func makeNSView(context: Context) -> Handle { Handle(sidebar) }
    func updateNSView(_ view: Handle, context: Context) {}

    final class Handle: NSView {
        private let sidebar: SidebarInstance

        init(_ sidebar: SidebarInstance) { self.sidebar = sidebar; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("not used") }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var needsPanelToBecomeKey: Bool { false }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

        override func mouseDown(with event: NSEvent) {
            // Where the press was: it can arrive late, the pointer already moving.
            sidebar.dragEdge(from: window?.convertPoint(toScreen: event.locationInWindow).x ?? NSEvent.mouseLocation.x)
        }
    }
}

/// The header's empty space, which moves the pair as a title bar moves its
/// window (`SidebarInstance.dragPair`). AppKit, as the edge's handle is: the
/// first press on a panel without the keyboard must already drag, and
/// dragging must not take the keyboard.
private struct PairDragArea: NSViewRepresentable {
    let sidebar: SidebarInstance
    func makeNSView(context: Context) -> Area { Area(sidebar) }
    func updateNSView(_ view: Area, context: Context) {}

    final class Area: NSView {
        private let sidebar: SidebarInstance

        init(_ sidebar: SidebarInstance) { self.sidebar = sidebar; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("not used") }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var needsPanelToBecomeKey: Bool { false }
        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseDown(with event: NSEvent) {
            // Where the press was: it can arrive late, the pointer already moving.
            sidebar.dragPair(from: window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation)
        }
    }
}

/// The note that one of the sidebar's shortcuts worked (`ShortcutToasts`):
/// a small capsule at the middle of the sidebar's top or bottom, saying what
/// happened, to what, and the keys. Clicks go through it to the rows.
struct ShortcutToastOverlay: View {
    @ObservedObject var model: SidebarToast
    /// Icons only: the keys alone fit.
    var compact = false
    @Environment(\.sidebarColors) private var pal
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            if model.shown?.position == .bottom { Spacer(minLength: 0) }
            if let shown = model.shown {
                capsule(shown.toast)
                    .id(shown.id)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: shown.position == .top ? -6 : 6)))
            }
            if model.shown?.position != .bottom { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? .easeOut(duration: 0.12) : .easeOut(duration: 0.18), value: model.shown?.id)
        .allowsHitTesting(false)
    }

    private func capsule(_ t: ShortcutToast) -> some View {
        HStack(spacing: DS.Space.space2) {
            if !compact {
                VStack(alignment: .leading, spacing: 1) {
                    Text(t.title).font(DS.TextStyle.caption).fontWeight(.semibold).foregroundStyle(pal.text).lineLimit(1)
                    if let detail = t.detail {
                        Text(detail).font(DS.TextStyle.caption).foregroundStyle(pal.textSecondary).lineLimit(1)
                    }
                }
            }
            if !t.keys.isEmpty {
                Text(t.keys)
                    .font(DS.TextStyle.caption).monospaced()
                    .foregroundStyle(pal.textSecondary)
                    .padding(.horizontal, DS.Space.space1)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: DS.Radius.radiusSm, style: .continuous).fill(pal.hover))
                    .fixedSize()
            } else if compact {
                // Picked in the Command Bar with no keys: the icons-only column still says it worked.
                Image(systemName: "checkmark").font(DS.TextStyle.caption).foregroundStyle(pal.textSecondary)
            }
        }
        .padding(.horizontal, compact ? DS.Space.space1 : DS.Space.space3)
        .padding(.vertical, DS.Space.space2)
        .background(.regularMaterial, in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(DS.Palette.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        .padding(.horizontal, DS.Space.space2)
        .padding(.vertical, DS.Space.space3)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(t.spoken)
    }
}

/// Buttons dip slightly while pressed.
struct PressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(Motion.hover(reduceMotion), value: configuration.isPressed)
    }
}

private extension View {
    func rowStyle(selected: Bool, focused: Bool, hover: ((Bool) -> Void)? = nil) -> some View {
        modifier(RowStyle(selected: selected, focused: focused, hover: hover))
    }
}

/// The sidebar's text and fill colors: the standard design tokens, or, on a
/// profile color, the readable palette made for it (SidebarPalette, WCAG AA).
struct SidebarColors {
    var text, textSecondary, textTertiary, hover, selected, accent, focus: Color
    /// On a profile color, the scheme whose system colors read on it: dark for
    /// light text, light for dark text. Nil keeps the app's own appearance.
    var scheme: ColorScheme?
    /// The profile color's palette, for what is checked against its background (`FolderColor`).
    var palette: SidebarPalette?

    init(_ p: SidebarPalette?) {
        palette = p
        guard let p else {
            scheme = nil
            text = DS.Palette.text; textSecondary = DS.Palette.textSecondary; textTertiary = DS.Palette.textTertiary
            hover = DS.Palette.hover; selected = DS.Palette.selected; accent = DS.Palette.accent
            focus = DS.Palette.focusRing
            return
        }
        func c(_ v: SidebarPalette.RGB, _ a: Double = 1) -> Color { Color(.sRGB, red: v.r, green: v.g, blue: v.b, opacity: a) }
        text = c(p.foreground)
        scheme = p.wantsDarkScheme ? .dark : .light
        textSecondary = c(p.level(SidebarPalette.secondaryOpacity))
        textTertiary = c(p.level(SidebarPalette.tertiaryOpacity))
        hover = c(p.foreground, SidebarPalette.hoverOpacity)
        selected = c(p.foreground, SidebarPalette.selectedOpacity)
        accent = c(p.foreground)
        focus = c(p.foreground)
    }
}

/// Sets the color scheme when there is one to set. The same view either way: a
/// branch would rebuild the whole sidebar each time a profile color comes or goes.
private struct SchemeOverride: ViewModifier {
    var scheme: ColorScheme?
    @Environment(\.colorScheme) private var current
    func body(content: Content) -> some View {
        content.environment(\.colorScheme, scheme ?? current)
    }
}

private struct SidebarColorsKey: EnvironmentKey {
    static let defaultValue = SidebarColors(nil)
}

extension EnvironmentValues {
    var sidebarColors: SidebarColors {
        get { self[SidebarColorsKey.self] }
        set { self[SidebarColorsKey.self] = newValue }
    }
}

/// The Favorites' grid: every tile built with the list, placed as SwiftUI's
/// adaptive grid columns would place it (`TileGrid`). A `LazyVGrid` built a
/// tile only near the visible part of the list, so the list could not scroll
/// the keyboard's cursor to a Favorite scrolled out of view (#122).
private struct TileGridLayout: Layout {
    var minimum: CGFloat
    var maximum: CGFloat
    var spacing: CGFloat

    private func grid(_ width: CGFloat) -> TileGrid {
        TileGrid(width: Double(width), minimum: Double(minimum), maximum: Double(maximum), spacing: Double(spacing))
    }

    /// Each row's height: its tallest tile at the grid's tile width.
    private func rowHeights(_ g: TileGrid, _ subviews: Subviews) -> [CGFloat] {
        var heights = Array(repeating: CGFloat(0), count: g.rows(subviews.count))
        for (i, view) in subviews.enumerated() {
            let h = view.sizeThatFits(ProposedViewSize(width: CGFloat(g.tileWidth), height: nil)).height
            heights[g.cell(i).row] = max(heights[g.cell(i).row], h)
        }
        return heights
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? maximum * 4 + spacing * 3
        let heights = rowHeights(grid(width), subviews)
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let g = grid(bounds.width)
        let heights = rowHeights(g, subviews)
        var tops: [CGFloat] = []
        var y = bounds.minY
        for h in heights { tops.append(y); y += h + spacing }
        for (i, view) in subviews.enumerated() {
            let cell = g.cell(i)
            view.place(at: CGPoint(x: bounds.minX + CGFloat(g.x(column: cell.column)), y: tops[cell.row]),
                       proposal: ProposedViewSize(width: CGFloat(g.tileWidth), height: heights[cell.row]))
        }
    }
}
/// The sidebar under its header: the Favorites (when there are any) held at
/// the top, the list of folders and tabs filling the rest and scrolling under
/// them, as in Dia. The Favorites take their grid's whole height up to
/// `PinnedFavorites.share` of the room; past that their own scroll view
/// scrolls. Their height is the scroll view's ideal one, which is its grid's.
struct PinnedTopLayout: Layout {
    /// The Favorites' height in `room`, with one subview more than the list.
    static func pinned(_ subviews: Subviews, width: CGFloat, room: CGFloat) -> CGFloat {
        guard subviews.count > 1 else { return 0 }
        let grid = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        return CGFloat(PinnedFavorites.height(grid: Double(grid), room: Double(room)))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        if let height = proposal.height { return CGSize(width: width, height: height) }
        let ideal = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }.reduce(0, +)
        return CGSize(width: width, height: ideal)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let top = Self.pinned(subviews, width: bounds.width, room: bounds.height)
        var y = bounds.minY
        if subviews.count > 1 {
            subviews[0].place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: top))
            y += top
        }
        subviews.last?.place(at: CGPoint(x: bounds.minX, y: y),
                             proposal: ProposedViewSize(width: bounds.width, height: max(0, bounds.maxY - y)))
    }
}

/// The row under the pointer (`SidebarView.middleClick`).
@MainActor
private final class HoveredRow {
    private(set) var row: SidebarRowID?
    func set(_ r: SidebarRowID, _ inside: Bool) {
        if inside { row = r } else if row == r { row = nil }
    }
}

/// Over the sidebar's list, for middle-clicks only: every other event passes
/// through to the rows below (`hitTest` is nil for them), so it changes
/// nothing about clicks, drags, scrolling or menus.
private struct MiddleClickCatcher: NSViewRepresentable {
    let action: () -> Void

    final class Catcher: NSView {
        var action: () -> Void = {}
        override func hitTest(_ point: NSPoint) -> NSView? {
            switch NSApp.currentEvent?.type {
            case .otherMouseDown?, .otherMouseUp?, .otherMouseDragged?:
                // The middle button only (buttonNumber 2); others pass.
                return NSApp.currentEvent?.buttonNumber == 2 ? super.hitTest(point) : nil
            default:
                return nil
            }
        }
        override func otherMouseDown(with event: NSEvent) {}
        override func otherMouseUp(with event: NSEvent) {
            if event.buttonNumber == 2 { action() }
        }
    }

    func makeNSView(context: Context) -> Catcher {
        let v = Catcher()
        v.action = action
        return v
    }
    func updateNSView(_ v: Catcher, context: Context) { v.action = action }
}

/// A tab whose title changed while it was in the background, like Arc's: a dot
/// on its icon until it is the tab you are on (#54). Its own view, so only it
/// redraws when the mark comes or goes, in a row or in icons only.
private struct UnreadDot: View {
    @ObservedObject var title: TabTitle
    let active: Bool
    @Environment(\.sidebarColors) private var pal
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if title.unread, !active {
            Circle().fill(pal.text).frame(width: DS.scaled(6), height: DS.scaled(6)).offset(x: -3, y: -2)
                .transition(Motion.pop(reduceMotion))
                .accessibilityHidden(true)
        }
    }
}
