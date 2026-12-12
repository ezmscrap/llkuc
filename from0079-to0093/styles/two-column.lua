-- Put chapters 1--12 in two columns without using LaTeX's global twocolumn
-- mode. Pandoc writes Markdown tables as longtable, which cannot be used
-- inside multicols. For these chapters, emit a compact non-floating tabular
-- instead so that the table remains in the surrounding text flow.

local columns_open = false
local prepare_table

local function raw(tex)
  return pandoc.RawBlock('latex', tex)
end

local function ruled_table(table_block)
  local setup = prepare_table(table_block)
  local latex = pandoc.write(pandoc.Pandoc({table_block}), 'latex')
  local column = 0
  latex = latex:gsub('p{%([^)]*%) %* \\real{[%d%.]+}}', function()
    column = column + 1
    return 'p{\\csname llkucWidth' .. column .. '\\endcsname}'
  end)
  -- Only separate body rows; retain the existing header and outer rules.
  latex = latex:gsub('(\\endlastfoot\n)(.-)(\\end{longtable})',
    function(head, body, tail)
      body = body:gsub('\\\\\n', '\\\\\n\\midrule[0.3pt]\n')
      body = body:gsub('\\midrule%[0%.3pt%]\n(%s*)$', '%1')
      return head .. body .. tail
    end)
  return '\\begingroup\n' .. setup .. latex .. '\n\\endgroup'
end

local function compact_table(table_block)
  local latex = ruled_table(table_block)
  latex = latex:gsub('{\\def\\LTcaptype{none} %% do not increment counter\n', '')
  latex = latex:gsub('\\begin{longtable}%[%]%{', '\\begin{tabular}{')
  latex = latex:gsub('\\endhead\n\\bottomrule\\noalign{}\n\\endlastfoot\n', '')
  latex = latex:gsub('\\end{longtable}\n}', '\\bottomrule\n\\end{tabular}')
  return raw('\\begin{center}\\footnotesize\n' .. latex .. '\n\\end{center}')
end

local function fit_columns_to_content(table_block)
  local widths = {}
  for index in ipairs(table_block.colspecs) do
    widths[index] = 1
  end

  local function measure_rows(rows)
    for _, row in ipairs(rows) do
      local column = 1
      for _, cell in ipairs(row.cells) do
        local longest = 0
        for line in (pandoc.utils.stringify(cell.contents) .. '\n'):gmatch('(.-)\n') do
          local length = 0
          for _, codepoint in utf8.codes(line) do
            -- Japanese characters take roughly twice the width of Latin text.
            length = length + (codepoint >= 0x2E80 and 2 or 1)
          end
          longest = math.max(longest, length)
        end
        local span = cell.col_span
        for index = column, column + span - 1 do
          widths[index] = math.max(widths[index], longest / span)
        end
        column = column + span
      end
    end
  end

  measure_rows(table_block.head.rows)
  for _, body in ipairs(table_block.bodies) do
    measure_rows(body.head)
    measure_rows(body.body)
  end
  measure_rows(table_block.foot.rows)

  local total = 0
  for _, width in ipairs(widths) do
    total = total + width
  end
  for index, colspec in ipairs(table_block.colspecs) do
    colspec[2] = widths[index] / total
  end
end


-- Measure headers in the actual table font, reserve their unbroken widths,
-- then distribute the remaining space in proportion to the cell contents.
prepare_table = function(table_block)
  fit_columns_to_content(table_block)
  local headers = table_block.head.rows[1]
  if not headers then
    headers = table_block.bodies[1] and table_block.bodies[1].body[1]
  end
  local measure = {'\\setlength{\\llkucMinimum}{0pt}'}
  for index in ipairs(table_block.colspecs) do
    local cell = headers and headers.cells[index]
    local label = cell and pandoc.write(pandoc.Pandoc({
      pandoc.Plain({pandoc.Str(pandoc.utils.stringify(cell.contents))})
    }), 'latex'):gsub('%s+$', '') or ''
    table.insert(measure, '\\settowidth{\\llkucMeasure}{' .. label .. '}')
    table.insert(measure, '\\addtolength{\\llkucMeasure}{1pt}')
    table.insert(measure, '\\expandafter\\edef\\csname llkucMin' .. index
      .. '\\endcsname{\\the\\llkucMeasure}')
    table.insert(measure, '\\addtolength{\\llkucMinimum}{\\llkucMeasure}')
    if cell then
      cell.contents = {pandoc.Plain({pandoc.RawInline('latex', '\\mbox{' .. label .. '}')})}
    end
  end
  local padding = tostring(2 * (#table_block.colspecs - 1))
  local measurement = table.concat(measure, '\n') .. '\n'
  local available = '\\dimexpr\\linewidth-' .. padding .. '\\tabcolsep\\relax'
  local setup = measurement
  for _, adjustment in ipairs({'\\small', '\\footnotesize', '\\setlength{\\tabcolsep}{1.5pt}'}) do
    setup = setup .. '\\ifdim\\llkucMinimum>' .. available .. '\n'
      .. adjustment .. '\n' .. measurement .. '\\fi\n'
  end
  setup = setup .. '\\setlength{\\llkucRemaining}{\\linewidth-'
    .. padding .. '\\tabcolsep-\\llkucMinimum}\n'
  for index, spec in ipairs(table_block.colspecs) do
    setup = setup .. '\\setlength{\\llkucMeasure}{\\llkucRemaining * \\real{'
      .. string.format('%.6f', spec[2]) .. '} + \\csname llkucMin' .. index .. '\\endcsname}\n'
      .. '\\expandafter\\edef\\csname llkucWidth' .. index .. '\\endcsname{\\the\\llkucMeasure}\n'
  end
  return setup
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
