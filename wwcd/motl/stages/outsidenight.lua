
--How makeLuaSprite works:
--makeLuaSprite(<SPRITE VARIABLE>, <SPRITE IMAGE FILE NAME>, <X>, <Y>);
--"Sprite Variable" is how you refer to the sprite you just spawned in other methods like "setScrollFactor" and "scaleObject" for example

--so for example, i made the sprites "stagelight_left" and "stagelight_right", i can use "scaleObject('stagelight_left', 1.1, 1.1)"
--to adjust the scale of specifically the one stage light on left instead of both of them

function onCreate()
	-- background shit
	
	makeLuaSprite('Nightcn', 'Nightcn', -1385, -820);
	setScrollFactor('Nightcn', 1, 1);
	scaleObject('Nightcn', 2.9, 2.9);
	makeLuaSprite('bg', 'canonendingbg', -650, -600);
	scaleObject('bg', 2.9, 2.9);

	addLuaSprite('Nightcn', false);
	addLuaSprite('bg', false);
	setProperty('bg.visible', false);
end

function onEvent(n)
	if n == 'changebg' then
	setProperty('bg.visible', true);
	setProperty('Nightcn.visible', false);
end
end