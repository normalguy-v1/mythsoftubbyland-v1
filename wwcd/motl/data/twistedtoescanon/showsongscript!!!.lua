function onCreate()
	makeLuaText('titleText', 'Twistedtoes ( Canon Ending )', 1000, 132, 301)
	setTextSize('titleText', 50)
	setTextColor('titleText', 'FFFFFF')
	setTextBorder('titleText', 2, '000000')
	setObjectCamera('titleText', 'other')
	setTextFont('titleText', 'mottrfmn.ttf')
	addLuaText('titleText')
	doTweenAlpha('showTitleText', 'titleText', 0, 0.1, linear)

        makeLuaText('authorText', 'Joseph Sleeployde', 1035, 112, 374)
    	setTextSize('authorText', 25)
	setTextColor('authorText', 'FFFFFF')
	setTextBorder('authorText', 2, '000000')
	setTextFont('authorText', 'mottrfmn.ttf')
	setObjectCamera('authorText', 'other')
    	addLuaText('authorText')
	doTweenAlpha('showAuthorText', 'authorText', 0, 0.1, linear)
end

function onStepHit()

	--shows the song title/author
	if curStep == 128 then
	doTweenY('transition', 'titleText', 307, 0.3, cubeOut)
	doTweenY('transition3', 'authorText', 378, 0.3, cubeOut)
	doTweenAlpha('showTitleText', 'titleText', 1, 0.3, linear)
	doTweenAlpha('showAuthorText', 'authorText', 1, 0.3, linear)
	end

	--hides the song title/author
	if curStep == 240 then
	doTweenAlpha('showTitleText', 'titleText', 0, 0.2, linear)
	doTweenAlpha('showAuthorText', 'authorText', 0, 0.2, linear)
	end
end