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

const $ = (id) => document.getElementById(id);
const src = $("play-src");
const hlCode = $("play-hl");
const runBtn = $("play-run");
const status = $("play-status");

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
  if (current) {
    current = "";
    pickName.textContent = "Your code";
    history.replaceState(null, "", location.pathname);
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
  shell.output.pipeTo(new WritableStream({ write: (b) => term.write(b) }));
  term.onData((d) => shell.write(d));
  term.onResize(({ cols, rows }) => shell.resize(cols, rows));
  shell.ended.then(() => {
    term.write("\r\n\x1b[2m[shell ended: reload the page for a new one]\x1b[0m\r\n");
    shell = null;
    runBtn.disabled = true;
    status.textContent = "Shell ended";
  });
  status.textContent = "Ready";
  runBtn.disabled = false;
}

function run() {
  if (!shell || runBtn.disabled) return;
  const n = ++runs;
  // A fresh name each time: the guest may cache a mounted file's old size for a second.
  mem.writeFile(`/main-${n}.sig`, src.value);
  shell.write(
    `clear; cp /mnt/play/main-${n}.sig main.sig && sig main.sig ${SIG_FLAGS} -o main && ./main; echo "[exit $?]"\n`,
  );
  term.focus();
}
runBtn.addEventListener("click", run);

/* ---- context menu ------------------------------------------------------ */

const ctx = $("play-ctx");
const isMac = /Mac|iPhone|iPad/.test(navigator.platform);
const mod = isMac ? "⌘" : "Ctrl+";

async function copyText(t) {
  try {
    await navigator.clipboard.writeText(t);
  } catch {}
}

function editorItems() {
  const sel = src.value.slice(src.selectionStart, src.selectionEnd);
  return [
    { label: "Run", key: `${mod}Enter`, act: run, off: !shell },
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
    { label: "Interrupt", key: "Ctrl+C", off: !shell, act: () => shell.write("\x03") },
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
if (!(wanted && showExample(wanted))) {
  if (draft) setSource(draft);
  else if (examples[0]) showExample(examples[0].id);
}

boot().catch((err) => {
  status.textContent = "Could not start";
  term.write(
    `\r\n\x1b[31m${err && err.message ? err.message : err}\x1b[0m\r\n` +
      "The playground needs WebAssembly JSPI: Chrome or Edge 137+, Firefox 153+, Safari 27+.\r\n",
  );
});
