-- tools/documentation/book/filter.lua: pandoc filter for the book PDF.
-- Parts become level-1 headings on a page of their own, chapters and
-- appendices level 2 with a kicker ("Chapter 1"), and everything under them
-- moves down one level. The title block, the HTML cover image and the
-- hand-written table of contents are dropped: template.typ draws the cover
-- and an outline with page numbers.

local function typst(inlines)
  local s = pandoc.write(pandoc.Pandoc({ pandoc.Plain(inlines) }), "typst")
  return (s:gsub("%s+$", ""))
end

local function quote(s)
  return '"' .. s:gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
end

-- split "Chapter 1: Title" at sep into "Chapter 1" and the inlines of
-- "Title" (which may hold code or emphasis)
local function split(h, sep)
  local head = pandoc.utils.stringify(h.content):match("^(.-)" .. sep)
  if not head then return nil end
  local need, acc, rest = #head + #sep, "", {}
  for _, il in ipairs(h.content) do
    if #acc >= need then
      table.insert(rest, il)
    else
      acc = acc .. (il.t == "Space" and " " or pandoc.utils.stringify(il))
    end
  end
  return head, rest
end

-- GFM writes a | inside table code as \|; pandoc keeps the backslash
function Table(t)
  return t:walk({ Code = function(c) c.text = c.text:gsub("\\|", "|"); return c end })
end

function Pandoc(doc)
  local out, body, skip, appendix, first = {}, false, false, false, true
  for _, b in ipairs(doc.blocks) do
    if b.t == "RawBlock" or (b.t == "Para" and #b.content > 0 and b.content[1].t == "RawInline") then
      goto next
    end
    if b.t == "Header" then
      local text = pandoc.utils.stringify(b.content)
      if first and b.level <= 2 and not text:match("^Preface") then
        goto next -- the title and subtitle: on the cover
      end
      first = false
      skip = false
      if b.level == 2 and text == "Table of Contents" then
        skip = true
        goto next
      end
      if b.level == 1 then
        local part, rest = split(b, " — ")
        if text:match("^Part ") and part then
          body = true
          table.insert(out, pandoc.RawBlock("typst",
            "#book-part(" .. quote(part) .. ")[" .. typst(rest) .. "]"))
          goto next
        end
        local kick
        kick, rest = split(b, ": ")
        if kick and (kick:match("^Chapter ") or kick:match("^Appendix ")) then
          if kick:match("^Appendix ") and not appendix then
            appendix = true
            table.insert(out, pandoc.RawBlock("typst", '#book-part("Appendices")[Reference]'))
          end
          table.insert(out, pandoc.RawBlock("typst",
            "#book-chapter(" .. quote(kick) .. ")[" .. typst(rest) .. "]"))
          goto next
        end
      end
      if body then b.level = b.level + 1 end
      if not body and b.level == 2 then
        table.insert(out, pandoc.RawBlock("typst", "#book-chapter(none)[" .. typst(b.content) .. "]"))
        goto next
      end
    end
    if not skip and not (first and b.t == "HorizontalRule") then
      table.insert(out, b)
    end
    ::next::
  end
  doc.blocks = out
  return doc
end
