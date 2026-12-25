-- Shared Pandoc Lua filter for Sandwalk HTML-to-GFM normalization.
-- 1. Strips decorative base64 SVG data-URI images while keeping non-empty alt text.
-- 2. Prevents `gfm-raw_html` from collapsing HTML tables into literal `[TABLE]`:
--    - simple tables with `<br>` (`LineBreak`) replace line breaks with spaces so
--      they stay clean GFM pipe tables;
--    - layout / multi-block / nested tables (and spans/multi-head/foot tables on
--      Pandoc < 3.2) are linearized into Markdown blocks without losing content.

local function is_svg_data_uri(src)
  if type(src) ~= "string" then
    return false
  end
  return src:lower():match("^data:image/svg%+xml") ~= nil
end

function Image(image)
  if not is_svg_data_uri(image.src) then
    return image
  end
  local alt = pandoc.utils.stringify(image.caption or {})
  if alt:match("%S") then
    return image.caption
  end
  return {}
end

local function unwrap_simple_blocks(blocks)
  local out = pandoc.List()
  for _, blk in ipairs(blocks) do
    if blk.t == "Div" then
      out:extend(unwrap_simple_blocks(blk.content))
    else
      out:insert(blk)
    end
  end
  return out
end

local function sanitize_cell_inlines(blk)
  return pandoc.walk_block(blk, {
    LineBreak = function()
      return pandoc.Space()
    end,
  })
end

local function has_visible_inlines(inlines)
  if pandoc.utils.stringify(inlines):match("%S") then
    return true
  end
  local found_media = false
  pandoc.walk_inline(pandoc.Span(inlines), {
    Image = function()
      found_media = true
    end,
  })
  return found_media
end

local strict_pipe_tables = PANDOC_VERSION < pandoc.types.Version("3.2")

local function table_needs_linearization(tbl)
  if strict_pipe_tables then
    if tbl.head and #(tbl.head.rows or {}) > 1 then
      return true
    end
    if tbl.foot and #(tbl.foot.rows or {}) > 0 then
      return true
    end
    if #(tbl.bodies or {}) > 1 then
      return true
    end
  end
  local function check_rows(rows)
    for _, row in ipairs(rows or {}) do
      for _, cell in ipairs(row.cells or {}) do
        if strict_pipe_tables and ((cell.row_span or 1) > 1 or (cell.col_span or 1) > 1) then
          return true
        end
        local blocks = unwrap_simple_blocks(cell.contents or {})
        if #blocks > 1 then
          return true
        end
        for _, blk in ipairs(blocks) do
          if blk.t ~= "Plain" and blk.t ~= "Para" then
            return true
          end
        end
      end
    end
    return false
  end
  if tbl.head and check_rows(tbl.head.rows) then
    return true
  end
  for _, body in ipairs(tbl.bodies or {}) do
    if strict_pipe_tables and #(body.head or {}) > 0 then
      return true
    end
    if check_rows(body.head) or check_rows(body.body) then
      return true
    end
  end
  if tbl.foot and check_rows(tbl.foot.rows) then
    return true
  end
  return false
end

local function sanitize_simple_table(tbl)
  local function clean_rows(rows)
    for _, row in ipairs(rows or {}) do
      for _, cell in ipairs(row.cells or {}) do
        local blocks = unwrap_simple_blocks(cell.contents or {})
        local cleaned = pandoc.List()
        for _, blk in ipairs(blocks) do
          cleaned:insert(sanitize_cell_inlines(blk))
        end
        cell.contents = cleaned
      end
    end
  end
  if tbl.head then
    clean_rows(tbl.head.rows)
  end
  for _, body in ipairs(tbl.bodies or {}) do
    clean_rows(body.head)
    clean_rows(body.body)
  end
  if tbl.foot then
    clean_rows(tbl.foot.rows)
  end
  return tbl
end

local function linearize_table(tbl)
  local out = pandoc.List()
  if tbl.caption and tbl.caption.long and #tbl.caption.long > 0 then
    out:extend(tbl.caption.long)
  end
  local function emit_rows(rows)
    for _, row in ipairs(rows or {}) do
      local has_complex_block = false
      local unpacked_cells = {}
      for idx, cell in ipairs(row.cells or {}) do
        local blocks = unwrap_simple_blocks(cell.contents or {})
        unpacked_cells[idx] = blocks
        if #blocks > 1 then
          has_complex_block = true
        else
          for _, blk in ipairs(blocks) do
            if blk.t ~= "Plain" and blk.t ~= "Para" then
              has_complex_block = true
            end
          end
        end
      end
      if has_complex_block then
        for _, blocks in ipairs(unpacked_cells) do
          out:extend(blocks)
        end
      else
        local row_inlines = pandoc.List()
        for _, blocks in ipairs(unpacked_cells) do
          for _, blk in ipairs(blocks) do
            local content = blk.content or {}
            if has_visible_inlines(content) then
              if #row_inlines > 0 then
                row_inlines:insert(pandoc.Space())
                row_inlines:insert(pandoc.Str("·"))
                row_inlines:insert(pandoc.Space())
              end
              row_inlines:extend(content)
            end
          end
        end
        if #row_inlines > 0 then
          out:insert(pandoc.Para(row_inlines))
        end
      end
    end
  end
  if tbl.head then
    emit_rows(tbl.head.rows)
  end
  for _, body in ipairs(tbl.bodies or {}) do
    emit_rows(body.head)
    emit_rows(body.body)
  end
  if tbl.foot then
    emit_rows(tbl.foot.rows)
  end
  return out
end

function Table(tbl)
  if table_needs_linearization(tbl) then
    return linearize_table(tbl)
  end
  return sanitize_simple_table(tbl)
end
