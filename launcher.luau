--!nonstrict

local function trim(value)
    return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function shellQuote(value)
    return "'" .. value:gsub("'", "'\\''") .. "'"
end

local function mruPath()
    return noctalia.pluginDir() .. "/cache/mru.txt"
end

-- Last-use ledger: one "used <seq>|<url>" line per opened site, where <seq>
-- is a monotonically increasing counter (higher = more recently used).
local function loadUsage()
    local usage = {}
    local ok, content = pcall(noctalia.readFile, mruPath())
    if not ok or type(content) ~= "string" then
        return usage
    end
    for line in content:gmatch("[^\r\n]+") do
        local n, url = line:match("^used%s+(%d+)|(.+)$")
        if n ~= nil and url ~= nil then
            usage[url] = tonumber(n)
        end
    end
    return usage
end

local function recordUse(url)
    local usage = loadUsage()
    local max = 0
    for _, n in pairs(usage) do
        if n > max then max = n end
    end
    usage[url] = max + 1

    local lines = {}
    for u, n in pairs(usage) do
        table.insert(lines, "used " .. n .. "|" .. u)
    end
    table.sort(lines)

    local path = mruPath()
    noctalia.mkdirAll(noctalia.pluginDir() .. "/cache")
    local content = table.concat(lines, "\n") .. "\n"
    local written = false
    if type(noctalia.writeFile) == "function" then
        written = pcall(noctalia.writeFile, path, content)
    end
    if not written then
        noctalia.runAsync("cat > " .. shellQuote(path) .. " <<'NOCT_MRU_EOF'\n" .. content .. "NOCT_MRU_EOF\n")
    end
end

-- Keep the authority separate from the path: never send credentials, ports,
-- search parameters or a URL supplied at the prompt to a favicon service.
local function address(text)
    if text:find("[%s%c\\]") then
        return nil
    end
    local scheme, rest = text:match("^([%a]+)://(.+)$")
    if scheme then
        scheme = scheme:lower()
        if scheme ~= "http" and scheme ~= "https" then
            return nil
        end
    end
    local authority, path = (rest or text):match("^([^/?#]+)(.*)$")
    if not authority or authority:find("@", 1, true) then
        return nil
    end

    local host, port = authority:match("^(.+)(:%d+)$")
    if port then
        local number = tonumber(port:sub(2))
        if number < 1 or number > 65535 then return nil end
    end
    host = (host or authority):lower()
    if host:match("^%[[%x:]+%]$") then
        local ip = host:sub(2, -2)
        local _, compressed = ip:gsub("::", "")
        if compressed > 1 or ip:find(":::") or ip:match("^:[^:]") or ip:match("[^:]:$") then return nil end
        local groups = 0
        for group in ip:gmatch("[^:]+") do
            if #group > 4 then return nil end
            groups += 1
        end
        if compressed == 0 and groups ~= 8 or compressed == 1 and groups >= 8 then return nil end
    else
        if #host > 253 or host:find("^%.") or host:find("%.$") or host:find("..", 1, true) then
            return nil
        end
        for label in host:gmatch("[^.]+") do
            if #label > 63 or not label:match("^[%w%-]+$") or label:find("^%-") or label:find("%-$") then
                return nil
            end
        end
        if host:match("^[%d.]+$") then
            if not host:match("^%d+%.%d+%.%d+%.%d+$") then return nil end
            for octet in host:gmatch("%d+") do
                if tonumber(octet) > 255 or octet:match("^0%d") then return nil end
            end
        elseif not scheme and not (host:match("%.%a%a+$") or host:match("%.xn%-%-[%w%-]+$")) then
            return nil
        end
    end

    local display = host .. (port or "") .. (path == "/" and "" or path)
    return {
        host = host,
        display = display,
        url = scheme and text or "https://" .. text,
        key = (scheme or "https") .. "://" .. display,
    }
end

-- The favicon service returns 16px artwork or the parent company's logo
-- for these defaults. Only use fixed publisher URLs, never a typed address.
local publisherIcons = {
    ["github.com"] = "https://github.githubassets.com/images/modules/logos_page/GitHub-Mark.png",
    ["codeberg.org"] = "https://codeberg.org/assets/img/logo.png",
    ["mail.google.com"] = "https://www.gstatic.com/images/branding/product/2x/gmail_2020q4_96dp.png",
}

local pending = {}
local current
local imageTool

local function fetchIcon(host, directory, path)
    if not noctalia.mkdirAll(directory) then return end
    pending[host] = true
    local function finish(ok)
        pending[host] = nil
        local rows = current.icons[host]
        if ok and rows then
            for _, row in ipairs(rows) do
                row.icon = path
            end
            launcher.setResults(current.query, current.rows)
        end
    end

    -- The launcher only accepts an icon path. Normalize once at cache fill,
    -- never on a keystroke. Without ImageMagick retain the original PNG.
    if imageTool == nil then
        imageTool = noctalia.commandExists("magick") and "magick"
            or noctalia.commandExists("convert") and "convert" or false
    end
    local raw = imageTool and path .. ".download" or path
    local function downloaded(ok)
        if not ok or not imageTool then
            finish(ok)
            return
        end
        local command = imageTool .. " " .. shellQuote("png:" .. raw)
            .. " -trim +repage -resize 112x112 -background none -gravity center -extent 128x128"
            .. " \\( -size 128x128 xc:none -fill white -draw 'roundrectangle 8,8 119,119 20,20' \\)"
            .. " -compose DstIn -composite " .. shellQuote("png:" .. path)
        local queued = noctalia.runAsync(command, function(result)
            if result.exitCode == 0 and not result.timedOut then
                noctalia.removeFile(raw)
                finish(true)
            else
                finish(noctalia.renameFile(raw, path))
            end
        end)
        if not queued then finish(noctalia.renameFile(raw, path)) end
    end
    local function standardIcon()
        local url = "https://www.google.com/s2/favicons?sz=128&domain=" .. noctalia.string.urlEncode(host)
        if not noctalia.download(url, raw, downloaded) then finish(false) end
    end
    local url = publisherIcons[host]
    if not url or not noctalia.download(url, raw, function(ok)
        if ok then downloaded(true) else standardIcon() end
    end) then
        standardIcon()
    end
end

local function loadIcons()
    local directory = noctalia.pluginDir() .. "/cache/favicons"
    for host, rows in pairs(current.icons) do
        if not pending[host] then
            local path = directory .. "/" .. host .. ".png"
            if noctalia.fileExists(path) then
                for _, row in ipairs(rows) do
                    row.icon = path
                end
            else
                fetchIcon(host, directory, path)
            end
        end
    end
end

local function addRow(row, host)
    table.insert(current.rows, row)
    if host and host:match("%.%a[%w%-]*$") then
        local icons = current.icons
        icons[host] = icons[host] or {}
        table.insert(icons[host], row)
    end
end

local function matchScore(needle, name, display)
    if needle == "" then return 0 end
    name, display = name:lower(), display:lower()
    if name == needle or display == needle then return 1024 end
    if name:sub(1, #needle) == needle or display:sub(1, #needle) == needle then
        return math.min(#needle, 1023)
    end
    local fuzzy = noctalia.fuzzyScore(needle, name)
    if fuzzy then return 0, fuzzy end
    return nil
end

function onQuery(query)
    local text = trim(query)
    local needle = text:lower()
    local direct = address(text)
    local usage = loadUsage()
    current = { query = query, rows = {}, icons = {} }

    for index, line in ipairs(noctalia.getConfig("links") or {}) do
        local name, url = line:match("^([^|]+)|(.+)$")
        if name then
            name, url = trim(name), trim(url)
            local site = url:match("^%a+://") and address(url)
            if name ~= "" and site then
                local score, fuzzy = matchScore(needle, name, site.display)
                if direct and site.key == direct.key then
                    score = 1025
                    direct = nil
                end
                if score then
                    addRow({
                        id = "open:" .. url,
                        title = name,
                        subtitle = site.display,
                        glyph = "world",
                        score = score,
                        fuzzy = fuzzy or 0,
                        used = usage[url] or 0,
                        order = index,
                    }, site.host)
                end
            end
        end
    end

    if direct then
        addRow({
            id = "direct:" .. direct.url,
            title = noctalia.tr("launcher.open", { address = direct.display }),
            glyph = "world",
            score = 1025,
        })
    end
    if text ~= "" then
        addRow({
            id = "search:" .. text,
            title = noctalia.tr("launcher.search", { query = text:gsub("%s+", " ") }),
            glyph = "world-search",
            score = 0.5,
        }, "www.google.com")
    end

    table.sort(current.rows, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        if a.fuzzy ~= b.fuzzy then return a.fuzzy > b.fuzzy end
        if a.used ~= b.used then return a.used > b.used end
        return a.order < b.order
    end)
    loadIcons()
    launcher.setResults(query, current.rows)
end

function onActivate(id)
    local kind, value = id:match("^(%a+):(.+)$")
    local url
    if kind == "search" then
        url = "https://www.google.com/search?q=" .. noctalia.string.urlEncode(value)
    elseif (kind == "open" or kind == "direct") and value:match("^%a+://") and address(value) then
        url = value
        if kind == "open" then recordUse(url) end
    else
        return
    end
    noctalia.runAsync("xdg-open " .. shellQuote(url) .. " >/dev/null 2>&1")
end
