#!/usr/bin/env node
/*
 * tools/reference/site.mjs — build the language reference as static pages.
 *
 *   node tools/reference/site.mjs
 *
 * Reads docs/reference/ and writes build/reference/site/:
 *   index.html          the home page; its lists are the sidebar and its order
 *   <page>.html         one page per Markdown file. learn/x.md is learn-x.html,
 *                       concepts/x.md is concepts-x.html,
 *                       std/x.md is std-x.html, any other folder's x.md is x.html
 *   api-<module>.html   the declarations of each std module, from `sigc doc`
 *                       (only when build/sigc exists); a `std::x` in a page
 *                       links to its API page
 *   <old page>.html     a redirect for each page that moved (MOVED below)
 *   search.json         headings and text for the client-side search
 *   site.css, site.js   copied from tools/reference/web/
 *   mark.svg            the bracket mark, also used as the favicon
 *
 * The layout follows the C3 documentation site: a top bar, a grouped
 * sidebar, a reading column with a right-hand "On this page" list, and
 * previous/next links. No dependencies and no framework: the Markdown
 * renderer covers the subset the reference uses (headings, paragraphs,
 * lists, tables, quotes, fences). A ```sigma run fence becomes a block with
 * a Run button. A link to a page or heading that does not exist, or a page
 * the home page does not list, fails the build.
 *
 *   node tools/reference/site.mjs --run
 *
 * also compiles each runnable block with `build/sigc -t aarch64` into
 * run/<hash> and copies unkernel's browser build into unkernel/. Run then
 * boots unkernel's base shell in the page and executes the binary there:
 * the published site needs no server. unkernel comes from
 * docs/reference/playground/node_modules (npm ci there first).
 *
 * --run also writes the playground (playground.html): an editor, a list of
 * every runnable example, and a terminal on a shell in the guest. Code typed
 * there is compiled in the browser by the real compiler: play/sdk.tgz holds
 * build/sig, runtime/, the std sources, and a std module cache warmed by
 * compiling every example. The cache keys carry absolute paths, so the
 * toolchain is staged at SDK_PATH, the same path the guest unpacks it to.
 */
import { readFile, writeFile, mkdir, readdir, copyFile } from "node:fs/promises";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { readFileSync, readdirSync, mkdtempSync, rmSync, writeFileSync, existsSync, utimesSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname, relative, resolve } from "node:path";
import { hl } from "./web/highlight.js";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, "..", "..");
const srcDir = join(root, "docs", "reference");
const outDir = join(root, "build", "reference", "site");
const webDir = join(here, "web");
const withRun = process.argv.includes("--run");
const unkernelDir = join(srcDir, "playground", "node_modules", "unkernel", "dist");
const runDir = join(outDir, "run");
const scratch = withRun ? mkdtempSync(join(tmpdir(), "sigma-ref-")) : null;
const SDK_PATH = "/tmp/sigma-sdk"; // also in web/playground.js
const sigFlags = ["-t", "aarch64", "-O1", "--no-receipt"]; // also in web/playground.js
let compiled = 0;
const examples = []; // every runnable block, for the playground
let curPage = "";
let curDir = srcDir; // the folder of the page being rendered: its links start there
const REPO = "https://github.com/VectorJet/sigma-lang/blob/main/";

/* Pages that merged into another one or changed name; their old address
   redirects. */
const MOVED = {
  allocation: "std-alloc",
  collections: "std-collections",
  "comptime-blocks": "comptime",
  concurrency: "std-concurrency",
  "error-recovery": "errors",
  examples: "learn-examples",
  "function-values": "closures",
  io: "std-io",
  strings: "std-strings",
  values: "types",
  visibility: "modules",
};

/* The Markdown files under a folder, relative to it, sorted. */
const mdFiles = (dir) =>
  readdirSync(dir, { recursive: true })
    .map((f) => String(f).replaceAll("\\", "/"))
    .filter((f) => f.endsWith(".md") && !f.endsWith("README.md") && !f.startsWith("playground/"))
    .sort();

/* A file's page name. reference_check.sigs names pages the same way. */
function pageOf(f) {
  const parts = f.slice(0, -3).split("/");
  return ["learn", "concepts", "std"].includes(parts[0]) ? parts.join("-") : parts[parts.length - 1];
}

const pageAt = new Map(mdFiles(srcDir).map((f) => [join(srcDir, f), pageOf(f)]));
const apiPages = new Map(); // std::core::strings -> api-std-core-strings
const pageLinks = []; // { from, page, id }: checked once every page is rendered
const broken = [];

/* The address of a Markdown link: another page, a file of the repository, or
   the link as written. */
function href(link) {
  if (/^[a-z]+:/.test(link)) return link;
  const [path, id] = link.split("#");
  if (!path) {
    pageLinks.push({ from: curPage, page: curPage, id });
    return link;
  }
  const at = resolve(curDir, path);
  const page = pageAt.get(at);
  if (page) {
    pageLinks.push({ from: curPage, page, id });
    return `${page}.html${id ? `#${id}` : ""}`;
  }
  if (at.startsWith(srcDir) || !existsSync(at)) broken.push(`${curPage}: no page or file ${link}`);
  return REPO + relative(root, at) + (id ? `#${id}` : "");
}
/* The guest is aarch64, so play/sdk.tgz needs an aarch64 sig. On another
   host that is build/sig-arm64 (SIG_TARGET=arm64 sh tools/sig/link.sh),
   run here under qemu-aarch64 to compile the examples and warm the cache. */
const armHost = process.arch === "arm64";
const guestSig = join(root, "build", armHost ? "sig" : "sig-arm64");
const runSig = (args, opts) =>
  armHost ? execFileSync(`${SDK_PATH}/build/sig`, args, opts) : execFileSync("qemu-aarch64", [`${SDK_PATH}/build/sig`, ...args], opts);

/* Stage the in-browser toolchain at SDK_PATH. */
function stageSdk() {
  if (!existsSync(guestSig)) throw new Error(`${guestSig} missing: run SIG_TARGET=arm64 sh tools/sig/link.sh`);
  // The guest is aarch64: any other sig fails there as a "script".
  const elf = readFileSync(guestSig);
  if (elf[18] !== 0xb7 || elf[19] !== 0) throw new Error(`${guestSig} is not aarch64`);
  rmSync(SDK_PATH, { recursive: true, force: true });
  execFileSync("mkdir", ["-p", `${SDK_PATH}/build`]);
  execFileSync("cp", [guestSig, `${SDK_PATH}/build/sig`]);
  for (const n of ["sigc", "sigil", "sigld"]) execFileSync("ln", ["-s", "sig", `${SDK_PATH}/build/${n}`]);
  execFileSync("cp", ["-r", join(root, "runtime"), join(root, "SIGMA.toml"), SDK_PATH]);
  execFileSync("sh", ["-c", `find sigma/lib \\( -name '*.sig' -o -name SIGMA.toml \\) | cpio -pdm --quiet '${SDK_PATH}'`], {
    cwd: root,
  });
  // The toolchain's identity in every cache key includes the mtimes of sig
  // and the runtime files, to the nanosecond; tar keeps whole seconds only.
  for (const f of ["build/sig", "runtime/sigma_rt.sigil", "runtime/thread_libc.sigil", "runtime/thread_raw.sigil"])
    utimesSync(join(SDK_PATH, f), 1767225600, 1767225600);
}

/* Compile one runnable block to an aarch64 binary; returns its run/ name. */
/* A block's name: its title="..." if it has one, else the heading above it.
   Name blocks under generic headings ("Example") with a title. */
const GENERIC = /^(examples?|syntax|rules?)$/i;
const titleOf = (info) => (info.match(/title="([^"]*)"/) || [])[1] || "";
function exampleName(title, heading) {
  if (title) return title;
  if (heading && !GENERIC.test(heading.trim())) return heading;
  return "";
}

function exampleId(code) {
  return createHash("sha256").update(code).digest("hex").slice(0, 16);
}

function compileExample(code) {
  const name = exampleId(code);
  const bin = join(runDir, name);
  if (!existsSync(bin)) {
    const sig = join(scratch, `${name}.sig`);
    writeFileSync(sig, code);
    runSig([sig, ...sigFlags, "-o", bin], {
      cwd: scratch,
      stdio: ["ignore", "ignore", "inherit"],
    });
    try {
      execFileSync("llvm-strip", [bin], { stdio: "ignore" }); // smaller download; optional
    } catch {}
    compiled++;
  }
  return name;
}

const esc = (s) =>
  s.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;").replaceAll('"', "&quot;");

const slug = (s) =>
  s
    .toLowerCase()
    .replace(/`([^`]*)`/g, "$1")
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-|-$/g, "");

function inline(s) {
  const kept = [];
  s = s.replace(/<kbd>(.*?)<\/kbd>/g, (_, k) => {
    kept.push(`<kbd>${esc(k)}</kbd>`);
    return `\u0000${kept.length - 1}\u0000`;
  });
  s = esc(s);
  // Code goes aside first: nothing inside it is markup.
  s = s.replace(/`([^`]+)`/g, (_, c) => {
    const api = apiPages.get(c);
    kept.push(api && api !== curPage ? `<a class="api" href="${api}.html"><code>${c}</code></a>` : `<code>${c}</code>`);
    return `\u0000${kept.length - 1}\u0000`;
  });
  s = s.replace(/\*\*([^*]+)\*\*/g, "<strong>$1</strong>");
  s = s.replace(/(^|\s)\*([^*\s](?:[^*]*[^*\s])?)\*(?=$|[\s.,:;)])/g, "$1<em>$2</em>");
  s = s.replace(/\[([^\]]+)\]\(([^)]+)\)/g, (_, text, link) => {
    // A link's own code is not linked again.
    const label = text.replace(/\u0000(\d+)\u0000/g, (_, i) => kept[Number(i)].replace(/<\/?a\b[^>]*>/g, ""));
    return `<a href="${href(link)}">${label}</a>`;
  });
  s = s.replace(/\u0000(\d+)\u0000/g, (_, i) => kept[Number(i)]);
  return s;
}


/* ---- Markdown ----------------------------------------------------------- */

function render(md) {
  const lines = md.replaceAll("\r\n", "\n").split("\n");
  const out = [];
  const search = [];
  const toc = [];
  let title = "";
  let section = "";
  let cur = null;
  let para = [];
  let list = [];
  let listTag = "";
  let quoted = [];

  const flushPara = () => {
    if (para.length) out.push(`<p>${inline(para.join(" "))}</p>`);
    if (cur && para.length) cur.text += " " + para.join(" ");
    para = [];
  };
  const flushList = () => {
    if (list.length) out.push(`<${listTag}>${list.map((x) => `<li>${inline(x)}</li>`).join("")}</${listTag}>`);
    list = [];
    listTag = "";
  };
  const flushQuote = () => {
    if (quoted.length) out.push(`<blockquote><p>${inline(quoted.join(" "))}</p></blockquote>`);
    quoted = [];
  };
  const flush = () => {
    flushPara();
    flushList();
    flushQuote();
  };

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const t = line.trim();

    if (t.startsWith("```")) {
      flush();
      const info = t.slice(3).trim();
      const body = [];
      i++;
      while (i < lines.length && !lines[i].trim().startsWith("```")) body.push(lines[i++]);
      const code = body.join("\n");
      if (info.startsWith("sigma run")) {
        const name = exampleName(titleOf(info), cur ? cur.section : "");
        out.push(renderExample(code, true, titleOf(info)));
        examples.push({ id: exampleId(code), page: curPage, section: name, code });
        if (cur) cur.text += " " + code.slice(0, 400);
      } else if (info.startsWith("sigma compile")) {
        out.push(renderExample(code, false));
      } else if (info.startsWith("sigma")) {
        out.push(`<pre class="code"><code>${hl(code)}</code></pre>`);
      } else if (info.startsWith("text expect=")) {
        const exit = info.slice("text expect=".length).trim();
        out.push(
          `<pre class="output" data-exit="${esc(exit)}"><span class="out-tag">stdout · exit ${esc(
            exit,
          )}</span><code>${esc(code)}</code></pre>`,
        );
      } else {
        out.push(`<pre class="syntax"><code>${esc(code)}</code></pre>`);
      }
      continue;
    }

    if (!t) {
      flush();
      continue;
    }

    // An indented line continues the current list item.
    if (list.length && /^\s{2,}\S/.test(line) && !/^\s*[-*]\s/.test(line)) {
      list[list.length - 1] += " " + t;
      continue;
    }

    const h = t.match(/^(#{1,4})\s+(.*)$/);
    if (h) {
      flush();
      const level = h[1].length;
      section = h[2].replace(/`/g, "");
      const id = slug(section);
      if (level === 1 && !title) title = section;
      out.push(`<h${level} id="${id}">${inline(h[2])}</h${level}>`);
      cur = { page: "", section, text: "", url: `#${id}` };
      search.push(cur);
      if (level === 2 || level === 3) toc.push({ level, text: section, id });
      continue;
    }

    if (t.startsWith("|") && lines[i + 1] && /^\|[\s:|-]+\|$/.test(lines[i + 1].trim())) {
      flush();
      const rows = [];
      while (i < lines.length && lines[i].trim().startsWith("|")) rows.push(lines[i++].trim());
      i--;
      const cells = (r) => r.slice(1, -1).split("|").map((c) => c.trim());
      const head = cells(rows[0]);
      const body = rows.slice(2).map(cells);
      out.push(
        `<div class="table-wrap"><table><thead><tr>${head
          .map((c) => `<th>${inline(c)}</th>`)
          .join("")}</tr></thead><tbody>${body
          .map((r) => `<tr>${r.map((c) => `<td>${inline(c)}</td>`).join("")}</tr>`)
          .join("")}</tbody></table></div>`,
      );
      continue;
    }

    if (t.startsWith("- ")) {
      if (listTag && listTag !== "ul") flushList();
      flushPara();
      flushQuote();
      listTag = "ul";
      list.push(t.slice(2));
      continue;
    }
    const ol = t.match(/^\d+\.\s+(.*)$/);
    if (ol) {
      if (listTag && listTag !== "ol") flushList();
      flushPara();
      flushQuote();
      listTag = "ol";
      list.push(ol[1]);
      continue;
    }

    if (t.startsWith(">")) {
      flushPara();
      flushList();
      quoted.push(t.replace(/^>\s?/, ""));
      continue;
    }

    flushList();
    flushQuote();
    para.push(t);
  }
  flush();
  return { title: title || "Sigma reference", html: out.join("\n"), search, toc };
}

function renderExample(code, runnable, title = "") {
  const label = esc(title) || (runnable ? "program" : "fragment");
  const play = runnable && withRun ? `<a class="open-play" href="playground.html#${exampleId(code)}">Playground</a>` : "";
  const run = runnable
    ? `${play}<button class="run" type="button">Run</button>`
    : "";
  const bin = runnable && withRun ? ` data-bin="${compileExample(code)}"` : "";
  return `<div class="example"${bin}><div class="bar"><span class="label">${label}</span><span class="actions"><button class="copy" type="button">Copy</button>${run}</span></div><pre class="code language-sigma"><code>${hl(
    code,
  )}</code></pre><pre class="result" hidden></pre></div>`;
}

/* ---- Navigation --------------------------------------------------------- */

if (withRun) {
  if (!existsSync(join(unkernelDir, "web.mjs")))
    throw new Error("--run needs unkernel: cd docs/reference/playground && npm ci");
  await mkdir(runDir, { recursive: true });
  stageSdk();
}

/* The API pages: what `sigc doc` writes for the public declarations of std,
   without the modules a program does not import. */
const API_SKIP = /^std\/(platform|syntax|nit|doc|build\/(driver|executor)|test\/driver|fmt\/(driver|source)|text\/idna_tables|comp\/crc_tables)\b/;
const apiDir = join(root, "build", "reference", "api");
const apiFiles = [];
if (existsSync(join(root, "build", "sigc"))) {
  rmSync(apiDir, { recursive: true, force: true });
  execFileSync(join(root, "build", "sigc"), ["doc", "--public", "sigma/lib/std", "-o", apiDir], {
    cwd: root,
    stdio: ["ignore", "ignore", "inherit"],
  });
  for (const f of mdFiles(apiDir)) {
    if (!f.startsWith("std") || API_SKIP.test(f)) continue;
    apiFiles.push(f);
    apiPages.set(f.slice(0, -3).replaceAll("/", "::"), `api-${f.slice(0, -3).replaceAll("/", "-")}`);
  }
} else {
  console.log("reference site: no build/sigc, so no API pages");
}

const pages = [];
for (const [file, page] of pageAt) {
  const md = await readFile(file, "utf8");
  curPage = page;
  curDir = dirname(file);
  const { title, html, search, toc } = render(md);
  pages.push({ page, title, html, search, toc });
}

for (const f of apiFiles) {
  const mod = f.slice(0, -3).replaceAll("/", "::");
  curPage = apiPages.get(mod);
  curDir = apiDir;
  // The anchors are already the headings' own ids, and the concept pages are
  // not part of the site.
  const md = (await readFile(join(apiDir, f), "utf8"))
    .replace(/^<a id="[^"]*"><\/a>\n/gm, "")
    .replace(/^See also: .*? · (`[^`]*`)$/gm, "$1")
    .replace(/\[(`?[^\]]+`?)\]\([^)#]*\.md\)/g, "$1")
    // sigc doc keeps the dash of a name such as `and_`; slug() drops it
    .replace(/\]\(#([^)]*?)-\)/g, "](#$1)");
  const { html, toc } = render(md);
  pages.push({ page: curPage, title: mod, html, toc, api: true, search: [{ section: mod, text: "API", url: "" }] });
}

const byPage = new Map(pages.map((p) => [p.page, p]));
const indexMd = await readFile(join(srcDir, "index.md"), "utf8");
let groups = [];
const seen = new Set();
let group = null;
for (const line of indexMd.split("\n")) {
  const h = line.match(/^##\s+(.+)$/);
  if (h) {
    group = { title: h[1].replace(/`/g, ""), items: [] };
    groups.push(group);
    continue;
  }
  const m = line.match(/^(?:-|\d+\.)\s+\[((?:`[^`]*`|[^\]])+)\]\(([^)]+)\)/);
  if (m && group) {
    const page = pageAt.get(join(srcDir, m[2]));
    if (!page) continue;
    group.items.push({ page, title: m[1].replace(/`/g, "") });
    seen.add(page);
  }
}
for (const p of pages) if (!p.api && !seen.has(p.page) && p.page !== "index") broken.push(`${p.page}: index.md does not list it`);
for (const l of pageLinks)
  if (l.id && !byPage.get(l.page)?.html.includes(` id="${l.id}"`)) broken.push(`${l.from}: no heading #${l.id} on ${l.page}`);
for (const [old, page] of Object.entries(MOVED))
  if (byPage.has(old) || !byPage.has(page)) broken.push(`MOVED: ${old} -> ${page}`);
if (broken.length) {
  console.error(`reference site: ${broken.length} broken links\n  ${broken.join("\n  ")}`);
  process.exit(1);
}
groups = groups.filter((g) => g.items.length);

const order = [
  { page: "index", title: "Overview" },
  ...groups.flatMap((g) => g.items.map((i) => ({ page: i.page, title: i.title }))),
];
const pos = new Map(order.map((p, i) => [p.page, i]));
const groupOf = new Map();
for (const g of groups) for (const i of g.items) groupOf.set(i.page, g.title);

function sidebar(current) {
  return groups
    .map(
      (g) => `<details class="side-group"${
        g.items.some((i) => i.page === current) || (current === "index" && g === groups[0]) ? " open" : ""
      }><summary class="side-head">${esc(g.title)}</summary><ul>${g.items
        .map(
          (i) =>
            `<li><a href="${i.page}.html"${
              i.page === current ? ' class="active" aria-current="page"' : ""
            }>${esc(i.title)}</a></li>`,
        )
        .join("")}</ul></details>`,
    )
    .join("");
}

function pager(page) {
  if (!pos.has(page)) return "";
  const i = pos.get(page);
  const prev = order[i - 1];
  const next = order[i + 1];
  const half = (p, dir) =>
    p
      ? `<a class="${dir}" href="${p.page}.html"><span>${dir === "prev" ? "Previous" : "Next"}</span><strong>${esc(
          p.title,
        )}</strong></a>`
      : "<span></span>";
  if (!prev && !next) return "";
  return `<nav class="pager" aria-label="Pages">${half(prev, "prev")}${half(next, "next")}</nav>`;
}

function tocList(toc) {
  return toc
    .filter((h) => h.level <= 3)
    .map((h) => `<li class="lvl${h.level}"><a href="#${h.id}">${esc(h.text)}</a></li>`)
    .join("");
}

const mark = `<svg class="mark" viewBox="0 0 100 100" aria-hidden="true"><path d="M76 31 V18 H24 L53 50 L24 82 H76 V69" fill="none" stroke="currentColor" stroke-width="11" stroke-linejoin="miter" stroke-miterlimit="6"/></svg>`;

function shell(page, title, html, toc) {
  const isIndex = page === "index";
  const base = isIndex ? "Sigma documentation" : `${title} · Sigma`;
  const group = isIndex ? "Overview" : groupOf.get(page) || (page.startsWith("api-") ? "Standard library API" : "Reference");
  const crumbs = isIndex
    ? `<span class="crumb-here">Documentation</span>`
    : `<a href="index.html">Documentation</a><span class="sep">/</span><span>${esc(group)}</span>`;
  return `<!doctype html>
<html lang="en" data-theme="light">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>${esc(base)}</title>
<meta name="description" content="Sigma documentation: ${esc(group)}.">
<link rel="icon" href="mark.svg" type="image/svg+xml">
<link rel="stylesheet" href="site.css">
<script>try{const t=localStorage.getItem("sigma-theme");if(t==="dark"||t==="light")document.documentElement.dataset.theme=t;else if(matchMedia("(prefers-color-scheme: dark)").matches)document.documentElement.dataset.theme="dark";}catch(e){}</script>
</head>
<body data-page="${page}">
<a class="skip" href="#content">Skip to content</a>
<header class="top">
  <div class="top-inner">
    <button class="menu-btn" id="menu-btn" type="button" aria-label="Open navigation" aria-expanded="false"><span></span><span></span><span></span></button>
    <a class="brand" href="index.html">${mark}<span class="word">sigma</span><span class="tag">docs</span></a>
    <div class="top-tools">
      ${withRun ? `<a class="play-link${page === "playground" ? " active" : ""}" href="playground.html">Playground</a>` : ""}
      <button id="search-open" type="button" class="search-btn" aria-label="Search the documentation">
        <svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="10.5" cy="10.5" r="6.5"/><path d="M15.5 15.5 21 21"/></svg>
        <span>Search</span><kbd>Ctrl K</kbd>
      </button>
      <button id="theme-btn" type="button" class="icon-btn" aria-label="Switch colour scheme">
        <svg class="sun" viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="4.2"/><path d="M12 2v2M12 20v2M2 12h2M20 12h2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M19.1 4.9l-1.4 1.4M6.3 17.7l-1.4 1.4"/></svg>
        <svg class="moon" viewBox="0 0 24 24" aria-hidden="true"><path d="M20 14.5A8.5 8.5 0 0 1 9.5 4a8.5 8.5 0 1 0 10.5 10.5Z"/></svg>
      </button>
    </div>
  </div>
</header>
${page === "playground" ? playBody() : `<div class="shell">
  <aside class="side" id="side" aria-label="Documentation navigation">
    <div class="side-top">Documentation</div>
    ${sidebar(page)}
  </aside>
  <main class="main" id="content">
    <div class="crumbs">${crumbs}</div>
    <article>${html}</article>
    ${pager(page)}
  </main>
  <aside class="toc" aria-label="On this page">
    <div class="toc-head">On this page</div>
    <ul>${tocList(toc)}</ul>
  </aside>
</div>
<footer class="foot">
  <div class="foot-inner">
    <span>${mark}<strong>sigma</strong> documentation</span>
    <span>Every <code>sigma run</code> block is compiled, run, and checked.</span>
  </div>
</footer>`}
<div id="search" hidden>
  <div class="search-box" role="dialog" aria-modal="true" aria-label="Search">
    <div class="search-head">
      <svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="10.5" cy="10.5" r="6.5"/><path d="M15.5 15.5 21 21"/></svg>
      <input id="search-input" placeholder="Search rules, types, and keywords" autocomplete="off" spellcheck="false">
      <kbd>esc</kbd>
    </div>
    <ul id="search-list"></ul>
    <div class="search-foot">Up/Down to move · Enter to open</div>
  </div>
</div>
<script src="site.js"></script>
${page === "playground" ? `<script type="module" src="playground.js"></script>` : ""}
</body></html>`;
}

function playBody() {
  return `<main class="play" id="content">
  <div class="play-bar">
    <div class="play-pick">
      <button id="play-pick-btn" type="button" class="play-btn pick-btn" aria-haspopup="listbox" aria-expanded="false"><span class="pick-label">Example</span><span id="play-pick-name">Your code</span><span class="caret" aria-hidden="true">▾</span></button>
      <div id="play-menu" class="play-menu" hidden>
        <input id="play-filter" placeholder="Filter examples" autocomplete="off" spellcheck="false" aria-label="Filter examples">
        <ul id="play-list" role="listbox" aria-label="Examples"></ul>
      </div>
    </div>
    <span class="play-status" id="play-status" role="status">Starting…</span>
    <button id="play-share" type="button" class="play-btn">Share</button>
    <button id="play-reset" type="button" class="play-btn">Reset</button>
    <button id="play-run" type="button" class="play-btn primary" disabled title="Ctrl+Enter">Run</button>
  </div>
  <div class="play-panes">
    <section class="play-pane" aria-label="Editor">
      <div class="pane-head">main.sig</div>
      <div class="play-editor"><pre class="play-hl" aria-hidden="true"><code id="play-hl"></code></pre><textarea id="play-src" spellcheck="false" autocapitalize="off" autocomplete="off" aria-label="Sigma source"></textarea></div>
    </section>
    <section class="play-pane" aria-label="Terminal">
      <div class="pane-head">terminal <span class="pane-note">Linux in your browser · <code>sig</code> is on PATH · Stop or Ctrl+C interrupts a run</span></div>
      <div class="play-term" id="play-term"></div>
    </section>
  </div>
</main>
<ul id="play-ctx" class="play-ctx" role="menu" hidden></ul>`;
}

await mkdir(outDir, { recursive: true });
await copyFile(join(webDir, "site.css"), join(outDir, "site.css"));
await copyFile(join(webDir, "site.js"), join(outDir, "site.js"));
await copyFile(join(webDir, "mark.svg"), join(outDir, "mark.svg"));

for (const p of pages) {
  const title = p.page === "index" ? "Sigma documentation" : p.title;
  await writeFile(join(outDir, `${p.page}.html`), shell(p.page, title, p.html, p.toc));
}

for (const [old, page] of Object.entries(MOVED)) {
  await writeFile(
    join(outDir, `${old}.html`),
    `<!doctype html><meta charset="utf-8"><title>Moved</title><meta http-equiv="refresh" content="0; url=${page}.html"><link rel="canonical" href="${page}.html"><a href="${page}.html">This page moved.</a>\n`,
  );
}

const index = pages.flatMap((p) =>
  p.search.map((s) => ({
    page: p.page,
    title: p.title,
    section: s.section || p.title,
    text: s.text || "",
    url: `${p.page}.html${s.url || ""}`,
  })),
);
await writeFile(join(outDir, "search.json"), JSON.stringify(index));

/* Single-file programs from examples/ that compile for the guest (aarch64,
   no libc), described by examples/README.md's tables. Compiling them also
   warms the std cache for the modules they use. */
async function repoExamples() {
  const exDir = join(root, "examples");
  const readme = await readFile(join(exDir, "README.md"), "utf8");
  const desc = new Map();
  for (const m of readme.matchAll(/^\|\s*`([^`]+\.sig)`[^|]*\|\s*(.+?)\s*\|\s*$/gm)) desc.set(m[1], m[2]);
  const out = [];
  // Put a no-argument, immediately runnable program first. The playground's
  // initial Run should demonstrate Sigma, not fail because an example needs
  // a file path or command-line arguments.
  for (const dir of (await readdir(exDir, { withFileTypes: true })).filter((d) => d.isDirectory()).map((d) => d.name).sort()) {
    if (dir === "gba" || dir === "c-interop") continue; // GBA ROMs; C needs a C toolchain in the guest
    for (const f of (await readdir(join(exDir, dir))).filter((f) => f.endsWith(".sig")).sort()) {
      const code = await readFile(join(exDir, dir, f), "utf8");
      if (!/^\s*(export\s+)?func\s+main\b/m.test(code)) continue; // imported modules
      writeFileSync(join(scratch, f), code);
      try {
        runSig([join(scratch, f), ...sigFlags, "-o", join(scratch, "out")], {
          cwd: scratch,
          stdio: "ignore",
          timeout: 120000,
        });
      } catch {
        console.log(`reference site: playground skips examples/${dir}/${f} (does not build for the guest)`);
        continue;
      }
      out.push({ id: exampleId(code), page: `examples/${dir}`, section: f, desc: desc.get(f) || "", code });
    }
  }
  const hello = out.findIndex((e) => e.page === "examples/basics" && e.section === "hello.sig");
  if (hello > 0) out.unshift(out.splice(hello, 1)[0]);
  return out;
}

if (withRun) {
  const titles = new Map(pages.map((p) => [p.page, p.title]));
  const list = await repoExamples();
  const ids = new Set(list.map((e) => e.id));
  for (const e of examples) {
    if (ids.has(e.id)) continue;
    ids.add(e.id);
    const page = `${e.page.startsWith("learn-") ? "Learn" : e.page.startsWith("concepts-") ? "In depth" : e.page.startsWith("std-") ? "Library" : "Reference"} · ${titles.get(e.page) || e.page}`;
    if (!e.section) e.section = titles.get(e.page) || e.page;
    const same = list.filter((x) => x.page === page && x.base === e.section).length;
    list.push({ id: e.id, page, base: e.section, section: same ? `${e.section} (${same + 1})` : e.section, code: e.code });
  }
  await writeFile(join(outDir, "examples.json"), JSON.stringify(list));
  await writeFile(join(outDir, "playground.html"), shell("playground", "Playground", "", []));
  await copyFile(join(webDir, "playground.js"), join(outDir, "playground.js"));
  await copyFile(join(webDir, "highlight.js"), join(outDir, "highlight.js"));
  const xt = join(srcDir, "playground", "node_modules", "@xterm");
  await mkdir(join(outDir, "xterm"), { recursive: true });
  await copyFile(join(xt, "xterm", "lib", "xterm.mjs"), join(outDir, "xterm", "xterm.mjs"));
  await copyFile(join(xt, "xterm", "css", "xterm.css"), join(outDir, "xterm", "xterm.css"));
  await copyFile(join(xt, "addon-fit", "lib", "addon-fit.mjs"), join(outDir, "xterm", "addon-fit.mjs"));
  await copyFile(join(xt, "xterm", "LICENSE"), join(outDir, "xterm", "LICENSE"));
  // The std cache is warm now: every example was compiled with the staged sig.
  await mkdir(join(outDir, "play"), { recursive: true });
  execFileSync("tar", ["czf", join(outDir, "play", "sdk.tgz"), "--exclude=lock", "--exclude=lease.*", "-C", SDK_PATH, "."]);
  rmSync(SDK_PATH, { recursive: true, force: true });
}

if (withRun) {
  const ukOut = join(outDir, "unkernel");
  await mkdir(join(ukOut, "_chunks"), { recursive: true });
  for (const f of ["web.mjs", "unkernel.wasm", "_chunks/core.mjs", "_chunks/client.mjs"])
    await copyFile(join(unkernelDir, f), join(ukOut, f));
  for (const f of ["LICENSE", "LICENSE-MIT", "THIRD-PARTY.md"])
    await copyFile(join(unkernelDir, "..", f), join(ukOut, f));
  // Invalidate a saved browser VM whenever either the Sigma SDK or unkernel
  // changes. The browser can then restore the already-unpacked toolchain.
  const sdkVersion = createHash("sha256");
  sdkVersion.update(await readFile(join(outDir, "play", "sdk.tgz")));
  sdkVersion.update(await readFile(join(webDir, "playground.js")));
  for (const f of ["web.mjs", "unkernel.wasm", "_chunks/core.mjs", "_chunks/client.mjs"])
    sdkVersion.update(await readFile(join(ukOut, f)));
  await writeFile(join(outDir, "play", "sdk.version"), `${sdkVersion.digest("hex")}\n`);
  rmSync(scratch, { recursive: true, force: true });
  console.log(`reference site: ${compiled} examples compiled for aarch64`);
}

console.log(`reference site: ${pages.length - apiFiles.length} pages and ${apiFiles.length} API pages in build/reference/site/`);
