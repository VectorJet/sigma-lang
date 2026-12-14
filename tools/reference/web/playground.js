/* The playground: an editor, the reference's examples, and a terminal.
 *
 * The page boots unkernel (Linux compiled to WebAssembly) and unpacks
 * play/sdk.tgz at SDK_PATH in the guest: the real compiler, the runtime,
 * the std sources, and a warm std module cache. The terminal is a shell on
 * a pty in the guest. Run copies the editor's text into the guest and types
 * the compile-and-run command into that shell, so everything happens in the
 * open, and the shell stays usable for `sig` by hand.
 */
import { hl } from "./highlight.js";
import { Terminal } from "./xterm/xterm.mjs";
import { FitAddon } from "./xterm/addon-fit.mjs";

const SDK_PATH = "/tmp/sigma-sdk"; // matches tools/reference/site.mjs
const SIG_FLAGS = "-t aarch64 -O1 --no-receipt"; // matches tools/reference/site.mjs
const DRAFT_KEY = "sigma-playground-draft";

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
let mem = null;
let runs = 0;
let activeRun = null;
const outputDecoder = new TextDecoder();

function finishRun(exitCode) {
  const finished = activeRun;
  activeRun = null;
  runBtn.disabled = false;
  runBtn.textContent = "Run";
  runBtn.title = "Ctrl+Enter";
  status.textContent = finished?.stopping
    ? `Stopped${exitCode == null ? "" : ` (exit ${exitCode})`}`
    : `Finished${exitCode == null ? "" : ` (exit ${exitCode})`}`;
}

function receiveShellOutput(bytes) {
  const chunk = typeof bytes === "string" ? bytes : outputDecoder.decode(bytes, { stream: true });
  const state = activeRun;
  if (!state) {
    term.write(chunk);
    return;
  }

  if (state.markerSeen) {
    const after = state.pending + chunk;
    const result = after.match(/^:(\d+)\r?\n/);
    if (!result) {
      state.pending = after;
      return;
    }
    term.write(after.slice(result[0].length));
    finishRun(Number(result[1]));
    return;
  }

  const combined = state.pending + chunk;
  const markerAt = combined.indexOf(state.marker);
  if (markerAt >= 0) {
    term.write(combined.slice(0, markerAt));
    const after = combined.slice(markerAt + state.marker.length);
    const result = after.match(/^:(\d+)\r?\n/);
    if (result) {
      term.write(after.slice(result[0].length));
      finishRun(Number(result[1]));
    } else {
      // The PTY may split the marker, colon, exit code and newline over
      // separate chunks. Hold the suffix until the complete status arrives.
      state.markerSeen = true;
      state.pending = after;
    }
    return;
  }

  // Keep only a suffix that could be the start of the completion marker, so
  // ordinary program output remains live even when the program never exits.
  let hold = Math.min(combined.length, state.marker.length - 1);
  while (hold > 0 && !state.marker.startsWith(combined.slice(-hold))) hold--;
  const visible = combined.length - hold;
  if (visible) term.write(combined.slice(0, visible));
  state.pending = combined.slice(visible);
}

function stopRun() {
  if (!shell || !activeRun || activeRun.stopping) return;
  activeRun.stopping = true;
  runBtn.disabled = true;
  runBtn.textContent = "Stopping…";
  runBtn.title = "Interrupting the running program";
  status.textContent = "Stopping…";
  shell.write("\x03");
}

async function boot() {
  status.textContent = "Booting Linux…";
  term.write("\x1b[2mBooting Linux in your browser (unkernel)…\x1b[0m\r\n");
  const uk = await import(new URL("unkernel/web.mjs", document.baseURI).href);
  mem = new uk.MemoryFs();
  const [vm, sdk] = await Promise.all([
    uk.createKernel({ mounts: { "/mnt/play": mem } }),
    fetch("play/sdk.tgz").then((r) => {
      if (!r.ok) throw new Error(`play/sdk.tgz: ${r.status}`);
      return r.arrayBuffer();
    }),
  ]);
  status.textContent = "Unpacking the compiler…";
  term.write("\x1b[2mUnpacking the Sigma toolchain…\x1b[0m\r\n");
  mem.writeFile("/sdk.tgz", new Uint8Array(sdk));
  const r = await vm.exec(
    "/bin/sh",
    ["-c", `mkdir -p ${SDK_PATH} /tmp/play && tar xzf /mnt/play/sdk.tgz -C ${SDK_PATH}`],
    { timeout: 120000 },
  );
  if (r.exitCode !== 0) throw new Error(r.stderr || "unpacking the toolchain failed");

  shell = await vm.spawn("/bin/sh", [], {
    cols: term.cols,
    rows: term.rows,
    cwd: "/tmp/play",
    env: { PATH: `${SDK_PATH}/build:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin`, PS1: "play$ ", HOME: "/tmp/play" },
  });
  shell.output.pipeTo(new WritableStream({ write: receiveShellOutput }));
  term.onData((d) => shell.write(d));
  term.onResize(({ cols, rows }) => shell.resize(cols, rows));
  shell.ended.then(() => {
    term.write("\r\n\x1b[2m[shell ended: reload the page for a new one]\x1b[0m\r\n");
    shell = null;
    activeRun = null;
    runBtn.disabled = true;
    runBtn.textContent = "Run";
    status.textContent = "Shell ended";
  });
  status.textContent = "Ready · Ctrl+Enter to run";
  runBtn.disabled = false;
}

function run() {
  if (activeRun) {
    stopRun();
    return;
  }
  if (!shell || runBtn.disabled) return;
  const n = ++runs;
  const marker = `__SIGMA_PLAYGROUND_DONE_${n}__`;
  activeRun = { marker, pending: "", stopping: false };
  runBtn.disabled = false;
  runBtn.textContent = "Stop";
  runBtn.title = "Stop the program (Ctrl+C)";
  status.textContent = "Running… · Stop or Ctrl+C to interrupt";
  // A fresh name each time: the guest may cache a mounted file's old size for a second.
  mem.writeFile(`/main-${n}.sig`, src.value);
  shell.write(
    `clear; rm -f main; cp /mnt/play/main-${n}.sig main.sig && sig main.sig ${SIG_FLAGS} -o main && ./main; code=$?; printf '\\r\\n\\137\\137SIGMA_PLAYGROUND_DONE_%s__:%s\\r\\n' '${n}' "$code"\n`,
  );
  term.focus();
}
runBtn.addEventListener("click", run);

async function share() {
  shareBtn.disabled = true;
  shareBtn.textContent = "Compressing…";
  try {
    const encoded = await encodeSharedSource(src.value);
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
    setSource(await decodeSharedSource(wanted.slice(4)));
    pickName.textContent = "Shared code";
    shared = true;
  } catch (err) {
    status.textContent = `Could not open share link: ${err.message || err}`;
    if (examples[0]) showExample(examples[0].id);
  }
} else if (!(wanted && showExample(wanted))) {
  if (draft) {
    setSource(draft);
    pickName.textContent = "Your code";
  } else {
    const hello = examples.find((ex) => ex.page === "examples/basics" && ex.section === "hello.sig");
    if (hello) showExample(hello.id);
    else if (examples[0]) showExample(examples[0].id);
  }
}

boot().catch((err) => {
  status.textContent = "Could not start";
  term.write(
    `\r\n\x1b[31m${err && err.message ? err.message : err}\x1b[0m\r\n` +
      "The playground needs WebAssembly JSPI: Chrome or Edge 137+, Firefox 153+, Safari 27+.\r\n",
  );
});
