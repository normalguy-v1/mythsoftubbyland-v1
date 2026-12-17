local BASE = "wwcd/motl/"
local NEED_BUILD = 11
local REPO_RAW = "https://raw.githubusercontent.com/normalguy-v1/mythsoftubbyland-v1/main/wwcd/motl/"
local MANIFEST_URL = REPO_RAW .. "manifest.json"
local DOWNLOAD_WORKERS = 6
local DOWNLOAD_RETRIES = 3

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local HttpService = game:GetService("HttpService")
local UIS = game:GetService("UserInputService")

local env = (getgenv and getgenv()) or _G
if env.__MOTL_CLEANUP then pcall(env.__MOTL_CLEANUP) end

local function new(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    return o
end

local gui = Instance.new("ScreenGui")
gui.Name = "MOTL_Launcher"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 1000
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
do
    local parented = false
    if gethui then
        parented = pcall(function() gui.Parent = gethui() end) and gui.Parent ~= nil
    end
    if not parented then
        parented = pcall(function() gui.Parent = game:GetService("CoreGui") end) and gui.Parent ~= nil
    end
    if not parented then
        gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
    end
end

local win = new("Frame", { Name = "Win", Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(14, 14, 22),
    BorderSizePixel = 0, ZIndex = 1 }, gui)

local logPanel = new("Frame", { Name = "Log", Position = UDim2.fromOffset(8, 8), Size = UDim2.new(0.62, 0, 0, 250),
    BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.3, BorderSizePixel = 0, ZIndex = 100,
    ClipsDescendants = true }, gui)
local logLabel = new("TextLabel", { Size = UDim2.new(1, -12, 1, -8), Position = UDim2.fromOffset(6, 4),
    BackgroundTransparency = 1, TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.Code, TextSize = 14,
    TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Bottom, TextWrapped = true,
    RichText = true, Text = "", ZIndex = 101 }, logPanel)

local statusLabel = new("TextLabel", { Position = UDim2.new(0, 8, 1, -30), Size = UDim2.new(1, -16, 0, 22),
    BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.3, BorderSizePixel = 0,
    TextColor3 = Color3.fromRGB(160, 220, 255), Font = Enum.Font.Code, TextSize = 14,
    TextXAlignment = Enum.TextXAlignment.Left, Text = " idle", ZIndex = 100 }, gui)

local DEBUG = env.MOTL_DEBUG == true
local lines = {}
local function escapeRich(s)
    return (tostring(s):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end
local COLORS = { err = "#ff6b6b", ok = "#7be08a", warn = "#ffd166", info = "#dddddd" }
local TAGS = { err = "[ERR]", ok = "[ OK]", warn = "[WRN]", info = "[...]" }
local function log(kind, ...)
    local t = table.pack(...)
    for i = 1, t.n do t[i] = tostring(t[i]) end
    local msg = table.concat(t, " ")
    lines[#lines + 1] = string.format('<font color="%s">%s %s</font>', COLORS[kind] or COLORS.info, TAGS[kind] or TAGS.info, escapeRich(msg))
    while #lines > 18 do table.remove(lines, 1) end
    logLabel.Text = table.concat(lines, "\n")
    print("[MOTL launcher]", TAGS[kind] or "", msg)
end

log("info", "launcher started")
if identifyexecutor then
    local ok, name, ver = pcall(identifyexecutor)
    if ok then log("info", "executor:", tostring(name), tostring(ver or "")) end
end

local fatal = false
local function need(name, fn)
    if typeof(fn) == "function" then
        log("ok", name)
    else
        log("err", name, "isn't available in this executor, the game can't run without it")
        fatal = true
    end
end
need("readfile", readfile)
need("getcustomasset", getcustomasset)
need("loadstring", loadstring)
need("setfenv", setfenv)
for _, pair in ipairs({ { "isfile", isfile }, { "listfiles", listfiles }, { "writefile", writefile }, { "makefolder", makefolder }, { "isfolder", isfolder } }) do
    if typeof(pair[2]) == "function" then
        log("ok", pair[1])
    else
        log("warn", pair[1], "isn't available, automatic downloads and song discovery may not work")
    end
end

local function has(p)
    if typeof(isfile) == "function" then
        local ok, r = pcall(isfile, BASE .. p)
        return ok and r
    end
    return (pcall(readfile, BASE .. p))
end

local M, cleanup, menu

local function showMenu(v)
    if menu then menu.Visible = v end
    logPanel.Visible = DEBUG or v
    statusLabel.Visible = DEBUG or v
end

local canDownload = typeof(writefile) == "function" and typeof(makefolder) == "function"
    and typeof(isfolder) == "function" and typeof(isfile) == "function"

local function httpGet(url)
    local ok, body = pcall(function() return game:HttpGet(url, true) end)
    if ok and type(body) == "string" and #body > 0 then
        return body
    end
    local send = (syn and syn.request) or http_request or request or (http and http.request)
    if send then
        local ok2, res = pcall(send, { Url = url, Method = "GET" })
        if ok2 and type(res) == "table" and res.StatusCode == 200 and type(res.Body) == "string" and #res.Body > 0 then
            return res.Body
        end
        return nil, ok2 and tostring(res and res.StatusCode) or tostring(res)
    end
    return nil, tostring(body)
end

local function encodePath(path)
    return (path:gsub("[^%w%-%._~/]", function(c) return string.format("%%%02X", c:byte()) end))
end

local function ensureFolders(path)
    local current = ""
    for part in path:gmatch("([^/]+)/") do
        current = current == "" and part or (current .. "/" .. part)
        if not isfolder(current) then pcall(makefolder, current) end
    end
end

local function syncFiles()
    if not canDownload then
        log("warn", "this executor can't write files, using whatever is already in " .. BASE)
        return
    end
    log("info", "checking for game files")
    local body, err = httpGet(MANIFEST_URL)
    if not body then
        log("warn", "couldn't reach the repository (" .. tostring(err) .. "), using local files")
        return
    end
    local ok, manifest = pcall(function() return HttpService:JSONDecode(body) end)
    if not ok or type(manifest) ~= "table" or type(manifest.files) ~= "table" then
        log("warn", "manifest.json couldn't be read, using local files")
        return
    end

    local forceUpdate = env.MOTL_UPDATE == true
    local queue, totalBytes = {}, 0
    for _, file in ipairs(manifest.files) do
        if file.path ~= "launcher.lua" and (forceUpdate or not isfile(BASE .. file.path)) then
            queue[#queue + 1] = file
            totalBytes = totalBytes + (file.size or 0)
        end
    end
    if #queue == 0 then
        log("ok", "all game files are already downloaded")
        return
    end
    log("info", string.format("downloading %d files (%.1f MB)", #queue, totalBytes / 1048576))

    local nextIndex, done, failed, finished = 1, 0, 0, 0
    local workers = math.min(DOWNLOAD_WORKERS, #queue)
    for _ = 1, workers do
        task.spawn(function()
            while nextIndex <= #queue do
                local file = queue[nextIndex]
                nextIndex = nextIndex + 1
                local data, complete
                for attempt = 1, DOWNLOAD_RETRIES do
                    local got = httpGet(REPO_RAW .. encodePath(file.path))
                    if got then
                        data = got
                        complete = file.size == nil or #got == file.size
                        if complete then break end
                    end
                    task.wait(0.5 * attempt)
                end
                if not data then
                    failed = failed + 1
                    log("err", "download failed:", file.path)
                else
                    if not complete then log("warn", "size mismatch for", file.path) end
                    ensureFolders(BASE .. file.path)
                    if not pcall(writefile, BASE .. file.path, data) then
                        failed = failed + 1
                        log("err", "couldn't save", file.path)
                    end
                end
                done = done + 1
                statusLabel.Text = string.format(" downloading %d/%d", done, #queue)
            end
            finished = finished + 1
        end)
    end
    while finished < workers do task.wait(0.1) end

    if failed > 0 then
        log("warn", failed .. " file(s) failed, run the launcher again to retry")
    else
        log("ok", "download finished")
    end
end

local function loadEngine()
    if fatal then return nil end
    if not has("engine.lua") then
        log("err", "engine.lua is missing from " .. BASE .. " and couldn't be downloaded")
        return nil
    end
    local src = readfile(BASE .. "engine.lua")
    log("info", "engine.lua:", #src, "bytes")
    local fn, err = loadstring(src, "@engine.lua")
    if not fn then
        log("err", "engine.lua has a syntax error:", err)
        return nil
    end
    local ok, factory = pcall(fn)
    if not ok then
        log("err", "engine.lua failed to load:", factory)
        return nil
    end
    if type(factory) ~= "function" then
        log("err", "engine.lua didn't return a function, the file looks damaged or incomplete")
        return nil
    end
    local ctx = {
        RunService = RunService,
        TweenService = TweenService,
        Http = HttpService,
        win = win,
        size = function() return win.AbsoluteSize.X, win.AbsoluteSize.Y end,
        log = function(msg, kind) log(kind or "warn", msg) end,
    }
    local ok2, mod = xpcall(factory, function(m) return debug.traceback(tostring(m), 2) end, ctx)
    if not ok2 then
        log("err", "engine setup failed:", mod)
        return nil
    end
    if type(mod) ~= "table" or type(mod.start) ~= "function" then
        log("err", "engine.lua has no start function, wrong file?")
        return nil
    end
    log("ok", "engine loaded, build " .. tostring(mod.build or "old"))
    if (mod.build or 0) < NEED_BUILD then
        log("err", "engine.lua is out of date (build " .. NEED_BUILD .. " or newer needed). Delete it and relaunch to download the latest one")
    end
    return mod
end

syncFiles()
M = loadEngine()

local function baseName(p)
    return (tostring(p):gsub("\\", "/"):match("([^/]+)/?$"))
end
local function listDir(rel)
    if typeof(listfiles) ~= "function" then return nil end
    local ok, res = pcall(listfiles, BASE .. rel)
    if not ok or type(res) ~= "table" then return nil end
    local out = {}
    for _, f in ipairs(res) do out[#out + 1] = baseName(f) end
    table.sort(out)
    return out
end
local function songKey(s) return (tostring(s):lower():gsub(" ", "-")) end

local entries = {}
local function discover()
    local folders = listDir("data")
    if folders then
        for _, folder in ipairs(folders) do
            if songKey(folder) ~= folder then
                log("warn", "data/" .. folder .. " will be looked up as '" .. songKey(folder) .. "'; rename the folder")
            end
            local files = listDir("data/" .. folder)
            for _, f in ipairs(files or {}) do
                local nm = f:match("^(.+)%.json$")
                if nm and nm:lower() ~= "events" then
                    local key = songKey(folder)
                    if nm:lower() == key then
                        entries[#entries + 1] = { song = key }
                    elseif nm:lower():sub(1, #key + 1) == key .. "-" then
                        entries[#entries + 1] = { song = key, diff = nm:sub(#key + 2) }
                    end
                end
            end
        end
    else
        log("warn", "cannot list data/ (listfiles unavailable or folder missing)")
    end
    if #entries == 0 and env.MOTL_SONG then
        entries[1] = { song = songKey(env.MOTL_SONG), diff = env.MOTL_DIFF }
        log("info", "using getgenv().MOTL_SONG =", env.MOTL_SONG)
    end
    if #entries == 0 then
        log("err", "no charts found. Expected " .. BASE .. "data/<song>/<song>.json (or <song>-<diff>.json)")
        log("info", "if listfiles is unavailable, set getgenv().MOTL_SONG = 'song-folder' and run again")
    else
        log("ok", #entries, "chart(s) found")
    end
end
discover()

local botplay = false
local hitbox = UIS.TouchEnabled
local middle = true
local splashes = true
menu = new("Frame", { Name = "Menu", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.62),
    Size = UDim2.fromOffset(440, 420), BackgroundColor3 = Color3.fromRGB(28, 28, 44), BorderSizePixel = 0, ZIndex = 50 }, gui)
new("UICorner", { CornerRadius = UDim.new(0, 8) }, menu)
new("TextLabel", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1, Text = "Myths of Tubbyland",
    TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.GothamBold, TextSize = 20, ZIndex = 51 }, menu)
local botBtn = new("TextButton", { Position = UDim2.fromOffset(12, 38), Size = UDim2.new(1, -24, 0, 30),
    BackgroundColor3 = Color3.fromRGB(50, 50, 78), TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.Gotham,
    TextSize = 15, Text = "Botplay: OFF", BorderSizePixel = 0, ZIndex = 51 }, menu)
new("UICorner", { CornerRadius = UDim.new(0, 6) }, botBtn)
botBtn.MouseButton1Click:Connect(function()
    botplay = not botplay
    botBtn.Text = "Botplay: " .. (botplay and "ON" or "OFF")
end)
local hitBtn = new("TextButton", { Position = UDim2.fromOffset(12, 74), Size = UDim2.new(1, -24, 0, 30),
    BackgroundColor3 = Color3.fromRGB(50, 50, 78), TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.Gotham,
    TextSize = 15, Text = "", BorderSizePixel = 0, ZIndex = 51 }, menu)
new("UICorner", { CornerRadius = UDim.new(0, 6) }, hitBtn)
local function refreshHitBtn()
    hitBtn.Text = "Hitbox controls: " .. (hitbox and "ON" or "OFF") .. "  (H toggles in game)"
end
refreshHitBtn()
hitBtn.MouseButton1Click:Connect(function()
    hitbox = not hitbox
    refreshHitBtn()
end)
local midBtn = new("TextButton", { Position = UDim2.fromOffset(12, 110), Size = UDim2.new(0.5, -15, 0, 30),
    BackgroundColor3 = Color3.fromRGB(50, 50, 78), TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.Gotham,
    TextSize = 14, Text = "Middlescroll: ON", BorderSizePixel = 0, ZIndex = 51 }, menu)
new("UICorner", { CornerRadius = UDim.new(0, 6) }, midBtn)
midBtn.MouseButton1Click:Connect(function()
    middle = not middle
    midBtn.Text = "Middlescroll: " .. (middle and "ON" or "OFF")
end)
local splBtn = new("TextButton", { Position = UDim2.new(0.5, 3, 0, 110), Size = UDim2.new(0.5, -15, 0, 30),
    BackgroundColor3 = Color3.fromRGB(50, 50, 78), TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.Gotham,
    TextSize = 14, Text = "Splashes: ON", BorderSizePixel = 0, ZIndex = 51 }, menu)
new("UICorner", { CornerRadius = UDim.new(0, 6) }, splBtn)
splBtn.MouseButton1Click:Connect(function()
    splashes = not splashes
    splBtn.Text = "Splashes: " .. (splashes and "ON" or "OFF")
end)
local cropBtn = new("TextButton", { Position = UDim2.fromOffset(12, 146), Size = UDim2.new(1, -24, 0, 30),
    BackgroundColor3 = Color3.fromRGB(50, 50, 78), TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.Gotham,
    TextSize = 14, Text = "", BorderSizePixel = 0, ZIndex = 51 }, menu)
new("UICorner", { CornerRadius = UDim.new(0, 6) }, cropBtn)
local function refreshCrop()
    cropBtn.Text = "Sprite crop: " .. (env.MOTL_CROP == "window" and "Window (clip)" or "Rect (Jimmy)")
end
refreshCrop()
cropBtn.MouseButton1Click:Connect(function()
    env.MOTL_CROP = (env.MOTL_CROP == "window") and "rect" or "window"
    refreshCrop()
end)
local list = new("ScrollingFrame", { Position = UDim2.fromOffset(12, 184), Size = UDim2.new(1, -24, 1, -238),
    BackgroundColor3 = Color3.fromRGB(20, 20, 32), BorderSizePixel = 0, ScrollBarThickness = 6,
    CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y, ZIndex = 51 }, menu)
new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, list)
local closeBtn = new("TextButton", { AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 12, 1, -10),
    Size = UDim2.new(1, -24, 0, 32), BackgroundColor3 = Color3.fromRGB(110, 40, 50), TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.Gotham, TextSize = 15, Text = "Close launcher", BorderSizePixel = 0, ZIndex = 51 }, menu)
new("UICorner", { CornerRadius = UDim.new(0, 6) }, closeBtn)

local starting = false
local function startEntry(e)
    if starting or not M then return end
    starting = true
    showMenu(false)
    local label = e.song .. (e.diff and (" [" .. e.diff .. "]") or "")
    log("info", "starting", label, botplay and "(botplay)" or "")

    local sdir = "songs/" .. e.song .. "/"
    if not (has(sdir .. "Inst.ogg") or has(sdir .. "inst.ogg")) then
        log("warn", "no Inst.ogg in " .. BASE .. sdir .. " (song will run silent and never end)")
    end
    local og = has("images/noteOG.png") or has("images/NoteOG.png")
    if not og then
        if not has("images/noteskins/note_assets.png") and not has("images/note_assets.png") then
            log("warn", "no note sheet found (images/noteOG.png), notes will be plain squares")
        elseif not has("images/rgb/note_assets_0.png") then
            log("warn", "RGB arrow pack missing (images/rgb/note_assets_0..3.png)")
        end
    end

    M.onEnd = function(won)
        log(won and "ok" or "warn", won and "song finished" or "song ended (game over or exit)")
        showMenu(true)
    end

    local ok, err = xpcall(M.start, function(m) return debug.traceback(tostring(m), 2) end, e.song, e.diff, { botplay = botplay, hitbox = hitbox, middlescroll = middle, splashes = splashes })
    starting = false
    if not ok then
        log("err", "couldn't start the song:", err)
        pcall(M.stop)
        showMenu(true)
        return
    end
    if not DEBUG then showMenu(false) end
end

for i, e in ipairs(entries) do
    local b = new("TextButton", { Size = UDim2.new(1, -8, 0, 30), BackgroundColor3 = Color3.fromRGB(60, 70, 110),
        TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.Gotham, TextSize = 15, BorderSizePixel = 0, LayoutOrder = i,
        Text = e.song .. (e.diff and ("  [" .. e.diff .. "]") or ""), ZIndex = 52 }, list)
    new("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
    b.MouseButton1Click:Connect(function() task.spawn(startEntry, e) end)
end
if not M then
    new("TextLabel", { Size = UDim2.new(1, -8, 0, 60), BackgroundTransparency = 1, TextColor3 = Color3.fromRGB(255, 120, 120),
        Font = Enum.Font.Gotham, TextSize = 14, TextWrapped = true, ZIndex = 52,
        Text = "Engine did not load. Read the log at the top left." }, list)
end

local connections = {}
connections[#connections + 1] = win:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
    if M then pcall(M.resize) end
end)
connections[#connections + 1] = UIS.InputBegan:Connect(function(input)
    if input.KeyCode == Enum.KeyCode.Escape and M and M.isRunning() then
        M.stop()
        log("info", "stopped with Escape")
        showMenu(true)
    elseif input.KeyCode == Enum.KeyCode.H and M and M.isRunning() and M.setHitbox then
        hitbox = not hitbox
        M.setHitbox(hitbox)
        refreshHitBtn()
        log("info", "hitbox controls", hitbox and "on" or "off")
    end
end)
connections[#connections + 1] = RunService.Heartbeat:Connect(function()
    if M and M.isRunning() then
        statusLabel.Text = " " .. M.status() .. "   (Esc = stop)"
    else
        statusLabel.Text = " idle"
    end
end)

cleanup = function()
    for _, c in ipairs(connections) do pcall(function() c:Disconnect() end) end
    if M then pcall(M.stop) end
    pcall(function() gui:Destroy() end)
    env.__MOTL_CLEANUP = nil
end
env.__MOTL_CLEANUP = cleanup
closeBtn.MouseButton1Click:Connect(cleanup)

if M and #entries == 1 then
    log("info", "one chart found, starting it")
    task.spawn(startEntry, entries[1])
end
