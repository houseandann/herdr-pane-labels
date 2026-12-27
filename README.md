# Herdr Pane Labels

Find Herdr panes by terminal label, jump to a matching pane, and edit its labels. Herdr Core stores the labels, so Herdr App and `hc` use the same data.

![Herdr Pane Labels](preview.png)

## Installation

**Platform support:** The installer and CLI support Linux, macOS, and Windows. End-to-end testing has been completed on Linux. Native macOS and Windows verification is pending.

The reference environment uses Herdr App 0.1.21 and Herdr Core 0.1.23. Make `herdr-app` and `hc` available on your `PATH`. On Linux and macOS, installation uses Bash 3.2 or newer, `curl`, `tar`, and `jq`, and `herdr-labels` also uses `column`. On Windows, installation and `herdr-labels` use built-in PowerShell (`install.ps1`, `bin/herdr-labels.ps1`, and `bin/herdr-labels.cmd`).

Use this command for a first install or to enable the terminal context menu after an agent has added the mod. Open Herdr App and switch to the layout you want to use before running it.

**Linux / macOS:**

```sh
curl -fsSL https://raw.githubusercontent.com/houseandann/herdr-pane-labels/main/install.sh | bash
```

**Windows (PowerShell):**

```powershell
irm https://raw.githubusercontent.com/houseandann/herdr-pane-labels/main/install.ps1 | iex
```

To install on Windows without modifying the active layout (or while Herdr App is closed), clone or download the repository and run `.\install.ps1 --no-menu`.

The installer downloads the `main` source archive from GitHub and stores it in `$XDG_DATA_HOME/herdr-pane-labels` or `~/.local/share/herdr-pane-labels` on Linux/macOS (`%LOCALAPPDATA%\herdr-pane-labels` on Windows). Run the same command to update. Reserve that directory for the installer because updates replace its contents and restore them if installation fails. The installer keeps matching copies of the mods and stops if existing mod files differ. The default locations are `~/.config/herdr-app/mods` (`%USERPROFILE%\.config\herdr-app\mods` on Windows) for mods and `~/.local/bin` (`%USERPROFILE%\.local\bin` on Windows) for `herdr-labels`. Keep the package directory and add the command's install directory to your `PATH`. Set `HERDR_APP_HOME` or `HERDR_PANE_LABELS_BIN_DIR` to customize the install paths.

If `herdr-labels` already exists, the installer asks before replacing it. Answer `y` to replace it with a link to the installed package. Press Enter or answer `n` to keep it and continue installing the mods and terminal context menu. Runs without an interactive terminal also keep the existing command. A link that already points to the installed package is reused automatically.

The installer adds **Edit labels…** and **Find panes by label** to a copy of the active layout and switches to that copy. For example, it creates `main-pane-labels` from `main`. If a compatible copy exists, the installer switches to it. If an older copy references a mod you have removed, the installer preserves that copy and uses a numbered copy with the required mods available. Select the original layout to use its original context menu. To install just the files while preserving the active layout or while Herdr App is closed, append `-s -- --no-menu` after `bash`.

The editor invokes `hc get` and `hc label` through Herdr to read and write labels. Jumping to a result invokes `herdr-app do pane.focus`. The companion menu inherits worktree actions that can invoke Git in a local or remote space through Herdr.

## Usage

- Open **Herdr Pane Labels** from the command palette, or choose **Find panes by label** from the terminal context menu. The context menu entry shows **Current pane labels** at the top. Click a label there or in **Filter by label** to update **Matched panes**. You can also search by key, value, or `key=value`. Each result shows its pane's labels. Select the result to jump to that pane.
- Select **Edit labels** in the search window or **Edit labels…** in a terminal pane's context menu. **Add** and **Remove** apply immediately. To change a value, remove the label and add the same key with the new value. **Cancel** closes the window and discards unsubmitted input. **Find panes by label** returns to the label browser.
- Search includes custom labels by default. Select **Include built-in Herdr labels** to search and filter by built-in labels. You can also expand the built-in labels in the editor to view their read-only values.
- When there are search results, wide windows show **Matched panes** and **Filter by label** side by side with independent scrolling. Narrow windows stack the sections.
- Drag the **Find panes by label** or **Edit labels** title bar to move the window. Click outside it to continue using the terminal.

## Shell diagnostics

```sh
herdr-labels               # List all spaces
herdr-labels Demo          # Match a space by its full name
herdr-labels 'My Space'    # Quote a name that contains spaces
```

The table shows **Space**, **Tab**, **Terminal**, **Pane**, and **Labels**. Remote terminals keep their full `machine/ID` address. The **Pane** column prefers a custom name and otherwise derives a name from the running program or terminal title reported by Core. The **Labels** column prints each custom label in full on its own line. A blank line separates panes.

The table lists terminals assigned to panes in the app layout. To see the full label set for any terminal, run the following command.

```sh
hc get t11 --json | jq '.labels'
```

## Verification

**Linux / macOS:**

```sh
herdr-app check ./mods/pane-labels
herdr-app check ./mods/pane-labels-menu
bash -n ./install.sh
bash -n ./bin/herdr-labels
```

**Windows (PowerShell):**

```powershell
herdr-app check .\mods\pane-labels
herdr-app check .\mods\pane-labels-menu
.\install.ps1 --help
.\bin\herdr-labels.cmd --help
```

See [RECIPE.md](RECIPE.md) for the behavior, data sources, write semantics, and acceptance checks needed to rebuild Herdr Pane Labels.
