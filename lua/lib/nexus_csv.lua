-- Nexus Array CSV loader + weighted picker

local M = {}

local function split_csv_line(line)
  local out = {}
  local field = ""
  local i = 1
  while i <= #line do
    local ch = line:sub(i, i)
    if ch == "," then
      out[#out + 1] = field
      field = ""
    else
      field = field .. ch
    end
    i = i + 1
  end
  out[#out + 1] = field
  return out
end

local function trim(s)
  return (s or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

function M.load_phrases(path)
  local rows = {}
  local f = io.open(path, "r")
  if not f then return rows end
  local first = true
  for line in f:lines() do
    local s = trim(line)
    if s ~= "" and s:sub(1, 1) ~= "#" then
      if first and s:lower():match("^id%s*,") then
        first = false
      else
        first = false
        local parts = split_csv_line(s)
        local id = trim(parts[1])
        local diagnosis = trim(parts[2])
        local remediation = trim(parts[3])
        local severity = tonumber(trim(parts[4]) or "") or nil
        local weight = tonumber(trim(parts[5]) or "") or 1
        local enabled = tonumber(trim(parts[6]) or "") or 0
        if enabled == 1 and id ~= "" then
          rows[#rows + 1] = {
            id = id,
            diagnosis = diagnosis,
            remediation = remediation,
            severity = severity,
            weight = weight > 0 and weight or 1,
          }
        end
      end
    end
  end
  f:close()
  return rows
end

function M.pick_weighted(rows, last_id)
  if not rows or #rows == 0 then return nil end
  local candidates = {}
  for i = 1, #rows do
    local r = rows[i]
    if last_id == nil or r.id ~= last_id then
      candidates[#candidates + 1] = r
    end
  end
  if #candidates == 0 then
    candidates = rows
  end
  local total = 0
  for i = 1, #candidates do
    total = total + (tonumber(candidates[i].weight) or 1)
  end
  if total <= 0 then
    return candidates[1]
  end
  local pick = math.random() * total
  local acc = 0
  for i = 1, #candidates do
    acc = acc + (tonumber(candidates[i].weight) or 1)
    if pick <= acc then
      return candidates[i]
    end
  end
  return candidates[#candidates]
end

return M
