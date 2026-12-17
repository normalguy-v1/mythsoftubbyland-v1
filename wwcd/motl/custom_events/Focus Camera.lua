function onEvent(name, value1, value2)
    if name ~= 'Focus Camera' then return end

    local target = string.lower(value1):gsub('%s+', '')

    if target == 'bf' or target == 'boyfriend' then
        cameraSetTarget('boyfriend')
        setProperty('isCameraOnForcedPos', true)
    elseif target == 'dad' then
        cameraSetTarget('dad')
        setProperty('isCameraOnForcedPos', true)
    elseif target == '' then
        -- blank value 1: back to the normal chart camera
        setProperty('isCameraOnForcedPos', false)
        cameraSetTarget(mustHitSection and 'boyfriend' or 'dad')
    end
end
