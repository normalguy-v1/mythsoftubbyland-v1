function onCreate()
	makeAnimatedLuaSprite('rain', 'rain', -800, -500);
	setProperty('rain.alpha', 0.5);
	setLuaSpriteScrollFactor('rain', 0.3, 0.3);
	scaleObject('rain', 2, 2);

	--makeAnimatedLuaSprite('splash', 'splash', 0, -50);
	--setProperty('splash.alpha', 0.5);

	--addLuaSprite('splash', false);
	--addAnimationByPrefix('splash', 'loop', 'splash loop', 15, true);
	addLuaSprite('rain', true);
	addAnimationByPrefix('rain', 'loop', 'rain loop', 15, true);
end