-- Chapters 1--12 use native two-column output with breakable supertabular
-- tables. Chapter 13 uses one column and longtable. Both repeat headers and
-- share the same content-aware column widths.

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

local function column_table(table_block)
  local latex = ruled_table(table_block)
  latex = latex:gsub('{\\def\\LTcaptype{none} %% do not increment counter\n', '')
  local converted
  latex, converted = latex:gsub(
    '\\begin{longtable}%[%]%{(.-)\\toprule\\noalign{}\n(.-)'
      .. '\\endhead\n\\bottomrule\\noalign{}\n\\endlastfoot\n',
    function(specification, header)
      return '\\tablehead{\\toprule\n' .. header .. '}\n'
        .. '\\tabletail{\\bottomrule}\n'
        .. '\\begin{supertabular}{' .. specification
    end)
  assert(converted == 1, 'Unexpected Pandoc table format')
  latex = latex:gsub('\\end{longtable}\n}', '\\end{supertabular}')
  -- Account for separator rules as well as cell heights when splitting.
  latex = latex:gsub('\\midrule%[0%.3pt%]\n',
    '\\midrule[0.3pt]\n\\shrinkheight{\\dimexpr\\aboverulesep+\\belowrulesep+0.3pt\\relax}\n')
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
      if not block.classes:includes('unnumbered') then
        chapter_number = chapter_number + 1
      end
      local two_columns = not block.classes:includes('unnumbered')
        and chapter_number >= 1 and chapter_number <= 12
      if two_columns ~= columns_open then
        table.insert(result, raw(two_columns and '\\twocolumn' or '\\onecolumn'))
        columns_open = two_columns
      end
      table.insert(result, block)
    elseif block.t == 'Table' and columns_open then
      table.insert(result, column_table(block))
    elseif block.t == 'Table' then
      -- Raw LaTeX tables still need Pandoc's longtable template setup.
      document.meta.tables = true
      table.insert(result, raw(ruled_table(block)))
    elseif block.t == 'Figure' and columns_open then
      -- Keep illustrations in the text flow within their column.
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

  document.blocks = result
  return document
end
