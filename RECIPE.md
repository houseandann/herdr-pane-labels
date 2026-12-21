# Herdr Pane Labels

A floating window turns existing Herdr terminal labels into searchable filters and a list of matching panes. Select a result to focus its terminal, copy its address, or open the editor to add and remove labels. An optional context menu opens either view for the pane you clicked.

![Herdr Pane Labels](preview.png)

## What you see

- Use a 760 × 565 window overlay with 16 pixels of padding and 10 pixels between major sections. Use the current theme's popover background, foreground text, muted hints, raised controls, input border, and accent. Use 13-pixel body text and a 17-pixel semibold title. The title is **Find panes by label** in the browser and **Edit labels** in the editor.
- In the browser, show **Current pane labels** above the search field when opened from a pane's context menu. Show the machine, space, tab, and full terminal address, then labels as wrapping chips. Below it place the **Search** heading, a 32-pixel input, a built-in-label checkbox, and removable chips for the selected filters.
- Before a query or filter, show **Filter by label** with one label and its matching-pane count per row. Use 30-pixel rows and 6-pixel gaps, with room for at least three rows. After a query or filter, show **Matched panes** and the available filters. At a measured browser width of at least 650 pixels, place the filter in a 234-pixel right column and let both columns scroll independently. At smaller widths, stack them.
- Each matching row shows the machine, space, tab, optional pane name, full terminal address, and label chips. The **Copy** button sits beside the result row. In the editor, show the target and **Change pane**, the current custom labels with remove buttons, a collapsed built-in-label section when applicable, and the key and value inputs. Show **No custom labels yet** when the pane has no custom labels.

## How it behaves

- Open the browser from the **Herdr Pane Labels** command palette entry. The companion context menu offers **Edit labels…** and **Find panes by label** for the clicked live terminal pane. The menu supports the arrow keys to select an item, Enter to activate it, and Escape to close.
- A text query matches case-insensitive substrings of a full label string. Selected filters match exact keys and values. All selected filters and the text query must match. Counts and available filters update with the current results. Built-in labels are excluded by default. Turning off the built-in-label checkbox also clears selected built-in filters. Show **No matching panes** when a query or filter returns no rows.
- Click a matching row to focus the pane. Press Enter when one result remains to jump to it. Copy writes the full address, including any machine prefix, to the clipboard and briefly changes the button to **Copied**. Its tooltip is **Copy terminal ID**. On a focus failure, display the error and keep the window open.
- **Edit labels** starts with the focused pane when available. **Change pane** opens a picker. The key field suggests existing label keys and keys recently used in the mod. **Add** and **Remove** write one key immediately. Require a nonempty value and reject blank keys, keys containing an equals sign, and built-in keys. A duplicate key prompts the user to remove it before adding it again. If a label changed elsewhere before removal, offer **Keep label** or **Remove label** and recheck the value on confirmation. Keep built-in values read-only.
- **Cancel** discards incomplete input and closes the editor. An action that would replace the working editor or return to search asks before discarding input. Applied edits persist. Returning to **Find panes by label** resets the query and filters and shows the edited pane’s labels at the top. The window can be dragged by its title bar. Click outside it to return to the terminal.

## Built from

- `mods/pane-labels/` contains `mod.json`, `main.js`, and `labels.js`. Its manifest uses `place: "none"`, a window overlay, and a palette entry wired to `mod.open`. The view uses `gpui-kit`, `gpui-base`, and `theme()` for native widgets. It reads view focus and settings from `focused()` and `settings()`, stores recently used keys in mod-local storage, and writes copied addresses through the view context.
- Resolve pane targets with `panes()`, `spaces()`, `machines()`, and `terminals()`. Require a live terminal and a machine with a ready layout. Carry both the pane ID and terminal address. Local addresses are bare terminal IDs and remote addresses are machine-qualified.
- Use the Herdr `hc()` bridge with `hc get <terminal-address> --json` to refresh a target and verify reads after changes. Write a single change with `hc label --json -- <terminal-address> key=value`. An empty value removes the key. To jump after verification, call `exec("herdr-app", ["do", "pane.focus", ...])` with the pane ID and close the overlay only on success.
- `mods/pane-labels-menu/` extends the Herdr App 0.1.21 menu. The layout's root `terminal_menu` selects it. The menu receives the clicked target and opens `pane-labels` with either `searchTarget` or `editTarget`, each holding the pane ID and terminal address. It uses bundled `workspace-chrome` icons and retains inherited menu actions. The inherited space menu uses `exec("git", ...)` for worktree detection.
- `bin/herdr-labels` joins the space, tab, and pane mapping from `herdr-app ls` with terminal details and saved names queried through `hc connect`. It uses Bash 3.2 or newer, `jq`, and `column` with options shared by Linux and macOS. It prints a header rule and displays complete custom labels sorted by key, one per line, with a blank line between panes. Show `-` for panes without custom labels and exclude background terminals without panes. An optional space name matches the complete display name across machines. Exit with status 1 for a missing space and 2 for invalid arguments. The command is read-only. No art, key bindings, or layouts are required by the mod.
- `install.sh` downloads the GitHub source archive to a temporary directory and puts the package at a stable path for the installed symlinks. Keep the previous package in staging for rollback and remove it after a successful update. The installer recognizes matching copies of the mods independently of the package and asks before replacing another CLI file.

## Watch out

- Distinguish pane IDs from terminal addresses at every entry point. Store no fixture IDs or machine addresses in the implementation. Filter out terminals without a pane target and handle unavailable machines.
- The built-in keys are `herdr.space`, `herdr.tab`, `herdr.seen`, `herdr.pinned`, `herdr.right-click`, and `where`. Recheck only the key about to change and skip the write if the latest value already matches the intended result. Read back the label after writing. Keep unsubmitted input available for retry if the write fails. Herdr Core's label commands leave a race window between the read and write.
- The terminal menu is a layout setting. Apply it to a personal layout or a copy of a shipped layout. The companion menu expects the bundled Herdr menu assets. Older Herdr builds may differ in available APIs, commands, or assets.
- Convert window pixels to unscaled layout dimensions before choosing column sizes. In a small window, the outer browser also needs to scroll if the header controls and minimum filter space cannot fit.

## Done when

- Both mod checks pass and the CLI and installer pass shell syntax checks.
- The command palette opens the browser in a clean Herdr home. The browser filters a synthetic set of panes by query and by exact label chips, and the copy action preserves the full terminal address.
- A matching pane can be focused without closing the overlay on a failed jump. The remote-address case resolves the correct target when two machines have the same terminal ID.
- The optional menu opens the editor or browser for the clicked pane. The installer creates or reuses its layout copy and preserves the original layout.
- Adding and removing a test label takes effect immediately. The editor rejects duplicates, handles a conflicting update before removal, and preserves written changes when cancelling incomplete input.
- Built-in labels stay hidden by default. Enabling them makes them available for filtering and inspection. At wide and narrow widths, all result rows remain reachable.
- The shell diagnostic command displays the full custom label values for all panes and for a named space, with separate pane groups.
