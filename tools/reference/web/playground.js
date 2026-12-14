/* The playground: an editor, the reference's examples, and a terminal.
 *
 * The page boots unkernel (Linux compiled to WebAssembly) and unpacks
 * play/sdk.tgz at SDK_PATH on the first visit: the real compiler, runtime,
 * std sources, and a warm std module cache. That idle guest is snapshotted
 * in IndexedDB and restored on later visits, avoiding another SDK download
 * and extraction. The terminal is a shell on a pty in the guest. Run copies
 * the editor's text into the guest and executes it in a separate pty, leaving
 * the interactive shell usable for `sig` by hand.
 */
import { hl } from "./highlight.js";
import { Terminal } from "./xterm/xterm.mjs";
import { FitAddon } from "./xterm/addon-fit.mjs";

const SDK_PATH = "/tmp/sigma-sdk"; // matches tools/reference/site.mjs
const SIG_FLAGS = "-t aarch64 -O1 --no-receipt"; // matches tools/reference/site.mjs
const DRAFT_KEY = "sigma-playground-draft";
const INPUT_KEY = "sigma-playground-stdin";
const SNAPSHOT_DB = "sigma-playground-state";
const SHARE_V2 = "sigma-playground-v2:";

async function encodeSharedSource(source) {
  if (typeof CompressionStream === "undefined") throw new Error("This browser cannot compress share links");
  const stream = new Blob([source]).stream().pipeThrough(new CompressionStream("gzip"));
  const bytes = new Uint8Array(await new Response(stream).arrayBuffer());
  let binary = "";
  for (let i = 0; i < bytes.length; i += 0x8000)
    binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(binary).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
}

async function decodeSharedSource(encoded) {
  if (typeof DecompressionStream === "undefined") throw new Error("This browser cannot open compressed share links");
  const binary = atob(encoded.replaceAll("-", "+").replaceAll("_", "/") + "=".repeat((4 - (encoded.length % 4)) % 4));
  const bytes = Uint8Array.from(binary, (c) => c.charCodeAt(0));
  const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream("gzip"));
  return new Response(stream).text();
}

const $ = (id) => document.getElementById(id);
const src = $("play-src");
const stdin = $("play-stdin");
const hlCode = $("play-hl");
const runBtn = $("play-run");
const status = $("play-status");
const shareBtn = $("play-share");

const css = document.createElement("link");
css.rel = "stylesheet";
css.href = "xterm/xterm.css";
document.head.appendChild(css);

/* ---- editor ------------------------------------------------------------- */

function paint() {
  // A trailing newline keeps the overlay's last line as tall as the textarea's.
  hlCode.innerHTML = hl(src.value) + "\n";
}

function setSource(text) {
  src.value = text;
  paint();
  src.scrollTop = 0;
}

src.addEventListener("input", () => {
  paint();
  try {
    localStorage.setItem(DRAFT_KEY, src.value);
  } catch {}
});
stdin.addEventListener("input", () => {
  try {
    localStorage.setItem(INPUT_KEY, stdin.value);
  } catch {}
});
src.addEventListener("scroll", () => {
  hlCode.parentElement.scrollTop = src.scrollTop;
  hlCode.parentElement.scrollLeft = src.scrollLeft;
});
src.addEventListener("keydown", (e) => {
  if ((e.ctrlKey || e.metaKey) && e.key === "Enter") {
    e.preventDefault();
    run();
    return;
  }
  if (e.key === "Tab" && !e.shiftKey) {
    e.preventDefault();
    document.execCommand("insertText", false, "    ");
  }
});

/* ---- examples menu ----------------------------------------------------- */

const pickBtn = $("play-pick-btn");
const pickName = $("play-pick-name");
const menu = $("play-menu");
const filter = $("play-filter");
const list = $("play-list");
let examples = [];
let current = ""; // the loaded example's id, or "" once edited
let shared = false;
let active = -1;

const labelOf = (ex) => ex.section || ex.page;

async function loadExamples() {
  examples = await (await fetch("examples.json")).json();
}

function renderMenu() {
  const q = filter.value.trim().toLowerCase();
  list.innerHTML = "";
  let group = null;
  for (const ex of examples) {
    const hay = `${ex.page} ${labelOf(ex)} ${ex.desc || ""}`.toLowerCase();
    if (q && !q.split(/\s+/).every((w) => hay.includes(w))) continue;
    if (ex.page !== group) {
      group = ex.page;
      const h = document.createElement("li");
      h.className = "menu-group";
      h.textContent = group;
      list.appendChild(h);
    }
    const li = document.createElement("li");
    li.className = "menu-item" + (ex.id === current ? " current" : "");
    li.setAttribute("role", "option");
    li.dataset.id = ex.id;
    li.innerHTML = `<span class="mi-name"></span><span class="mi-desc"></span>`;
    li.firstChild.textContent = labelOf(ex);
    li.lastChild.textContent = ex.desc || "";
    list.appendChild(li);
  }
  if (!list.querySelector(".menu-item")) list.innerHTML = `<li class="menu-empty">No examples match</li>`;
  setActive(0);
}

function items() {
  return [...list.querySelectorAll(".menu-item")];
}

function setActive(i) {
  const all = items();
  all.forEach((el) => el.classList.remove("active"));
  active = Math.max(0, Math.min(i, all.length - 1));
  if (all[active]) {
    all[active].classList.add("active");
    all[active].scrollIntoView({ block: "nearest" });
  }
}

function openMenu() {
  menu.hidden = false;
  pickBtn.setAttribute("aria-expanded", "true");
  filter.value = "";
  renderMenu();
  const cur = items().findIndex((el) => el.dataset.id === current);
  if (cur >= 0) setActive(cur);
  filter.focus();
}

function closeMenu() {
  menu.hidden = true;
  pickBtn.setAttribute("aria-expanded", "false");
}

pickBtn.addEventListener("click", () => (menu.hidden ? openMenu() : closeMenu()));
filter.addEventListener("input", renderMenu);
filter.addEventListener("keydown", (e) => {
  if (e.key === "ArrowDown") (e.preventDefault(), setActive(active + 1));
  else if (e.key === "ArrowUp") (e.preventDefault(), setActive(active - 1));
  else if (e.key === "Enter") {
    e.preventDefault();
    const el = items()[active];
    if (el) choose(el.dataset.id);
  } else if (e.key === "Escape") {
    closeMenu();
    pickBtn.focus();
  }
});
list.addEventListener("click", (e) => {
  const el = e.target.closest(".menu-item");
  if (el) choose(el.dataset.id);
});
document.addEventListener("mousedown", (e) => {
  if (!menu.hidden && !e.target.closest(".play-pick")) closeMenu();
});

function choose(id) {
  closeMenu();
  if (showExample(id)) history.replaceState(null, "", `#${id}`);
  src.focus();
}

function showExample(id) {
  const ex = examples.find((e) => e.id === id);
  if (!ex) return false;
  current = lastExample = id;
  pickName.textContent = labelOf(ex);
  setSource(ex.code);
  return true;
}

src.addEventListener("input", () => {
  if (current || shared) {
    current = "";
    shared = false;
    pickName.textContent = "Your code";
    history.replaceState(null, "", location.pathname + location.search);
  }
});

let lastExample = "";
function resetSource() {
  const id = current || lastExample || (examples[0] && examples[0].id);
  if (id) showExample(id);
}
$("play-reset").addEventListener("click", resetSource);

/* ---- terminal and guest ------------------------------------------------- */

const term = new Terminal({
  fontFamily: getComputedStyle(document.body).getPropertyValue("--mono") || "monospace",
  fontSize: 13,
  cursorBlink: true,
  convertEol: false,
  theme: { background: "#0f1115", foreground: "#d8dee9" },
});
const fit = new FitAddon();
term.loadAddon(fit);
term.open($("play-term"));
fit.fit();
new ResizeObserver(() => fit.fit()).observe($("play-term"));

let shell = null;
let runSession = null;
let mem = null;
let vm = null;
let runs = 0;
let activeRun = null;

function openSnapshotDb() {
  if (typeof indexedDB === "undefined") return Promise.reject(new Error("IndexedDB is unavailable"));
  return new Promise((resolve, reject) => {
    const request = indexedDB.open(SNAPSHOT_DB, 1);
    request.onupgradeneeded = () => request.result.createObjectStore("snapshots", { keyPath: "version" });
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error || new Error("could not open the playground cache"));
    request.onblocked = () => reject(new Error("the playground cache is blocked by another tab"));
  });
}

async function readSnapshot(version) {
  const db = await openSnapshotDb();
  try {
    return await new Promise((resolve, reject) => {
      const tx = db.transaction("snapshots", "readonly");
      const request = tx.objectStore("snapshots").get(version);
      request.onsuccess = async () => {
        const record = request.result;
        if (!record?.bytes) return resolve(null);
        try {
          const bytes = new Uint8Array(record.bytes);
          if (!record.compressed) return resolve(bytes);
          const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream("gzip"));
          resolve(new Uint8Array(await new Response(stream).arrayBuffer()));
        } catch (error) {
          reject(error);
        }
      };
      request.onerror = () => reject(request.error || new Error("could not read the playground cache"));
      tx.onabort = () => reject(tx.error || new Error("the playground cache read was aborted"));
    });
  } finally {
    db.close();
  }
}

async function writeSnapshot(version, bytes) {
  const db = await openSnapshotDb();
  try {
    let stored = bytes;
    let compressed = false;
    if (typeof CompressionStream !== "undefined") {
      try {
        const stream = new Blob([bytes]).stream().pipeThrough(new CompressionStream("gzip"));
        stored = new Uint8Array(await new Response(stream).arrayBuffer());
        compressed = true;
      } catch (error) {
        console.warn("Could not compress the saved Sigma workspace; storing it uncompressed", error);
      }
    }
    await new Promise((resolve, reject) => {
      const tx = db.transaction("snapshots", "readwrite");
      const store = tx.objectStore("snapshots");
      store.clear(); // Keep one version; old kernel snapshots can be sizeable.
      store.put({ version, bytes: stored.slice().buffer, compressed });
      tx.oncomplete = resolve;
      tx.onerror = () => reject(tx.error || new Error("could not save the playground cache"));
      tx.onabort = () => reject(tx.error || new Error("the playground cache write was aborted"));
    });
  } finally {
    db.close();
  }
}

async function clearSnapshot(version) {
  const db = await openSnapshotDb();
  try {
    await new Promise((resolve, reject) => {
      const tx = db.transaction("snapshots", "readwrite");
      tx.objectStore("snapshots").delete(version);
      tx.oncomplete = resolve;
      tx.onerror = () => reject(tx.error || new Error("could not clear the playground cache"));
      tx.onabort = () => reject(tx.error || new Error("the playground cache clear was aborted"));
    });
  } finally {
    db.close();
  }
}

function clearStopTimers(state) {
  for (const timer of state?.stopTimers || []) clearTimeout(timer);
  if (state) state.stopTimers = [];
}

function finishRun(exitCode) {
  const finished = activeRun;
  clearStopTimers(finished);
  activeRun = null;
  runBtn.disabled = false;
  runBtn.textContent = "Run";
  runBtn.title = "Ctrl+Enter";
  status.textContent = finished?.stopping
    ? `Stopped${exitCode == null ? "" : ` (exit ${exitCode})`}`
    : `Finished${exitCode == null ? "" : ` (exit ${exitCode})`}`;
}

function pipeOutput(session) {
  const decoder = new TextDecoder();
  session.output.pipeTo(new WritableStream({
    write(bytes) {
      term.write(typeof bytes === "string" ? bytes : decoder.decode(bytes, { stream: true }));
    },
    close() {
      const tail = decoder.decode();
      if (tail) term.write(tail);
    },
  }));
}

function stopRun() {
  if (!runSession || !activeRun || activeRun.stopping) return;
  const state = activeRun;
  state.stopping = true;
  runBtn.disabled = true;
  runBtn.textContent = "Stopping…";
  runBtn.title = "Sending SIGINT to the running program";
  status.textContent = "Stopping…";
  try {
    // Each Run gets its own PTY. Signal that process directly; never signal
    // the persistent interactive shell that remains available to the user.
    runSession.kill("SIGINT");
  } catch (error) {
    console.warn("PTY SIGINT failed; falling back to Ctrl+C input", error);
    runSession.write("\x03");
  }
  // A program can deliberately ignore SIGINT. Escalate rather than leaving
  // the Stop button stuck forever. Only this run's PTY is affected.
  state.stopTimers = [
    setTimeout(() => {
      if (activeRun === state && runSession) runSession.kill("SIGTERM");
    }, 500),
    setTimeout(() => {
      if (activeRun === state && runSession) runSession.kill("SIGKILL");
    }, 1500),
  ];
}

async function startShell() {
  const session = await vm.spawn("/bin/sh", [], {
    cols: term.cols,
    rows: term.rows,
    cwd: "/tmp/play",
    env: { PATH: `${SDK_PATH}/build:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin`, PS1: "play$ ", HOME: "/tmp/play" },
  });
  shell = session;
  pipeOutput(session);
  session.ended.then(() => {
    if (shell !== session) return;
    shell = null;
    term.write("\r\n\x1b[2m[shell ended: reload the page for a new one]\x1b[0m\r\n");
    if (!activeRun) {
      runBtn.disabled = true;
      runBtn.textContent = "Run";
      status.textContent = "Shell ended";
    }
  });
}

async function boot() {
  status.textContent = "Loading Linux runtime…";
  term.write("\x1b[2mLoading Linux in your browser (unkernel)…\x1b[0m\r\n");
  const uk = await import(new URL("unkernel/web.mjs", document.baseURI).href);

  let version = "";
  try {
    const response = await fetch("play/sdk.version", { cache: "no-cache" });
    if (response.ok) version = (await response.text()).trim();
  } catch (error) {
    console.warn("Could not check the cached toolchain version", error);
  }

  let saved = null;
  if (version) {
    try {
      saved = await readSnapshot(version);
    } catch (error) {
      console.warn("Could not read the cached Sigma workspace", error);
    }
  }

  if (saved) {
    status.textContent = "Restoring the cached compiler…";
    term.write("\x1b[2mRestoring the saved Linux + Sigma toolchain…\x1b[0m\r\n");
    try {
      vm = await uk.createKernel({ restore: uk.decodeSnapshot(saved) });
      term.write("\x1b[2mRestored; no toolchain download or extraction needed.\x1b[0m\r\n");
    } catch (error) {
      console.warn("The saved Sigma workspace could not be restored; rebuilding it", error);
      vm = null;
      try {
        await clearSnapshot(version);
      } catch (clearError) {
        console.warn("Could not remove the stale Sigma workspace", clearError);
      }
    }
  }

  if (!vm) {
    status.textContent = "Booting Linux…";
    term.write("\x1b[2mFirst run: preparing the Sigma toolchain…\x1b[0m\r\n");
    vm = await uk.createKernel();
    const response = await fetch("play/sdk.tgz");
    if (!response.ok) throw new Error(`play/sdk.tgz: ${response.status}`);
    const sdk = new Uint8Array(await response.arrayBuffer());
    status.textContent = "Installing the compiler…";
    term.write("\x1b[2mUnpacking the Sigma toolchain (first run only)…\x1b[0m\r\n");
    const mkdir = await vm.exec("/bin/mkdir", ["-p", SDK_PATH, "/tmp/play"]);
    if (mkdir.exitCode !== 0) throw new Error(mkdir.stderr || "could not prepare the toolchain directory");
    const unpack = await vm.exec("/bin/tar", ["xzf", "-", "-C", SDK_PATH], {
      input: sdk,
      timeout: 120000,
    });
    if (unpack.exitCode !== 0) throw new Error(unpack.stderr || "unpacking the toolchain failed");

    if (version) {
      status.textContent = "Saving the warm start…";
      try {
        const snapshot = await vm.snapshot({ dropCaches: true });
        await writeSnapshot(version, uk.encodeSnapshot(snapshot));
        term.write("\x1b[2mSaved the warm start for the next visit.\x1b[0m\r\n");
      } catch (error) {
        console.warn("Could not persist the Sigma workspace; this visit will still work", error);
        term.write("\x1b[2mWarm-start caching is unavailable in this browser; future visits will boot normally.\x1b[0m\r\n");
      }
    }
  }

  // Mount the editor's scratch files after restoring the VM. The saved
  // snapshot intentionally has no host mounts, so it stays portable.
  mem = new uk.MemoryFs();
  await vm.mount("/mnt/play", mem);
  await startShell();
  term.onData((d) => (runSession || shell)?.write(d));
  term.onResize(({ cols, rows }) => {
    shell?.resize(cols, rows);
    runSession?.resize(cols, rows);
  });
  status.textContent = "Ready · Ctrl+Enter to run";
  runBtn.disabled = false;
}

async function run() {
  if (activeRun) {
    stopRun();
    return;
  }
  if (!shell || !vm || runBtn.disabled) return;
  const n = ++runs;
  const state = { stopping: false, stopTimers: [] };
  activeRun = state;
  runBtn.disabled = true;
  runBtn.textContent = "Starting…";
  runBtn.title = "Starting the compiler";
  status.textContent = "Starting…";
  term.write("\x1b[2J\x1b[H");
  // A fresh name each time: the guest may cache a mounted file's old size for a second.
  mem.writeFile(`/main-${n}.sig`, src.value);
  const input = stdin.value;
  if (input.length) mem.writeFile("/stdin.txt", input);
  try {
    // Run in a dedicated PTY instead of as a child of the interactive shell.
    // unkernel can then signal/close the program without sacrificing the shell.
    // A supplied stdin payload is replayed from a mounted file and then EOFs;
    // an empty field leaves the PTY connected for interactive terminal input.
    const inputRedirect = input.length ? " < /mnt/play/stdin.txt" : "";
    const session = await vm.spawn("/bin/sh", ["-c", `cp /mnt/play/main-${n}.sig main.sig && sig main.sig ${SIG_FLAGS} -o main && exec ./main${inputRedirect}`], {
      cols: term.cols,
      rows: term.rows,
      cwd: "/tmp/play",
      env: { PATH: `${SDK_PATH}/build:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin`, HOME: "/tmp/play" },
    });
    if (activeRun !== state) {
      session.kill("SIGKILL");
      return;
    }
    runSession = session;
    pipeOutput(session);
    session.ended.then((end) => {
      if (runSession === session) runSession = null;
      if (activeRun !== state) return;
      finishRun(end.type === "exit" ? end.code : null);
    }, (error) => {
      if (runSession === session) runSession = null;
      if (activeRun !== state) return;
      console.error("Playground run session failed", error);
      finishRun(null);
    });
    runBtn.disabled = false;
    runBtn.textContent = "Stop";
    runBtn.title = "Stop the program (Ctrl+C)";
    status.textContent = "Running… · Stop or Ctrl+C to interrupt";
    term.focus();
  } catch (error) {
    if (activeRun === state) {
      finishRun(null);
      status.textContent = `Could not start run: ${error.message || error}`;
      term.write(`\r\n\x1b[31m${error.message || error}\x1b[0m\r\n`);
    }
  }
}
runBtn.addEventListener("click", run);

async function share() {
  shareBtn.disabled = true;
  shareBtn.textContent = "Compressing…";
  try {
    const payload = SHARE_V2 + JSON.stringify({ source: src.value, stdin: stdin.value });
    const encoded = await encodeSharedSource(payload);
    const url = new URL(location.href);
    url.hash = `src=${encoded}`;
    history.replaceState(null, "", url);
    shared = true;
    if (await copyText(url.href)) {
      shareBtn.textContent = "Copied";
      status.textContent = "Share link copied to clipboard";
    } else {
      shareBtn.textContent = "Share";
      status.textContent = "Link ready — copy it from the address bar";
    }
  } catch (err) {
    status.textContent = `Could not create share link: ${err.message || err}`;
    shareBtn.textContent = "Share";
  }
  shareBtn.disabled = false;
  setTimeout(() => {
    shareBtn.textContent = "Share";
  }, 1600);
}
shareBtn.addEventListener("click", share);

/* ---- context menu ------------------------------------------------------ */

const ctx = $("play-ctx");
const isMac = /Mac|iPhone|iPad/.test(navigator.platform);
const mod = isMac ? "⌘" : "Ctrl+";

async function copyText(t) {
  try {
    await navigator.clipboard.writeText(t);
    return true;
  } catch {
    // Clipboard API access can be denied after the async compression step or
    // in an embedded browser. Keep Share useful with the synchronous fallback.
    const input = document.createElement("textarea");
    input.value = t;
    input.readOnly = true;
    input.style.position = "fixed";
    input.style.opacity = "0";
    input.style.pointerEvents = "none";
    document.body.appendChild(input);
    input.select();
    let copied = false;
    try {
      copied = document.execCommand("copy");
    } catch {}
    input.remove();
    return copied;
  }
}

function editorItems() {
  const sel = src.value.slice(src.selectionStart, src.selectionEnd);
  return [
    { label: activeRun ? "Stop" : "Run", key: activeRun ? "Ctrl+C" : `${mod}Enter`, act: activeRun ? stopRun : run, off: !shell },
    "-",
    { label: "Cut", key: `${mod}X`, off: !sel, act: () => (copyText(sel), document.execCommand("insertText", false, "")) },
    { label: "Copy", key: `${mod}C`, off: !sel, act: () => copyText(sel) },
    {
      label: "Paste",
      key: `${mod}V`,
      act: async () => {
        src.focus();
        try {
          document.execCommand("insertText", false, await navigator.clipboard.readText());
        } catch {}
      },
    },
    { label: "Select all", key: `${mod}A`, act: () => (src.focus(), src.select()) },
    "-",
    { label: "Copy program", act: () => copyText(src.value) },
    { label: "Copy link to example", off: !current, act: () => copyText(location.href.split("#")[0] + "#" + current) },
    { label: "Download main.sig", act: download },
    { label: "Reset to example", act: resetSource },
  ];
}

function termItems() {
  const sel = term.getSelection();
  return [
    { label: "Copy", off: !sel, act: () => copyText(sel) },
    {
      label: "Paste",
      off: !shell,
      act: async () => {
        try {
          shell.write(await navigator.clipboard.readText());
        } catch {}
      },
    },
    { label: "Select all", act: () => term.selectAll() },
    "-",
    { label: "Run", key: `${mod}Enter`, off: !shell, act: run },
    { label: "Interrupt", key: "Ctrl+C", off: !shell, act: () => (activeRun ? stopRun() : shell.write("\x03")) },
    { label: "Clear", act: () => term.clear() },
  ];
}

function download() {
  const a = document.createElement("a");
  a.href = URL.createObjectURL(new Blob([src.value], { type: "text/plain" }));
  a.download = "main.sig";
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
}

function openCtx(e, entries) {
  e.preventDefault();
  closeMenu();
  ctx.innerHTML = "";
  for (const it of entries) {
    const li = document.createElement("li");
    if (it === "-") {
      li.className = "ctx-sep";
      li.setAttribute("role", "separator");
    } else {
      li.className = "ctx-item" + (it.off ? " off" : "");
      li.setAttribute("role", "menuitem");
      li.innerHTML = `<span></span><kbd></kbd>`;
      li.firstChild.textContent = it.label;
      li.lastChild.textContent = it.key || "";
      if (!it.off)
        li.addEventListener("click", () => {
          closeCtx();
          it.act();
        });
    }
    ctx.appendChild(li);
  }
  ctx.hidden = false;
  const w = ctx.offsetWidth;
  const h = ctx.offsetHeight;
  ctx.style.left = `${Math.min(e.clientX, innerWidth - w - 8)}px`;
  ctx.style.top = `${Math.min(e.clientY, innerHeight - h - 8)}px`;
}

function closeCtx() {
  ctx.hidden = true;
}

src.addEventListener("contextmenu", (e) => openCtx(e, editorItems()));
$("play-term").addEventListener("contextmenu", (e) => openCtx(e, termItems()));
document.addEventListener("mousedown", (e) => {
  if (!ctx.hidden && !e.target.closest(".play-ctx")) closeCtx();
});
document.addEventListener("keydown", (e) => {
  if (e.key === "Escape") closeCtx();
});
addEventListener("blur", closeCtx);
addEventListener("resize", closeCtx);

/* ---- start -------------------------------------------------------------- */

await loadExamples();
const wanted = location.hash.slice(1);
let draft = null;
try {
  draft = localStorage.getItem(DRAFT_KEY);
} catch {}
if (wanted.startsWith("src=")) {
  try {
    const decoded = await decodeSharedSource(wanted.slice(4));
    if (decoded.startsWith(SHARE_V2)) {
      const sharedState = JSON.parse(decoded.slice(SHARE_V2.length));
      if (typeof sharedState.source !== "string" || typeof sharedState.stdin !== "string")
        throw new Error("invalid shared playground state");
      setSource(sharedState.source);
      stdin.value = sharedState.stdin;
      try {
        localStorage.setItem(INPUT_KEY, stdin.value);
      } catch {}
    } else {
      // Links created before stdin was added contain the source text alone.
      setSource(decoded);
    }
    pickName.textContent = "Shared code";
    shared = true;
  } catch (err) {
    status.textContent = `Could not open share link: ${err.message || err}`;
    if (examples[0]) showExample(examples[0].id);
  }
} else {
  try {
    const savedInput = localStorage.getItem(INPUT_KEY);
    if (savedInput !== null) stdin.value = savedInput;
  } catch {}
  if (!(wanted && showExample(wanted))) {
    if (draft) {
      setSource(draft);
      pickName.textContent = "Your code";
    } else {
      const hello = examples.find((ex) => ex.page === "examples/basics" && ex.section === "hello.sig");
      if (hello) showExample(hello.id);
      else if (examples[0]) showExample(examples[0].id);
    }
  }
}

boot().catch((err) => {
  status.textContent = "Could not start";
  term.write(
    `\r\n\x1b[31m${err && err.message ? err.message : err}\x1b[0m\r\n` +
      "The playground needs WebAssembly JSPI: Chrome or Edge 137+, Firefox 153+, Safari 27+.\r\n",
  );
});
