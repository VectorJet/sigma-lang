#!/usr/bin/env node
/*
 * docs/reference/playground/server.mjs — build the reference site with its
 * example binaries and serve it locally.
 *
 *   cd docs/reference/playground && npm ci
 *   node docs/reference/playground/server.mjs
 *   open http://127.0.0.1:8787/
 *
 * The site is static: Run boots unkernel in the browser and executes the
 * example's prebuilt aarch64 binary there. This server only serves files,
 * the same way GitHub Pages does.
 */
import { createServer } from "node:http";
import { readFile, stat } from "node:fs/promises";
import { execFileSync } from "node:child_process";
import { join, normalize, extname, dirname, sep } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, "..", "..", "..");
const siteDir = join(root, "build", "reference", "site");
const port = Number(process.env.PORT || 8787);

execFileSync(process.execPath, [join(root, "tools", "reference", "site.mjs"), "--run"], {
  cwd: root,
  stdio: "inherit",
});

const types = {
  ".html": "text/html; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".svg": "image/svg+xml",
  ".wasm": "application/wasm",
};

createServer(async (req, res) => {
  if (req.method !== "GET" && req.method !== "HEAD") return void res.writeHead(405).end();
  const rel = decodeURIComponent((req.url || "/").split("?")[0]);
  const path = normalize(join(siteDir, rel === "/" ? "index.html" : rel));
  const info = path.startsWith(siteDir + sep) ? await stat(path).catch(() => null) : null;
  if (!info || !info.isFile()) return void res.writeHead(404).end("not found");
  res.writeHead(200, { "content-type": types[extname(path)] || "application/octet-stream" });
  res.end(req.method === "HEAD" ? undefined : await readFile(path));
}).listen(port, "127.0.0.1", () => console.log(`reference site: http://127.0.0.1:${port}/`));
