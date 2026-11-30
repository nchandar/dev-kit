// tlachart view for LauncherHandshakeChart: the reader's words, coarse
// enough to read. "ran" is the one variable the promise is about.
const phase = (v) => (Array.isArray(v.phase) ? v.phase[0] : v.phase["1"]);
const where = {
  idle: "spawn idle",
  removed: "launcher removed",
  opened: "window waits",
  wrote: "temp written",
  published: "launcher published",
  clean: "cleaned up",
  dead: "killed (no cleanup)",
};
const launcher = (v) => {
  const l = v.launcher;
  if (l.kind === "file") return l.gen === 0 ? "stale file left" : `launcher run ${l.gen}`;
  if (l.kind === "link") return "launcher symlink";
  return "no launcher";
};
const ran = (v) => (v.ran === "none" ? "not run" : `bootstrap ran ${v.ran}`);

export const state = (v) => `${where[phase(v)] ?? phase(v)} | ${launcher(v)} | ${ran(v)}`;

export const step = (action) =>
  ({
    OpenRemove: "rm launcher (before window new)",
    OpenWindow: "window new: bootstrap waits",
    StartTmp: "mktemp: write launcher to a fresh temp",
    StartPublish: "mv temp -> launcher",
    BootstrapRun: "bootstrap runs regular file, deletes it",
    Cleanup: "cleanup: close window, rm launcher + temps",
  })[action] ?? null;

export const title = "Rex launcher handshake: remove before the window, publish after";
