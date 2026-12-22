-- Lua 5.1 has neither a JSON null nor an unambiguous empty array.
local json = { null = {} }
local array_mt = {}

function json.array(items)
  return setmetatable(items or {}, array_mt)
end

function json.is_array(value)
  return getmetatable(value) == array_mt
end

local escapes = { ['"'] = '"', ['\\'] = '\\', ['/'] = '/',
  b = '\b', f = '\f', n = '\n', r = '\r', t = '\t' }

-- Reject overlong sequences, surrogate code points and values above U+10FFFF.
local function validate_utf8(s)
  local i = 1
  while true do
    i = s:find("[\128-\255]", i)
    if not i then return end
    local lead, second = s:byte(i, i + 1)
    if lead < 0xc2 or lead > 0xf4 or not second
        or (lead == 0xe0 and second < 0xa0) or (lead == 0xed and second >= 0xa0)
        or (lead == 0xf0 and second < 0x90) or (lead == 0xf4 and second >= 0x90) then
      error("invalid UTF-8", 0)
    end
    local last = i + (lead < 0xe0 and 1 or lead < 0xf0 and 2 or 3)
    for j = i + 1, last do
      local byte = s:byte(j)
      if not byte or byte < 0x80 or byte >= 0xc0 then error("invalid UTF-8", 0) end
    end
    i = last + 1
  end
end

local function quote(s)
  validate_utf8(s)
  return '"' .. s:gsub('[%z\1-\31"\\]', function(c)
    if c == '"' or c == '\\' then return '\\' .. c end
    return string.format('\\u%04x', c:byte())
  end) .. '"'
end

local function finite(n)
  return n and n > -math.huge and n < math.huge
end

local function encode(value, stack, depth)
  if value == json.null then return "null" end
  local kind = type(value)
  if kind == "string" then return quote(value) end
  if kind == "boolean" then return tostring(value) end
  if kind == "number" and finite(value) then
    return (string.format("%.17g", value):gsub(",", "."))
  end
  if kind ~= "table" then error("invalid JSON value", 0) end
  if depth >= 128 or stack[value] then error("cyclic or deeply nested JSON", 0) end
  stack[value] = true
  local parts, count = {}, 0
  local array = json.is_array(value) or value[1] ~= nil
  for key, item in pairs(value) do
    count = count + 1
    local text = encode(item, stack, depth + 1)
    if array and type(key) == "number" and key >= 1 and key % 1 == 0 then
      parts[key] = text
    elseif not array and type(key) == "string" then
      parts[count] = quote(key) .. ":" .. text
    else
      error("expected JSON string keys or a dense array", 0)
    end
  end
  stack[value] = nil
  if array then
    for i = 1, count do
      if not parts[i] then error("sparse JSON array", 0) end
    end
    return "[" .. table.concat(parts, ",") .. "]"
  end
  table.sort(parts)
  return "{" .. table.concat(parts, ",") .. "}"
end

local function utf8(n)
  if n < 128 then return string.char(n) end
  local last = 128 + n % 64
  n = math.floor(n / 64)
  if n < 32 then return string.char(192 + n, last) end
  local mid = 128 + n % 64
  n = math.floor(n / 64)
  if n < 16 then return string.char(224 + n, mid, last) end
  return string.char(240 + math.floor(n / 64), 128 + n % 64, mid, last)
end

local function decode(text)
  validate_utf8(text)
  local pos = 1
  local function invalid()
    error("invalid JSON at byte " .. pos, 0)
  end

  local function peek()
    pos = text:find("[^ \r\n\t]", pos) or #text + 1
    return text:sub(pos, pos)
  end

  local function hex()
    local digits = text:sub(pos, pos + 3)
    if not digits:match("^%x%x%x%x$") then invalid() end
    pos = pos + 4
    return tonumber(digits, 16)
  end

  local function read_string()
    local parts = {}
    pos = pos + 1
    while true do
      local stop = text:find('[%z\1-\31"\\]', pos)
      if not stop then invalid() end
      parts[#parts + 1] = text:sub(pos, stop - 1)
      pos = stop + 1
      local c = text:sub(stop, stop)
      if c == '"' then return table.concat(parts) end
      if c ~= "\\" then invalid() end
      local code = text:sub(pos, pos)
      pos = pos + 1
      if code == "u" then
        local n = hex()
        if n >= 0xd800 and n <= 0xdbff then
          if text:sub(pos, pos + 1) ~= "\\u" then invalid() end
          pos = pos + 2
          local low = hex()
          if low < 0xdc00 or low > 0xdfff then invalid() end
          n = 0x10000 + (n - 0xd800) * 1024 + low - 0xdc00
        elseif n >= 0xdc00 and n <= 0xdfff then
          invalid()
        end
        parts[#parts + 1] = utf8(n)
      else
        parts[#parts + 1] = escapes[code] or invalid()
      end
    end
  end

  local function read_number()
    local start = pos
    local function take(pattern)
      local _, last = text:find(pattern, pos)
      if last then pos = last + 1 end
      return last
    end
    take("^-")
    if not take("^0") and not take("^[1-9]%d*") then invalid() end
    if take("^%.") and not take("^%d+") then invalid() end
    if take("^[eE][+-]?") and not take("^%d+") then invalid() end
    local n = tonumber(text:sub(start, pos - 1))
    if not finite(n) then invalid() end
    return n
  end

  local function read(depth)
    local c = peek()
    if c == '"' then return read_string() end
    if c == "{" or c == "[" then
      if depth >= 128 then invalid() end
      local array = c == "["
      local out, close = array and json.array() or {}, array and "]" or "}"
      pos = pos + 1
      if peek() ~= close then
        while true do
          local key = #out + 1
          if not array then
            if peek() ~= '"' then invalid() end
            key = read_string()
            if peek() ~= ":" then invalid() end
            pos = pos + 1
          end
          out[key] = read(depth + 1)
          if peek() == close then break end
          if peek() ~= "," then invalid() end
          pos = pos + 1
        end
      end
      pos = pos + 1
      return out
    end
    if text:sub(pos, pos + 3) == "null" then pos = pos + 4 return json.null end
    if text:sub(pos, pos + 3) == "true" then pos = pos + 4 return true end
    if text:sub(pos, pos + 4) == "false" then pos = pos + 5 return false end
    return read_number()
  end

  local value = read(0)
  if peek() ~= "" then invalid() end
  return value
end

local function try(fn, ...)
  local ok, result = pcall(fn, ...)
  if not ok then return nil, result end
  return result
end

function json.encode(value)
  return try(encode, value, {}, 0)
end

function json.decode(text)
  if type(text) ~= "string" then return nil, "expected JSON text" end
  return try(decode, text)
end

return json
