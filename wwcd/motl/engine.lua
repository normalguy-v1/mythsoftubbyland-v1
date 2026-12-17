--!nocheck
-- Myths of Tubbyland (Psych Engine 0.7.3 mod) running inside Roblox.
-- Save as wwcd/motl/engine.lua. Returns a factory: loadstring(readfile(...))()(ctx) -> M
-- ctx needs: RunService, TweenService, Http (HttpService), win (a GuiObject to parent into),
--            size() -> W, H, and optionally log(text) to show warnings on screen.
-- M exposes: start(song, diff, opts), stop(), resize(), setVisible(v), isRunning(), status(), onEnd.
return function(ctx)

local RunService, TweenService, Http = ctx.RunService, ctx.TweenService, ctx.Http
local ContentProvider = game:GetService("ContentProvider")
local win = ctx.win
local BASE = "wwcd/motl/"
local GW, GH = 1280, 720 -- Psych's game resolution; everything below uses these coordinates

-- Sprite sheets are cut the way the JimmyScared animator does it: one ImageLabel per sprite, cropped with
-- ImageRectOffset / ImageRectSize. Roblox shrinks any image over 1024px, so every crop coordinate is multiplied by
-- the same ratio: shrink = min(1, 1024 / max(W, H)), rx = round(W * shrink) / W, ry = round(H * shrink) / H.
-- (getgenv().MOTL_MAXTEX = 2048 overrides the 1024 limit if your device loads bigger textures.)
local MAXTEX = (getgenv and tonumber(getgenv().MOTL_MAXTEX)) or 1024
local function texScale(w, h) return math.min(1, MAXTEX / math.max(w, h)) end
local ratioCache = {}
local function loadedRatio(u, W, H, label)
    local c = ratioCache[u]
    if c then return c[1], c[2] end
    local k = texScale(W, H)
    local rx, ry = math.floor(W * k + 0.5) / W, math.floor(H * k + 0.5) / H
    ratioCache[u] = { rx, ry } -- cached before anything else, so a sheet is only ever logged once
    return rx, ry
end
-- getgenv().MOTL_CROP = "window" cuts frames with a clipping window around the whole sheet instead of ImageRect
local function cropWindow() return getgenv and getgenv().MOTL_CROP == "window" end
local FLIPRECT = getgenv and getgenv().MOTL_FLIPRECT == true

local M = { build = 11 } -- 11: back to idle after one-shot animations, .mp4 videos
-- 10: noteOG / splashOG native sheets, debug text removed
-- 9: crop ratio uses images/<name>.src (original sheet size), the xml TextureAtlas size, or the frame extent when the png was shrunk, crop mode switch (MOTL_CROP = "window"), sheets logged once
-- 8: Jimmy-style ImageRect cropping for every sprite (no clip windows)
-- 7: resolution-independent sprite sheets, RGB arrows, middlescroll, note splashes
-- 6: camera, draw order, health bar, note fields
-- 5: unspawnNotes, Change Character, os.getenv, video sizes, curAnim.finished
local running = false
local conns = {}

--------------------------------------------------------------------
-- files / assets
--------------------------------------------------------------------
local function norm(p) return (tostring(p):lower():gsub(" ", "_")) end
local function rd(p) return readfile(BASE .. p) end
local function has(p)
    if isfile then return isfile(BASE .. p) end
    return (pcall(readfile, BASE .. p))
end
local urls = {}
local function url(p)
    local u = urls[p]
    if not u then
        u = getcustomasset(BASE .. p)
        urls[p] = u
    end
    return u
end
local psizes = {}
local function pngSize(p)
    local s = psizes[p]
    if s then return s[1], s[2] end
    local png = rd(p)
    local w, h = string.unpack(">I4", png, 17), string.unpack(">I4", png, 21)
    psizes[p] = { w, h }
    return w, h
end
local function say(kind, ...)
    local t = table.pack(...)
    for i = 1, t.n do t[i] = tostring(t[i]) end
    local msg = table.concat(t, " ")
    if ctx.log then pcall(ctx.log, msg, kind) end
    return msg
end
local function logf(...) return say("warn", ...) end
local function warnf(...) warn("[MOTL]", logf(...)) end
-- info lines are debug text: only shown with getgenv().MOTL_DEBUG = true
local DEBUG = getgenv and getgenv().MOTL_DEBUG == true
local function infof(...) if DEBUG then print("[MOTL]", say("info", ...)) end end

-- Sparrow atlas: images/<name>.png plus its frame list in images/<name>.xml
-- (a .txt is also accepted when it holds the xml, which is how older mod copies ship it)
local atlases = {}
local function parseSubs(a, text)
    for tag in text:gmatch("<SubTexture%s(.-)/>") do
        local t = {}
        for key, v in tag:gmatch('(%w+)="(.-)"') do
            if key == "name" then t[key] = v else t[key] = tonumber(v) or v end
        end
        if t.name then
            table.insert(a.subs, t)
            if t.rotated == "true" then a.hasRot = true end
        end
    end
    table.sort(a.subs, function(x, y) return x.name < y.name end)
end
local function atlas(name)
    local raw = tostring(name)
    name = norm(name)
    local a = atlases[name]
    if a ~= nil then return a or nil end
    -- files are looked up lower-case first, then exactly as named (NoteOG.png etc.)
    local base = name
    if not has("images/" .. name .. ".png") and has("images/" .. raw .. ".png") then base = raw end
    local png = "images/" .. base .. ".png"
    if not has(png) then
        atlases[name] = false
        return nil
    end
    local W, H = pngSize(png)
    local k = texScale(W, H)
    local img = url(png)
    local rx, ry = loadedRatio(img, W, H, png)
    -- sheets named *OG (noteOG, splashOG) are already in their lane colors and need no rgb copies
    a = { name = name, W = W, H = H, image = img, subs = {}, cache = {}, rgb = {}, rx = rx, ry = ry,
        native = name:match("og$") ~= nil, base = base }
    local found = false
    for _, ext in ipairs({ ".xml", ".txt" }) do
        local p = "images/" .. base .. ext
        if has(p) then
            local text = rd(p)
            if text:find("<SubTexture", 1, true) then
                parseSubs(a, text)
                found = true
                -- the frame rects are in the size the XML declares (TextureAtlas width/height). When the PNG on disk was
                -- shrunk (e.g. to 1024px) the crops must be scaled by pngSize / xmlSize or they land in the wrong place.
                local xw = tonumber(text:match("<TextureAtlas[^>]-%swidth=\"(%d+)\""))
                local xh = tonumber(text:match("<TextureAtlas[^>]-%sheight=\"(%d+)\""))
                local how = "xml"
                -- images/<name>.src holds the ORIGINAL sheet size ("2210 2225") that the frame rects were cut at,
                -- for sheets whose png was shrunk to fit 1024px
                if has("images/" .. base .. ".src") then
                    local sw, sh = rd("images/" .. base .. ".src"):match("(%d+)%D+(%d+)")
                    sw, sh = tonumber(sw), tonumber(sh)
                    if sw and sh and sw > 0 and sh > 0 then xw, xh, how = sw, sh, ".src" end
                end
                do -- getgenv().MOTL_SHEETSCALE = { guardiantinky = 1 } forces a scale for one sheet (1 = frames match the png)
                    local ov0 = getgenv and getgenv().MOTL_SHEETSCALE
                    local sc0 = type(ov0) == "table" and tonumber(ov0[name]) or nil
                    if sc0 and sc0 > 0 then xw, xh, how = W / sc0, H / sc0, "override" end
                end
                if not (xw and xh and xw > 0 and xh > 0) then
                    -- no size in the xml: if the frames reach past the PNG, the PNG was shrunk, so estimate the original
                    -- size from the furthest frame edge (override per sheet with getgenv().MOTL_SHEETSCALE = { name = scale })
                    local ex, ey = 0, 0
                    for _, t in ipairs(a.subs) do
                        ex = math.max(ex, (tonumber(t.x) or 0) + (tonumber(t.width) or 0))
                        ey = math.max(ey, (tonumber(t.y) or 0) + (tonumber(t.height) or 0))
                    end
                    local ov = getgenv and getgenv().MOTL_SHEETSCALE
                    local sc = type(ov) == "table" and tonumber(ov[name]) or nil
                    if sc then
                        how = "override"
                    elseif ex > W * 1.02 or ey > H * 1.02 then
                        sc, how = math.min(W / ex, H / ey), "estimated from frames"
                    end
                    xw, xh = nil, nil
                    if sc and sc > 0 then xw, xh = W / sc, H / sc end
                end
                if xw and xh then
                    a.xW, a.xH = xw, xh
                    a.rx, a.ry = a.rx * W / xw, a.ry * H / xh
                    a.W, a.H = xw, xh
                    if math.abs(xw - W) > 1 or math.abs(xh - H) > 1 then
                        infof(string.format("%s: frames use %dx%d (%s), png is %dx%d, crop ratio %.4f x %.4f", png, xw, xh, how, W, H, a.rx, a.ry))
                    end
                end
                break
            end
        end
    end
    if not found then warnf("no frame list (.xml) found for images/" .. name .. ".png, its animations will be empty") end
    atlases[name] = a
    return a
end
-- the 0.7.3 "RGB shader" can't run in Roblox, so the sheet is baked once per lane into images/rgb/<sheet>_<lane>.png
-- (same frames, recolored). Returns nil when those files are not installed.
local function rgbAtlas(a, lane)
    if not a then return nil end
    local v = a.rgb[lane]
    if v ~= nil then return v or nil end
    local png = "images/rgb/" .. a.name:match("[^/]+$") .. "_" .. lane .. ".png"
    if not has(png) then
        a.rgb[lane] = false
        return nil
    end
    local W, H = pngSize(png)
    local k = texScale(W, H)
    local img = url(png)
    local rx, ry = loadedRatio(img, W, H, png)
    if a.xW then rx, ry = rx * W / a.xW, ry * H / a.xH end
    v = { name = a.name, W = a.xW or W, H = a.xH or H, image = img, subs = a.subs, cache = a.cache, hasRot = a.hasRot, rgb = {}, rx = rx, ry = ry }
    a.rgb[lane] = v
    return v
end
-- the sheet to draw a lane from: the sheet itself when it is natively colored, else its baked rgb copy (or nil)
local function laneSheet(a, lane)
    if not a then return nil end
    if a.native then return a end
    return rgbAtlas(a, lane)
end
local function frames(a, prefix)
    local c = a.cache[prefix]
    if c then return c end
    local out = {}
    for _, t in ipairs(a.subs) do
        local n = t.name
        if n:sub(1, #prefix) == prefix and n:sub(#prefix + 1):match("^[%s%d]*$") then out[#out + 1] = t end
    end
    if #out == 0 then
        for _, t in ipairs(a.subs) do
            if t.name:sub(1, #prefix) == prefix then out[#out + 1] = t end
        end
    end
    a.cache[prefix] = out
    return out
end
local function framesIdx(a, prefix, indices)
    local map, out = {}, {}
    for _, t in ipairs(frames(a, prefix)) do
        local i = tonumber(t.name:match("(%d+)%s*$"))
        if i then map[i] = t end
    end
    for _, i in ipairs(indices) do
        if map[i] then out[#out + 1] = map[i] end
    end
    return out
end
local function draw(img, a, t, flip)
    img.Image = a.image
    local x, w = t.x, t.width
    if flip then x, w = x + w, -w end
    img.ImageRectOffset = Vector2.new(x * a.rx, t.y * a.ry)
    img.ImageRectSize = Vector2.new(w * a.rx, t.height * a.ry)
end
local function preload(u) pcall(function() ContentProvider:PreloadAsync({ u }) end) end

local function hexColor(s, default)
    s = tostring(s or ""):gsub("^0x", ""):gsub("^#", "")
    if #s == 8 then s = s:sub(3) end
    local r, g, b = s:sub(1, 2), s:sub(3, 4), s:sub(5, 6)
    if #s < 6 or not tonumber(r, 16) or not tonumber(g, 16) or not tonumber(b, 16) then return default or Color3.new(1, 1, 1) end
    return Color3.fromRGB(tonumber(r, 16), tonumber(g, 16), tonumber(b, 16))
end

--------------------------------------------------------------------
-- on-screen layers: three Psych cameras (game / hud / other) inside a 1280x720 root
--------------------------------------------------------------------
local function make(class, props, p)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    o.Parent = p
    return o
end
local backdrop = make("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(0, 0, 0),
    BorderSizePixel = 0, ZIndex = 2, Visible = false }, win)
local root = make("Frame", { Size = UDim2.fromOffset(GW, GH), AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(0.5, 0.5), BackgroundTransparency = 1, ClipsDescendants = true }, backdrop)
local rootScale = make("UIScale", {}, root)
local cams = {}
for i, name in ipairs({ "game", "hud", "other" }) do
    local clip = make("Frame", { Size = UDim2.fromOffset(GW, GH), BackgroundTransparency = 1,
        ClipsDescendants = true, ZIndex = i }, root)
    local zf = make("Frame", { Size = UDim2.fromOffset(GW, GH), AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromOffset(GW / 2, GH / 2), BackgroundTransparency = 1 }, clip)
    cams[name] = { name = name, zoom = 1, angle = 0, alpha = 1, x = GW / 2, y = GH / 2, scrollX = 0, scrollY = 0,
        zf = zf, clip = clip }
end
local camAlias = { game = "game", camgame = "game", hud = "hud", camhud = "hud", other = "other", camother = "other" }
local function camName(c) return camAlias[tostring(c or "game"):lower()] or "game" end

function M.resize()
    local W, H = ctx.size()
    if W and H and W > 0 and H > 0 then rootScale.Scale = math.min(W / GW, H / GH) end
end
function M.setVisible(v) backdrop.Visible = v end

--------------------------------------------------------------------
-- on-screen hitbox controls: four full-height lane pads (touch / mouse), flash when a lane is pressed
--------------------------------------------------------------------
local HB_COL = { Color3.fromRGB(194, 75, 153), Color3.fromRGB(0, 255, 255), Color3.fromRGB(18, 250, 5), Color3.fromRGB(249, 57, 63) }
local HB_ARROW = { "<", "v", "^", ">" }
local hbFrames, hbOn = {}, false
for i = 0, 3 do
    local f = make("Frame", { Name = "Hitbox" .. i, Size = UDim2.new(0.25, -6, 1, -12), Position = UDim2.new(i * 0.25, 3, 0, 6),
        BackgroundColor3 = HB_COL[i + 1], BackgroundTransparency = 0.9, BorderSizePixel = 0, ZIndex = 50, Visible = false }, backdrop)
    make("UICorner", { CornerRadius = UDim.new(0, 12) }, f)
    make("UIStroke", { Color = HB_COL[i + 1], Transparency = 0.55, Thickness = 2 }, f)
    make("TextLabel", { Size = UDim2.new(1, 0, 0, 60), Position = UDim2.new(0, 0, 1, -70), BackgroundTransparency = 1,
        Text = HB_ARROW[i + 1], TextColor3 = Color3.new(1, 1, 1), TextTransparency = 0.6, Font = Enum.Font.GothamBold,
        TextSize = 44, ZIndex = 51 }, f)
    hbFrames[i + 1] = f
end
local function hitboxShow(v)
    hbOn = v and true or false
    for _, f in ipairs(hbFrames) do
        f.Visible = hbOn
        f.BackgroundTransparency = 0.9
    end
end
local function hitboxPress(lane, down)
    local f = hbFrames[lane + 1]
    if f and hbOn then f.BackgroundTransparency = down and 0.6 or 0.9 end
end
local function laneAtX(x)
    local ax, aw = backdrop.AbsolutePosition.X, backdrop.AbsoluteSize.X
    if aw <= 0 then return 0 end
    return math.clamp(math.floor((x - ax) / aw * 4), 0, 3)
end

--------------------------------------------------------------------
-- easing, tweens, timers
--------------------------------------------------------------------
local STYLES = { quad = "Quad", cube = "Cubic", quart = "Quart", quint = "Quint", sine = "Sine", expo = "Exponential",
    circ = "Circular", back = "Back", bounce = "Bounce", elastic = "Elastic" }
local function easeFn(name)
    name = tostring(name or "linear")
    local dir, rootName = "In", name
    if name:sub(-5) == "InOut" then dir, rootName = "InOut", name:sub(1, -6)
    elseif name:sub(-3) == "Out" then dir, rootName = "Out", name:sub(1, -4)
    elseif name:sub(-2) == "In" then dir, rootName = "In", name:sub(1, -3) end
    local st = STYLES[rootName]
    if not st then return function(a) return a end end
    local es, ed = Enum.EasingStyle[st], Enum.EasingDirection[dir]
    return function(a) return TweenService:GetValue(a, es, ed) end
end
local tweens, timers = {}, {}

--------------------------------------------------------------------
-- objects (Psych "sprites"): one table per object, rendered every frame
--------------------------------------------------------------------
local sprites = {}   -- by tag (lua sprites / text / video)
local drawList = {}  -- every object that has a gui

local function newObj(tag, kind)
    return { tag = tag, kind = kind, cam = "game", x = 0, y = 0, scaleX = 1, scaleY = 1, offX = 0, offY = 0,
        sfx = 1, sfy = 1, alpha = 1, visible = true, angle = 0, flipX = false, z = 0, fw = 1, fh = 1, ow = 1, oh = 1,
        width = 1, height = 1, anims = {}, added = false, imgW = 1, imgH = 1 }
end

local function ensureGui(s)
    if s.gui then return s.gui end
    local g
    local k = s.kind
    if k == "graphic" then
        g = Instance.new("Frame")
        g.BorderSizePixel = 0
        g.BackgroundColor3 = s.color or Color3.new(1, 1, 1)
    elseif k == "text" then
        g = Instance.new("TextLabel")
        g.BackgroundTransparency = 1
        g.TextWrapped = true
        g.TextYAlignment = Enum.TextYAlignment.Top
    elseif k == "video" then
        g = Instance.new("VideoFrame")
        g.BackgroundTransparency = 1
        g.BorderSizePixel = 0
    elseif k == "bar" then
        g = Instance.new("Frame")
        g.BackgroundColor3 = Color3.new(0, 0, 0)
        g.BorderSizePixel = 0
    elseif cropWindow() and s.a and s.a.W and not s.a.hasRot then
        -- sprite-sheet frame: a clipping window holding the WHOLE sheet, positioned and scaled so the wanted frame
        -- lands inside the window. Unlike ImageRectOffset this doesn't care what resolution the device loaded the
        -- texture at (shrunk big textures are what made frames look sliced / show the entire sheet).
        g = Instance.new("Frame")
        g.BackgroundTransparency = 1
        g.BorderSizePixel = 0
        g.ClipsDescendants = true
        local img = Instance.new("ImageLabel")
        img.BackgroundTransparency = 1
        img.BorderSizePixel = 0
        img.Parent = g
        s.img = img
    else
        g = Instance.new("ImageLabel")
        g.BackgroundTransparency = 1
        g.BorderSizePixel = 0
    end
    if k ~= "text" then g.AnchorPoint = Vector2.new(0.5, 0.5) end
    g.Visible = false
    s.gui = g
    drawList[#drawList + 1] = s
    return g
end

local function attach(s)
    local g = ensureGui(s)
    g.Parent = cams[s.cam].zf
    s.added = true
end
local function detach(s, destroy)
    s.added = false
    if s.gui then
        s.gui.Visible = false
        if destroy then
            s.gui:Destroy()
            s.gui = nil
            for i, o in ipairs(drawList) do
                if o == s then table.remove(drawList, i) break end
            end
        else
            s.gui.Parent = nil
        end
    end
end

-- Flixel's updateHitbox: x/y become the top-left of the scaled image
local function updateHitbox(s)
    s.width = math.abs(s.scaleX) * s.fw
    s.height = math.abs(s.scaleY) * s.fh
    s.offX = -0.5 * (s.width - s.fw)
    s.offY = -0.5 * (s.height - s.fh)
    s.ow, s.oh = s.fw, s.fh
end

local function setFrame(s, t)
    s.frame = t
    if t then
        local rot = t.rotated == "true"
        local dw, dh = t.width, t.height
        if rot then dw, dh = dh, dw end
        s.fw = t.frameWidth or dw
        s.fh = t.frameHeight or dh
    end
end

-- animations -------------------------------------------------------
-- atl (optional): play this animation from another sheet with the same frames (the per-lane RGB copies)
local function animAdd(s, name, fr, fps, loop, ox, oy, atl)
    if #fr == 0 then return false end
    s.baseA = s.baseA or s.a
    s.anims[name] = { frames = fr, fps = fps or 24, loop = loop == true, ox = ox or 0, oy = oy or 0, atlas = atl }
    if not s.frame then
        setFrame(s, fr[1])
        s.ow, s.oh = s.fw, s.fh
        s.width, s.height = s.fw, s.fh
    end
    return true
end
local function animPlay(s, name, force)
    local a = s.anims[name]
    if not a then return false end
    if not force and s.cur == a and not s.animFinished then return true end
    s.cur, s.animName, s.animT, s.animFinished, s.idx = a, name, 0, false, 1
    s.a = a.atlas or s.baseA or s.a
    if s.isChar then s.offX, s.offY = a.ox, a.oy end
    setFrame(s, a.frames[1])
    return true
end
local function animUpdate(s, dt)
    local a = s.cur
    if not a then return end
    s.animT += dt
    local n = #a.frames
    local i = math.floor(s.animT * a.fps) + 1
    if i > n then
        if a.loop then
            i = (i - 1) % n + 1
        else
            i = n
            s.animFinished = true
        end
    end
    if i ~= s.idx then
        s.idx = i
        setFrame(s, a.frames[i])
    end
    -- a finished one-shot animation on a prop / lua sprite goes back to its idle animation
    if s.animFinished and not s.isChar and s.anims.idle and s.animName ~= "idle" and not s.noAutoIdle then
        animPlay(s, "idle", true)
    end
end

-- rendering ----------------------------------------------------------
local function same(s, key, v)
    local r = s._r
    if not r then r = {} s._r = r end
    if r[key] == v then return true end
    r[key] = v
    return false
end

local function renderObj(s)
    local g = s.gui
    if not g then return end
    -- video sprites take the video's own resolution once it has loaded, and stay hidden until then
    if s.kind == "video" and not s._res then
        if g.IsLoaded and g.Resolution.X > 0 and g.Resolution.Y > 0 then
            local r = g.Resolution
            s._res = true
            s.imgW, s.imgH, s.fw, s.fh = r.X, r.Y, r.X, r.Y
            updateHitbox(s)
        else
            if not same(s, "vis", false) then g.Visible = false end
            return
        end
    end
    if not s.added or not s.visible or s.alpha <= 0.002 or s.cam == nil then
        if not same(s, "vis", false) then g.Visible = false end
        return
    end
    if not same(s, "vis", true) then g.Visible = true end
    local cm = cams[s.cam]
    local scx, scy = 0, 0
    if s.cam == "game" then scx, scy = cm.scrollX * s.sfx, cm.scrollY * s.sfy end
    local sx, sy = s.scaleX, s.scaleY
    local asx, asy = math.abs(sx), math.abs(sy)
    local bx, by = s.x - s.offX - scx, s.y - s.offY - scy
    local k = s.kind
    if g.ZIndex ~= s.z then g.ZIndex = s.z end

    if k == "text" then
        local z = cm.zoom
        local tw, th = s.tw or 300, (s.tsize or 16) * 1.3 * (s.lines or 1)
        g.Position = UDim2.fromOffset(GW / 2 + (bx - GW / 2) * z, GH / 2 + (by - GH / 2) * z)
        if not same(s, "tx", s.text) then g.Text = s.text end
        g.Size = UDim2.fromOffset(tw * z, th * z)
        g.TextSize = math.max(1, math.min(100, (s.tsize or 16) * z))
        g.TextColor3 = s.tcolor or Color3.new(1, 1, 1)
        g.TextXAlignment = s.talign or Enum.TextXAlignment.Center
        g.Font = s.tfont or Enum.Font.GothamBold
        g.TextTransparency = 1 - s.alpha
        local bs = s.tborder or 0
        g.TextStrokeTransparency = bs > 0 and (1 - s.alpha) or 1
        g.TextStrokeColor3 = s.tbcolor or Color3.new(0, 0, 0)
        g.Rotation = s.angle
        return
    end

    if k == "bar" then
        local w, h = s.width, s.height
        local z = cm.zoom
        g.Size = UDim2.fromOffset((w + 10) * z, (h + 10) * z)
        g.Position = UDim2.fromOffset(GW / 2 + (bx + w / 2 - GW / 2) * z, GH / 2 + (by + h / 2 - GH / 2) * z)
        g.Rotation = s.angle
        g.BackgroundTransparency = 1 - s.alpha
        if s.update then s.update(s) end
        return
    end

    local w, h, fx, fy, rot = 1, 1, 0, 0, false
    if k == "graphic" then
        w, h = s.gw, s.gh
    elseif s.frame then
        local t = s.frame
        w, h, fx, fy, rot = t.width, t.height, t.frameX or 0, t.frameY or 0, t.rotated == "true"
    else
        w, h = s.imgW, s.imgH
    end
    local dw, dh = w, h
    if rot then dw, dh = h, w end
    local relx = -fx + dw / 2 - s.ow / 2
    local rely = -fy + dh / 2 - s.oh / 2
    if s.flipX then relx = -relx end
    relx, rely = relx * sx, rely * sy
    if s.angle ~= 0 then
        local r = math.rad(s.angle)
        local c, sn = math.cos(r), math.sin(r)
        relx, rely = relx * c - rely * sn, relx * sn + rely * c
    end
    local cx, cy = bx + s.ow / 2 + relx, by + s.oh / 2 + rely
    -- strums re-center every frame around the resting arrow (Flixel's centerOffsets), so the bigger confirm glow stays put
    if s.keepCenter then
        cx += (s.width - s.fw * asx) / 2
        cy += (s.height - s.fh * asy) / 2
    end
    local z = cm.zoom
    g.Position = UDim2.fromOffset(GW / 2 + (cx - GW / 2) * z, GH / 2 + (cy - GH / 2) * z)
    if rot then g.Size = UDim2.fromOffset(w * asy * z, h * asx * z) else g.Size = UDim2.fromOffset(w * asx * z, h * asy * z) end
    local rotation = s.angle + (rot and (s.flipX and 90 or -90) or 0)
    if g.Rotation ~= rotation then g.Rotation = rotation end

    if k == "graphic" then
        g.BackgroundTransparency = 1 - s.alpha
        if s.color then g.BackgroundColor3 = s.color end
    elseif k == "video" then
        -- nothing to draw per frame
    elseif s.img then
        local img, t, atl = s.img, s.frame, s.a
        if not t or not atl then return end
        -- a turned sprite can't be clipped, so it falls back to cutting the frame with ImageRect
        -- (getgenv().MOTL_FLIPRECT = true does the same for mirrored sprites, in case a device mirrors the clip window wrongly)
        local mode = (s.angle ~= 0 or (s.flipX and FLIPRECT)) and 2 or 1
        if s._m ~= mode then
            s._m, s._a = mode, nil
            s._drawn = nil
            g.ClipsDescendants = mode == 1
            if mode == 1 then
                img.ImageRectOffset, img.ImageRectSize = Vector2.zero, Vector2.zero
            else
                img.Position, img.Size = UDim2.new(), UDim2.fromScale(1, 1)
            end
        end
        if mode == 1 then
            local kx, ky = asx * z, asy * z -- screen pixels per sheet pixel
            local flip = s.flipX
            local isx, isy = atl.W * kx * (flip and -1 or 1), atl.H * ky
            local ipx, ipy = flip and (t.x + t.width) * kx or -t.x * kx, -t.y * ky
            if s._a ~= isx or s._b ~= isy or s._c ~= ipx or s._d ~= ipy then
                s._a, s._b, s._c, s._d = isx, isy, ipx, ipy
                img.Size = UDim2.fromOffset(isx, isy)
                img.Position = UDim2.fromOffset(ipx, ipy)
            end
            if s._im ~= atl.image then
                s._im = atl.image
                img.Image = atl.image
            end
        elseif s._drawn ~= t or s._flip ~= s.flipX or s._im ~= atl.image then
            s._drawn, s._flip, s._im = t, s.flipX, atl.image
            draw(img, atl, t, s.flipX)
        end
        local ti = 1 - s.alpha
        if s._ti ~= ti then
            s._ti = ti
            img.ImageTransparency = ti
        end
        local tint = s.tint or Color3.new(1, 1, 1)
        if s._tint ~= tint then
            s._tint = tint
            img.ImageColor3 = tint
        end
        local pix = s.antialiasing == false
        if s._pix ~= pix then
            s._pix = pix
            img.ResampleMode = pix and Enum.ResamplerMode.Pixelated or Enum.ResamplerMode.Default
        end
    else
        local ti = 1 - s.alpha
        if s._ti ~= ti then
            s._ti = ti
            g.ImageTransparency = ti
        end
        local tint = s.tint or Color3.new(1, 1, 1)
        if s._tint ~= tint then
            s._tint = tint
            g.ImageColor3 = tint
        end
        local pix = s.antialiasing == false
        if s._pix ~= pix then
            s._pix = pix
            g.ResampleMode = pix and Enum.ResamplerMode.Pixelated or Enum.ResamplerMode.Default
        end
        if s.frame and s.a then
            if s._drawn ~= s.frame or s._flip ~= s.flipX or s._im ~= s.a.image then
                s._drawn, s._flip, s._im = s.frame, s.flipX, s.a.image
                draw(g, s.a, s.frame, s.flipX)
            end
        elseif not s._img and s.imgUrl then
            s._img = true
            g.Image = s.imgUrl
        end
    end
end

--------------------------------------------------------------------
-- engine state
--------------------------------------------------------------------
local S = {}           -- song/play state
local named = {}       -- special objects reachable from Lua by name (boyfriend, iconP1, healthBar...)
local scripts = {}     -- loaded lua scripts {name, env}
local callOnLuas

--------------------------------------------------------------------
-- chart + conductor, characters, notes/input, HUD, Psych Lua API, main loop
--------------------------------------------------------------------
local UIS = game:GetService("UserInputService")
local SoundService = game:GetService("SoundService")
local Function_Stop = "##PSYCHLUA_FUNCTIONSTOP"
local Function_Continue = "##PSYCHLUA_FUNCTIONCONTINUE"
local Function_StopLua = "##PSYCHLUA_FUNCTIONSTOPLUA"
local G
do
    local okE, ge = pcall(function() return getgenv and getgenv() end)
    if okE and type(ge) == "table" then
        G = ge
    else
        local okG, f = pcall(getfenv)
        G = (okG and type(f) == "table") and f or _G
    end
end

local DIRS = { "LEFT", "DOWN", "UP", "RIGHT" }
local NOTE_PFX = { "purple", "blue", "green", "red" }
local LANE_COL = { Color3.fromRGB(194, 75, 153), Color3.fromRGB(0, 255, 255), Color3.fromRGB(18, 250, 5), Color3.fromRGB(249, 57, 63) }
local KEYMAP = {
    [Enum.KeyCode.D] = 0, [Enum.KeyCode.F] = 1, [Enum.KeyCode.J] = 2, [Enum.KeyCode.K] = 3,
    [Enum.KeyCode.Left] = 0, [Enum.KeyCode.Down] = 1, [Enum.KeyCode.Up] = 2, [Enum.KeyCode.Right] = 3,
}
local HIT_WINDOW = 166
local api = {}
local startCountdown, runEvent, finish

local function fmtSong(s) return (tostring(s):lower():gsub(" ", "-")) end
local function json(p) return Http:JSONDecode((rd(p):gsub("^\239\187\191", ""))) end
local function lerp(a, b, t) return a + (b - a) * t end
local zBack, zFront = 0, 0

--------------------------------------------------------------------
-- object helpers
--------------------------------------------------------------------
local function setImage(s, name)
    local p = "images/" .. norm(name) .. ".png"
    if not has(p) then warnf("missing image", name) return false end
    s.imgUrl = url(p)
    s.imgW, s.imgH = pngSize(p)
    s.fw, s.fh, s.ow, s.oh, s.width, s.height = s.imgW, s.imgH, s.imgW, s.imgH, s.imgW, s.imgH
    return true
end
local function setGraphic(s, w, h, color)
    s.kind, s.gw, s.gh, s.color = "graphic", w, h, color
    s.fw, s.fh, s.ow, s.oh, s.width, s.height = w, h, w, h, w, h
end
local function newText(tag, text, x, y, w, size, z)
    local s = newObj(tag, "text")
    s.text, s.x, s.y, s.tw, s.tsize, s.z, s.cam = tostring(text), x, y, w, size or 16, z or 3000, "hud"
    return s
end
local function newSound(p, vol, looped)
    if not has(p) then return nil end
    local snd = Instance.new("Sound")
    snd.SoundId, snd.Volume, snd.Looped = url(p), vol or 1, looped or false
    snd.Parent = SoundService
    S.sounds[#S.sounds + 1] = snd
    pcall(function() ContentProvider:PreloadAsync({ snd }) end)
    return snd
end

--------------------------------------------------------------------
-- property access (Psych "obj.prop" paths)
--------------------------------------------------------------------
local PROPMAP = { scale = { x = "scaleX", y = "scaleY" }, scrollFactor = { x = "sfx", y = "sfy" }, offset = { x = "offX", y = "offY" } }
local function groupFor(n)
    if n == "strumLineNotes" then return S.strums end
    if n == "opponentStrums" then return S.opp end
    if n == "playerStrums" then return S.ply end
    if n == "unspawnNotes" or n == "notes" then return S.notes end
end
-- Psych note field names -> this engine's note fields
local NOTEKEY = { noteType = "ntype", noAnimation = "noAnim", mustPress = "must", strumTime = "t", sustainLength = "sus",
    gfNote = "gf", isSustainNote = "isSus", noteData = "lane" }
local function resolve(path)
    local parts = {}
    for p in tostring(path):gmatch("[^%.]+") do parts[#parts + 1] = p end
    local first = table.remove(parts, 1)
    local o = sprites[first] or named[first]
    local g = groupFor(first)
    if g and parts[1] then
        local idx = parts[1]:match("^members%[(%d+)%]$")
        if idx then o = g[tonumber(idx) + 1] table.remove(parts, 1) end
    end
    if not o then return nil, first end
    local key = parts[1]
    if key and parts[2] and PROPMAP[key] then key = PROPMAP[key][parts[2]] or key end
    if key == "animation" and parts[2] == "curAnim" then
        key = (parts[3] == "name") and "animName" or "__finished"
    end
    if g == S.notes then key = NOTEKEY[key] or key end
    return o, key
end
local function getProp(path)
    -- "<group>.length" (unspawnNotes.length, strumLineNotes.length, ...)
    local gname = tostring(path):match("^(%w+)%.length$")
    if gname then
        local grp = groupFor(gname)
        if grp then return #grp end
    end
    local o, key = resolve(path)
    if not o then return S[key] end
    if o == S.hb and key == "percent" then return S.health * 50 end
    if not key then return o end
    if key == "__finished" then return o.cur == nil or o.animFinished == true end
    if key == "isSus" then return false end
    if key == "width" and o.fw then return o.fw * math.abs(o.scaleX or 1) end
    if key == "height" and o.fh then return o.fh * math.abs(o.scaleY or 1) end
    return o[key]
end
local function setProp(path, v)
    local o, key = resolve(path)
    if not o then S[key] = v return end
    if not key then return end
    if key == "isSus" then
        if v == false then o.sus = 0 end
        return
    end
    if key == "__finished" then return end
    if key == "color" and type(v) == "number" then v = Color3.fromRGB(v // 65536 % 256, v // 256 % 256, v % 256) end
    if key == "cameras" then return end
    o[key] = v
end

--------------------------------------------------------------------
-- tweens / timers / camera effects
--------------------------------------------------------------------
local function startTween(tag, path, to, dur, ease)
    local from = getProp(path)
    if type(from) ~= "number" then from = 0 end
    tweens[tag] = { path = path, from = from, to = to, t = 0, dur = math.max(dur or 0, 0.0001), ease = easeFn(ease) }
end
local function overlay(cm)
    if not cm.ov then
        local f = make("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0, ZIndex = 100000 }, cm.clip)
        cm.ov = { frame = f, a = 0, from = 0, to = 0, t = 0, dur = 0 }
    end
    return cm.ov
end
local function camFx(cm, color, from, to, dur)
    local o = overlay(cm)
    o.frame.BackgroundColor3 = hexColor(color)
    o.from, o.to, o.t, o.dur = from, to, 0, math.max(dur, 0.0001)
end
local function updateFx(dt)
    for _, cm in pairs(cams) do
        local o = cm.ov
        if o and o.t < o.dur then
            o.t += dt
            o.frame.BackgroundTransparency = 1 - lerp(o.from, o.to, math.min(1, o.t / o.dur))
        end
        local pos = UDim2.fromOffset(cm.x, cm.y)
        if cm.shake and cm.shake.t < cm.shake.dur then
            local sh = cm.shake
            sh.t += dt
            pos = UDim2.fromOffset(cm.x + (math.random() - 0.5) * 2 * sh.amp * GW, cm.y + (math.random() - 0.5) * 2 * sh.amp * GH)
        end
        cm.zf.Position = pos
        cm.zf.Rotation = cm.angle
    end
end

--------------------------------------------------------------------
-- chart / conductor
--------------------------------------------------------------------
local function loadChart(song, diff)
    local base = "data/" .. fmtSong(song) .. "/"
    local f = base .. fmtSong(song) .. ((diff and diff ~= "") and ("-" .. fmtSong(diff)) or "") .. ".json"
    if not has(f) then f = base .. fmtSong(song) .. ".json" end
    local j = json(f)
    return j.song or j
end
local function addEvents(list)
    for _, e in ipairs(list or {}) do
        for _, ev in ipairs(e[2] or {}) do
            S.events[#S.events + 1] = { t = e[1], name = ev[1], v1 = ev[2] or "", v2 = ev[3] or "" }
        end
    end
end
local function buildChart(song, name)
    local bpm = song.bpm
    local t, step = 0, 0
    S.segs = { { t = 0, step = 0, sc = 15000 / bpm } }
    S.songSpeed = song.speed or 1
    S.noteTypes, S.eventNames = {}, {}
    for si, sec in ipairs(song.notes or {}) do
        if sec.changeBPM and sec.bpm and sec.bpm ~= bpm then
            bpm = sec.bpm
            S.segs[#S.segs + 1] = { t = t, step = step, sc = 15000 / bpm }
        end
        S.sections[si] = { t = t, must = sec.mustHitSection, gf = sec.gfSection }
        for _, n in ipairs(sec.sectionNotes or {}) do
            local must = sec.mustHitSection
            if n[2] > 3 then must = not must end
            local nt = type(n[4]) == "string" and n[4] or ""
            if nt ~= "" then S.noteTypes[nt] = true end
            S.notes[#S.notes + 1] = { t = n[1], lane = n[2] % 4, must = must, sus = math.max(tonumber(n[3]) or 0, 0),
                ntype = nt, gf = (sec.gfSection and n[2] <= 3) or false }
        end
        local beats = sec.sectionBeats or 4
        t += beats * 60000 / bpm
        step += beats * 4
    end
    table.sort(S.notes, function(a, b) return a.t < b.t end)
    for i, n in ipairs(S.notes) do n.id = i - 1 end
    addEvents(song.events)
    local ep = "data/" .. fmtSong(name) .. "/events.json"
    if has(ep) then
        local ok, ej = pcall(json, ep)
        if ok then addEvents((ej.song or ej).events) end
    end
    table.sort(S.events, function(a, b) return a.t < b.t end)
    for _, e in ipairs(S.events) do S.eventNames[e.name] = true end
end
local function stepAt(pos)
    local seg = S.segs[1]
    for i = #S.segs, 1, -1 do
        if S.segs[i].t <= pos then seg = S.segs[i] break end
    end
    return seg.step + (pos - seg.t) / seg.sc, seg
end

--------------------------------------------------------------------
-- characters
--------------------------------------------------------------------
local function makeChar(tag, name, x, y, isPlayer, isGf)
    local path = "characters/" .. norm(name) .. ".json"
    local j, placeholder
    if has(path) then
        j = json(path)
    elseif not isGf and has("characters/bf.json") then
        warnf("missing character", name, "- using characters/bf.json")
        j = json("characters/bf.json")
    else
        warnf("missing character", name, "- using an invisible placeholder")
        j = { animations = {}, image = "", healthicon = "face" }
        placeholder = true
    end
    local s = newObj(tag, "sprite")
    s.isChar, s.isPlayer, s.isGf, s.charName = true, isPlayer, isGf, name
    s.a = atlas(j.image or "characters/BOYFRIEND")
    if s.a then
        for _, an in ipairs(j.animations or {}) do
            local fr
            if an.indices and #an.indices > 0 then fr = framesIdx(s.a, an.name, an.indices) else fr = frames(s.a, an.name) end
            local off = an.offsets or { 0, 0 }
            animAdd(s, an.anim, fr, an.fps or 24, an.loop, off[1], off[2])
        end
    elseif not placeholder then
        warnf("missing character image", tostring(j.image))
    end
    local sc = j.scale or 1
    s.scaleX, s.scaleY = sc, sc
    updateHitbox(s)
    local f = j.flip_x and true or false
    s.flipX = isPlayer and not f or (not isPlayer and f)
    s.singDur, s.camPos, s.icon, s.hbColor = j.sing_duration or 4, j.camera_position or { 0, 0 }, j.healthicon or "face", j.healthbar_colors
    s.holdTimer, s.danced, s.specialAnim = 0, false, false
    s.danceEvery = isGf and 1 or 2
    local po = j.position or { 0, 0 }
    s.po = po
    s.x, s.y = x + po[1], y + po[2]
    s.z = isGf and 600 or (isPlayer and 620 or 610)
    if placeholder then s.visible = false end
    sprites[tag] = nil
    named[tag] = s
    attach(s)
    animPlay(s, s.anims.idle and "idle" or (s.anims.danceLeft and "danceLeft" or next(s.anims) or ""), true)
    return s
end
local function charDance(c)
    if not c or c.specialAnim then return end
    if c.animName and c.animName:sub(1, 4) == "sing" then return end
    if c.anims.danceLeft and c.anims.danceRight then
        c.danced = not c.danced
        animPlay(c, c.danced and "danceRight" or "danceLeft", true)
    elseif c.anims.idle then
        animPlay(c, "idle", true)
    end
end
local function singChar(c, lane, miss)
    if not c then return end
    local an = "sing" .. DIRS[lane + 1] .. (miss and "miss" or "")
    if c.anims[an] then
        animPlay(c, an, true)
        c.holdTimer, c.specialAnim = 0, false
    end
end
local function updateChar(c, dt)
    if not c then return end
    local name = c.animName or ""
    if name:sub(1, 4) == "sing" then
        c.holdTimer += dt
        local thr = (S.stepCrochet or 150) * 0.0011 * c.singDur
        local keyDown = c.isPlayer and not S.botplay and (S.keys[1] or S.keys[2] or S.keys[3] or S.keys[4])
        -- back to idle once the hold time is up, or as soon as the sing animation has finished and nothing is holding
        -- it (a held note / sustain resets holdTimer every frame, so it stays on its last frame)
        if not keyDown and (c.holdTimer >= thr or (c.animFinished and c.holdTimer > 0.05)) then
            c.holdTimer = 0
            c.specialAnim = false
            charDance(c)
        end
    elseif c.animFinished and (c.specialAnim or (name ~= "idle" and name:sub(1, 5) ~= "dance" and c.cur and not c.cur.loop)) then
        -- any other one-shot animation (hey, scared, WHAT, taunts...) returns to idle when it ends
        c.specialAnim = false
        charDance(c)
    end
end

--------------------------------------------------------------------
-- stage + scripts
--------------------------------------------------------------------
local function loadStage(name)
    local st = { defaultZoom = 0.9, boyfriend = { 770, 100 }, girlfriend = { 400, 130 }, opponent = { 100, 100 },
        camera_boyfriend = { 0, 0 }, camera_opponent = { 0, 0 }, camera_girlfriend = { 0, 0 } }
    local jp = "stages/" .. norm(name) .. ".json"
    if has(jp) then
        for k, v in pairs(json(jp)) do st[k] = v end
    else
        warnf("missing stage json", name)
    end
    S.stage = st
    S.defaultCamZoom = st.defaultZoom
    S.cameraSpeed = st.camera_speed or 1
    cams.game.zoom = st.defaultZoom
end
local function makeEnv(sc)
    local env = {}
    sc.env = env
    env.Function_Stop, env.Function_Continue, env.Function_StopLua = Function_Stop, Function_Continue, Function_StopLua
    env.close = function() sc.closed = true end
    -- Roblox has no os.getenv; scripts use USERNAME for the player's name
    env.os = setmetatable({ getenv = function(k)
        if k == "USERNAME" or k == "USER" then
            local lp = game:GetService("Players").LocalPlayer
            return lp and lp.Name or nil
        end
        return nil
    end }, { __index = os })
    return setmetatable(env, { __index = function(_, k)
        local v = api[k]
        if v ~= nil then return v end
        return G[k]
    end })
end
local function loadScript(path)
    if not has(path) then return end
    for _, sc in ipairs(scripts) do if sc.name == path then return end end
    local fn, err = loadstring(rd(path), "@" .. path)
    if not fn then warnf("script compile error", path, err) return end
    local sc = { name = path }
    scripts[#scripts + 1] = sc
    setfenv(fn, makeEnv(sc))
    local ok, e = pcall(fn)
    if not ok then warnf("script error", path, e) sc.closed = true return end

    -- find calls to functions this engine doesn't implement; stub them so the script keeps going
    local KW = { ["if"] = 1, ["while"] = 1, ["for"] = 1, ["function"] = 1, ["return"] = 1, ["and"] = 1, ["or"] = 1,
        ["not"] = 1, ["until"] = 1, ["elseif"] = 1, ["in"] = 1, ["then"] = 1, ["do"] = 1, ["end"] = 1, ["local"] = 1 }
    local missing, order, lineNo = {}, {}, 0
    local source = rd(path)
    local defined = {}
    for name in source:gmatch("function%s+([%a_][%w_]*)") do defined[name] = true end
    for name in source:gmatch("local%s+([%a_][%w_]*)") do defined[name] = true end
    for name in source:gmatch("([%a_][%w_]*)%s*=%s*function") do defined[name] = true end
    for params in source:gmatch("function%s*[%w_%.:]*%s*%(([^%)]*)%)") do
        for name in params:gmatch("[%a_][%w_]*") do defined[name] = true end
    end
    for line in (source .. "\n"):gmatch("(.-)\r?\n") do
        lineNo += 1
        line = line:gsub("%-%-.*$", ""):gsub('"[^"]*"', '""'):gsub("'[^']*'", "''")
        for name in (" " .. line):gmatch("[^%w_%.:]([%a_][%w_]*)%s*%(") do
            if not KW[name] and not missing[name] and not defined[name] and rawget(sc.env, name) == nil
                and api[name] == nil and G[name] == nil then
                missing[name] = lineNo
                order[#order + 1] = name
            end
        end
    end
    if #order > 0 then
        local parts = {}
        for i, name in ipairs(order) do
            rawset(sc.env, name, function() end)
            if i <= 15 then parts[#parts + 1] = name .. " (line " .. missing[name] .. ")" end
        end
        warnf(path, "uses unsupported functions, stubbed:", table.concat(parts, ", "))
    end

    local oc = rawget(sc.env, "onCreate")
    if type(oc) == "function" then
        local ok2, e2 = pcall(oc)
        if not ok2 then warnf(path, "onCreate", e2) end
    end
end
local function listLua(dir)
    local out = {}
    if not listfiles then return out end
    local ok, res = pcall(listfiles, BASE .. dir)
    if not ok then return out end
    for _, f in ipairs(res) do
        f = f:gsub("\\", "/")
        if f:sub(-4) == ".lua" then
            local i = f:find(BASE, 1, true)
            out[#out + 1] = i and f:sub(i + #BASE) or f
        end
    end
    return out
end
callOnLuas = function(ev, args, ignoreStops)
    local ret = Function_Continue
    for _, sc in ipairs(scripts) do
        if not sc.closed then
            local f = rawget(sc.env, ev)
            if type(f) == "function" then
                local ok, r = pcall(f, table.unpack(args or {}, 1, 6))
                if not ok then
                    warnf(sc.name, ev, r)
                elseif r == Function_StopLua then
                    sc.closed = true
                elseif r == Function_Stop and not ignoreStops then
                    ret = Function_Stop
                end
            end
        end
    end
    return ret
end

--------------------------------------------------------------------
-- HUD: strums, health bar, icons, score text
--------------------------------------------------------------------
local noteAtlas
-- the first sheet that has its recolored lane copies installed wins, otherwise the first one that exists
local function pickAtlas(cands)
    local first
    for _, nm in ipairs(cands) do
        local a = atlas(nm)
        if a then
            if a.native or rgbAtlas(a, 0) then return a end
            first = first or a
        end
    end
    return first
end
-- strum x for a lane. Middlescroll (default): your four arrows sit in the middle, the opponent's are dimmed at the sides.
local function strumPos(lane, ply)
    if S.middle then
        if ply then return 416 + lane * 112, 50 end
        return (lane < 2 and 50 + lane * 112 or 1006 + (lane - 2) * 112), 50
    end
    return (ply and 690 or 50) + lane * 112, 50
end
local function buildStrums()
    noteAtlas = pickAtlas({ "noteOG", "noteskins/noteOG", "noteskins/note_assets", "note_assets" })
    S.rgbOk = false
    if not noteAtlas then
        warnf("note_assets sheet not found (images/note_assets.png), using plain squares")
    else
        S.rgbOk = laneSheet(noteAtlas, 0) ~= nil
        infof("arrows:", noteAtlas.name, #noteAtlas.subs, "frames,", S.rgbOk and "RGB lane colors on" or "RGB copies missing")
        if S.rgbOk then
            for lane = 0, 3 do
                local la = laneSheet(noteAtlas, lane)
                if la then preload(la.image) end
            end
        else
            warnf("images/rgb/" .. noteAtlas.name:match("[^/]+$") .. "_0..3.png not found: install the rgb pack so arrows get the 0.7.3 colors")
        end
    end
    for i = 0, 7 do
        local lane, ply = i % 4, i >= 4
        local s = newObj("__strum" .. i, "sprite")
        s.cam, s.z, s.lane, s.isPly, s.keepCenter = "hud", 800, lane, ply, true
        if noteAtlas then
            s.a = noteAtlas
            local nm = DIRS[lane + 1]:lower()
            local la = laneSheet(noteAtlas, lane)
            if la == noteAtlas then la = nil end -- natively colored sheet: same image, nothing to swap
            -- 0.7.3 only runs the RGB shader on press / confirm, the resting arrow keeps its baked gray look
            animAdd(s, "static", frames(noteAtlas, "arrow" .. DIRS[lane + 1]), 24, false)
            animAdd(s, "pressed", frames(noteAtlas, nm .. " press"), 24, false, 0, 0, la)
            animAdd(s, "confirm", frames(noteAtlas, nm .. " confirm"), 24, false, 0, 0, la)
            animPlay(s, "static", true)
        end
        if not s.frame then setGraphic(s, 160, 160, LANE_COL[lane + 1]) end
        s.scaleX, s.scaleY = 0.7, 0.7
        updateHitbox(s)
        s.x, s.y = strumPos(lane, ply)
        if S.middle and not ply then s.alpha = 0.35 end
        attach(s)
        S.strums[i + 1] = s
        local grp = ply and S.ply or S.opp
        grp[lane + 1] = s
    end
end

-- note splashes (0.7.3): sheet + offsets file. Line 1 of images/<skin>.txt is the animation name, line 2 the min / max fps,
-- then one "x y" offset per color per animation variant.
local function loadSplash(chart)
    S.splash = nil
    if not S.splashOn then return end
    local cands = {}
    if type(chart.splashSkin) == "string" and chart.splashSkin ~= "" then cands[#cands + 1] = chart.splashSkin end
    for _, c in ipairs({ "splashOG", "noteSplashes-diamond", "noteSplashes", "noteSplashes/noteSplashes" }) do cands[#cands + 1] = c end
    local a, skin
    for _, c in ipairs(cands) do
        local x = atlas(c)
        if x and (x.native or rgbAtlas(x, 0)) then a, skin = x, c break end
    end
    if not a then
        infof("note splashes off: images/notesplashes-diamond.png and images/rgb/notesplashes-diamond_0..3.png not found")
        return
    end
    local cfg = { minFps = 22, maxFps = 26, offsets = {} }
    local txt = "images/" .. (a.base or norm(skin)) .. ".txt"
    if has(txt) then
        local text = rd(txt)
        if not text:find("<SubTexture", 1, true) then
            local lines = {}
            for line in text:gmatch("[^\r\n]+") do lines[#lines + 1] = line end
            if lines[1] and lines[1]:match("%S") then cfg.anim = lines[1]:match("^%s*(.-)%s*$") end
            local f1, f2 = (lines[2] or ""):match("(-?[%d%.]+)%s+(-?[%d%.]+)")
            if f1 then cfg.minFps, cfg.maxFps = tonumber(f1), tonumber(f2) end
            for i = 3, #lines do
                local ox, oy = lines[i]:match("(-?[%d%.]+)%s+(-?[%d%.]+)")
                if ox then cfg.offsets[#cfg.offsets + 1] = { tonumber(ox), tonumber(oy) } end
            end
        end
    end
    if not cfg.anim then
        for _, t in ipairs(a.subs) do
            local p = t.name:match("^(.-) purple %d+$")
            if p then cfg.anim = p break end
        end
    end
    if not cfg.anim then warnf("splash frames not recognised in", skin) return end
    if #cfg.offsets == 0 then cfg.offsets[1] = { -58, -55 } end
    local variants = 0
    while true do
        local v, okAll = variants + 1, true
        for c = 1, 4 do
            if #frames(a, cfg.anim .. " " .. NOTE_PFX[c] .. " " .. v) == 0 then okAll = false break end
        end
        if not okAll then break end
        variants = v
    end
    if variants == 0 then warnf("no splash animations named '" .. cfg.anim .. " <color> <n>' in", skin) return end
    for lane = 0, 3 do
        local la = laneSheet(a, lane)
        if la then preload(la.image) end
    end
    S.splash = { atlas = a, anim = cfg.anim, minFps = cfg.minFps, maxFps = cfg.maxFps, variants = variants, offsets = cfg.offsets }
    infof("splashes:", skin, variants, "variants,", cfg.minFps .. "-" .. cfg.maxFps, "fps")
end
local function spawnSplash(strum, lane)
    local sp = S.splash
    if not sp or not strum then return end
    local la = laneSheet(sp.atlas, lane)
    if not la then return end
    local variant = math.random(1, sp.variants)
    local fr = frames(la, sp.anim .. " " .. NOTE_PFX[lane + 1] .. " " .. variant)
    if #fr == 0 then return end
    local s = newObj("__splash", "sprite")
    s.a = la
    s.cam, s.z, s.alpha = "hud", 820, 0.6
    animAdd(s, "s", fr, math.random(sp.minFps, sp.maxFps), false)
    animPlay(s, "s", true)
    local off = sp.offsets[((variant - 1) * 4 + lane) % #sp.offsets + 1]
    -- Psych: setPosition(strum.x - swagWidth * 0.95, strum.y - swagWidth), offset = 10 + the file's offset
    s.x, s.y = strum.x - 112 * 0.95, strum.y - 112
    s.offX, s.offY = 10 + off[1], 10 + off[2]
    attach(s)
    S.splashes[#S.splashes + 1] = s
end
local function sheet(path)
    local W, H = pngSize(path)
    local k = texScale(W, H)
    local n = math.max(1, math.floor(W / H + 0.5))
    local fr = {}
    for i = 1, n do fr[i] = { x = (i - 1) * W / n, y = 0, width = W / n, height = H } end
    local img = url(path)
    local rx, ry = loadedRatio(img, W, H, path)
    return { image = img, W = W, H = H, rx = rx, ry = ry }, fr
end
local function makeIcon(tag, name)
    local s = newObj(tag, "sprite")
    local p
    for _, c in ipairs({ "images/icons/icon-" .. norm(name) .. ".png", "images/icons/" .. norm(name) .. ".png", "images/icons/icon-face.png" }) do
        if has(c) then p = c break end
    end
    s.cam, s.z = "hud", 710
    if p then
        s.a, s.sheet = sheet(p)
        setFrame(s, s.sheet[1])
        s.ow, s.oh = s.fw, s.fh
        updateHitbox(s)
    end
    attach(s)
    return s
end
local function parseColor(c, default)
    if type(c) == "table" then return Color3.fromRGB(c[1] or 255, c[2] or 255, c[3] or 255) end
    return default
end
local function buildHud()
    buildStrums()
    local hb = { x = 340, y = 640, width = 601, height = 18, alpha = 1, visible = true, angle = 0, flipX = false }
    S.hb = hb
    local bg = newObj("__hbbg", "graphic")
    local fg = newObj("__hbfg", "graphic")
    local dad, bf = named.dad, named.boyfriend
    setGraphic(bg, 601, 18, parseColor(dad.hbColor, Color3.fromRGB(255, 0, 0)))
    setGraphic(fg, 300, 18, parseColor(bf.hbColor, Color3.fromRGB(102, 255, 51)))
    for _, o in ipairs({ bg, fg }) do o.cam = "hud" attach(o) end
    bg.z, fg.z = 700, 701
    S.hbBg, S.hbFg = bg, fg
    named.healthBar = hb
    named.iconP1 = makeIcon("iconP1", bf.icon)
    named.iconP2 = makeIcon("iconP2", dad.icon)
    local st = newText("scoreTxt", "", 0, hb.y + 36, GW, 20, 720)
    st.tborder = 1
    attach(st)
    named.scoreTxt = st
end
local function judge(d)
    d = math.abs(d)
    if d <= 45 then return "sick", 350, 1 end
    if d <= 90 then return "good", 200, 0.667 end
    if d <= 135 then return "bad", 100, 0.333 end
    return "shit", 50, 0
end
local function updateHud(dt)
    local hb, bg, fg = S.hb, S.hbBg, S.hbFg
    if not hb then return end
    S.health = math.clamp(S.health, 0, 2)
    bg.x, bg.y = hb.x - 0.5, hb.y - 0.5
    fg.gw = 601 * S.health / 2
    -- the filled part turns around the middle of the whole bar, so angled / vertical bars stay together
    local d = (601 - fg.gw) / 2 * (hb.flipX and -1 or 1)
    local r = math.rad(hb.angle)
    fg.x = hb.x + 300 + d * math.cos(r) - fg.gw / 2
    fg.y = hb.y - 0.5 + d * math.sin(r)
    fg.ow = fg.gw
    for _, o in ipairs({ bg, fg }) do o.alpha, o.visible, o.angle = hb.alpha, hb.visible, hb.angle end
    local c = hb.x + 600 * (hb.flipX and S.health / 2 or (1 - S.health / 2))
    local p1, p2 = named.iconP1, named.iconP2
    for _, ic in ipairs({ p1, p2 }) do
        ic.scaleX = lerp(1, ic.scaleX, math.exp(-dt * 9))
        ic.scaleY = ic.scaleX
        updateHitbox(ic)
    end
    p1.x, p1.y = c + (150 * p1.scaleX - 150) / 2 - 26, hb.y - 75
    p2.x, p2.y = c - 75 * p2.scaleX - 52, hb.y - 75
    if p1.sheet then setFrame(p1, p1.sheet[(S.health < 0.4 and p1.sheet[2]) and 2 or 1]) end
    if p2.sheet then setFrame(p2, p2.sheet[(S.health > 1.6 and p2.sheet[2]) and 2 or 1]) end
    local acc = S.played > 0 and (S.total / S.played * 100) or 100
    named.scoreTxt.text = string.format("Score: %d | Misses: %d | Accuracy: %.1f%% | Combo: %d", S.score, S.misses, acc, S.combo)
end

--------------------------------------------------------------------
-- notes / input
--------------------------------------------------------------------
local function charOf(n)
    if n.gf then return named.gf end
    return n.must and named.boyfriend or named.dad
end
local function spawnNote(n)
    local s = newObj("__note", "sprite")
    s.cam, s.z = "hud", 810
    -- note skin: n.texture (set by note type scripts) if it exists, else the default note atlas
    local atl, plainImage = noteAtlas, false
    if n.texture and n.texture ~= "" then
        local ta = atlas(n.texture)
        if ta and #frames(ta, NOTE_PFX[n.lane + 1] .. "0") > 0 then
            atl = ta
        elseif has("images/" .. norm(n.texture) .. ".png") then
            plainImage = true
        end
    end
    local la = (atl == noteAtlas) and laneSheet(noteAtlas, n.lane) or nil -- lane sheet (recolored copy, or the native sheet itself)
    if plainImage then
        setImage(s, n.texture)
    elseif la and #frames(la, NOTE_PFX[n.lane + 1] .. "0") > 0 then
        s.a = la
        animAdd(s, "n", frames(la, NOTE_PFX[n.lane + 1] .. "0"), 24, true)
        animPlay(s, "n", true)
    elseif atl and atl == noteAtlas and #frames(atl, "arrow" .. DIRS[n.lane + 1]) > 0 then
        -- no RGB copies: use the gray resting arrow tinted with the lane color
        s.a = atl
        animAdd(s, "n", frames(atl, "arrow" .. DIRS[n.lane + 1]), 24, true)
        animPlay(s, "n", true)
        s.tint = LANE_COL[n.lane + 1]
    elseif atl and #frames(atl, NOTE_PFX[n.lane + 1] .. "0") > 0 then
        s.a = atl
        animAdd(s, "n", frames(atl, NOTE_PFX[n.lane + 1] .. "0"), 24, true)
        animPlay(s, "n", true)
    else
        setGraphic(s, 160, 160, LANE_COL[n.lane + 1])
    end
    s.scaleX, s.scaleY = n.scaleX or 0.7, n.scaleY or 0.7
    updateHitbox(s)
    if S.middle and not n.must then s.alpha = 0.35 end
    n.gui = s
    attach(s)
    if n.sus > 0 then
        local pfx = NOTE_PFX[n.lane + 1]
        local piece = la and frames(la, pfx .. " hold piece")[1]
        local cap = la and (frames(la, pfx .. " hold end")[1] or (pfx == "purple" and frames(la, "pruple end hold")[1]) or nil)
        local dim = (S.middle and not n.must) and 0.35 or 1
        if piece and cap then
            -- body: the hold piece stretched to length, then the end cap (both from the recolored sheet)
            local h = newObj("__sus", "sprite")
            h.a = la
            animAdd(h, "b", { piece }, 24, false)
            h.scaleX = 0.7
            h.cam, h.z, h.alpha = "hud", 805, 0.6 * dim
            local e = newObj("__susend", "sprite")
            e.a = la
            animAdd(e, "b", { cap }, 24, false)
            e.scaleX, e.scaleY = 0.7, 0.7
            updateHitbox(e)
            e.cam, e.z, e.alpha = "hud", 805, 0.6 * dim
            n.sg, n.se = h, e
            attach(h)
            attach(e)
        else
            local h = newObj("__sus", "graphic")
            setGraphic(h, 28, 10, LANE_COL[n.lane + 1])
            h.cam, h.z, h.alpha = "hud", 805, 0.6 * dim
            n.sg = h
            attach(h)
        end
    end
end
local function killNote(n, all)
    if n.gui then detach(n.gui, true) n.gui = nil end
    if all then
        if n.sg then detach(n.sg, true) n.sg = nil end
        if n.se then detach(n.se, true) n.se = nil end
    end
end
local function finishNote(n)
    n.done = true
    killNote(n, true)
end
local function strumOf(n) return S.strums[(n.must and 4 or 0) + n.lane + 1] end
local function hitNote(n, diff)
    n.hit = true
    local r, score, w = judge(diff)
    if n.must then
        S.score += score
        S.combo += 1
        S.hits += 1
        S.played += 1
        S.total += w
        S.health += 0.023
        if S.voices then S.voices.Volume = 1 end
        callOnLuas("goodNoteHit", { n.id, n.lane, n.ntype, false })
    else
        if S.voices then S.voices.Volume = 1 end
        callOnLuas("opponentNoteHit", { n.id, n.lane, n.ntype, false })
    end
    if not n.noAnim then singChar(charOf(n), n.lane, false) end
    local st = strumOf(n)
    if n.must and r == "sick" then spawnSplash(st, n.lane) end
    animPlay(st, "confirm", true)
    if n.must then st.resetT = nil else st.resetT = 0.15 end
    if n.sus > 0 then killNote(n, false) else finishNote(n) end
end
local function missNote(n)
    S.combo, S.misses = 0, S.misses + 1
    S.score -= 10
    S.played += 1
    S.health -= 0.0475
    if S.voices then S.voices.Volume = 0 end
    if not n.noAnim then singChar(named.boyfriend, n.lane, true) end
    callOnLuas("noteMiss", { n.id, n.lane, n.ntype, false })
    finishNote(n)
end
local function tryHit(lane)
    local pressed = false
    for i = S.ni, #S.notes do
        local n = S.notes[i]
        local d = n.t - S.pos
        if d > HIT_WINDOW then break end
        if n.must and n.lane == lane and not n.hit and not n.done and d >= -HIT_WINDOW then
            hitNote(n, d)
            pressed = true
            break
        end
    end
    if not pressed then animPlay(S.ply[lane + 1], "pressed", true) end
end
local function keyDown(lane)
    if S.keys[lane + 1] then return end
    S.keys[lane + 1] = true
    hitboxPress(lane, true)
    if S.started and not S.botplay then tryHit(lane) end
end
local function keyUp(lane)
    S.keys[lane + 1] = false
    hitboxPress(lane, false)
    local st = S.ply[lane + 1]
    if st and not S.botplay then animPlay(st, "static", true) end
end
local function updateNotes(dt)
    local pos, spd = S.pos, S.songSpeed
    local list = S.notes
    while list[S.ni] and list[S.ni].done do S.ni += 1 end
    for i = S.ni, #list do
        local n = list[i]
        local ahead = n.t - pos
        if ahead > 2000 / spd then break end
        if not n.done then
            local st = strumOf(n)
            if not n.hit and not n.gui then spawnNote(n) end
            if not n.hit then
                if n.must then
                    if -ahead > HIT_WINDOW then missNote(n)
                    elseif S.botplay and ahead <= 0 then hitNote(n, 0) end
                elseif ahead <= 0 then
                    hitNote(n, 0)
                end
            end
            if n.hit and n.sus > 0 and not n.done then
                local c = charOf(n)
                if pos >= n.t + n.sus then
                    finishNote(n)
                    if n.must and not S.botplay and not S.keys[n.lane + 1] then animPlay(st, "static", true) end
                elseif n.must and not S.botplay and not S.keys[n.lane + 1] then
                    animPlay(st, "static", true)
                    finishNote(n)
                else
                    if c then c.holdTimer = 0 end
                    if n.must then S.health += 0.004 * dt * 60 end
                    if n.must then st.resetT = nil else st.resetT = 0.15 end
                end
            end
            if not n.done then
                if n.gui then n.gui.x, n.gui.y = st.x, st.y + ahead * 0.45 * spd end
                local sg, se = n.sg, n.se
                if sg then
                    local from = math.max(n.t, pos)
                    local total = math.max(0, (n.t + n.sus - from) * 0.45 * spd)
                    local top = st.y + 56 + (from - pos) * 0.45 * spd
                    if se then
                        local body = math.max(0, total - se.height)
                        sg.visible = body > 0.5
                        if sg.visible then
                            sg.scaleY = body / sg.fh
                            updateHitbox(sg)
                            sg.x, sg.y = st.x + (st.width - sg.width) / 2, top
                        end
                        se.x, se.y = st.x + (st.width - se.width) / 2, top + body
                    else
                        sg.gw = 28
                        sg.gh = total
                        sg.x, sg.y = st.x + (st.width - 28) / 2, top
                        sg.ow, sg.oh = sg.gw, sg.gh
                    end
                end
            end
        end
    end
    for _, st in ipairs(S.strums) do
        if st.resetT then
            st.resetT -= dt
            if st.resetT <= 0 then st.resetT = nil animPlay(st, "static", true) end
        end
    end
    -- splashes live for one play of their animation
    local sps = S.splashes
    for i = #sps, 1, -1 do
        local sp = sps[i]
        if sp.animFinished or not sp.gui then
            detach(sp, true)
            table.remove(sps, i)
        end
    end
end

--------------------------------------------------------------------
-- events
--------------------------------------------------------------------
local function charByName(n)
    n = tostring(n):lower()
    if n == "gf" or n == "girlfriend" or n == "1" then return named.gf end
    if n == "dad" or n == "opponent" or n == "0" then return named.dad end
    return named.boyfriend
end
runEvent = function(name, v1, v2, t)
    v1, v2 = tostring(v1 or ""), tostring(v2 or "")
    if name == "Add Camera Zoom" then
        cams.game.zoom += tonumber(v1) or 0.015
        cams.hud.zoom += tonumber(v2) or 0.03
    elseif name == "Camera Follow Pos" then
        local x, y = tonumber(v1), tonumber(v2)
        S.camOverride = (x or y) and { x = x or 0, y = y or 0 } or nil
    elseif name == "Play Animation" then
        local c = charByName(v2)
        if c and c.anims[v1] then animPlay(c, v1, true) c.specialAnim = true end
    elseif name == "Hey!" then
        for _, c in ipairs({ named.boyfriend, named.gf }) do
            if c and c.anims.cheer then animPlay(c, "cheer", true) c.specialAnim = true end
        end
    elseif name == "Change Scroll Speed" then
        local mult, dur = tonumber(v1) or 1, tonumber(v2) or 0
        local target = (S.chartSpeed or 1) * mult
        if dur <= 0 then S.songSpeed = target else startTween("__scroll", "songSpeed", target, dur, "linear") end
    end
    if name == "Change Character" then
        -- value1: boyfriend / dad / gf (or 0 / 1 / 2), value2: character json name
        local which = v1:lower()
        local st = S.stage
        local tag, bx, by, isPlayer, isGf
        if which == "gf" or which == "girlfriend" or which == "2" then
            tag, bx, by, isPlayer, isGf = "gf", st.girlfriend[1], st.girlfriend[2], false, true
        elseif which == "dad" or which == "opponent" or which == "1" then
            tag, bx, by, isPlayer, isGf = "dad", st.opponent[1], st.opponent[2], false, false
        else
            tag, bx, by, isPlayer, isGf = "boyfriend", st.boyfriend[1], st.boyfriend[2], true, false
        end
        local old = named[tag]
        local lastAlpha, lastVisible = 1, true
        if old then
            lastAlpha, lastVisible = old.alpha, old.visible
            detach(old, true)
        end
        local c = makeChar(tag, v2, bx, by, isPlayer, isGf)
        c.alpha, c.visible = lastAlpha, lastVisible
        if not isGf and named.iconP1 and named.iconP2 then
            local iname = isPlayer and "iconP1" or "iconP2"
            local oldIcon = named[iname]
            detach(oldIcon, true)
            local ic = makeIcon(iname, c.icon)
            ic.alpha, ic.visible = oldIcon.alpha, oldIcon.visible
            named[iname] = ic
            local bar = isPlayer and S.hbFg or S.hbBg
            bar.color = parseColor(c.hbColor, bar.color)
        end
    end
    callOnLuas("onEvent", { name, v1, v2, t or S.pos })
end

--------------------------------------------------------------------
-- Psych Lua API
--------------------------------------------------------------------
local function syncGlobals()
    api.curStep, api.curBeat, api.curSection = S.step, S.beat, S.curSection
    api.crochet, api.stepCrochet, api.bpm, api.curBpm = S.crochet, S.stepCrochet, 60000 / (S.crochet or 600), 60000 / (S.crochet or 600)
    api.scrollSpeed, api.songLength = S.songSpeed, S.length or 0
    api.songName, api.difficultyName, api.isStoryMode = S.songName, S.diffName or "", false
    api.screenWidth, api.screenHeight = GW, GH
    api.downscroll, api.middlescroll, api.botPlay = false, S.middle == true, S.botplay
end
local function tagged(tag) return sprites[tag] or named[tag] end
local function parseIdx(str)
    local out = {}
    for n in tostring(str):gmatch("%-?%d+") do out[#out + 1] = tonumber(n) end
    return out
end
-- addLuaScript("stages/Name"): load another script (a stage swap mid-song); Psych runs its onCreate
api.addLuaScript = function(path)
    local p = tostring(path):gsub("%.lua$", "")
    local dir, file = p:match("^(.-)/?([^/]+)$")
    dir = dir ~= "" and (dir .. "/") or ""
    for _, cand in ipairs({ dir .. file .. ".lua", dir .. norm(file) .. ".lua" }) do
        if has(cand) then loadScript(cand) return end
    end
    warnf("addLuaScript: script not found", path)
end
-- Haxe isn't available. The one snippet mods use for stage swaps (StageData.getStageFile('X') -> positions / zoom /
-- camera offsets) is understood natively; everything else is ignored.
api.runHaxeCode = function(code)
    local n = tostring(code):match("getStageFile%(%s*['\"]([^'\"]+)['\"]")
    if not n then return end
    local jp = "stages/" .. norm(n) .. ".json"
    if not has(jp) then warnf("stage json not found for", n) return end
    local d = json(jp)
    if not S.stage then return end
    for k, v in pairs(d) do S.stage[k] = v end
    S.defaultCamZoom = d.defaultZoom or S.defaultCamZoom
    if d.defaultZoom then cams.game.zoom = d.defaultZoom end
    if d.camera_speed then S.cameraSpeed = d.camera_speed end
    local st = S.stage
    for tag, pos in pairs({ gf = st.girlfriend, dad = st.opponent, boyfriend = st.boyfriend }) do
        local c = named[tag]
        if c and pos then
            local po = c.po or { 0, 0 }
            c.x, c.y = pos[1] + po[1], pos[2] + po[2]
        end
    end
    if named.gf then named.gf.visible = not st.hide_girlfriend end
end
api.setLuaSpriteScrollFactor = function(tag, x, y) api.setScrollFactor(tag, x, y) end
local noops = { "addHaxeLibrary", "addCharacterToList", "precacheSound", "precacheMusic", "setHealthBarColors", "setTimeBarColors",
    "initSaveData", "flushSaveData", "setBlendMode", "loadScript", "setTextFont" }
for _, n in ipairs(noops) do api[n] = function() end end

api.debugPrint = function(...) print("[MOTL lua]", logf(...)) end
api.getProperty = getProp
api.setProperty = setProp
api.getPropertyFromGroup = function(g, i, p) return getProp(g .. ".members[" .. i .. "]." .. p) end
api.setPropertyFromGroup = function(g, i, p, v) setProp(g .. ".members[" .. i .. "]." .. p, v) end
api.getPropertyFromClass = function(_, p) return S[p] end
api.setPropertyFromClass = function(_, p, v) S[p] = v end
api.makeLuaSprite = function(tag, image, x, y)
    if sprites[tag] then api.removeLuaSprite(tag, true) end
    local s = newObj(tag, "sprite")
    s.x, s.y = x or 0, y or 0
    if image and image ~= "" then setImage(s, image) end
    sprites[tag] = s
end
api.makeAnimatedLuaSprite = function(tag, image, x, y)
    if sprites[tag] then api.removeLuaSprite(tag, true) end
    local s = newObj(tag, "sprite")
    s.x, s.y = x or 0, y or 0
    s.a = atlas(image)
    sprites[tag] = s
end
api.makeGraphic = function(tag, w, h, color)
    local s = sprites[tag]
    if s then setGraphic(s, w, h, hexColor(color)) end
end
api.addAnimationByPrefix = function(tag, name, prefix, fps, loop)
    local s = sprites[tag] or named[tag]
    if s and s.a then animAdd(s, name, frames(s.a, prefix), fps or 24, loop ~= false) end
end
api.addAnimationByIndices = function(tag, name, prefix, indices, fps, loop)
    local s = sprites[tag] or named[tag]
    if s and s.a then animAdd(s, name, framesIdx(s.a, prefix, parseIdx(indices)), fps or 24, loop == true) end
end
api.addAnimation = api.addAnimationByPrefix
api.addOffset = function(tag, anim, x, y)
    local s = tagged(tag)
    if s and s.anims[anim] then s.anims[anim].ox, s.anims[anim].oy = x, y end
end
api.objectPlayAnimation = function(tag, name, force)
    local s = tagged(tag)
    if s then animPlay(s, name, force) end
end
api.addLuaSprite = function(tag, front)
    local s = sprites[tag]
    if not s then return end
    if not s.ordered then
        if front then zFront += 1 s.z = 1000 + zFront else zBack += 1 s.z = 100 + zBack end
    end
    attach(s)
end
api.removeLuaSprite = function(tag, destroy)
    local s = sprites[tag]
    if s then detach(s, true) sprites[tag] = nil end
end
api.luaSpriteExists = function(tag) return sprites[tag] ~= nil end
api.setObjectCamera = function(tag, cam)
    local s = tagged(tag)
    if not s then return end
    s.cam = camName(cam)
    if s.added then attach(s) end
end
api.setScrollFactor = function(tag, x, y)
    local s = tagged(tag)
    if s then s.sfx, s.sfy = x, y end
end
api.scaleObject = function(tag, x, y, uh)
    local s = tagged(tag)
    if not s then return end
    s.scaleX, s.scaleY = x, y
    if uh ~= false then updateHitbox(s) end
end
api.updateHitbox = function(tag)
    local s = tagged(tag)
    if s then updateHitbox(s) end
end
api.screenCenter = function(tag, axis)
    local s = tagged(tag)
    if not s then return end
    local w, h = s.fw * math.abs(s.scaleX), s.fh * math.abs(s.scaleY)
    axis = tostring(axis or "xy"):lower()
    if axis:find("x") then s.x = (GW - w) / 2 end
    if axis:find("y") then s.y = (GH - h) / 2 end
end
api.makeLuaText = function(tag, text, width, x, y)
    sprites[tag] = newText(tag, text, x or 0, y or 0, width or 300, 16, 3000)
end
api.addLuaText = function(tag)
    local s = sprites[tag]
    if s then s.cam = s.cam or "hud" attach(s) end
end
api.removeLuaText = api.removeLuaSprite
api.setTextString = function(tag, t) local s = sprites[tag] if s then s.text = tostring(t) end end
api.setTextSize = function(tag, v) local s = sprites[tag] if s then s.tsize = v end end
api.setTextColor = function(tag, c) local s = sprites[tag] if s then s.tcolor = hexColor(c) end end
api.setTextBorder = function(tag, size, c) local s = sprites[tag] if s then s.tborder, s.tbcolor = size, hexColor(c) end end
api.setTextAlignment = function(tag, a)
    local s = sprites[tag]
    if s then s.talign = Enum.TextXAlignment[tostring(a):lower() == "left" and "Left" or tostring(a):lower() == "right" and "Right" or "Center"] end
end
api.getTextString = function(tag) local s = sprites[tag] return s and s.text or "" end
api.cameraShake = function(cam, intensity, dur) cams[camName(cam)].shake = { amp = intensity, t = 0, dur = dur } end
api.cameraFlash = function(cam, color, dur) camFx(cams[camName(cam)], color, 1, 0, dur) end
api.cameraFade = function(cam, color, dur) camFx(cams[camName(cam)], color, 0, 1, dur) end
api.cameraSetTarget = function(target)
    target = tostring(target):lower()
    if S.moveCamera then S.moveCamera((target == "dad" or target == "gf") and target or "boyfriend") end
end
api.triggerEvent = function(n, a, b) runEvent(n, a, b) end
api.runTimer = function(tag, time, loops)
    timers[tag] = { left = time, time = time, loops = loops or 1, done = 0 }
end
api.cancelTimer = function(tag) timers[tag] = nil end
for _, k in ipairs({ "x", "y", "alpha", "angle", "zoom" }) do
    api["doTween" .. k:sub(1, 1):upper() .. k:sub(2)] = function(tag, vars, value, dur, ease)
        startTween(tag, vars .. "." .. k, value, dur, ease)
    end
end
api.cancelTween = function(tag) tweens[tag] = nil end
api.playSound = function(name, vol, tag)
    local snd = newSound("sounds/" .. norm(name) .. ".ogg", vol or 1, false)
    if snd then snd:Play() end
end
api.getSongPosition = function() return S.pos end
api.getRandomInt = function(a, b) return math.random(a, b) end
api.getRandomFloat = function(a, b) a, b = a or 0, b or 1 return a + math.random() * (b - a) end
api.getRandomBool = function(chance) return math.random() * 100 < (chance or 50) end
api.stringStartsWith = function(s, p) return tostring(s):sub(1, #p) == p end
api.stringEndsWith = function(s, p) return p == "" or tostring(s):sub(-#p) == p end
api.stringSplit = function(s, sep)
    local out = {}
    for part in (tostring(s) .. sep):gmatch("(.-)" .. sep:gsub("%p", "%%%0")) do out[#out + 1] = part end
    return out
end
api.getColorFromHex = function(h) return tonumber("0x" .. tostring(h):gsub("^0x", ""):gsub("^#", ""):sub(-6)) or 0 end
api.precacheImage = function(name)
    local p = "images/" .. norm(name) .. ".png"
    if has(p) then preload(url(p)) end
end
api.characterPlayAnim = function(ch, anim, force)
    local c = charByName(ch)
    if c and c.anims[anim] then animPlay(c, anim, force ~= false) c.specialAnim = true end
end
api.characterDance = function(ch) charDance(charByName(ch)) end
api.addHealth = function(v) S.health += v end
api.setHealth = function(v) S.health = v end
api.getHealth = function() return S.health end
api.addScore = function(v) S.score += v end
api.setScore = function(v) S.score = v end
api.startCountdown = function() return startCountdown() end
api.endSong = function() finish(true) end
api.exitSong = function() finish(false) end
api.keyboardJustPressed = function() return false end
api.keyboardPressed = function() return false end
api.keyboardReleased = function() return false end
api.keyJustPressed = function() return false end
api.keyPressed = function() return false end
api.keyReleased = function() return false end
api.mouseClicked = function() return false end
api.mousePressed = function() return false end
api.mouseReleased = function() return false end
api.getMouseX = function() return 0 end
api.getMouseY = function() return 0 end
api.playAnim = function(tag, name, force) api.objectPlayAnimation(tag, name, force) end
api.callOnLuas = function(ev, args, ignore) return callOnLuas(ev, args or {}, ignore) end
api.checkFileExists = function(p) return has(p) end
api.getTextFromFile = function(p) if has(p) then return rd(p) end return "" end
api.luaSoundExists = function() return false end
api.stopSound = function() end
api.getObjectOrder = function(tag)
    if tag == "healthBar" then return S.hbBg and S.hbBg.z or 700 end
    local s = tagged(tag)
    return s and s.z or 0
end
api.setObjectOrder = function(tag, order)
    local s = tagged(tag)
    if not s or type(order) ~= "number" then return end
    s.z, s.ordered = math.clamp(math.floor(order), 0, 100000), true
    if not s.added then attach(s) end
    if s.kind == "video" and not s.started then api.playVideoSprite(tag) end
end
api.luaTextExists = function(tag) local s = sprites[tag] return s ~= nil and s.kind == "text" end
-- strum tweens: noteTweenX/Y/Alpha/Angle(tag, noteIndex, value, duration, ease); notes 0-3 opponent, 4-7 player
for _, k in ipairs({ "x", "y", "alpha", "angle" }) do
    api["noteTween" .. k:sub(1, 1):upper() .. k:sub(2)] = function(tag, note, value, dur, ease)
        startTween(tag, "strumLineNotes.members[" .. tostring(note) .. "]." .. k, value, dur, ease)
    end
end
api.loadGraphic = function(tag, image)
    local s = tagged(tag)
    if s then setImage(s, image) end
end
api.setGraphicSize = function(tag, w, h)
    local s = tagged(tag)
    if not s then return end
    if w and w > 0 and s.fw > 0 then s.scaleX = w / s.fw end
    if h and h > 0 and s.fh > 0 then s.scaleY = h / s.fh elseif w and w > 0 then s.scaleY = s.scaleX end
end
-- video sprites (Psych 0.7.3): makeVideoSprite(tag, file, x, y, camera, loop) -> addLuaSprite -> playVideoSprite(tag)
-- Roblox plays .webm and .mp4 (videos/<file>.webm is tried first, then .mp4, then .mov / .ogv if you name the extension)
local function videoFile(file)
    local f = tostring(file)
    if f:match("%.%w+$") and has("videos/" .. f) then return "videos/" .. f end
    for _, ext in ipairs({ ".webm", ".mp4", ".mov", ".ogv" }) do
        if has("videos/" .. f .. ext) then return "videos/" .. f .. ext end
    end
    local n = norm(f)
    for _, ext in ipairs({ ".webm", ".mp4" }) do
        if has("videos/" .. n .. ext) then return "videos/" .. n .. ext end
    end
    return nil
end
-- tell the player when a video never loads (unsupported codec / executor can't load it) instead of failing silently
local function videoWatch(g, file, onFail)
    task.delay(8, function()
        if g and g.Parent and not g.IsLoaded then
            warnf("video did not load (is it a valid .webm / .mp4 your executor can play?)", file)
            if onFail then onFail() end
        end
    end)
end
api.makeVideoSprite = function(tag, file, x, y, cam, loop)
    if sprites[tag] then api.removeLuaSprite(tag, true) end
    local s = newObj(tag, "video")
    s.x, s.y, s.cam, s.z, s.visible = x or 0, y or 0, camName(cam or "camGame"), 150, false
    s.imgW, s.imgH, s.fw, s.fh, s.ow, s.oh, s.width, s.height = GW, GH, GW, GH, GW, GH, GW, GH
    sprites[tag] = s
    local g = ensureGui(s)
    local p = videoFile(file)
    if p then
        g.Video, g.Looped = url(p), loop == true
        videoWatch(g, file)
    else
        warnf("video missing: videos/" .. tostring(file) .. ".webm or .mp4", file)
    end
    attach(s)
end
api.playVideoSprite = function(tag)
    local s = sprites[tag]
    if s and s.gui then
        s.visible = true
        s.started = true
        s.gui.Playing = true
    end
end
api.pauseVideoSprite = function(tag)
    local s = sprites[tag]
    if s and s.gui then s.gui.Playing = false end
end
api.resumeVideoSprite = function(tag)
    local s = sprites[tag]
    if s and s.gui then s.gui.Playing = true end
end
api.removeVideoSprite = function(tag) api.removeLuaSprite(tag, true) end
api.startVideo = function(file)
    local p = videoFile(file)
    if not p then
        warnf("video missing: videos/" .. tostring(file) .. ".webm or .mp4", file)
        return startCountdown()
    end
    local s = newObj("__video", "video")
    s._res = true -- cutscene videos always fill the 1280x720 screen
    s.cam, s.z = "other", 9000
    s.imgW, s.imgH, s.fw, s.fh, s.ow, s.oh = GW, GH, GW, GH, GW, GH
    attach(s)
    local g = s.gui
    g.Video, g.Looped = url(p), false
    g.Ended:Connect(function()
        if S.stage then detach(s, true) startCountdown() end
    end)
    g.Playing = true
    videoWatch(g, file, function() if S.stage then detach(s, true) startCountdown() end end)
end

--------------------------------------------------------------------
-- main loop
--------------------------------------------------------------------
startCountdown = function()
    if S.countdown or not running then return false end
    S.countdown = true
    S.pos = -S.crochet * 5
    S.cdTick = -1
    return true
end
finish = function(won)
    if not running then return end
    local done = M.onEnd
    M.stop()
    if done then pcall(done, won) end
end
local function startSong()
    S.started, S.camZooming = true, true
    if S.inst then S.inst:Play() end
    if S.voices then S.voices:Play() end
    callOnLuas("onSongStart")
end
local function focusPoint()
    local st = S.stage
    local c = named[S.focus] or named.boyfriend
    local mx, my = c.x + c.width / 2, c.y + c.height / 2
    local cx, cy = c.camPos[1], c.camPos[2]
    if S.focus == "gf" then
        return mx + cx + st.camera_girlfriend[1], my + cy + st.camera_girlfriend[2]
    elseif S.focus == "dad" then
        return mx + 150 + cx + st.camera_opponent[1], my - 100 + cy + st.camera_opponent[2]
    end
    return mx - 100 - cx + st.camera_boyfriend[1], my - 100 + cy + st.camera_boyfriend[2]
end
local function moveCamera(which)
    S.focus = which
    S.camX, S.camY = focusPoint()
    callOnLuas("onMoveCamera", { which })
end
local function tick(dt)
    if not running or not S.stage then return end
    dt = math.min(dt, 0.1)

    -- tweens / timers (snapshot keys: callbacks may add/remove entries)
    local keys = {}
    for k in pairs(tweens) do keys[#keys + 1] = k end
    for _, tag in ipairs(keys) do
        local tw = tweens[tag]
        if tw then
            tw.t += dt
            local a = math.min(1, tw.t / tw.dur)
            setProp(tw.path, lerp(tw.from, tw.to, tw.ease(a)))
            if a >= 1 then
                tweens[tag] = nil
                callOnLuas("onTweenCompleted", { tag })
            end
        end
    end
    keys = {}
    for k in pairs(timers) do keys[#keys + 1] = k end
    for _, tag in ipairs(keys) do
        local t = timers[tag]
        if t then
            t.left -= dt
            if t.left <= 0 then
                t.done += 1
                local left = t.loops == 0 and 0 or (t.loops - t.done)
                if t.loops ~= 0 and t.done >= t.loops then timers[tag] = nil else t.left += t.time end
                callOnLuas("onTimerCompleted", { tag, t.done, left })
            end
        end
    end
    if not running then return end

    -- clock
    if S.countdown then
        if not S.started then
            S.pos += dt * 1000
            local tickN = math.floor((S.pos + S.crochet * 5) / S.crochet)
            while S.cdTick < tickN and S.cdTick < 4 do
                S.cdTick += 1
                callOnLuas("onCountdownTick", { S.cdTick })
            end
            if S.pos >= 0 then startSong() end
        else
            S.pos += dt * 1000
            if S.inst and S.inst.IsPlaying then
                local ap = S.inst.TimePosition * 1000
                local diff = ap - S.pos
                if math.abs(diff) > 60 then S.pos = ap else S.pos += diff * 0.05 end
            end
            if S.length > 0 and S.pos >= S.length - 50 and not S.ending then
                S.ending = true
                if callOnLuas("onEndSong") ~= Function_Stop then finish(true) end
                return
            end
        end
    end

    -- steps / beats / sections
    local step, seg = stepAt(S.pos)
    S.stepCrochet, S.crochet = seg.sc, seg.sc * 4
    step = math.floor(step)
    if S.countdown and step ~= S.step then
        S.step = step
        syncGlobals()
        if step % 4 == 0 then
            S.beat = step // 4
            for _, c in ipairs({ named.gf, named.dad, named.boyfriend }) do
                if S.beat % c.danceEvery == 0 then charDance(c) end
            end
            for _, ic in ipairs({ named.iconP1, named.iconP2 }) do ic.scaleX, ic.scaleY = 1.2, 1.2 end
            if S.camZooming and S.started and S.beat % 4 == 0 and cams.game.zoom < 1.35 then
                cams.game.zoom += 0.015
                cams.hud.zoom += 0.03
            end
            callOnLuas("onBeatHit")
        end
        callOnLuas("onStepHit")
    end
    while S.sections[S.curSection + 1] and S.sections[S.curSection + 1].t <= S.pos do
        S.curSection += 1
        local sec = S.sections[S.curSection]
        moveCamera(sec.gf and "gf" or (sec.must and "boyfriend" or "dad"))
        callOnLuas("onSectionHit")
    end

    -- chart events
    while S.events[S.ei] and S.events[S.ei].t <= S.pos do
        local e = S.events[S.ei]
        S.ei += 1
        runEvent(e.name, e.v1, e.v2, e.t)
        if not running then return end
    end

    if S.started then updateNotes(dt) end
    for _, c in ipairs({ named.gf, named.dad, named.boyfriend }) do updateChar(c, dt) end

    -- cameras
    local cg, ch = cams.game, cams.hud
    local fx, fy = S.camX, S.camY
    if S.camOverride then fx, fy = S.camOverride.x, S.camOverride.y end
    local k = 1 - math.exp(-dt * 2.4 * S.cameraSpeed)
    cg.scrollX += (fx - GW / 2 - cg.scrollX) * k
    cg.scrollY += (fy - GH / 2 - cg.scrollY) * k
    if S.camZooming then
        cg.zoom = lerp(S.defaultCamZoom, cg.zoom, math.exp(-dt * 3.125))
        ch.zoom = lerp(1, ch.zoom, math.exp(-dt * 3.125))
    end

    updateHud(dt)
    callOnLuas("onUpdate", { dt })
    if not running then return end
    if S.health <= 0 and not S.ending then
        S.ending = true
        if callOnLuas("onGameOver") ~= Function_Stop then finish(false) return end
        S.ending, S.health = false, 1
    end

    callOnLuas("onUpdatePost", { dt })
    if not running then return end

    updateFx(dt)
    for i = 1, #drawList do
        local s = drawList[i]
        if s.cur then animUpdate(s, dt) end
        renderObj(s)
    end
end

--------------------------------------------------------------------
-- public API
--------------------------------------------------------------------
local function resetState()
    S = { health = 1, score = 0, misses = 0, hits = 0, combo = 0, played = 0, total = 0, songSpeed = 1, camZooming = false,
        defaultCamZoom = 0.9, cameraSpeed = 1, pos = 0, notes = {}, events = {}, strums = {}, opp = {}, ply = {}, sections = {},
        segs = {}, step = -1, beat = -1, curSection = 0, ni = 1, ei = 1, started = false, countdown = false, sounds = {},
        splashes = {}, keys = { false, false, false, false }, botplay = false, focus = "boyfriend", length = 0, crochet = 600,
        stepCrochet = 150 }
end
local function cleanup()
    for i = #conns, 1, -1 do
        pcall(function() conns[i]:Disconnect() end)
        conns[i] = nil
    end
    if S.sounds then
        for _, snd in ipairs(S.sounds) do pcall(function() snd:Stop() snd:Destroy() end) end
    end
    for _, s in ipairs(table.clone(drawList)) do detach(s, true) end
    table.clear(sprites) table.clear(tweens) table.clear(timers) table.clear(scripts) table.clear(named)
    for _, cm in pairs(cams) do
        cm.zoom, cm.angle, cm.scrollX, cm.scrollY, cm.shake = 1, 0, 0, 0, nil
        if cm.ov then cm.ov.frame.BackgroundTransparency = 1 end
    end
    zBack, zFront = 0, 0
    S = {}
end

-- the launcher's log box would cover the strums, so it is moved to a small strip at the bottom while a song plays
local function showLog(v)
    pcall(function()
        local panel = win.Parent:FindFirstChild("Log")
        if not panel then return end
        if v then
            panel.Position, panel.Size = UDim2.fromOffset(8, 8), UDim2.new(0.62, 0, 0, 250)
        else
            panel.Position, panel.Size = UDim2.new(0, 8, 1, -150), UDim2.new(0.7, 0, 0, 112)
        end
    end)
end

function M.isRunning() return running end

function M.status()
    if not running then return "stopped" end
    local phase = S.started and "playing" or (S.countdown and "countdown" or "waiting")
    return string.format("%s | pos %.1fs | step %d | score %d | miss %d | hp %.2f | notes %d | gui objects %d",
        phase, (S.pos or 0) / 1000, S.step or 0, S.score or 0, S.misses or 0, S.health or 0, #(S.notes or {}), #drawList)
end

function M.stop()
    if not running then return end
    running = false
    cleanup()
    hitboxShow(false)
    backdrop.Visible = false
    showLog(true)
end

-- turn the on-screen lane pads on or off while a song is running
function M.setHitbox(v)
    v = v and true or false
    if running and S.hitbox ~= nil then S.hitbox = v end
    hitboxShow(v and running)
end

-- song: folder name under data/ and songs/, diff: optional difficulty suffix ("hard"), opts.botplay: auto-play
function M.start(song, diff, opts)
    if running then M.stop() end
    opts = opts or {}
    running = true
    resetState()
    S.songName, S.diffName, S.botplay = song, diff, opts.botplay == true
    S.middle = opts.middlescroll ~= false  -- your arrows in the middle (default on)
    S.splashOn = opts.splashes ~= false    -- note splashes on sick hits (default on)
    local chart = loadChart(song, diff)
    buildChart(chart, song)
    S.chartSpeed = S.songSpeed
    S.crochet, S.stepCrochet = S.segs[1].sc * 4, S.segs[1].sc
    named.camGame, named.camHUD, named.camOther = cams.game, cams.hud, cams.other

    -- audio
    local sdir = "songs/" .. fmtSong(song) .. "/"
    S.inst = newSound(sdir .. "Inst.ogg") or newSound(sdir .. "inst.ogg")
    if not S.inst then warnf("no Inst.ogg found in", BASE .. sdir) end
    if chart.needsVoices ~= false then S.voices = newSound(sdir .. "Voices.ogg") or newSound(sdir .. "voices.ogg") end
    S.length = S.inst and S.inst.TimeLength * 1000 or 0

    backdrop.Visible = true
    showLog(false)
    M.resize()
    loadStage(chart.stage or "stage")
    syncGlobals()
    loadScript("stages/" .. norm(chart.stage or "stage") .. ".lua")

    local st = S.stage
    named.gf = makeChar("gf", chart.gfVersion or chart.player3 or "gf", st.girlfriend[1], st.girlfriend[2], false, true)
    named.gf.visible = not st.hide_girlfriend
    named.dad = makeChar("dad", chart.player2 or "dad", st.opponent[1], st.opponent[2], false, false)
    named.boyfriend = makeChar("boyfriend", chart.player1 or "bf", st.boyfriend[1], st.boyfriend[2], true, false)
    buildHud()
    loadSplash(chart)

    -- global, per-song, event and note-type scripts
    for _, p in ipairs(listLua("scripts")) do loadScript(p) end
    for _, p in ipairs(listLua("data/" .. fmtSong(song))) do loadScript(p) end
    for n in pairs(S.eventNames) do loadScript("custom_events/" .. n .. ".lua") end
    for n in pairs(S.noteTypes) do loadScript("custom_notetypes/" .. n .. ".lua") end
    callOnLuas("onCreatePost")

    -- input
    local hbWanted = opts.hitbox
    if hbWanted == nil then hbWanted = UIS.TouchEnabled end
    S.hitbox = hbWanted and true or false
    hitboxShow(S.hitbox)
    S.touches = {}
    conns[#conns + 1] = UIS.InputBegan:Connect(function(input, gpe)
        if gpe then return end
        local lane = KEYMAP[input.KeyCode]
        local ut = input.UserInputType
        if ut == Enum.UserInputType.Touch or (ut == Enum.UserInputType.MouseButton1 and S.hitbox) then
            lane = laneAtX(input.Position.X)
            S.touches[input] = lane
        end
        if lane then keyDown(lane) end
    end)
    -- sliding a finger across lanes releases the old lane and presses the new one
    conns[#conns + 1] = UIS.InputChanged:Connect(function(input)
        local cur = S.touches and S.touches[input]
        if cur == nil or input.UserInputType ~= Enum.UserInputType.Touch then return end
        local lane = laneAtX(input.Position.X)
        if lane ~= cur then
            S.touches[input] = lane
            keyUp(cur)
            keyDown(lane)
        end
    end)
    conns[#conns + 1] = UIS.InputEnded:Connect(function(input)
        local lane = KEYMAP[input.KeyCode]
        if S.touches and S.touches[input] then lane = S.touches[input] S.touches[input] = nil end
        if lane then keyUp(lane) end
    end)
    local lastErr
    conns[#conns + 1] = RunService.RenderStepped:Connect(function(dt)
        local ok, e = pcall(tick, dt)
        if not ok and tostring(e) ~= lastErr then
            lastErr = tostring(e)
            warnf("frame error:", lastErr)
        end
    end)

    S.moveCamera = moveCamera
    -- scripts may delay the countdown (cutscene) by returning Function_Stop from onStartCountdown
    moveCamera(S.sections[1] and (S.sections[1].gf and "gf" or (S.sections[1].must and "boyfriend" or "dad")) or "boyfriend")
    local fx, fy = S.camX, S.camY
    cams.game.scrollX, cams.game.scrollY = fx - GW / 2, fy - GH / 2
    if callOnLuas("onStartCountdown") ~= Function_Stop then startCountdown() end
end

return M
end
