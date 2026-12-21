import { View, div } from "gpui-kit";
import { Checkbox, Input, InputState, h_flex, v_flex } from "gpui-base";
import { checking, closeOverlay, focused, props, settings, terminals, theme } from "herdr";
import { builtIn, focusPane, labelCounts, matchingPanes, paneTargets, readLabels, writeLabels } from "./labels.js";

const LABEL_ROW_HEIGHT = 30;
const LIST_GAP = 6;
const SECTION_HEADING_HEIGHT = 18;
const MIN_FILTER_ROWS = 3;

function button(t, id, label, click, primary = false) {
  const row = h_flex().id(id).min_h(30).px(10).py(4).rounded(6).items_center()
    .bg(primary ? t.solid : t.raised).text_color(primary ? t.solid_foreground : t.foreground)
    .child(label);
  return click ? row.cursor_pointer().hover((s) => s.opacity(0.82)).on_click(click) : row.opacity(0.48);
}

function field(t, state) {
  return Input.new(state).flex_1().min_w(0).h(32).px(8).rounded(6).border_1()
    .border_color(t.input).bg(t.background).text_color(t.foreground).text_size(13);
}

function summary(t, text) {
  return div().text_color(t.muted).child(text);
}

function list(id) {
  return v_flex().id(id).flex_1().min_h(0).gap(LIST_GAP).overflow_y_scrollbar();
}

function findTarget(targets, reference) {
  return targets.find(({ pane, address }) =>
    pane === reference.pane && address === reference.terminal);
}

export default class PaneLabels extends View {
  init(_props, cx) {
    const previous = focused();
    this.previous = { pane: previous?.pane, address: previous?.terminal };
    this.handle = cx.focus_handle();
    this.selected = new Map();
    this.includeBuiltIn = false;
    this.saved = new Map();
    this.currentLabels = new Map();
    this.conflict = null;
    this.usedKeys = new Set();
    if (!checking()) {
      try {
        const savedKeys = JSON.parse(localStorage.getItem("used-keys") ?? "[]");
        if (Array.isArray(savedKeys)) {
          this.usedKeys = new Set(savedKeys.filter((key) => typeof key === "string"));
        }
      } catch {
        // Suggestions still work from labels on live terminals.
      }
    }
    this.mode = "browse";
    this.search = this.input("", "Search by key, value, or key=value");
    this.newKey = this.input("", "Key");
    this.newValue = this.input("", "Value");
    this.newKey.on("submit", () => this.newValue.focus());
    this.newValue.on("submit", (_event, next) => this.addLabel(next));
    this.search.on("submit", (_event, next) => {
      const matches = matchingPanes(this.targets(), this.selected, this.search.value(), this.includeBuiltIn);
      if (this.showPaneResults()) {
        if (matches.length === 1) this.jump(matches[0], next);
        return;
      }
      const entries = labelCounts(matches, this.selected, "")
        .filter(({ key }) => this.includeBuiltIn || !builtIn.has(key));
      if (entries.length === 1) this.selectLabel(entries[0], next);
    });
    const { editTarget, searchTarget } = props() ?? {};
    this.searchTarget = searchTarget;
    if (editTarget) {
      const target = findTarget(this.targets(), editTarget);
      if (target) this.openEditor(target, cx);
      else {
        this.mode = "pick";
        this.error = "The selected pane closed or went offline.";
      }
      this.handle.focus();
      return;
    }
    if (!checking()) {
      this.search.focus();
      cx.timer.after(150, () => {
        if (this.mode === "browse" && !this.busy) this.search.focus();
      });
    }
  }

  input(value, placeholder) {
    const input = InputState.new({ value, placeholder });
    input.on("change", (_event, cx) => cx.notify());
    return input;
  }

  targets() {
    return paneTargets().map((target) => {
      const snapshot = this.saved.get(target.address);
      if (!snapshot) return target;
      const current = JSON.stringify([...target.labels].sort());
      if (current === snapshot.previous) return { ...target, labels: snapshot.labels };
      this.saved.delete(target.address);
      return target;
    });
  }

  remember(target, labels) {
    const modeled = paneTargets().find(({ address }) => address === target.address);
    if (modeled) this.saved.set(target.address, { previous: JSON.stringify([...modeled.labels].sort()), labels });
  }

  close() {
    if (props()?.overlay) closeOverlay(props().overlay);
  }

  jump(target, cx) {
    if (this.busy) return;
    this.busy = "Switching to pane…";
    this.error = "";
    cx.notify();
    cx.spawn(async (next) => {
      try {
        await focusPane(target);
        this.close();
      } catch (error) {
        this.error = `Could not switch to the pane. ${error.message ?? error}`;
      } finally {
        this.busy = "";
        next.notify();
      }
    });
  }

  selectLabel({ key, value }, cx) {
    this.selected.set(key, value);
    this.error = "";
    cx.notify();
  }

  openEditor(target, cx) {
    this.target = target;
    this.currentLabels = new Map(target.labels);
    this.conflict = null;
    this.newKey.set_value("");
    this.newValue.set_value("");
    this.switchTo = null;
    this.confirmBrowse = false;
    this.mode = "edit";
    this.error = "";
    cx.notify();
  }

  beginEditing(targets, cx) {
    const target = this.searchTarget
      ? findTarget(targets, this.searchTarget)
      : targets.find(({ pane }) => pane === this.previous.pane)
        ?? targets.find(({ address }) => address === this.previous.address);
    this.editBuiltIn = false;
    if (target) this.openEditor(target, cx);
    else {
      this.mode = "pick";
      this.error = "";
      cx.notify();
    }
  }

  hasDraft() {
    return Boolean(this.conflict || this.newKey.value() || this.newValue.value());
  }

  addLabel(cx) {
    if (this.busy || this.conflict) return;
    const key = this.newKey.value();
    const value = this.newValue.value();
    if (!key.trim() || key.includes("=") || builtIn.has(key)) {
      this.error = builtIn.has(key) ? "Built-in Herdr labels are read-only." : "Enter a key without an equals sign.";
      cx.notify();
      return;
    }
    if (this.currentLabels.has(key)) {
      this.error = `The key '${key}' already exists. Remove it before adding a new value.`;
      cx.notify();
      return;
    }
    this.applyLabel(key, value, cx);
  }

  resolveConflict(remove, cx) {
    const { key, current } = this.conflict;
    this.conflict = null;
    if (remove) this.applyLabel(key, undefined, cx, current);
    else cx.notify();
  }

  applyLabel(key, value, cx, expected = this.currentLabels.get(key)) {
    if (this.busy || this.conflict) return;
    if (value === "") {
      this.error = "Enter a value.";
      cx.notify();
      return;
    }
    const target = this.target;
    const removing = value === undefined;
    this.busy = removing ? "Removing label…" : "Adding label…";
    this.error = "";
    cx.notify();
    cx.spawn(async (next) => {
      try {
        const latest = await readLabels(target);
        this.currentLabels = latest;
        this.remember(target, latest);
        const current = latest.get(key);

        let actual = latest;
        let failure;
        if (current !== value) {
          if (!removing && current !== undefined) {
            this.error = `The key '${key}' already exists. Remove it before adding a new value.`;
            return;
          }
          if (removing && current !== expected) {
            this.conflict = { key, current };
            return;
          }
          try {
            await writeLabels(target, new Map([[key, value]]));
          } catch (error) {
            failure = error.message ?? String(error);
          }
          try {
            actual = await readLabels(target);
          } catch (error) {
            throw new Error([failure, `Could not reload the labels. ${error.message ?? error}`].filter(Boolean).join(" "));
          }
          this.currentLabels = actual;
          this.remember(target, actual);
        }
        if (actual.get(key) !== value) {
          this.error = failure ? `Could not update the label. ${failure}` : "Herdr did not apply the label change.";
          return;
        }

        if (!removing) {
          this.newKey.set_value("");
          this.newValue.set_value("");
          this.usedKeys.add(key);
          try {
            localStorage.setItem("used-keys", JSON.stringify([...this.usedKeys].slice(-100)));
          } catch {
            // Local suggestion history is independent of the core write.
          }
        }
      } catch (error) {
        this.error = `Could not update the label. ${error.message ?? error}`;
      } finally {
        this.busy = "";
        next.notify();
      }
    });
  }

  back() {
    this.target = null;
    this.switchTo = null;
    this.confirmBrowse = false;
    this.currentLabels.clear();
    this.conflict = null;
    this.newKey.set_value("");
    this.newValue.set_value("");
    this.mode = "browse";
    this.error = "";
    this.search.focus();
  }

  showLabels() {
    this.searchTarget = { pane: this.target.pane, terminal: this.target.address };
    this.selected.clear();
    this.search.set_value("");
    this.back();
  }

  key(event, cx) {
    if (event.key !== "escape") return;
    cx.stop_propagation();
    if (this.busy) return;
    if (this.switchTo) this.switchTo = null;
    else if (this.confirmBrowse) this.confirmBrowse = false;
    else if (this.mode === "edit") this.close();
    else if (this.mode === "pick" && this.target) this.mode = "edit";
    else if (this.mode !== "browse") this.back();
    else this.close();
    cx.notify();
  }

  showPaneResults() {
    return this.selected.size > 0 || Boolean(this.search.value().trim());
  }

  filterChoices(t, custom, system) {
    const labelRow = ({ key, value, label, count }) => button(t, `label-${label}`,
      h_flex().w_full().gap(10)
        .child(div().flex_1().min_w(0).truncate().tooltip(label).child(label))
        .child(summary(t, String(count)).flex_none()),
      (_event, next) => this.selectLabel({ key, value }, next)).h(LABEL_ROW_HEIGHT).flex_none();

    const body = list("filter-choices");
    body.children(custom.map(labelRow));
    if (!custom.length && !system.length) {
      body.child(summary(t, this.selected.size ? "No other matching labels" : "No custom labels yet"));
    }
    if (this.includeBuiltIn) {
      body.child(div().h(SECTION_HEADING_HEIGHT).flex_none().font_semibold().child("Built-in Herdr labels"))
        .children(system.map(labelRow));
      if (!system.length) body.child(summary(t, "No matching built-in labels"));
    }
    return body;
  }

  labelChips(t, target, onLabel) {
    const labels = [...target.labels]
      .filter(([key]) => this.includeBuiltIn || !builtIn.has(key))
      .sort(([a], [b]) => a.localeCompare(b));
    if (!labels.length) return null;
    return h_flex().w_full().gap(4).flex_wrap().children(labels.map(([key, value]) => {
      const label = `${key}=${value}`;
      const chip = div().max_w("100%").truncate().px(5).py(2).rounded(4)
        .text_color(t.foreground).text_size(11).tooltip(label).child(label);
      if (!onLabel) return chip.bg(t.surface);
      return chip.id(`current-label-${key}`)
        .bg(this.selected.get(key) === value ? t.selected : t.raised)
        .cursor_pointer().hover((style) => style.bg(t.hover))
        .on_click((_event, next) => onLabel({ key, value }, next));
    }));
  }

  currentPane(t, targets) {
    const target = findTarget(targets, this.searchTarget);
    const section = v_flex().flex_none().gap(5)
      .child(div().flex_none().font_semibold().child("Current pane labels"));
    const panel = v_flex().gap(5).p(8).rounded(6).bg(t.surface);
    if (!target) return section.child(panel.child(summary(t, "The selected pane closed or went offline.")));
    const chips = this.labelChips(t, target, (label, next) => this.selectLabel(label, next));
    panel.child(summary(t, target.description).flex_none().h(18).truncate());
    return section.child(panel.child(chips
      ? v_flex().id("current-pane-labels").max_h(60).overflow_y_scrollbar().child(chips)
      : summary(t, "No labels to show")));
  }

  copyTerminal(address, cx) {
    cx.write_to_clipboard(address);
    this.copiedTerminal = address;
    this.copyReset?.cancel();
    this.copyReset = cx.timer.after(1500, (next) => {
      this.copiedTerminal = null;
      this.copyReset = null;
      next.notify();
    });
    cx.notify();
  }

  paneResult(t, target) {
    const row = v_flex().w_full().min_w(0).gap(4)
      .child(h_flex().w_full().gap(8).items_center().font_medium()
        .child(div().flex_1().min_w(0).truncate().child(target.location))
        .child(div().flex_none().child(target.address)));
    const chips = this.labelChips(t, target);
    if (chips) row.child(chips);
    return h_flex().w_full().flex_none().gap(6).items_start()
      .child(button(t, `go-${target.pane}`, row, (_event, next) => this.jump(target, next)).flex_1().min_w(0))
      .child(button(t, `copy-${target.pane}`, this.copiedTerminal === target.address ? "Copied" : "Copy",
        (_event, next) => this.copyTerminal(target.address, next)).w(68).flex_none().justify_center()
        .tooltip("Copy terminal ID"));
  }

  browse(t, targets) {
    const query = this.search.value();
    const showingPanes = this.showPaneResults();
    const matches = matchingPanes(targets, this.selected, query, this.includeBuiltIn);
    const includeLabel = "Include built-in Herdr labels";
    const checkbox = Checkbox.new("include-built-in")
      .checked(this.includeBuiltIn)
      .accessibility_label(includeLabel)
      .cursor_pointer()
      .on_change((checked, next) => {
        this.includeBuiltIn = checked;
        if (!checked) {
          for (const key of this.selected.keys()) {
            if (builtIn.has(key)) this.selected.delete(key);
          }
        }
        this.error = "";
        next.notify();
      })
      .child(h_flex().gap(8).items_center()
        .child(div().size(16).flex_none().rounded(3).border_1().border_color(t.input)
          .flex().items_center().justify_center()
          .when(this.includeBuiltIn, (el) => el.bg(t.accent).text_color(t.accent_foreground).child("✓")))
        .child(includeLabel));
    const sectionGap = 10;
    const view = v_flex().id("pane-labels-browse").flex_1().min_h(0).gap(sectionGap)
      .on_size_change(({ height, width }, cx) => {
        if (this.browseHeight === height && this.browseWidth === width) return;
        this.browseHeight = height;
        this.browseWidth = width;
        cx.notify();
      });
    const controls = v_flex().id("pane-labels-search-controls").flex_none().gap(sectionGap)
      .on_size_change(({ height }, cx) => {
        if (this.searchControlsHeight === height) return;
        this.searchControlsHeight = height;
        cx.notify();
      });
    if (this.searchTarget) controls.child(this.currentPane(t, targets));
    controls.child(v_flex().flex_none().gap(5)
      .child(div().flex_none().font_semibold().child("Search"))
      .child(h_flex().w_full().child(field(t, this.search))))
      .child(checkbox.flex_none());
    if (this.selected.size) {
      controls.child(h_flex().flex_none().gap(6).flex_wrap().children([...this.selected].map(([key, value]) =>
        button(t, `filter-${key}`, `${key}=${value} ×`, (_event, next) => {
          this.selected.delete(key);
          this.error = "";
          next.notify();
        }))));
    }
    view.child(controls);

    const choices = labelCounts(matches, this.selected, "");
    const custom = choices.filter(({ key }) => !builtIn.has(key));
    const system = this.includeBuiltIn ? choices.filter(({ key }) => builtIn.has(key)) : [];
    const headingGap = 5;
    const managedHeading = system.length && custom.length < MIN_FILTER_ROWS ? SECTION_HEADING_HEIGHT + LIST_GAP : 0;
    const filterHeight = MIN_FILTER_ROWS * (LABEL_ROW_HEIGHT + LIST_GAP) - LIST_GAP + managedHeading;
    const filterSectionHeight = SECTION_HEADING_HEIGHT + headingGap + filterHeight;
    const filters = v_flex().flex_1().min_h(filterSectionHeight).min_w(0).gap(headingGap)
      .child(div().h(SECTION_HEADING_HEIGHT).flex_none().font_semibold().child("Filter by label"))
      .child(this.filterChoices(t, custom, system).min_h(filterHeight));
    // Size callbacks report window pixels, while layout dimensions use unscaled pixels.
    const zoom = settings().zoom || 1;
    const browseWidth = (this.browseWidth ?? 728 * zoom) / zoom;
    const availableHeight = ((this.browseHeight ?? 0) - (this.searchControlsHeight ?? 0)) / zoom - sectionGap;
    let remaining = availableHeight - filterSectionHeight;
    if (showingPanes) {
      const heading = div().h(SECTION_HEADING_HEIGHT).flex_none().font_semibold().child(`Matched panes (${matches.length})`);
      if (!matches.length) return view.child(heading).child(summary(t, "No matching panes"));
      const results = list("pane-results").children(matches.map((target) => this.paneResult(t, target)));
      if (browseWidth >= 650) {
        const columnHeight = Math.max(filterSectionHeight, Math.floor(availableHeight));
        const matched = v_flex().h_full().flex_1().min_w(0).min_h(0).gap(headingGap)
          .child(heading).child(results);
        return view.when(this.browseHeight != null && availableHeight < filterSectionHeight,
          (el) => el.overflow_y_scrollbar())
          .child(h_flex().w_full().h(columnHeight).flex_none().gap(14)
            .child(matched)
            .child(filters.w(234).h_full().flex_none().pl(12).border_l_1().border_color(t.border)));
      }
      view.child(heading);
      const rowHeight = this.includeBuiltIn ? 112 : 72;
      const maxResultsHeight = this.searchTarget ? 164 : 218;
      // Reserve the results heading, the divider, and their extra gaps.
      remaining -= SECTION_HEADING_HEIGHT + 1 + 3 * sectionGap;
      const resultsHeight = Math.min(matches.length * (rowHeight + LIST_GAP) - LIST_GAP,
        maxResultsHeight, Math.max(LABEL_ROW_HEIGHT, Math.floor(remaining)));
      remaining -= resultsHeight;
      view.child(results.h(resultsHeight).flex_none())
        .child(div().h(1).flex_none().bg(t.border));
    }
    return view.when(this.browseHeight != null && remaining < 0, (el) => el.overflow_y_scrollbar())
      .child(filters);
  }

  pick(t, targets) {
    const view = v_flex().flex_1().min_h(0).gap(10).child(div().font_semibold().child("Choose a pane to edit"));
    if (this.switchTo) {
      return view.child(summary(t, `Discard unsaved changes and switch to ${this.switchTo.description}?`))
        .child(h_flex().gap(8)
          .child(button(t, "keep-editing", "Keep editing", (_event, next) => {
            this.switchTo = null;
            this.mode = "edit";
            next.notify();
          }))
          .child(button(t, "discard-and-switch", "Discard and switch", (_event, next) => {
            const target = this.targets().find(({ pane }) => pane === this.switchTo.pane);
            if (target) this.openEditor(target, next);
            else {
              this.switchTo = null;
              this.error = "The selected pane closed or went offline.";
              next.notify();
            }
          })));
    }

    const body = list("pane-picker").children(targets.map((target) =>
      button(t, `pick-${target.pane}`, target.description, (_event, next) => {
        if (this.target?.pane === target.pane) this.mode = "edit";
        else if (this.hasDraft()) this.switchTo = target;
        else this.openEditor(target, next);
        next.notify();
      })));
    if (!targets.length) body.child(summary(t, "No panes available to edit"));
    return view.child(body).child(h_flex().justify_end().child(button(t, "back", "Back", (_event, next) => {
      if (this.target) this.mode = "edit";
      else this.back();
      next.notify();
    })));
  }

  edit(t, targets) {
    const body = list("edit-list")
      .child(div().font_semibold().child("Current labels"));
    const conflict = this.conflict;
    if (conflict) {
      body.child(v_flex().gap(5).p(7).rounded(6).bg(t.raised)
        .child(div().text_color(t.blocked).child(`Another tool changed '${conflict.key}' to '${conflict.current}'.`))
        .child(h_flex().gap(6)
          .child(button(t, "accept-current", "Keep label",
            (_event, next) => this.resolveConflict(false, next)))
          .child(button(t, "confirm-remove", "Remove label",
            (_event, next) => this.resolveConflict(true, next)))));
    }
    const custom = [...this.currentLabels].filter(([key]) => !builtIn.has(key));
    if (!custom.length) body.child(summary(t, "No custom labels yet"));
    for (const [key, value] of custom.sort(([a], [b]) => a.localeCompare(b))) {
      body.child(h_flex().w_full().gap(8).items_center()
        .child(div().w(145).flex_none().child(key))
        .child(div().flex_1().min_w(0).truncate().tooltip(value).child(value))
        .child(button(t, `remove-${key}`, "Remove",
          conflict ? null : (_event, next) => this.applyLabel(key, undefined, next))));
    }

    body.child(div().pt(4).font_semibold().child("Add a label"))
      .child(h_flex().w_full().gap(8).items_center()
        .child(field(t, this.newKey).disabled(Boolean(conflict)))
        .child(field(t, this.newValue).disabled(Boolean(conflict)))
        .child(button(t, "add", "Add", conflict ? null : (_event, next) => this.addLabel(next), true)));
    const prefix = this.newKey.value().toLowerCase();
    if (prefix && !conflict) {
      const known = new Set([...this.usedKeys, ...terminals().flatMap(({ labels }) => Object.keys(labels ?? {}))]);
      const suggestions = [...known].filter((key) => !builtIn.has(key) && key.toLowerCase().startsWith(prefix))
        .sort().slice(0, 5);
      body.child(h_flex().gap(5).flex_wrap().children(suggestions.map((key) =>
        button(t, `suggest-${key}`, key, (_event, next) => {
          this.newKey.set_value(key);
          this.newValue.focus();
          next.notify();
        }))));
    }

    body.child(button(t, "edit-built-in", `${this.editBuiltIn ? "▾" : "▸"} Built-in Herdr labels`, (_event, next) => {
      this.editBuiltIn = !this.editBuiltIn;
      next.notify();
    }));
    if (this.editBuiltIn) {
      const latest = targets.find(({ pane }) => pane === this.target.pane)?.labels ?? this.currentLabels;
      const managed = [...latest].filter(([key]) => builtIn.has(key));
      if (!managed.length) body.child(summary(t, "This pane has no built-in labels"));
      body.children(managed.sort().map(([key, value]) => summary(t, `${key}=${value}`)));
    }

    const actions = h_flex().gap(8).items_center();
    if (this.confirmBrowse) {
      actions.child(div().flex_1().child(summary(t, "Discard unsaved changes?")))
        .child(button(t, "keep-edits", "Keep editing", (_event, next) => {
          this.confirmBrowse = false;
          next.notify();
        }))
        .child(button(t, "discard-and-browse", "Discard and find panes by label", (_event, next) => {
          this.showLabels();
          next.notify();
        }));
    } else {
      actions.child(button(t, "show-labels", "Find panes by label", (_event, next) => {
        if (this.hasDraft()) {
          this.confirmBrowse = true;
          this.handle.focus();
        } else this.showLabels();
        next.notify();
      }))
        .child(div().flex_1())
        .child(button(t, "cancel-edits", "Cancel", () => this.close()));
    }
    return v_flex().flex_1().min_h(0).gap(10)
      .child(h_flex().gap(8).items_center()
        .child(div().flex_1().font_semibold().child(this.target.description))
        .child(button(t, "choose-pane", "Change pane", (_event, next) => {
          this.confirmBrowse = false;
          this.mode = "pick";
          this.error = "";
          next.notify();
        })))
      .child(body)
      .child(actions);
  }

  render() {
    const t = theme();
    const targets = this.targets();
    const stopDrag = (_event, cx) => cx.stop_propagation();
    const title = this.mode === "browse" ? "Find panes by label" : "Edit labels";
    const heading = h_flex().gap(8).items_center().cursor_move()
      .child(div().flex_1().text_size(17).font_semibold().child(title));
    if (this.mode === "browse" && !this.busy) {
      heading.child(button(t, "edit", "Edit labels", (_event, next) => this.beginEditing(targets, next))
        .on_mouse_down("left", stopDrag));
      heading.child(button(t, "close", "Close", () => this.close()).on_mouse_down("left", stopDrag));
    }
    const root = v_flex().id("pane-labels").track_focus(this.handle)
      .on_key_down((event, cx) => this.key(event, cx))
      .size_full().min_h(0).p(16).gap(10).bg(t.popover).text_color(t.foreground).text_size(13)
      .child(heading);
    const body = v_flex().id("pane-labels-body").flex_1().min_h(0).gap(10)
      .on_mouse_down("left", stopDrag);
    if (this.error) body.child(div().p(8).rounded(6).bg(t.raised).text_color(t.blocked).child(this.error));
    if (this.busy) body.child(summary(t, this.busy));
    else if (this.mode === "pick") body.child(this.pick(t, targets));
    else if (this.mode === "edit") body.child(this.edit(t, targets));
    else body.child(this.browse(t, targets));
    return root.child(body);
  }
}
