// tools/documentation/book/template.typ: pandoc's typst template for the
// book PDF (build/sigc book). Typography follows the identity study: a
// book serif for text, a monospace for code and for the small uppercase
// labels, one orange accent. book_pdf.sigs picks the faces: the first
// brand face installed, else one typst ships.

#let serif  = "$serif$"
#let mono   = "$mono$"
#let ink    = rgb("#1d1b16")
#let mute   = rgb("#7a7264")
#let line-c = rgb("#d9d2c3")
#let paper2 = rgb("#f6f2e9")
#let acc    = rgb("#ff6a1a")
#let acc-d  = rgb("#c4470a")   // the accent dark enough for small text

#let label-text(body) = text(font: mono, size: 7.5pt, tracking: 0.12em, fill: acc, upper(body))

// pandoc's typst writer presupposes these
#let horizontalrule = block(above: 1.2em, below: 1.2em,
  align(center, line(length: 30%, stroke: 0.5pt + line-c)))
#let endnote(num, contents) = [#stack(dir: ltr, spacing: 3pt, super[#num], contents)]
#show terms: it => it.children.map(c => [
  #strong(c.term)
  #block(inset: (left: 1.5em, top: -0.4em), c.description)
]).join()

// a part: a page of its own, the title in the middle
#let book-part(kicker, title) = {
  pagebreak(weak: true)
  set page(header: none, footer: none)
  v(1fr)
  align(center, {
    text(font: mono, size: 10pt, tracking: 0.2em, fill: acc, upper(kicker))
    v(12pt)
    heading(level: 1, supplement: [#kicker], title)
  })
  v(1.4fr)
  pagebreak()
}

// a chapter, an appendix or a front-matter section: a fresh page
#let book-chapter(kicker, title) = {
  pagebreak(weak: true)
  v(36pt)
  if kicker != none { label-text(kicker); v(6pt) }
  heading(level: 2, supplement: if kicker != none [#kicker] else [], title)
  v(4pt)
  line(length: 100%, stroke: 0.6pt + ink)
  v(10pt)
}

$if(title)$
#set document(title: "$title$")
$else$
#set document(title: "The Sigma Programming Language")
$endif$
#set page(
  paper: "a4",
  margin: (top: 22mm, bottom: 22mm, inside: 20mm, outside: 18mm),
  header: context {
    let p = here().page()
    // no header on a page where a chapter opens
    let opens = query(heading.where(level: 2)).any(h => h.location().page() == p)
    if not opens and p > 2 {
      let prev = query(selector(heading.where(level: 2)).before(here()))
      set text(font: mono, size: 6.8pt, tracking: 0.1em, fill: mute)
      grid(columns: (1fr, auto),
        upper[The Sigma Programming Language],
        if prev.len() > 0 { upper(prev.last().body) })
      v(-4pt)
      line(length: 100%, stroke: 0.4pt + line-c)
    }
  },
  footer: context {
    if here().page() > 1 {
      set text(font: mono, size: 7.5pt, fill: mute)
      align(center, counter(page).display())
    }
  },
)

#set text(font: serif, size: 10.5pt, fill: ink, lang: "en", region: "GB",
  hyphenate: true, number-type: "old-style")
#set par(justify: true, leading: 0.62em, spacing: 0.9em)
#set list(indent: 0.6em)
#set enum(indent: 0.6em)

#show link: set text(fill: acc-d)

// headings: titles in the serif at regular weight, labels in the mono
#show heading: set text(font: serif, weight: "regular", fill: ink, number-type: "lining")
#show heading.where(level: 1): set text(size: 34pt, tracking: -0.02em)
#show heading.where(level: 2): set text(size: 24pt, tracking: -0.01em)
#show heading.where(level: 2): set block(above: 0pt, below: 0pt)
#show heading.where(level: 3): set text(size: 14.5pt)
#show heading.where(level: 3): set block(above: 1.6em, below: 0.8em)
#show heading.where(level: 4): it => block(above: 1.4em, below: 0.7em, sticky: true,
  text(font: mono, size: 8.5pt, weight: "semibold", tracking: 0.1em, upper(it.body)))
#show heading.where(level: 5): it => block(above: 1.2em, below: 0.6em, sticky: true,
  text(weight: "semibold", style: "italic", it.body))
#show heading: set block(sticky: true)

// code
#show raw: set text(font: mono, size: 8.6pt, number-type: "lining")
// the inline background grows outward, so it adds no space to the line
#show raw.where(block: false): it => box(fill: paper2, outset: (x: 1.5pt, y: 2.5pt),
  radius: 2pt, it)
#show raw.where(block: true): it => block(
  width: 100%, fill: paper2, inset: (x: 10pt, y: 8pt), radius: 2pt,
  stroke: (left: 2pt + acc),
  // lines touch at the font's full height, so box-drawing diagrams join up
  { set par(justify: false, leading: 0pt)
    set text(size: 8.2pt, top-edge: "ascender", bottom-edge: "descender")
    it })

// tables: a mono uppercase head row, hairlines between rows
#show figure: set block(breakable: true)
#show figure.where(kind: table): set figure.caption(position: top)
#show figure.where(kind: table): set align(left)
#set table(
  stroke: (x, y) => (
    top: if y == 0 { 0.8pt + ink } else if y == 1 { 0.5pt + ink } else { 0.3pt + line-c },
    bottom: 0.8pt + ink,
  ),
  inset: (x: 5pt, y: 4.5pt),
  align: left,
)
#show table: set text(size: 8.8pt)
#show table: set align(left)
#show table: set par(justify: false)
#show table.cell.where(y: 0): set text(font: mono, size: 7pt, tracking: 0.08em, fill: mute)
#show table.cell.where(y: 0): it => upper(it)

#show quote.where(block: true): it => block(
  inset: (left: 12pt, y: 2pt), stroke: (left: 1.5pt + line-c),
  text(fill: mute, style: "italic", it.body))

// cover: the book's own cover art, full bleed
#page(margin: 0pt, header: none, footer: none,
  image("$cover$", width: 100%, height: 100%, fit: "cover"))

// contents
#page(header: none)[
  #v(36pt)
  #show link: set text(fill: ink)
  #label-text[Contents]
  #v(14pt)
  #show outline.entry.where(level: 1): it => {
    v(10pt)
    text(font: mono, size: 7.5pt, tracking: 0.12em, fill: acc,
      upper(link(it.element.location(), [#it.element.supplement — #it.element.body])))
  }
  #show outline.entry.where(level: 2): it => {
    let k = it.element.supplement
    let n = if k != [] { k.text.split(" ").last() } else { "" }
    link(it.element.location(), grid(columns: (2em, 1fr, auto), column-gutter: 4pt,
      text(font: mono, size: 8pt, fill: mute, n),
      [#it.element.body #box(width: 1fr, repeat[#h(3pt).#h(3pt)])],
      text(number-type: "old-style", it.page())))
  }
  #outline(title: none, depth: 2, indent: 0pt)
]

$body$
