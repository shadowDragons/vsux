# Product facts

Verified 2026-11-03 from repository README, Sources, Resources, and the running app.

- Product name: vsux. Earlier captures show the previous working title.
- Native macOS terminal built with SwiftUI / AppKit and Ghostty.
- Workspace list, split terminal tabs, file editing, Markdown preview, Git operations, per-workspace commands and background services.
- macOS 14+; Apple Silicon is verified by the local project.
- Workspace layouts persist; running processes and terminal scrollback do not survive restart.
- No bundled AI agent, cloud account, embedded browser, or third-party extension compatibility claim.
- Source: https://github.com/shadowDragons/vsux (verified against Git remote).
- The `v1.0.0` release provides an ad-hoc signed, not notarized Apple Silicon DMG for macOS 14+. The repository became public with the owner's authorization on 2026-11-12.
- Visual reference inspected live: a popular editor's product homepage. The page uses a centered title, platform CTA, and large product demonstration without borrowing third-party product copy or claims.

## Owner's positioning, 2026-10-28

The owner describes vsux as an AI-era editor with only the essential Git, text editing, syntax highlighting, file tree, terminal and multi-project tools. Open source enables users to add their own features with AI-assisted source changes. This is customization of source, not a claim of a plugin SDK or embedded AI integration. Comparisons of editor weight/terminal quality are motivation, not benchmark results, and are not published as measured claims.

## Screenshot provenance

The owner authorized public release on 2026-11-12, superseding the earlier prepare-only decision. The public history uses GitHub noreply addresses; the original history remains private. The article uses a new actual signed-out Public/Star 0 capture. Source customization refers to AI editing the repository, not built-in AI. Platform requirement: macOS 14+ and Apple Silicon only.

All eight current product images were captured from the actual native UI using a separate temporary app bundle (`local.vsux.marketing-demo`). It never restores workspace sessions; command storage is redirected to its own temporary directory. Code, project names, command labels and terminal output are newly authored fictional fixtures. Terminal transcripts are illustrative, not executed build/test output or product performance measurements. OCR checks found none of the known personal usernames, home paths, hostnames, or original project identifiers in the final images.

## Owner's origin story, 2026-10-29

After a year of vibe coding, parallel projects became routine. The owner found that running multiple editor windows and extensions felt heavy, and their integrated terminal did not fit their workflow. They liked a separate tool's project and workspace terminals, but wanted saved commands and fewer switches between editor and terminal. The landing page now presents this as first-person motivation, rather than a universal market claim. The result combines familiar file/editing/Git workflows with workspace terminals and project-specific commands. Shell scripts written with AI handle build/test/start commands. Markdown live preview and command copy/terminal insertion are verified in the current README and source. The ambiguous tool name “reg” is omitted. Product naming follows the existing vsux repository.

## Workspace services, 2026-11-02

Each workspace can configure local shell services with a name, command and optional working directory. Services run in the background without creating a terminal; the current workspace can start all stopped services, or start/stop/restart one service and inspect its recent bounded output. Switching workspaces leaves running processes alive; closing a workspace/window stops its services, and processes do not auto-restore after app restart. Screenshots use English fictional fixture data for all workspace, file, source, command, and terminal content, regardless of UI language. They show a fictional Orbit Studio `Docs preview` service rooted in its synthetic `docs/` fixture. It serves only local static files on loopback port 43281 and is stopped after capture.

## Ad-aligned copy, 2026-11-12

The user accepted the faster multi-project-focused ad and requested its copy and shots be applied to the article and landing page. Current copy positively acknowledges full editors for one project, frames memory/window/plugin pressure as the author's experience, and emphasizes project workspaces/terminals/commands/services. File/Git copy is brief. It avoids numerical memory claims, competitor names and an assertion that builds/checks are unnecessary. The subsequent authorized public launch adds the verified open-source invitation; source/download destinations are retained.

Illustrations come from the accepted Cinecode composition. They are not product screenshots or performance measurements. Native app evidence uses the already verified fictional fixture screenshots; the services/commands image only crops the actual sidebar.

## Project development method, 2026-11-12

The owner's final title is “花了 200 亿 Token，我做了一款轻量编辑器 vsux，欢迎体验”, with an English equivalent. The 20-billion-token figure is owner-provided; no currency cost or percentage of AI-written code is claimed. Vibe Coding attribution was cancelled. The approved video narration stays intact; source customization, open-source status, platform limits and feedback invitation appear in the formal ending visuals.

## Current README imagery, 2026-11-12

Rebuilt the isolated demonstration app from source commit 9b74832 and recaptured Chinese/English workspace, editor, Markdown preview/outline and Git diff views. Eight actual captures, title-bar crop only, 2560px WebP quality 94, metadata stripped. Fictional Git history uses demo@example.invalid. OCR on all eight found no personal-home paths, usernames, credential patterns or private IPs. Services/commands sidebar is cropped with balanced insets; no controls are redrawn. README introduction now follows the open-source multi-project positioning and invites Star, AI-assisted source customization and Issues feedback.

## Product naming, 2026-11-12

The owner confirmed the public category as “vsux，一款轻量编辑器” / “vsux, a lightweight editor”. The terminal core and parallel projects remain feature explanations, not the product name. Article, landing introduction, README and OG metadata/artwork use this wording. The video introduction and closing visuals identify the lightweight editor; its existing intact narration never used the previous category name and remains unchanged. The 20-billion-token title and open-source/platform facts remain.

## v1.1.0 release, 2026-11-24

Verified against SSHConnections, SSHCredentials, SSHWorkspaceRuntime, SSHWorkspaceStore, SSHViews, AppUpdater, and release scripts. The owner authorized merging SSH and in-app updates to main, publishing a release, and mentioning SSH on the official site and README.

- Project SSH: right sidebar connection management; sessions appear in the main terminal area as independent SSH tabs. Configurations and optional Keychain credential references belong to each workspace. Password, SSH Agent and selected-private-key authentication are supported. Switching projects preserves sessions; closing a project disconnects them. Restart requires manual reconnection.
- Sparkle 2.9.6 provides signed GitHub Release appcast/ZIP/delta updates, full-package fallback and user-confirmed installation. Automatic checking is opt-in. The first updater-enabled release is v1.1.0; v1.0.0 users install its DMG manually once.
- The app remains Apple Silicon/macOS 14+, ad-hoc signed and not Apple-notarized. Existing screenshots retain their original capture dates and do not claim to show the new SSH feature.
- Full suite: 225 Swift tests; 9 script tests include signed delta generation/application, tamper rejection and mismatched-key rejection. Live SSH success was reported in the owner's referenced chat; automated tests use disposable local fixtures.

## v1.1.1 release, 2026-11-25

- Switching projects displays the selected terminal immediately and restores the existing session when switching back.
- The file tree supports Command-click and Shift-click selection and moving selected files and folders to the macOS Trash.
- Only the active Settings tab scrolls. Restore Defaults and Done stay visible as the interface zoom changes.
- The download links target the v1.1.1 Apple Silicon DMG. v1.1.0 users can use the built-in updater.

## v1.1.2 release, 2026-11-25

- The file editor wraps long lines at the available width by default. Option-Z or View → Word Wrap toggles wrapping for the active document.
- The download links target the v1.1.2 Apple Silicon DMG. Users of v1.1.0 and later can use the built-in updater.

## v1.1.3 release, 2026-11-26

- macOS can pass project folders to vsux. Opening a directory creates or selects its workspace. The app can receive the directory during startup or while it is running. Verified against the packaged app built from `4123831`.
- The landing page shows v1.1.3. Its download buttons open the latest GitHub Release, where visitors can download the Apple Silicon DMG. The Chinese and English workspace descriptions cover opening folders from other apps.

## v1.1.4 release, 2026-11-26

- Both workbench dividers follow the pointer in window coordinates. Sidebars can grow until the other visible regions reach their minimum widths.
- Native tests cover continuous dragging, reversing direction after hitting a limit, hiding and restoring a sidebar, and zoom and window size changes.

## v1.1.5 release, 2026-11-28

- Idle local terminals can close without a confirmation when the shell is waiting for input and has no jobs.
- Closing one tab leaves commands in other tabs running. Terminals with active jobs still require confirmation.

## v1.1.6 release, 2026-11-30

- Copy Finder files and folders into the workspace by dropping them on the file sidebar or pasting with Command-V.
- Dropping on a folder copies into it. The file toolbar and empty space copy into the workspace root.
- Confirm before replacing a same-name item on drop. Paste keeps both items by naming the new copy.

## v1.1.7 release, 2026-12-09

- Drag files and folders within the workspace tree to move them, or hold Option to copy.
- Hover over a collapsed folder to open it. Open tabs follow moves and retain unsaved edits.

## v1.1.8 release, 2026-12-09

- The workspace file editor opens images and PDFs in tabs. Images support fit, zoom, copy and file dimensions. SVG can switch to source editing.
- PDF tabs support page and outline navigation, zoom, text search and password-protected documents. Preview files reload after on-disk changes.
- Sources: `docs/vscode-media-preview.md` and `Tests/CmuxCloneTests/MediaPreviewTests.swift`.

## v1.1.9 release, 2026-12-28

- Wrapped text stays clear of the line numbers when switching tabs or re-enabling word wrap.

## v1.1.10 release, 2026-12-29

Markdown preview renders Mermaid diagrams offline. Invalid diagrams keep the editable source visible and render again after correction.

## v1.1.11 release, 2026-12-29

Markdown highlighting keeps underscores in identifiers and email addresses plain. Unfinished emphasis markers and HTML tags no longer change the color of later lines.

## v1.1.12 release, 2026-12-30

Drag the divider between Repositories and Changes in Source Control to resize the repository list. The app remembers the preferred height. Double-click the divider to restore the default.
