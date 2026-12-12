-- Put chapters 1--12 in two columns without using LaTeX's global twocolumn
-- mode. Pandoc writes Markdown tables as longtable, which cannot be used
-- inside multicols. For these chapters, emit a compact non-floating tabular
-- instead so that the table remains in the surrounding text flow.

local columns_open = false

local function raw(tex)
  return pandoc.RawBlock('latex', tex)
end

local function ruled_table(table_block)
  local latex = pandoc.write(pandoc.Pandoc({table_block}), 'latex')
  -- Only separate body rows; retain the existing header and outer rules.
  latex = latex:gsub('(\\endlastfoot\n)(.-)(\\end{longtable})',
    function(head, body, tail)
      body = body:gsub('\\\\\n', '\\\\\n\\midrule[0.3pt]\n')
      body = body:gsub('\\midrule%[0%.3pt%]\n(%s*)$', '%1')
      return head .. body .. tail
    end)
  return latex
end

local function compact_table(table_block)
  local latex = ruled_table(table_block)
  latex = latex:gsub('^{\\def\\LTcaptype{none} %% do not increment counter\n', '')
  latex = latex:gsub('\\begin{longtable}%[%]%{', '\\begin{tabular}{')
  latex = latex:gsub('\\endhead\n\\bottomrule\\noalign{}\n\\endlastfoot\n', '')
  latex = latex:gsub('\\end{longtable}\n}', '\\bottomrule\n\\end{tabular}')
  local cells = table_block.head.rows[1] and table_block.head.rows[1].cells
  if cells and #cells == 2
      and pandoc.utils.stringify(cells[1].contents) == '項目'
      and pandoc.utils.stringify(cells[2].contents) == '技能・特技' then
    -- Career skills must wrap within the current column.
    latex = latex:gsub('\\begin{tabular}{@{}ll@{}}',
      '\\begin{tabularx}{\\linewidth}{@{}l>{\\raggedright\\arraybackslash}X@{}}')
    latex = latex:gsub('\\end{tabular}', '\\end{tabularx}')
  end
  return raw('\\begin{center}\\footnotesize\n' .. latex .. '\n\\end{center}')
end

function Pandoc(document)
  local result = {}
  local chapter_number = 0

  for _, block in ipairs(document.blocks) do
    if block.t == 'Header' and block.level == 1 then
      if columns_open then
        table.insert(result, raw('\\end{multicols*}'))
        columns_open = false
      end

      table.insert(result, block)
      if not block.classes:includes('unnumbered') then
        chapter_number = chapter_number + 1
      end
      if not block.classes:includes('unnumbered')
          and chapter_number >= 1 and chapter_number <= 12 then
        table.insert(result, raw('\\begin{multicols*}{2}'))
        columns_open = true
      end
    elseif block.t == 'Table' and columns_open then
      if chapter_number >= 10 then
        -- Tables in the newly columnized chapters must wrap to column width.
        for _, colspec in ipairs(block.colspecs) do
          colspec[2] = 1 / #block.colspecs
        end
      end
      table.insert(result, compact_table(block))
    elseif block.t == 'Table' then
      -- Raw LaTeX tables still need Pandoc's longtable template setup.
      document.meta.tables = true
      table.insert(result, raw(ruled_table(block)))
    elseif block.t == 'Figure' and columns_open then
      -- multicols cannot place ordinary figure floats. Keep the image in
      -- the text flow, just like images without a Markdown caption.
      -- Leave room for the chapter heading and caption on chapter pages.
      block = block:walk({Image = function(image)
        if not image.attributes.width and not image.attributes.height then
          image.attributes.height = '120mm'
        end
        return image
      end})
      table.insert(result, raw('\\begin{center}'))
      for _, content in ipairs(block.content) do
        table.insert(result, content)
      end
      if block.caption and #block.caption.long > 0 then
        table.insert(result, raw('\\par\\small'))
        for _, caption in ipairs(block.caption.long) do
          table.insert(result, caption)
        end
      end
      table.insert(result, raw('\\end{center}'))
    else
      table.insert(result, block)
    end
  end

  if columns_open then
    table.insert(result, raw('\\end{multicols*}'))
  end

  document.blocks = result
  return document
end
