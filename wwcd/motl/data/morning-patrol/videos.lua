local ox = 200
local oy = 180
function onCreate()
    makeVideoSprite('intromp', 'intromp', -70 + ox, -180 + oy, 'camHUD', false)
    scaleObject('intromp', 1, 1)
    setProperty('intromp.antialiasing', false)
    
    makeVideoSprite('walkmp', 'walkmp', 425, 225, 'camHUD', false)
    scaleObject('walkmp', 2.7, 2.7)
    setProperty('walkmp.antialiasing', false)
    
    makeVideoSprite('tankf', 'tankf', 180 + ox, 40 + oy, 'camHUD', false)
    scaleObject('tankf', 2.7, 2.7)
    setProperty('tankf.antialiasing', false)
    
    makeVideoSprite('endingmp', 'endingmp', 255 + ox, 40 + oy, 'camHUD', false)
    scaleObject('endingmp', 2.7, 2.7)
    setProperty('endingmp.antialiasing', false)
end

function onSongStart()
    playVideoSprite('intromp')
    setObjectOrder('intromp', 0)
end

function onStepHit()
    if curStep == 64 then
        playVideoSprite('walkmp')
        setObjectOrder('walkmp', 0)
    end
    
    if curStep == 188 then
        makeLuaSprite('vanessa', nil, -300, 0)
        makeGraphic('vanessa', 719, 405, '000000')
        scaleObject('vanessa', 3.8, 3.8)
        setObjectCamera('vanessa', 'other')
        addLuaSprite('vanessa', true)
        setProperty('vanessa.alpha', 0.5)
    end
    
    if curStep == 190 then
        setProperty('vanessa.alpha', 1)
    end
    
    if curStep == 193 then
        doTweenAlpha('vanessa.Alpha', 'vanessa', 0, 0.9, 'linear')
    end
    
    if curStep == 328 then
        setProperty('vanessa.alpha', 0.5)
    end
    
    if curStep == 330 then
        setProperty('vanessa.alpha', 1)
    end
    
    if curStep == 335 then
        setProperty('walkmp.x', -3000)
        setProperty('vanessa.alpha', 0)
    end
    
    if curStep == 480 then
        playVideoSprite('tankf')
        setObjectOrder('tankf', 0)
    end
    
    if curStep == 1264 then
        playVideoSprite('endingmp')
        setObjectOrder('endingmp', 0)
    end
end