import { exec, hc, machines, panes, spaces, terminals } from "herdr";

export const builtIn = new Set([
  "herdr.space", "herdr.tab", "herdr.seen", "herdr.pinned", "herdr.right-click", "where",
]);

export function paneTargets() {
  const ready = new Set(machines().filter((machine) => machine.layout === "ready").map((machine) => machine.name));
  // The app uses bare local addresses and machine-qualified remote addresses.
  const live = new Map(terminals().filter((terminal) => terminal.state === "live")
    .map((terminal) => [terminal.address, terminal]));
  const tabs = new Map();
  for (const space of spaces()) {
    if (!ready.has(space.machine)) continue;
    for (const tab of space.tabs) tabs.set(tab.id, { space, tab });
  }
  return panes().flatMap((pane) => {
    const context = tabs.get(pane.tab);
    const terminal = live.get(pane.terminal);
    if (!context || !terminal) return [];
    const { space, tab } = context;
    const address = terminal.address;
    const name = pane.name || terminal.name;
    const location = [space.machine ?? "This computer", `${space.name} / ${tab.name}`, name]
      .filter(Boolean).join(" · ");
    return [{ pane: pane.pane, address, machine: space.machine, location,
      description: `${location} · ${address}`,
      labels: new Map(Object.entries(terminal.labels ?? {})) }];
  });
}

export function matchingPanes(targets, selected, query = "", includeBuiltIn = false) {
  const search = query.trim().toLowerCase();
  return targets.filter(({ labels }) =>
    [...selected].every(([key, value]) => labels.get(key) === value)
    && (!search || [...labels].some(([key, value]) =>
      (includeBuiltIn || !builtIn.has(key)) && `${key}=${value}`.toLowerCase().includes(search))));
}

export function labelCounts(targets, selected, query) {
  const counts = new Map();
  const search = query.trim().toLowerCase();
  for (const { labels } of targets) {
    for (const [key, value] of labels) {
      const label = `${key}=${value}`;
      if (selected.has(key) || !label.toLowerCase().includes(search)) continue;
      const entry = counts.get(label) ?? { key, value, label, count: 0 };
      entry.count++;
      counts.set(label, entry);
    }
  }
  return [...counts.values()].sort((a, b) => a.label.localeCompare(b.label));
}

function runResult(result) {
  if (result.code === 0) return result.stdout;
  const detail = result.stderr.trim() || result.stdout.trim();
  let message = detail;
  try {
    const { error } = JSON.parse(detail);
    message = error?.message ?? error ?? detail;
  } catch {
    // The command can also return plain text on stderr.
  }
  throw new Error(message || `Command exited with code ${result.code}`);
}

export function requireTarget(target) {
  if (target.machine && machines().find(({ name }) => name === target.machine)?.layout !== "ready") {
    throw new Error(`Could not reach ${target.machine} or load its layout`);
  }
  if (!paneTargets().some(({ pane, address }) => pane === target.pane && address === target.address)) {
    throw new Error(`Pane ${target.address} closed or is unavailable`);
  }
}

export async function readLabels(target) {
  requireTarget(target);
  const terminal = JSON.parse(runResult(await hc(["get", target.address, "--json"])));
  if (terminal.address !== target.address || terminal.state !== "live") {
    throw new Error(`Terminal ${target.address} closed or is unavailable`);
  }
  return new Map(Object.entries(terminal.labels ?? {}));
}

export async function writeLabels(target, changes) {
  requireTarget(target);
  const args = [...changes].map(([key, value]) => `${key}=${value ?? ""}`);
  runResult(await hc(["label", "--json", "--", target.address, ...args]));
}

export async function focusPane(target) {
  await readLabels(target);
  requireTarget(target);
  // The CLI returns the result of the app command. run() only queues it.
  runResult(await exec("herdr-app", ["do", "pane.focus", JSON.stringify({ pane: target.pane })]));
}
