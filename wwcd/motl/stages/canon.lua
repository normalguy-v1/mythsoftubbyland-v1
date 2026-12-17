
--How makeLuaSprite works:
--makeLuaSprite(<SPRITE VARIABLE>, <SPRITE IMAGE FILE NAME>, <X>, <Y>);
--"Sprite Variable" is how you refer to the sprite you just spawned in other methods like "setScrollFactor" and "scaleObject" for example

--so for example, i made the sprites "stagelight_left" and "stagelight_right", i can use "scaleObject('stagelight_left', 1.1, 1.1)"
--to adjust the scale of specifically the one stage light on left instead of both of them

function onCreate()
	-- background shit
	removeLuaSprite('SilhouetteBG')
	makeLuaSprite('Canon_bg', 'Canon_bg', -1200, -400);
	setScrollFactor('Canon_bg', 1.1, 1);
	scaleObject('Canon_bg', 0.8, 0.8);

	addLuaSprite('Canon_bg', false);

	makeLuaSprite('Canon_bg2', 'Canon_bg2', -1200, -300);
	setScrollFactor('Canon_bg2', 1, 1);
	scaleObject('Canon_bg2', 0.8, 0.8);

	addLuaSprite('Canon_bg2', false);
end