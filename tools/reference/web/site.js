/* The reference site: theme, navigation, search, copy, and Run buttons.
   No dependencies. */
(() => {
  const root = document.documentElement;
  const store = {
    get(k) {
      try {
        return localStorage.getItem(k);
      } catch {
        return null;
      }
    },
    set(k, v) {
      try {
        localStorage.setItem(k, v);
      } catch {}
    },
  };

  /* ---- colour scheme -------------------------------------------------- */
  const themeBtn = document.getElementById("theme-btn");
  themeBtn?.addEventListener("click", () => {
    const next = root.dataset.theme === "dark" ? "light" : "dark";
    root.dataset.theme = next;
    store.set("sigma-theme", next);
  });

  /* ---- small screens -------------------------------------------------- */
  const menu = document.getElementById("menu-btn");
  const setNav = (open) => {
    document.body.classList.toggle("nav-open", open);
    menu?.setAttribute("aria-expanded", String(open));
  };
  menu?.addEventListener("click", () => setNav(!document.body.classList.contains("nav-open")));
  document.querySelectorAll(".side a").forEach((a) => a.addEventListener("click", () => setNav(false)));
  document.body.addEventListener("click", (e) => {
    if (document.body.classList.contains("nav-open") && !e.target.closest(".side, #menu-btn")) setNav(false);
  });

  /* ---- copy buttons --------------------------------------------------- */
  async function copy(text, btn) {
    try {
      await navigator.clipboard.writeText(text);
      const was = btn.textContent;
      btn.textContent = "Copied";
      setTimeout(() => (btn.textContent = was), 1200);
    } catch {
      btn.textContent = "Failed";
    }
  }

  document.querySelectorAll(".example .copy").forEach((btn) => {
    btn.addEventListener("click", () => {
      const code = btn.closest(".example")?.querySelector("pre.code code")?.textContent || "";
      copy(code, btn);
    });
  });

  document.querySelectorAll("article pre.code, article pre.syntax, article pre.output").forEach((pre) => {
    if (pre.closest(".example")) return;
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "copy-float";
    btn.textContent = "Copy";
    btn.addEventListener("click", () => copy(pre.querySelector("code")?.textContent || "", btn));
    pre.append(btn);
  });

  /* ---- table of contents ---------------------------------------------- */
  const links = [...document.querySelectorAll(".toc a")];
  const heads = links
    .map((a) => document.getElementById(decodeURIComponent(a.hash.slice(1))))
    .filter(Boolean);
  if (heads.length) {
    let frame = 0;
    const mark = () => {
      frame = 0;
      const at = window.scrollY + 130;
      let current = heads[0];
      for (const h of heads) if (h.offsetTop <= at) current = h;
      links.forEach((a) => a.classList.toggle("active", a.hash === "#" + current.id));
    };
    window.addEventListener("scroll", () => {
      if (!frame) frame = requestAnimationFrame(mark);
    }, { passive: true });
    mark();
  }

  /* ---- search --------------------------------------------------------- */
  const overlay = document.getElementById("search");
  const input = document.getElementById("search-input");
  const list = document.getElementById("search-list");
  const openBtn = document.getElementById("search-open");
  let entries = null;
  let active = 0;
  let typeTimer = 0;

  async function load() {
    if (!entries) entries = await (await fetch("search.json")).json();
    return entries;
  }

  function close() {
    overlay.hidden = true;
    input.value = "";
    list.innerHTML = "";
    active = 0;
  }

  function show() {
    overlay.hidden = false;
    input.focus();
    input.select();
    search(input.value);
  }

  function render(results) {
    list.innerHTML = "";
    active = 0;
    for (const r of results) {
      const li = document.createElement("li");
      const a = document.createElement("a");
      a.href = r.url;
      a.textContent = r.section;
      const small = document.createElement("small");
      small.textContent = r.title + (r.text ? " — " + r.text.slice(0, 110) : "");
      a.append(small);
      li.append(a);
      li.addEventListener("mousemove", () => setActive([...list.children].indexOf(li)));
      list.append(li);
    }
    if (results[0]) setActive(0);
  }

  function setActive(i) {
    const items = [...list.children];
    items.forEach((el, n) => el.classList.toggle("on", n === i));
    active = i;
    items[i]?.scrollIntoView({ block: "nearest" });
  }

  async function search(q) {
    const all = await load();
    const s = q.trim().toLowerCase();
    if (!s) return render(all.slice(0, 12));
    const words = s.split(/\s+/);
    const hits = all
      .map((e) => {
        const hay = (e.section + " " + e.text + " " + e.title).toLowerCase();
        if (!words.every((w) => hay.includes(w))) return null;
        return { e, at: hay.indexOf(words[0]) };
      })
      .filter(Boolean)
      .sort((a, b) => a.at - b.at || a.e.section.length - b.e.section.length)
      .slice(0, 24)
      .map((x) => x.e);
    render(hits);
  }

  openBtn?.addEventListener("click", show);
  overlay?.addEventListener("click", (e) => {
    if (e.target === overlay) close();
  });
  input?.addEventListener("input", () => {
    clearTimeout(typeTimer);
    typeTimer = setTimeout(() => search(input.value), 40);
  });
  document.addEventListener("keydown", (e) => {
    if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "k") {
      e.preventDefault();
      overlay.hidden ? show() : close();
      return;
    }
    if (e.key === "/" && overlay.hidden && !e.target.closest("input, textarea")) {
      e.preventDefault();
      show();
      return;
    }
    if (overlay.hidden) {
      if (e.key === "Escape") setNav(false);
      return;
    }
    if (e.key === "Escape") close();
    if (e.key === "ArrowDown") {
      e.preventDefault();
      setActive(Math.min(active + 1, list.children.length - 1));
    }
    if (e.key === "ArrowUp") {
      e.preventDefault();
      setActive(Math.max(active - 1, 0));
    }
    if (e.key === "Enter") {
      const a = list.children[active]?.querySelector("a");
      if (a) location.href = a.href;
    }
  });

  /* ---- run ------------------------------------------------------------ */
  /* Each runnable block carries data-bin: an aarch64 binary built with the
     site. The first Run boots unkernel's base shell (Linux in WebAssembly)
     in this page; every Run copies its binary into the guest and execs it. */
  let vm = null;
  let mem = null;
  const loaded = new Set();
  async function guest() {
    if (!vm) {
      vm = (async () => {
        const uk = await import(new URL("unkernel/web.mjs", document.baseURI).href);
        mem = new uk.MemoryFs();
        return uk.createKernel({ mounts: { "/mnt/examples": mem } });
      })();
      vm.catch(() => (vm = null));
    }
    return vm;
  }

  document.addEventListener("click", async (e) => {
    const btn = e.target.closest(".example .run");
    if (!btn) return;
    const box = btn.closest(".example");
    const out = box.querySelector(".result");
    const name = box.dataset.bin;
    out.hidden = false;
    out.className = "result";
    if (!name) {
      out.className = "result bad";
      out.textContent = "This build has no example binaries: node tools/reference/site.mjs --run";
      return;
    }
    btn.disabled = true;
    out.textContent = vm ? "running…" : "booting Linux in your browser…";
    try {
      const [k, bytes] = await Promise.all([
        guest(),
        loaded.has(name)
          ? null
          : fetch(`run/${name}`).then((res) => {
              if (!res.ok) throw new Error(`run/${name}: ${res.status}`);
              return res.arrayBuffer();
            }),
      ]);
      if (bytes) {
        mem.writeFile(`/${name}`, new Uint8Array(bytes));
        loaded.add(name);
      }
      out.textContent = "running…";
      const r = await k.exec("/bin/sh", ["-c", `cp /mnt/examples/${name} /tmp/p && chmod +x /tmp/p && exec /tmp/p`], {
        timeout: 15000,
      });
      out.className = "result " + (r.exitCode === 0 ? "ok" : "bad");
      out.textContent =
        r.stdout + (r.stderr ? (r.stdout ? "\n" : "") + r.stderr : "") + `\n[exit ${r.exitCode}]`;
    } catch (err) {
      out.className = "result bad";
      out.textContent =
        "Run failed: " + (err && err.message ? err.message : err) +
        "\nRun needs a browser with WebAssembly JSPI (Chrome/Edge 137+, Firefox 153+, Safari 27+).";
    } finally {
      btn.disabled = false;
    }
  });
})();
