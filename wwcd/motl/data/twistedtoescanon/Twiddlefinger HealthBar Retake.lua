local Text = {
   font = 'Lemon Days.ttf', -- Font
}
speedcolor = 0.1 --tiempo en hacer los twens
function onCreatePost()
if stuffs == false then
setProperty('timeTxt.visible', false)
setProperty('timeBar.visible', false)
setProperty('scoreTxt.visible', false)
end
setProperty('healthBar.visible', false)
setTextString('scoreTxt', 'Survival Rate: '..score..'')
setTextFont('scoreTxt', Text.font)
if not hideHud then
makeLuaSprite('colorbarPlayer', 'barwhiteohio')
setObjectCamera('colorbarPlayer', 'hud')
setProperty('colorbarPlayer.y', getProperty('healthBar.y')-8)
screenCenter('colorbarPlayer', 'x')
addLuaSprite('colorbarPlayer', false)
doTweenColor('green', 'colorbarPlayer', '00FF08', 0.001, 'linear')

makeLuaSprite('colorbar', 'barwhiteohio')
setObjectCamera('colorbar', 'hud')
setProperty('colorbar.y', getProperty('healthBar.y')-8)
screenCenter('colorbar', 'x')
addLuaSprite('colorbar', false)
doTweenColor('red', 'colorbar', 'D70011',0.001, 'linear')

makeLuaSprite('base', 'hpbar')
setObjectCamera('base', 'hud')
setProperty('base.y', getProperty('healthBar.y')-55)
setProperty('scoreTxt.y', getProperty('healthBar.y')+47)
screenCenter('base', 'x')
addLuaSprite('base', false)

makeLuaSprite('stuff', 'coso')
setObjectCamera('stuff', 'hud')
setProperty('stuff.y', getProperty('healthBar.y')-55)
screenCenter('stuff', 'x')
addLuaSprite('stuff', false)
end
end
function onUpdateScore()
setTextString('scoreTxt', 'Survival Rate: '..score..'')
end
function onUpdatePost()
local barWidth = (1 - (getHealth() / 2.1)) * getProperty('colorbarPlayer.width')
setProperty('colorbar._frame.frame.width', barWidth)
setProperty('iconP2.x', 320)
setProperty('iconP1.x', 810)
if getProperty('health') >= 0.4 then 
doTweenColor('white', 'stuff', 'FFFFFF', speedcolor, 'linear')
setProperty('stuff.angle',0,0)
end
end
function opponentNoteHit()
    health = getProperty('health')
    if getProperty('health') > 0 then
        setProperty('health', health- 0);
    end
end
function goodNoteHit()
addHealth(0.035)
end
--The Maxwell Cassidy Whas Here