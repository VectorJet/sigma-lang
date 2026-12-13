/* Sigma syntax colour, shared by the site build (tools/reference/site.mjs)
   and the playground editor (playground.js). */

const esc = (s) =>
  s.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;").replaceAll('"', "&quot;");

const KW = new Set(
  (
    "func op store type const expr mut use foreign internc errset if elif else guard limit over " +
    "match break continue return halt set defer errdefer as from to until reverse step value borrow " +
    "move addr deref take swap true false null void infty and or nor xor not export public private " +
    "pure readonly effect unsafe noescape inout own isolated interface constraint pred predicate " +
    "syntax derive timeline mode defaults"
  ).split(" "),
);

const TY = new Set(
  (
    "i8 i16 i32 i64 i128 u8 u16 u32 u64 u128 f32 f64 complex bool byte bit char str cstr num word " +
    "logical array slice rawslice ptr rawptr voidptr own simd mask vector matrix tensor any " +
    "func closure int float Result Ok Err"
  ).split(" "),
);

export function hl(src) {
  const re =
    /(\/\/[^\n]*|\/\*[\s\S]*?\*\/)|("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|b'(?:\\.|[^'\\])*')|(@[A-Za-z_]+|#[A-Za-z_]+)|(\b\d+(?:\.\d+)?(?:e[+-]?\d+)?\b)|([A-Za-z_][A-Za-z0-9_]*)|([\[\]{}();,:.|])/g;
  let out = "";
  let last = 0;
  let m;
  while ((m = re.exec(src))) {
    out += esc(src.slice(last, m.index));
    last = re.lastIndex;
    const t = m[0];
    if (m[1]) out += `<span class="t-c">${esc(t)}</span>`;
    else if (m[2]) out += `<span class="t-s">${esc(t)}</span>`;
    else if (m[3]) out += `<span class="t-a">${esc(t)}</span>`;
    else if (m[4]) out += `<span class="t-n">${esc(t)}</span>`;
    else if (m[5]) {
      if (KW.has(t)) out += `<span class="t-k">${t}</span>`;
      else if (TY.has(t)) out += `<span class="t-t">${t}</span>`;
      else out += `<span class="t-f">${t}</span>`;
    } else out += `<span class="t-p">${esc(t)}</span>`;
  }
  return out + esc(src.slice(last));
}
