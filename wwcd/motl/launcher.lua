--!nocheck
-- Myths of Tubbyland launcher.
-- Run this file (paste it into your executor, or save it as wwcd/motl/launcher.lua and loadstring(readfile(...))()).
-- It builds its own fullscreen window, checks your executor and files, loads wwcd/motl/engine.lua,
-- shows a song picker, and prints everything it does in an on-screen log (top left).
-- Escape stops the song and returns to the menu.
--
-- Sprites are cropped the JimmyScared way: one ImageLabel per sprite, cut out of the sheet with
-- ImageRectOffset / ImageRectSize, with the crop scaled by the 1024px shrink ratio Roblox applies to big images.

local BASE = "wwcd/motl/"
local NEED_BUILD = 11

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local HttpService = game:GetService("HttpService")
local UIS = game:GetService("UserInputService")

local genv = (getgenv and getgenv()) or _G
if genv.__MOTL_CLEANUP then pcall(genv.__MOTL_CLEANUP) end

--------------------------------------------------------------------
-- gui shell
--------------------------------------------------------------------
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

-- the engine draws into this frame
local win = new("Frame", { Name = "Win", Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(14, 14, 22),
    BorderSizePixel = 0, ZIndex = 1 }, gui)

-- log panel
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

-- the log panel and status bar are debug text: shown in the menu, hidden while a song plays.
-- getgenv().MOTL_DEBUG = true keeps them on screen all the time.
local DEBUG = genv.MOTL_DEBUG == true
local lines = {}
local function esc(s)
    return (tostring(s):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end
local COLORS = { err = "#ff6b6b", ok = "#7be08a", warn = "#ffd166", info = "#dddddd" }
local TAGS = { err = "[ERR]", ok = "[ OK]", warn = "[WRN]", info = "[...]" }
local function log(kind, ...)
    local t = table.pack(...)
    for i = 1, t.n do t[i] = tostring(t[i]) end
    local msg = table.concat(t, " ")
    lines[#lines + 1] = string.format('<font color="%s">%s %s</font>', COLORS[kind] or COLORS.info, TAGS[kind] or TAGS.info, esc(msg))
    while #lines > 18 do table.remove(lines, 1) end
    logLabel.Text = table.concat(lines, "\n")
    print("[MOTL launcher]", TAGS[kind] or "", msg)
end

log("info", "launcher started")
if identifyexecutor then
    local ok, name, ver = pcall(identifyexecutor)
    if ok then log("info", "executor:", tostring(name), tostring(ver or "")) end
end

--------------------------------------------------------------------
-- executor + file checks
--------------------------------------------------------------------
local fatal = false
local function need(name, fn)
    if typeof(fn) == "function" then
        log("ok", name)
    else
        log("err", name, "is missing in this executor - the engine cannot run without it")
        fatal = true
    end
end
need("readfile", readfile)
need("getcustomasset", getcustomasset)
need("loadstring", loadstring)
need("setfenv", setfenv)
for _, pair in ipairs({ { "isfile", isfile }, { "listfiles", listfiles } }) do
    if typeof(pair[2]) == "function" then log("ok", pair[1]) else log("warn", pair[1], "missing (optional, some features limited)") end
end

local function has(p)
    if typeof(isfile) == "function" then
        local ok, r = pcall(isfile, BASE .. p)
        return ok and r
    end
    return (pcall(readfile, BASE .. p))
end

local M, cleanup, menu

-- stop button / escape handling are wired after M exists
local function showMenu(v)
    if menu then menu.Visible = v end
    logPanel.Visible = DEBUG or v
    statusLabel.Visible = DEBUG or v
end

--------------------------------------------------------------------
-- load the engine
--------------------------------------------------------------------
local function loadEngine()
    if fatal then return nil end
    if not has("engine.lua") then
        log("err", BASE .. "engine.lua not found. Save the full engine there.")
        return nil
    end
    local src = readfile(BASE .. "engine.lua")
    log("info", "engine.lua:", #src, "bytes")
    local _, dupes = src:gsub("local function fmtSong", "")
    if dupes > 1 then
        log("err", "engine.lua contains part 2 twice (" .. dupes .. " copies of fmtSong). Remove the appended copy.")
        return nil
    end
    local fn, err = loadstring(src, "@engine.lua")
    if not fn then
        log("err", "engine.lua syntax error:", err)
        return nil
    end
    local ok, factory = pcall(fn)
    if not ok then
        log("err", "engine.lua failed while loading:", factory)
        return nil
    end
    if type(factory) ~= "function" then
        log("err", "engine.lua did not return a function. It should start with 'return function(ctx)' and end with 'return M end'.")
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
        log("err", "engine returned no M.start - wrong file?")
        return nil
    end
    log("ok", "engine loaded, build " .. tostring(mod.build or "old"))
    if (mod.build or 0) < NEED_BUILD then
        log("err", "engine.lua is OUTDATED (needs build " .. NEED_BUILD .. ": auto idle + mp4 video). Replace " .. BASE .. "engine.lua with the latest engine.lua")
    end
    return mod
end

M = loadEngine()

--------------------------------------------------------------------
-- song discovery
--------------------------------------------------------------------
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
local function fmtSong(s) return (tostring(s):lower():gsub(" ", "-")) end

local entries = {}
local function discover()
    local folders = listDir("data")
    if folders then
        for _, folder in ipairs(folders) do
            if fmtSong(folder) ~= folder then
                log("warn", "data/" .. folder .. " will be looked up as '" .. fmtSong(folder) .. "'; rename the folder")
            end
            local files = listDir("data/" .. folder)
            for _, f in ipairs(files or {}) do
                local nm = f:match("^(.+)%.json$")
                if nm and nm:lower() ~= "events" then
                    local key = fmtSong(folder)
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
    if #entries == 0 and genv.MOTL_SONG then
        entries[1] = { song = fmtSong(genv.MOTL_SONG), diff = genv.MOTL_DIFF }
        log("info", "using getgenv().MOTL_SONG =", genv.MOTL_SONG)
    end
    if #entries == 0 then
        log("err", "no charts found. Expected " .. BASE .. "data/<song>/<song>.json (or <song>-<diff>.json)")
        log("info", "if listfiles is unavailable, set getgenv().MOTL_SONG = 'song-folder' and run again")
    else
        log("ok", #entries, "chart(s) found")
    end
end
discover()

--------------------------------------------------------------------
-- menu
--------------------------------------------------------------------
local botplay = false
local hitbox = UIS.TouchEnabled -- on-screen lane pads: on by default for touch devices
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
    cropBtn.Text = "Sprite crop: " .. (genv.MOTL_CROP == "window" and "Window (clip)" or "Rect (Jimmy)")
end
refreshCrop()
cropBtn.MouseButton1Click:Connect(function()
    genv.MOTL_CROP = (genv.MOTL_CROP == "window") and "rect" or "window"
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

--------------------------------------------------------------------
-- start / stop
--------------------------------------------------------------------
local starting = false
local function startEntry(e)
    if starting or not M then return end
    starting = true
    showMenu(false)
    local label = e.song .. (e.diff and (" [" .. e.diff .. "]") or "")
    log("info", "starting", label, botplay and "(botplay)" or "")

    -- file preflight so problems show up before the engine runs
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
        log("err", "M.start failed:", err)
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

--------------------------------------------------------------------
-- window events, status ticker, cleanup
--------------------------------------------------------------------
local connsL = {}
connsL[#connsL + 1] = win:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
    if M then pcall(M.resize) end
end)
connsL[#connsL + 1] = UIS.InputBegan:Connect(function(input)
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
connsL[#connsL + 1] = RunService.Heartbeat:Connect(function()
    if M and M.isRunning() then
        statusLabel.Text = " " .. M.status() .. "   (Esc = stop)"
    else
        statusLabel.Text = " idle"
    end
end)

cleanup = function()
    for _, c in ipairs(connsL) do pcall(function() c:Disconnect() end) end
    if M then pcall(M.stop) end
    pcall(function() gui:Destroy() end)
    genv.__MOTL_CLEANUP = nil
end
genv.__MOTL_CLEANUP = cleanup
closeBtn.MouseButton1Click:Connect(cleanup)

-- single chart and a working engine: start straight away
if M and #entries == 1 then
    log("info", "one chart found, starting it")
    task.spawn(startEntry, entries[1])
end
