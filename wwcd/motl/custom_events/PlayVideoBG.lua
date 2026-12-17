-- Put in: mods/custom_events/PlayVideoBG.lua  (Psych Engine 0.7.3)
-- Videos go in: mods/videos/name.mp4
-- Event "PlayVideoBG":
--   Value 1 = video name (no .mp4), or "stop"
--   Value 2 = "loop" to loop (optional)

local ready = false

function onCreate()
    addHaxeLibrary('FlxVideo', 'hxcodec.flixel')
    runHaxeCode([[
        function stopVid() {
            var v = getVar('bgVid');
            if (v != null) { setVar('bgVid', null); v.stop(); v.dispose(); }
            var s = getVar('bgSpr');
            if (s != null) { setVar('bgSpr', null); game.remove(s, true); s.destroy(); }
        }

        function playVid(name, loop) {
            stopVid();
            var s = new FlxSprite(0, 0);
            s.cameras = [game.camHUD];
            s.antialiasing = ClientPrefs.data.antialiasing;
            s.visible = false;
            game.insert(0, s); // behind arrows and HUD

            var v = new FlxVideo();
            v.alpha = 0; // hide the raw player, only show the sprite
            setVar('bgSpr', s);
            setVar('bgVid', v);
            setVar('bgVidEnded', false);

            v.onTextureSetup.add(function() {
                s.loadGraphic(v.bitmapData);
                s.scale.set(1280 / s.frameWidth, 720 / s.frameHeight);
                s.updateHitbox();
                s.setPosition(0, 0);
                s.visible = true;
                debugPrint('Video size: ' + s.frameWidth + 'x' + s.frameHeight);
            });
            v.onEndReached.add(function() {
                if (!loop) setVar('bgVidEnded', true);
            });
            v.play(Paths.video(name), loop);
            v.volume = 0;
            debugPrint('Video starting: ' + name);
        }

        function updateVid() {
            var v = getVar('bgVid');
            if (v == null) return;
            if (getVar('bgVidEnded')) { stopVid(); return; }
            v.volume = 0; // keep it silent
        }

        function pauseVid() {
            var v = getVar('bgVid');
            if (v != null) v.pause();
        }

        function resumeVid() {
            var v = getVar('bgVid');
            if (v != null) v.resume();
        }
    ]])
    ready = true
end

function onEvent(name, value1, value2)
    if name ~= 'PlayVideoBG' or not ready then return end

    if value1:lower() == 'stop' then
        runHaxeFunction('stopVid')
    elseif checkFileExists('videos/' .. value1 .. '.mp4') then
        runHaxeFunction('playVid', {value1, value2:lower() == 'loop'})
    else
        debugPrint('Video not found: ' .. value1)
    end
end

function onUpdatePost(elapsed)
    if ready then runHaxeFunction('updateVid') end
end

function onPause()
    if ready then runHaxeFunction('pauseVid') end
end

function onResume()
    if ready then runHaxeFunction('resumeVid') end
end

function onGameOver()
    if ready then runHaxeFunction('stopVid') end
end

function onDestroy()
    if ready then runHaxeFunction('stopVid') end
end
