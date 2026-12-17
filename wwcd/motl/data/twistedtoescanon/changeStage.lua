local STAGE = 'Canon'
local STEP = 512
local changed = false

function onCreatePost()
    addHaxeLibrary('StageData', 'backend')
    precacheImage('Canon_bg')
    precacheImage('Canon_bg2')
end

function onStepHit()
    if changed or curStep < STEP then return end
    changed = true

    removeLuaSprite('Nightcn')
    removeLuaSprite('CanonRobberNugget')
    runTimer('charCheck', 0.5, 10) 

   
    addLuaScript('stages/' .. STAGE)

    -- applies positions and zoom from stages/Canon.json
    runHaxeCode([[
        var data = StageData.getStageFile(']] .. STAGE .. [[');
        if (data == null) return;

        game.defaultCamZoom = data.defaultZoom;
        game.camGame.zoom = data.defaultZoom;

        game.BF_X = data.boyfriend[0];
        game.BF_Y = data.boyfriend[1];
        game.DAD_X = data.opponent[0];
        game.DAD_Y = data.opponent[1];
        game.GF_X = data.girlfriend[0];
        game.GF_Y = data.girlfriend[1];

        game.boyfriendGroup.setPosition(game.BF_X, game.BF_Y);
        game.dadGroup.setPosition(game.DAD_X, game.DAD_Y);
        game.gfGroup.setPosition(game.GF_X, game.GF_Y);
        game.gfGroup.visible = !data.hide_girlfriend;

        if (data.camera_boyfriend != null) game.boyfriendCameraOffset = data.camera_boyfriend;
        if (data.camera_opponent != null) game.opponentCameraOffset = data.camera_opponent;
        if (data.camera_girlfriend != null) game.girlfriendCameraOffset = data.camera_girlfriend;
        if (data.camera_speed != null) game.cameraSpeed = data.camera_speed;
    ]])

    cameraFlash('game', 'FFFFFF', 0.5)
end

local wanted = { {'boyfriend', 'BF', 'CANCARL'}, {'dad', 'Dad', 'Angus_canon'} }

local function filesExist(name)
    local file = 'characters/' .. name .. '.json'
    if not checkFileExists(file) then return false end
    local image = getTextFromFile(file):match('"image"%s*:%s*"([^"]+)"')
    if image == nil then return false end
    image = image:gsub('\\/', '/')
    return checkFileExists('images/' .. image .. '.png')
end

function onTimerCompleted(tag, loops, loopsLeft)
    if tag ~= 'charCheck' then return end
    local bad = {}
    for _, w in ipairs(wanted) do
        local loaded = getProperty(w[1] .. '.curCharacter') == w[3]
        if not loaded then triggerEvent('Change Character', w[2], w[3]) end
        if not loaded or not filesExist(w[3]) then table.insert(bad, w[3]) end
    end
    if #bad == 0 then
        cancelTimer('charCheck')
    elseif loopsLeft == 0 then
        debugPrint('WARNING: character missing: ' .. table.concat(bad, ', '))
    end
end
