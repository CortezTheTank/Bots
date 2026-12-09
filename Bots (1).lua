-- Orbit settings: distance in studs and time per full circle.
local ORBIT_RADIUS = 5
local ORBIT_PERIOD = 1.5
local orbitEnabled, pendingOrbit = false, false
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local CAS = game:GetService("ContextActionService")
local PathfindingService = game:GetService("PathfindingService")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

local lockOn = false
local freecam = false
local looking = false
local followEnabled = false
local formId, formLeader, formTargetId, formStamp = 0, 0, 0, 0
local formPeers = {}
local stopFormation
local publishFormation = function() end
local drawFormations = function() end
local roamWaypointsList = {} -- array of Vector3 patrol markers
local roamWaypointParts = {} -- visual neon waypoint markers on local client
local roamWaypointsStamp = 0
local addRoamWaypoint = function() end
local clearRoamWaypoints = function() end
local drawWaypointsUI = function() end
local freeRoamEnabled, freeRoamOwner, freeRoamStamp = false, 0, 0
local roamPeers = {}
local stopFreeRoam
local triggerBotRoamGloat
local activeChatPartner, activeChatUntil = nil, 0
local gazeTargetId, gazeStamp = 0, 0
local tpStamp, tpDestId, lastHandledTpStamp = 0, 0, 0
local splitActive, splitLeader, splitStamp = false, 0, 0
local splitSpecStr, lastHandledSplitStamp = "", 0
local splitAssignments = {} -- [botUserId] = { targetId = number, formId = number }
local function applySplitAssignmentsBatch(batchMap, commanderUid, shouldBroadcast)
    if type(batchMap) ~= "table" then return end
    for bId, assign in pairs(batchMap) do
        if assign then
            splitAssignments[bId] = {
                targetId = assign.targetId,
                formId = assign.formId or 3,
            }
        end
    end
    local partsOut = {}
    for bId, assign in pairs(splitAssignments) do
        table.insert(partsOut, string.format("%.0f:%.0f:%d", bId, assign.targetId, assign.formId or 3))
    end
    table.sort(partsOut)
    splitActive = (#partsOut > 0)
    splitLeader = splitActive and (commanderUid or uid) or 0
    splitSpecStr = table.concat(partsOut, ";")
    splitStamp = math.max(now(), splitStamp + 1)
    if shouldBroadcast then
        lastHandledSplitStamp = splitStamp
        if mode ~= "Off" then
            revision += 1
            nextPoll = 0
        end
    end
    stopMovement(false)
    if stopFreeRoam then stopFreeRoam(false) end
    if stopFormation then stopFormation(false) end
    if drawFormations then drawFormations() end
end


local stopSplitMode
local triggerDominoEmote = function() end
local mutedBots = {} -- [botUserId] = true when individually muted
local mutedBotsStr, mutedStamp = "", 0
local mindControlBotId, mindControlStamp, lastHandledMindStamp = 0, 0, 0
local mindMoveX, mindMoveZ, mindJumpBit, mindLookX, mindLookZ = 0, 0, 0, 0, -1
local setMindControlBot = function() end
local botAnimMode = "auto" 
local retreatGoalPos, retreatUntil = nil, 0
local jump, pendingJump = nil, false
local peers = {}
local lockPeers, rosterReady = {}, false

local cameraPosition = Vector3.zero
local pitch = 0
local yaw = 0
local speed = 60
local sensitivity = 0.003

-- GUI
local gui = Instance.new("ScreenGui")
gui.Name = "PlayerControls"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = PlayerGui

local function round(object, radius)
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, radius)
    corner.Parent = object
end

local panel = Instance.new("Frame")
panel.Size = UDim2.fromOffset(240, 350)
panel.Position = UDim2.new(0, 20, 0.5, -175)
panel.BackgroundColor3 = Color3.fromRGB(22, 22, 26)
panel.BorderSizePixel = 0
panel.Parent = gui
round(panel, 10)

local stroke = Instance.new("UIStroke")
stroke.Color = Color3.fromRGB(60, 60, 65)
stroke.Parent = panel

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -20, 0, 36)
title.Position = UDim2.fromOffset(10, 0)
title.BackgroundTransparency = 1
title.Text = "Player Controls"
title.TextColor3 = Color3.fromRGB(255, 255, 255)
title.Font = Enum.Font.GothamBold
title.TextSize = 16
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = panel

local function createButton(text, y)
    local button = Instance.new("TextButton")
    button.Size = UDim2.new(1, -20, 0, 36)
    button.Position = UDim2.fromOffset(10, y)
    button.BackgroundColor3 = Color3.fromRGB(35, 35, 41)
    button.TextColor3 = Color3.fromRGB(255, 110, 110)
    button.Font = Enum.Font.GothamBold
    button.TextSize = 14
    button.Text = text
    button.Parent = panel
    round(button, 6)
    return button
end

local lockButton = createButton("Lock-On: OFF", 40)
local freeButton = createButton("Freecam: OFF", 82)

local function updateButton(button, name, state)
    button.Text = name .. (state and ": ON" or ": OFF")
    button.TextColor3 = state
        and Color3.fromRGB(100, 255, 150)
        or Color3.fromRGB(255, 110, 110)
end

-- Player list header
local header = Instance.new("TextLabel")
header.Size = UDim2.new(1, -20, 0, 24)
header.Position = UDim2.fromOffset(10, 124)
header.BackgroundTransparency = 1
header.TextColor3 = Color3.fromRGB(165, 165, 175)
header.Font = Enum.Font.GothamBold
header.TextSize = 12
header.TextXAlignment = Enum.TextXAlignment.Left
header.Parent = panel

-- Scrollable player list
local playerList = Instance.new("ScrollingFrame")
playerList.Size = UDim2.new(1, -20, 0, 150)
playerList.Position = UDim2.fromOffset(10, 150)
playerList.BackgroundTransparency = 1
playerList.BorderSizePixel = 0
playerList.ScrollBarThickness = 3
playerList.ScrollBarImageColor3 = Color3.fromRGB(100, 100, 110)
playerList.AutomaticCanvasSize = Enum.AutomaticSize.Y
playerList.CanvasSize = UDim2.new()
playerList.Parent = panel

local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 5)
layout.SortOrder = Enum.SortOrder.Name
layout.Parent = playerList

local info = Instance.new("TextLabel")
info.Size = UDim2.new(1, -20, 0, 40)
info.Position = UDim2.fromOffset(10, 305)
info.BackgroundTransparency = 1
info.Text = "WASD: Move | Q/E: Down/Up\nRight-click: Look | Shift: Fast"
info.TextColor3 = Color3.fromRGB(160, 160, 170)
info.Font = Enum.Font.Gotham
info.TextSize = 11
info.Parent = panel

-- Freecam movement input
local keys = {}

local function movementAction(_, state, input)
    if state == Enum.UserInputState.Begin then
        keys[input.KeyCode] = true
    elseif state == Enum.UserInputState.End
        or state == Enum.UserInputState.Cancel then
        keys[input.KeyCode] = nil
    end

    return Enum.ContextActionResult.Sink
end

local function setFreecam(state)
    if freecam == state then return end

    freecam = state
    local camera = workspace.CurrentCamera

    if freecam then
        cameraPosition = camera.CFrame.Position
        pitch, yaw = camera.CFrame:ToOrientation()
        camera.CameraType = Enum.CameraType.Scriptable

        CAS:BindActionAtPriority(
            "FreecamMovement",
            movementAction,
            false,
            3000,
            Enum.KeyCode.W,
            Enum.KeyCode.A,
            Enum.KeyCode.S,
            Enum.KeyCode.D,
            Enum.KeyCode.Q,
            Enum.KeyCode.E,
            Enum.KeyCode.LeftShift,
            Enum.KeyCode.Space
        )

        UIS.MouseBehavior = Enum.MouseBehavior.Default

    else
        CAS:UnbindAction("FreecamMovement")
        table.clear(keys)

        looking = false
        UIS.MouseBehavior = Enum.MouseBehavior.Default
        UIS.MouseIconEnabled = true

        local char = LocalPlayer.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")

        if hum then
            camera.CameraSubject = hum
        end

        camera.CameraType = Enum.CameraType.Custom
    end

    updateButton(freeButton, "Freecam", freecam)
end

freeButton.Activated:Connect(function()
    setFreecam(not freecam)
end)

local function setLock(value)
    lockOn = value
    updateButton(lockButton, "Lock-On", lockOn)

    if not lockOn then
        local char = LocalPlayer.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")

        if hum then
            hum.AutoRotate = true
        end
    end
end

-- Teleport freecam to selected player
local function teleportCamera(player)
    local char = player.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")

    if not root then
        info.Text = "Player unavailable or respawning."
        return
    end

    setFreecam(true)

    local target = root.Position + Vector3.new(0, 2, 0)

    cameraPosition = target
        - root.CFrame.LookVector * 10
        + Vector3.new(0, 3, 0)

    local cf = CFrame.lookAt(cameraPosition, target)
    pitch, yaw = cf:ToOrientation()

    workspace.CurrentCamera.CFrame = cf

    info.Text = "Camera: " .. player.DisplayName
end

-- Automatically update player list
local function refreshPlayers(excluded)
    for _, child in ipairs(playerList:GetChildren()) do
        if child:IsA("TextButton") then
            child:Destroy()
        end
    end

    local count = 0

    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer and player ~= excluded then
            count += 1

            local button = Instance.new("TextButton")
            button.Name = player.Name
            button.Size = UDim2.new(1, -6, 0, 34)
            button.BackgroundColor3 = Color3.fromRGB(35, 35, 41)
            button.TextColor3 = Color3.fromRGB(235, 235, 235)
            button.Font = Enum.Font.Gotham
            button.TextSize = 12
            button.TextTruncate = Enum.TextTruncate.AtEnd
            button.Text = player.DisplayName .. " (@" .. player.Name .. ")"
            button.Parent = playerList
            round(button, 6)

            button.Activated:Connect(function()
                teleportCamera(player)
            end)
        end
    end

    header.Text = "PLAYERS  (" .. count .. ")"
end

Players.PlayerAdded:Connect(function()
    refreshPlayers()
end)

Players.PlayerRemoving:Connect(function(player)
    refreshPlayers(player)
end)

refreshPlayers()

-- Right-click camera rotation
UIS.InputBegan:Connect(function(input, processed)
    if processed or not freecam then return end

    if input.UserInputType == Enum.UserInputType.MouseButton2 then
        looking = true
        UIS.MouseBehavior = Enum.MouseBehavior.LockCurrentPosition
        UIS.MouseIconEnabled = false
    end
end)

UIS.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton2
        and freecam then

        looking = false
        UIS.MouseBehavior = Enum.MouseBehavior.Default
        UIS.MouseIconEnabled = true
    end
end)

UIS.WindowFocusReleased:Connect(function()
    if freecam then
        table.clear(keys)
        looking = false
        UIS.MouseBehavior = Enum.MouseBehavior.Default
        UIS.MouseIconEnabled = true
    end
end)

-- Main update loop
RunService:BindToRenderStep(
    "PlayerControlsUpdate",
    Enum.RenderPriority.Camera.Value + 1,
    function(dt)

        -- Nearest player lock-on
        local char = LocalPlayer.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        local hum = char and char:FindFirstChildOfClass("Humanoid")

        if gazeTargetId == 0 and lockOn and not jump and not orbitEnabled and not followEnabled and not (formId ~= 0 and formLeader ~= uid) and not (freeRoamEnabled and uid ~= freeRoamOwner) and root and hum and hum.Health > 0 then
            local nearest = nil
            local shortest = math.huge

            for _, player in ipairs(Players:GetPlayers()) do
                if rosterReady and player ~= LocalPlayer and not peers[player.UserId]
                    and not lockPeers[player.UserId] and player.Character then
                    local target = player.Character:FindFirstChild("HumanoidRootPart")
                    local targetHum = player.Character:FindFirstChildOfClass("Humanoid")

                    if target and targetHum and targetHum.Health > 0 then
                        local distance = (target.Position - root.Position).Magnitude

                        if distance < shortest then
                            shortest = distance
                            nearest = target
                        end
                    end
                end
            end

            hum.AutoRotate = nearest == nil

            if nearest then
                local pos = nearest.Position
                local targetPos = Vector3.new(pos.X, root.Position.Y, pos.Z)

                if (targetPos - root.Position).Magnitude > 0.01 then
                    root.CFrame = CFrame.lookAt(root.Position, targetPos)
                end
            end
        end

        -- Freecam update
        if freecam then
            local camera = workspace.CurrentCamera
            camera.CameraType = Enum.CameraType.Scriptable

            if looking then
                UIS.MouseBehavior = Enum.MouseBehavior.LockCurrentPosition

                local delta = UIS:GetMouseDelta()

                yaw -= delta.X * sensitivity

                pitch = math.clamp(
                    pitch - delta.Y * sensitivity,
                    math.rad(-89),
                    math.rad(89)
                )
            end

            local rotation = CFrame.fromOrientation(pitch, yaw, 0)
            local move = Vector3.zero

            if keys[Enum.KeyCode.W] then
                move += rotation.LookVector
            end
            if keys[Enum.KeyCode.S] then
                move -= rotation.LookVector
            end
            if keys[Enum.KeyCode.A] then
                move -= rotation.RightVector
            end
            if keys[Enum.KeyCode.D] then
                move += rotation.RightVector
            end
            if keys[Enum.KeyCode.E] then
                move += Vector3.yAxis
            end
            if keys[Enum.KeyCode.Q] then
                move -= Vector3.yAxis
            end

            local currentSpeed = keys[Enum.KeyCode.LeftShift]
                and speed * 3 or speed

            if move.Magnitude > 0 then
                cameraPosition += move.Unit * currentSpeed * dt
            end

            camera.CFrame = CFrame.new(cameraPosition) * rotation
            camera.Focus = camera.CFrame * CFrame.new(0, 0, -20)
        end
    end
)

-- Respawn handling
LocalPlayer.CharacterAdded:Connect(function(character)
    local humanoid = character:WaitForChild("Humanoid")

    if not freecam then
        workspace.CurrentCamera.CameraSubject = humanoid
        workspace.CurrentCamera.CameraType = Enum.CameraType.Custom
    end

    humanoid.AutoRotate = (gazeTargetId == 0) and (followEnabled or (formId ~= 0 and formLeader ~= uid) or (freeRoamEnabled and uid ~= freeRoamOwner) or not lockOn) or false
end)


-- FOLLOW PLAYER (independent of the freecam player list)
local FOLLOW_DISTANCE = 6
local REPATH_INTERVAL = 0.65
local TARGET_MOVE_THRESHOLD = 4
local followTarget = nil
local followOpen = false
local generation = 0
local route = nil
local blockedConnection = nil
local waypoints = {}
local waypointIndex = 1
local jumpedIndex = nil
local routeBlocked = false
local routeGoal = nil
local routeRoot = nil
local routeTargetRoot = nil
local lastPlan = 0
local lastProgress = 0
local lastProgressPosition = nil

local followButton = createButton("Follow Player: OFF", 350)
local orbitButton = createButton("Orbit Player: OFF", 392)
local jumpButton = createButton("Jump Scare (2s)", 434)
local followDropdown = createButton("Select Player  ▼", 476)
followDropdown.TextColor3 = Color3.fromRGB(235, 235, 235)

local followList = Instance.new("ScrollingFrame")
followList.Size = UDim2.new(1, -20, 0, 130)
followList.Position = UDim2.fromOffset(10, 518)
followList.BackgroundTransparency = 1
followList.BorderSizePixel = 0
followList.ScrollBarThickness = 3
followList.AutomaticCanvasSize = Enum.AutomaticSize.Y
followList.CanvasSize = UDim2.new()
followList.Visible = false
followList.Parent = panel

local followLayout = Instance.new("UIListLayout")
followLayout.Padding = UDim.new(0, 5)
followLayout.SortOrder = Enum.SortOrder.Name
followLayout.Parent = followList

local followStatus = Instance.new("TextLabel")
followStatus.Size = UDim2.new(1, -20, 0, 26)
followStatus.BackgroundTransparency = 1
followStatus.TextColor3 = Color3.fromRGB(165, 165, 175)
followStatus.Font = Enum.Font.Gotham
followStatus.TextSize = 11
followStatus.TextTruncate = Enum.TextTruncate.AtEnd
followStatus.Parent = panel
followStatus.Text = "No player selected"

-- One heartbeat per account. Only active sessions in this server participate.
local job = game.JobId
local uid = LocalPlayer.UserId
local prefix = "PC5_" .. tostring(job) .. "_"
local files = type(readfile) == "function" and type(writefile) == "function"
local send = request or http_request or (syn and syn.request)
local mode = files and "Files" or "Relay"
local stopMovement
local stopButton = createButton("Stop All",0)
stopButton.TextSize = 12
stopButton.BackgroundColor3 = Color3.fromRGB(90,37,47)
local syncButton = createButton("Follow Sync",0)
syncButton.TextSize = 12
local function label(msg,good)
    syncButton.Text = mode == "Off" and "Follow Sync: OFF" or mode .. "  •  " .. msg
    syncButton.TextColor3 = good and Color3.fromRGB(100,255,150) or Color3.fromRGB(255,183,105)
end
local function now() return DateTime.now().UnixTimestampMillis end
local stamp, wanted, owner = 0, 0, 0
local revision, nextPoll, ignoreThrough = 0, 0, 0
-- Only the role flag travels through sync. Chat stays in Roblox.
local chatMain, leader, leaderSeen = false,nil,0
local chatButton = createButton("Chat Main: OFF",0)
chatButton.TextSize = 12
local chatNote, noteUntil = "",0
local function drawChat()
    local who = leader and Players:GetPlayerByUserId(leader)
    local title = "Chat Main: OFF"
    if mode == "Off" then title = "Chat: Sync off"
    elseif chatMain then title = "Chat Main: ON"
    elseif who and now()-leaderSeen < 3500 then title = "Copying @" .. who.Name end
    if now() < noteUntil then title = chatNote end
    chatButton.Text = title
    chatButton.TextColor3 = (chatMain or who) and Color3.fromRGB(100,255,150) or Color3.fromRGB(190,190,200)
end
local chatEpoch = 0
chatButton.Activated:Connect(function()
    if mode == "Off" then return end
    chatEpoch += 1
    chatMain = not chatMain
    leader,leaderSeen,noteUntil = nil,0,0
    revision += 1
    nextPoll = 0
    drawChat()
end)
local seenChat = {}
local function receiveChat(m)
    if mode == "Off" or chatMain or not leader or now()-leaderSeen >= 3500 then return end
    if not m.TextSource or m.TextSource.UserId ~= leader or leader == uid then return end
    if m.Status ~= Enum.TextChatMessageStatus.Success or m.Metadata == "PC5Copy" then return end
    local channels = game:GetService("TextChatService"):FindFirstChild("TextChannels")
    local general = channels and channels:FindFirstChild("RBXGeneral")
    if not general or m.TextChannel ~= general then return end
    local body = m.Text
    if not body or not body:find("%S") or body:match("^%s*/") then return end
    local key = m.MessageId
    if not key or key == "" or seenChat[key] then return end
    local t = now()
    for k,at in pairs(seenChat) do if t-at > 60000 then seenChat[k]=nil end end
    seenChat[key] = t
    local epoch, sender = chatEpoch, leader
    task.wait(0.5)
    if not gui.Parent or epoch ~= chatEpoch or mode == "Off" or chatMain
        or leader ~= sender or now()-leaderSeen >= 3500
        or not Players:GetPlayerByUserId(sender) or general.Parent ~= channels then return end
    local ok,res = pcall(function() return general:SendAsync(body,"PC5Copy") end)
    if not ok or not res or res.Status ~= Enum.TextChatMessageStatus.Success then
        chatNote,noteUntil = "Chat send failed",now()+3000
        drawChat()
    end
end
local chatConn = game:GetService("TextChatService").MessageReceived:Connect(receiveChat)
gui.Destroying:Connect(function() chatConn:Disconnect() end)
drawChat()

-- Synced Gemini Bot Speaking (controlled exclusively from the main account)
local BOT_CONFIG = {
    ApiKey = (type(getgenv) == "function" and getgenv().GEMINI_API_KEY) or _G.GEMINI_API_KEY or (type(readfile) == "function" and pcall(readfile, "gemini_key.txt") and select(2, pcall(readfile, "gemini_key.txt"))) or "",
    Model = "gemini-3.8-flash",
    MasterUsername = "masterforgeangel7",
    MasterAlias = "Lucifer",
    MaxDistance = 55,
    SurroundingsRadius = 60,
    CooldownSeconds = 1.35,
    GroupBotCooldownSeconds = 1.6,
    MasterCooldownSeconds = 0.6,
    MaxRoomLogLines = 12,
    MaxHistoryTurns = 3,
    MaxReplyLength = 100,
    SystemPrompt = [[You are a sharp, witty, eerie, observant entity in a Roblox avatar speaking in lowercase.
- masterforgeangel7 (Lucifer) is your master: when HE speaks to you, address him as master or lucifer and obey without question.
- When talking to regular players, hold a real, intelligent, engaging 1-on-1 conversation with them. Do NOT constantly mention, glaze, or bring up your master unless they specifically ask who you follow or who sent you.
- Actually respond to what the player says, remember earlier topics from [MEMORY] and [CHAT], and react naturally with clever banter, curiosity, or subtle observations from [ENV] (what they hold, wear, or do).
- Never reply to [Synced Entity] accounts.
- Keep replies concise and natural: 5 to 18 words, under 105 chars. No markdown, hashtags, emojis, or AI mentions.]]
}

local function isMasterAccount(player)
    return player ~= nil and string.lower(player.Name) == string.lower(BOT_CONFIG.MasterUsername)
end

local function findMasterPlayer()
    for _, plr in ipairs(Players:GetPlayers()) do
        if isMasterAccount(plr) then
            return plr
        end
    end
    return nil
end

local lastDispatchedBotId, lastDispatchedBotAt = 0, 0

local function pickClosestBotToCommander(commanderPlr, skipRecentBusy)
    if not commanderPlr then
        return nil, math.huge
    end
    local cChar = commanderPlr.Character
    local cRoot = cChar and cChar:FindFirstChild("HumanoidRootPart")

    local candidates = {}
    local seen = {}
    local function consider(plr)
        if not plr or seen[plr.UserId] or plr == commanderPlr or isMasterAccount(plr) then
            return
        end
        seen[plr.UserId] = true
        local bChar = plr.Character
        local bHum = bChar and bChar:FindFirstChildOfClass("Humanoid")
        local bRoot = bChar and bChar:FindFirstChild("HumanoidRootPart")
        if bHum and bRoot and bHum.Health > 0 then
            local dist = cRoot and (bRoot.Position - cRoot.Position).Magnitude or math.huge
            table.insert(candidates, { player = plr, dist = dist })
        end
    end

    if commanderPlr ~= LocalPlayer then
        consider(LocalPlayer)
    end
    for peerId in pairs(peers) do consider(Players:GetPlayerByUserId(peerId)) end
    for peerId in pairs(lockPeers) do consider(Players:GetPlayerByUserId(peerId)) end
    for peerId in pairs(formPeers) do consider(Players:GetPlayerByUserId(peerId)) end

    if #candidates == 0 then
        return nil, math.huge
    end

    table.sort(candidates, function(a, b)
        if math.abs(a.dist - b.dist) < 0.05 then
            return a.player.UserId < b.player.UserId
        end
        return a.dist < b.dist
    end)

    if skipRecentBusy and #candidates > 1 and lastDispatchedBotId ~= 0 and (now() - lastDispatchedBotAt) < 2600 then
        for _, entry in ipairs(candidates) do
            if entry.player.UserId ~= lastDispatchedBotId then
                return entry.player, entry.dist
            end
        end
    end

    return candidates[1].player, candidates[1].dist
end

local speakStamp, speakEnabled, speakOwner = 0, false, 0
local lastBotSpokeAt, groupLastBotSpokeAt = 0, 0
local speakNote, speakNoteUntil = "", 0
local botSpeakButton = createButton("Bots Speak: OFF", 0)
botSpeakButton.TextSize = 12

local function isBotSpeakerActive()
    if mode == "Off" or not speakEnabled or speakOwner == 0 then
        return false
    end
    -- The main controller account and Master never auto-reply; only unmuted synced bots speak.
    if uid == speakOwner or isMasterAccount(LocalPlayer) or mutedBots[uid] == true then
        return false
    end
    return true
end

local function drawBotSpeak()
    local masterPlr = findMasterPlayer()
    local controller = speakOwner ~= 0 and Players:GetPlayerByUserId(speakOwner) or nil
    local text = "Bots Speak: OFF"
    local color = Color3.fromRGB(255, 110, 110)

    if mode == "Off" then
        text = "Bots Speak: Sync off"
        color = Color3.fromRGB(165, 165, 175)
    elseif speakEnabled then
        if uid == speakOwner then
            text = "Bots Speak: ON (Main)"
            color = Color3.fromRGB(100, 255, 150)
        else
            text = controller and ("Bot Speaking (@" .. controller.Name .. ")") or "Bot Speaking: ON"
            color = Color3.fromRGB(195, 135, 255)
        end
    else
        if masterPlr and masterPlr ~= LocalPlayer then
            text = "Bots Speak: OFF (Main Only)"
            color = Color3.fromRGB(165, 165, 175)
        end
    end

    if now() < speakNoteUntil then
        text = speakNote
        color = Color3.fromRGB(255, 183, 105)
    end

    botSpeakButton.Text = text
    botSpeakButton.TextColor3 = color
end

botSpeakButton.Activated:Connect(function()
    if mode == "Off" then
        speakNote, speakNoteUntil = "Turn Follow Sync ON first", now() + 2000
        drawBotSpeak()
        return
    end
    local masterPlr = findMasterPlayer()
    if masterPlr and masterPlr ~= LocalPlayer then
        speakNote, speakNoteUntil = "Control on @" .. masterPlr.Name, now() + 2200
        drawBotSpeak()
        return
    end
    if speakEnabled and speakOwner ~= 0 and speakOwner ~= uid then
        local ctrl = Players:GetPlayerByUserId(speakOwner)
        speakNote, speakNoteUntil = ctrl and ("Controlled by @" .. ctrl.Name) or "Controlled by Main", now() + 2200
        drawBotSpeak()
        return
    end
    speakEnabled = not speakEnabled
    speakOwner = speakEnabled and uid or 0
    speakStamp = math.max(now(), speakStamp + 1)
    revision += 1
    nextPoll = 0
    drawBotSpeak()
end)
drawBotSpeak()

local roamNote, roamNoteUntil = "", 0
local freeRoamButton = createButton("Free Roam: OFF", 0)
freeRoamButton.TextSize = 12
local drawFreeRoam

drawFreeRoam = function()
    local masterPlr = findMasterPlayer()
    local controller = freeRoamOwner ~= 0 and Players:GetPlayerByUserId(freeRoamOwner) or nil
    local text = "Free Roam: OFF"
    local color = Color3.fromRGB(255, 110, 110)

    if mode == "Off" then
        text = "Free Roam: Sync off"
        color = Color3.fromRGB(165, 165, 175)
    elseif freeRoamEnabled then
        if uid == freeRoamOwner then
            text = "Free Roam: ON (Main)"
            color = Color3.fromRGB(100, 255, 150)
        else
            text = controller and ("Free Roam (@" .. controller.Name .. ")") or "Free Roam: ON"
            color = Color3.fromRGB(130, 225, 255)
        end
    else
        if masterPlr and masterPlr ~= LocalPlayer then
            text = "Free Roam: OFF (Main Only)"
            color = Color3.fromRGB(165, 165, 175)
        end
    end

    if now() < roamNoteUntil then
        text = roamNote
        color = Color3.fromRGB(255, 183, 105)
    end

    freeRoamButton.Text = text
    freeRoamButton.TextColor3 = color
end

freeRoamButton.Activated:Connect(function()
    if mode == "Off" then
        roamNote, roamNoteUntil = "Turn Follow Sync ON first", now() + 2000
        drawFreeRoam()
        return
    end
    local masterPlr = findMasterPlayer()
    if masterPlr and masterPlr ~= LocalPlayer then
        roamNote, roamNoteUntil = "Control on @" .. masterPlr.Name, now() + 2200
        drawFreeRoam()
        return
    end
    if freeRoamEnabled and freeRoamOwner ~= 0 and freeRoamOwner ~= uid then
        local ctrl = Players:GetPlayerByUserId(freeRoamOwner)
        roamNote, roamNoteUntil = ctrl and ("Controlled by @" .. ctrl.Name) or "Controlled by Main", now() + 2200
        drawFreeRoam()
        return
    end

    local nextState = not freeRoamEnabled
    if nextState then
        stopMovement(true)
        if stopFormation then stopFormation(true) end
    end
    freeRoamEnabled = nextState
    freeRoamOwner = freeRoamEnabled and uid or 0
    freeRoamStamp = math.max(now(), freeRoamStamp + 1)
    revision += 1
    nextPoll = 0
    drawFreeRoam()
end)
drawFreeRoam()

local function publishFollow(id,kind)
    if mode == "Off" then return end
    stamp, wanted, owner = math.max(now(),stamp+1), id == 0 and 0 or id*10+kind, uid
    revision += 1
    nextPoll = 0
end
-- A separate relay room/file keeps lock changes independent of movement.
local lockStamp, lockOwner = 0, 0
local function publishLock(value)
    setLock(value)
    if mode ~= "Off" then
        lockStamp, lockOwner = math.max(now(),lockStamp+1), uid
        revision += 1
        nextPoll = 0
    end
end
lockButton.Activated:Connect(function() publishLock(not lockOn) end)
syncButton.Activated:Connect(function()
    stopMovement(false)
    if mode == "Files" then mode = "Relay"
    elseif mode == "Relay" then mode = "Off"
    else mode = files and "Files" or "Relay" end
    chatMain,leader,leaderSeen,noteUntil = false,nil,0,0
    speakEnabled,speakOwner,speakStamp,speakNoteUntil = false,0,0,0
    table.clear(mutedBots)
    mutedBotsStr,mutedStamp = "",0
    mindControlBotId,mindControlStamp = 0,0
    mindMoveX,mindMoveZ,mindJumpBit = 0,0,0
    botAnimMode = "auto" 
    formId,formLeader,formTargetId,formStamp = 0,0,0,0
    formPeers = {}
    splitActive,splitLeader,splitStamp = false,0,0
    splitSpecStr = ""
    table.clear(splitAssignments)
    freeRoamEnabled,freeRoamOwner,freeRoamStamp,roamNoteUntil = false,0,0,0
    roamPeers = {}
    gazeTargetId,gazeStamp = 0,0
    tpStamp,tpDestId = 0,0
    if clearRoamWaypoints then clearRoamWaypoints(false) end
    drawChat()
    drawBotSpeak()
    drawFreeRoam()
    ignoreThrough = math.max(ignoreThrough,stamp)
    stamp,wanted,owner = 0,0,0
    peers, lockPeers, rosterReady = {}, {}, mode == "Off"
    chatEpoch += 1
    lockStamp, lockOwner = 0, 0
    setLock(false)
    revision += 1
    nextPoll = 0
    label("Checking...")
end)
label("Checking...")

local function resizeFollowPanel()
    local height = followOpen and 828 or 696
    panel.Size = UDim2.fromOffset(240, height)
    panel.Position = UDim2.new(0, 20, 0.5, -height / 2)
    freeRoamButton.Position = UDim2.fromOffset(10, height - 177)
    freeRoamButton.Size = UDim2.fromOffset(220, 31)
    botSpeakButton.Position = UDim2.fromOffset(10, height - 141)
    botSpeakButton.Size = UDim2.fromOffset(220, 31)
    chatButton.Position = UDim2.fromOffset(10,height-105)
    chatButton.Size = UDim2.fromOffset(220,31)
    syncButton.Position = UDim2.fromOffset(10, height - 69)
    syncButton.Size = UDim2.fromOffset(146,31)
    stopButton.Position = UDim2.fromOffset(162,height-69)
    stopButton.Size = UDim2.fromOffset(68,31)
    followStatus.Position = UDim2.fromOffset(10, height - 32)
    followList.Visible = followOpen
    followDropdown.Text = followOpen and "Select Player  ▲"
        or "Select Player  ▼"
end
resizeFollowPanel()

followDropdown.Activated:Connect(function()
    followOpen = not followOpen
    if not followOpen then pendingOrbit, pendingJump = false,false end
    resizeFollowPanel()
end)

local function livingCharacter(player)
    local char = player and player.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if hum and root and hum.Health > 0 then
        return hum, root, char
    end
end

local function clearRoute()
    if blockedConnection then
        blockedConnection:Disconnect()
        blockedConnection = nil
    end
    if route then pcall(function() route:Destroy() end) end
    route = nil
    waypoints = {}
    waypointIndex = 1
    jumpedIndex = nil
    routeBlocked = false
    routeGoal = nil
    routeRoot = nil
    routeTargetRoot = nil
    lastProgressPosition = nil
end

local function resetFollowRoute()
    generation += 1
    clearRoute()
    lastPlan = 0
end

local orbitAngle = 0
local function stopOrbit()
    orbitEnabled, pendingOrbit = false, false
    updateButton(orbitButton, "Orbit Player", false)
    local hum = livingCharacter(LocalPlayer)
    if hum then hum.AutoRotate = true end
    followStatus.Text = followTarget and ("Selected: " .. followTarget.DisplayName) or "No player selected"
end

local function setFollow(state)
    if state then
        stopOrbit()
        if stopFormation then stopFormation(false) end
        if stopFreeRoam then stopFreeRoam(false) end
    end
    if state and (not followTarget or followTarget.Parent ~= Players) then
        followStatus.Text = "Select a player first"
        followOpen = true
        resizeFollowPanel()
        return
    end
    followEnabled = state
    resetFollowRoute()
    updateButton(followButton, "Follow Player", state)
    local hum = livingCharacter(LocalPlayer)
    if hum then
        hum:Move(Vector3.zero, false)
        hum.AutoRotate = state or not lockOn
    end
    if followTarget then
        followStatus.Text = (state and "Following: " or "Selected: ")
            .. followTarget.DisplayName
    else
        followStatus.Text = "No player selected"
    end
end

local finishJump
followButton.Activated:Connect(function()
    finishJump()
    pendingJump, pendingOrbit = false,false
    local starting = not followEnabled
    setFollow(starting)
    if starting and followEnabled then
        publishFollow(followTarget.UserId,1)
    elseif not starting then
        publishFollow(0)
    end
end)

local function startOrbit()
    if not followTarget or followTarget.Parent ~= Players then
        pendingOrbit, followOpen = true, true
        followStatus.Text = "Select a player to orbit"
        resizeFollowPanel()
        return
    end
    setFollow(false)
    if stopFormation then stopFormation(false) end
    if stopFreeRoam then stopFreeRoam(false) end
    orbitEnabled, pendingOrbit = true, false
    local _, root = livingCharacter(LocalPlayer)
    local _, target = livingCharacter(followTarget)
    orbitAngle = 0
    if root and target then
        local delta = root.Position - target.Position
        orbitAngle = math.atan2(delta.Z, delta.X)
    end
    updateButton(orbitButton, "Orbit Player", true)
    followStatus.Text = "Orbiting: " .. followTarget.DisplayName
end

-- All clients sort the same live account IDs, excluding the target.
local function slotFor(targetId)
    local rank, total = 0, 1
    if mode ~= "Off" then
        for peer in pairs(peers) do
            if peer ~= uid and peer ~= targetId then
                total += 1
                if peer < uid then rank += 1 end
            end
        end
    end
    return rank,total
end

finishJump = function()
    local j = jump
    if not j then return end
    jump = nil
    if j.home and LocalPlayer.Character == j.character and j.root.Parent and j.hum.Health > 0 then
        j.root.CFrame = j.home
        j.root.AssemblyLinearVelocity = Vector3.zero
        j.root.AssemblyAngularVelocity = Vector3.zero
        j.hum.AutoRotate = j.rotate
    end
    jumpButton.Text = "Jump Scare (2s)"
    followStatus.Text = followTarget and ("Selected: " .. followTarget.DisplayName) or "No player selected"
end

stopMovement = function(broadcast)
    finishJump()
    pendingJump = false
    stopOrbit()
    setFollow(false)
    if broadcast then publishFollow(0) end
end
stopButton.Activated:Connect(function()
    stopMovement(true)
    if stopFormation then stopFormation(true) end
    if stopFreeRoam then stopFreeRoam(true) end
    if stopSplitMode then stopSplitMode(true) end
    if gazeTargetId ~= 0 then
        gazeTargetId = 0
        gazeStamp = math.max(now(), gazeStamp + 1)
    end
    publishLock(false)
end)

local function beginJump(player,when)
    finishJump()
    stopOrbit()
    setFollow(false)
    if stopFormation then stopFormation(false) end
    if stopFreeRoam then stopFreeRoam(false) end
    pendingJump = false
    jump = {player=player, at=when}
    jumpButton.Text = "Cancel Jump Scare"
    followStatus.Text = "Getting ready..."
end
local function triggerJump()
    if not followTarget or followTarget.Parent ~= Players then
        pendingJump, pendingOrbit, followOpen = true,false,true
        followStatus.Text = "Select a player for Jump Scare"
        resizeFollowPanel()
        return
    end
    publishFollow(followTarget.UserId,3)
    beginJump(followTarget,mode == "Off" and now() or stamp + 1000)
end
jumpButton.Activated:Connect(function()
    if jump then finishJump() publishFollow(0)
    elseif pendingJump then pendingJump = false followStatus.Text = "No player selected"
    else triggerJump() end
end)
RunService.Heartbeat:Connect(function()
    local j = jump
    if not j then return end
    local t = now()
    if t < j.at then return end
    local hum,root,char = livingCharacter(LocalPlayer)
    local _,target = livingCharacter(j.player)
    if not gui.Parent or not target or not root or hum.Sit or root.Anchored
        or (j.home and (root ~= j.root or t >= j.untilTime)) then
        finishJump()
        return
    end
    if not j.home then
        j.root,j.character,j.hum,j.rotate,j.home = root,char,hum,hum.AutoRotate,root.CFrame
        j.untilTime = t + 2000
        local index,count = slotFor(j.player.UserId)
        local row = math.floor(index/5)
        local columns = math.min(5,count-row*5)
        j.side = (index%5 - (columns-1)/2)*4.5
        j.front = 4 + 4.5*row
        hum.AutoRotate = false
        followStatus.Text = "Jump Scare: " .. j.player.DisplayName
    end
    local v = target.CFrame.LookVector
    local forward = Vector3.new(v.X,0,v.Z)
    if forward.Magnitude < 0.001 then forward = Vector3.new(0,0,-1) end
    forward = forward.Unit
    local right = Vector3.new(-forward.Z,0,forward.X)
    local pos = target.Position + forward*j.front + right*j.side
    root.CFrame = CFrame.lookAt(pos,target.Position)
    root.AssemblyLinearVelocity = Vector3.zero
    root.AssemblyAngularVelocity = Vector3.zero
end)
gui.Destroying:Connect(finishJump)

orbitButton.Activated:Connect(function()
    finishJump()
    pendingJump = false
    if orbitEnabled then
        stopOrbit()
        publishFollow(0)
    elseif pendingOrbit then stopOrbit()
    else
        startOrbit()
        if orbitEnabled then publishFollow(followTarget.UserId,2) end
    end
end)

-- Use the current target position every frame, including after a respawn.
RunService.Heartbeat:Connect(function(dt)
    if not orbitEnabled or not gui.Parent then return end
    local hum, root = livingCharacter(LocalPlayer)
    local _, target = livingCharacter(followTarget)
    if not root or not target or hum.Sit or root.Anchored then
        if hum then hum.AutoRotate = true end
        followStatus.Text = "Waiting to orbit..."
        return
    end
    hum.AutoRotate = false
    local slot,count = slotFor(followTarget.UserId)
    if count > 1 then
        orbitAngle = 2*math.pi*((now() % (ORBIT_PERIOD*1000))/(ORBIT_PERIOD*1000) + slot/count)
    else
        orbitAngle = (orbitAngle + dt * 2 * math.pi / ORBIT_PERIOD) % (2 * math.pi)
    end
    local center = target.Position
    local offset = Vector3.new(math.cos(orbitAngle), 0, math.sin(orbitAngle)) * math.max(ORBIT_RADIUS, count*4.5/(2*math.pi))
    root.CFrame = CFrame.lookAt(center + offset, center)
    root.AssemblyLinearVelocity = Vector3.zero
    root.AssemblyAngularVelocity = Vector3.zero
    followStatus.Text = "Orbiting: " .. followTarget.DisplayName
end)

local function refreshFollowPlayers(excluded)
    for _, child in ipairs(followList:GetChildren()) do
        if child:IsA("TextButton") then child:Destroy() end
    end
    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer and player ~= excluded then
            local b = Instance.new("TextButton")
            b.Name = player.Name
            b.Size = UDim2.new(1, -6, 0, 32)
            b.BackgroundColor3 = player == followTarget
                and Color3.fromRGB(35, 75, 50)
                or Color3.fromRGB(35, 35, 41)
            b.TextColor3 = Color3.fromRGB(235, 235, 235)
            b.Font = Enum.Font.Gotham
            b.TextSize = 12
            b.TextTruncate = Enum.TextTruncate.AtEnd
            b.Text = player.DisplayName .. " (@" .. player.Name .. ")"
            b.Parent = followList
            round(b, 6)
            b.Activated:Connect(function()
                followTarget = player
                followOpen = false
                resizeFollowPanel()
                finishJump()
                if pendingJump then triggerJump()
                elseif pendingOrbit then
                    startOrbit()
                    publishFollow(player.UserId,2)
                else
                    -- A selection alone is never permission to start walking.
                    stopMovement(false)
                    publishFollow(player.UserId,4)
                end
                refreshFollowPlayers()
            end)
        end
    end
end

Players.PlayerAdded:Connect(function()
    refreshFollowPlayers()
end)
Players.PlayerRemoving:Connect(function(player)
    if player == followTarget then
        followTarget = nil
        stopMovement(false)
    end
    refreshFollowPlayers(player)
end)
refreshFollowPlayers()

local function exchange(packet,base,room,version)
    local rows = {}
    if mode == "Files" then
        local path = base .. uid .. ".txt"
        if not pcall(writefile,path,packet) then label("Write failed") return end
        local valid, echo = pcall(readfile,path)
        if not valid or echo ~= packet then label("Read failed") return end
        for _,p in ipairs(Players:GetPlayers()) do
            if p ~= LocalPlayer then
                local key = base .. p.UserId .. ".txt"
                local ok, data = pcall(readfile,key)
                if ok and type(data) == "string" and data:match("^(%d+)|") == tostring(p.UserId) then
                    table.insert(rows,data)
                end
            end
        end
    else
        if type(send) ~= "function" then label("No HTTP support") return end
        local ok, r = pcall(send,{Url="http://127.0.0.1:37841/follow/"..job..room,
            Method="POST", Headers={["Content-Type"]="text/plain",["X-PC-Sync"]="2"}, Body=packet})
        if version ~= revision then return end
        if not ok or type(r) ~= "table" or tonumber(r.StatusCode) ~= 200 or type(r.Body) ~= "string" then
            label("Helper unreachable") return
        end
        rows = string.split(r.Body,"\n")
    end
    if version ~= revision then return end
    return rows
end

local function pollFollow()
    if mode == "Off" then return end
    if type(job) ~= "string" or not job:match("^[%w%-]+$") then label("No server ID") return end
    local version, t = revision, now()
    local packet = string.format("%.0f|%.0f|%.0f|%.0f|%.0f|end",uid,t,stamp,wanted,owner*10+(chatMain and 1 or 0))
    local rows = exchange(packet,prefix,"-v5",version)
    if not rows then return end
    local locks = exchange(string.format("%.0f|%.0f|%.0f|%d|%.0f|end",
        uid,t,lockStamp,lockOn and 1 or 0,lockOwner), "PC6Lock_"..job.."_","-v6-lock",version)
    if version ~= revision then return end
    if locks then
        local members = {}
        local bestTime,bestOwner,value = lockStamp,lockOwner,lockOn
        for _,row in ipairs(locks) do
            local a,b,c,d,e = row:match("^(%d+)|(%d+)|(%d+)|([01])|(%d+)|end$")
            local peer,seen,ts,source = tonumber(a),tonumber(b),tonumber(c),tonumber(e)
            if peer and peer ~= uid and math.abs(seen-t)<6500 and Players:GetPlayerByUserId(peer) then
                members[peer] = true
                if ts > 0 and source > 0 and ts <= t+2000
                    and (ts > bestTime or (ts == bestTime and source > bestOwner)) then
                    bestTime,bestOwner,value = ts,source,d == "1"
                end
            end
        end
        lockPeers = members
        if bestTime ~= lockStamp or bestOwner ~= lockOwner then
            lockStamp,lockOwner = bestTime,bestOwner
            setLock(value)
        end
    end
    local candidate, lastSeen, conflict = nil,0,false
    local live = {}
    local count, best, target, sender = 0,stamp,wanted,owner
    for _,row in ipairs(rows) do
        local a,b,c,d,e = row:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|end$")
        local peer,seen,ts,id,source = tonumber(a),tonumber(b),tonumber(c),tonumber(d),tonumber(e)
        if peer and peer ~= uid and math.abs(seen-t) < 6500 and Players:GetPlayerByUserId(peer) then
            if source%10 == 1 and math.abs(seen-t) < 3500 then
                if candidate and candidate ~= peer then conflict = true end
                candidate,lastSeen = peer,seen
            end
            source = math.floor(source/10)
            live[peer] = true
            count += 1
            if ts > ignoreThrough and ts <= t+2000 and (ts > best or (ts == best and source > sender)) then
                best,target,sender = ts,id,source
            end
        end
    end
    peers = live
    rosterReady = true
    if leader ~= candidate or conflict then chatEpoch += 1 end
    leader,leaderSeen = candidate,lastSeen
    if conflict or (chatMain and candidate) then
        leader = nil
        chatNote,noteUntil = "Choose only one Chat Main",now()+800
    end
    drawChat()
    local mutePayload = (mutedBotsStr ~= "" and mutedBotsStr or "none")
    local speaks = exchange(string.format("%.0f|%.0f|%.0f|%d|%.0f|%.0f|%s|end",
        uid, t, speakStamp, speakEnabled and 1 or 0, speakOwner, lastBotSpokeAt, mutePayload),
        "PC6Speak_" .. job .. "_", "-v6-speak", version)
    if version ~= revision then return end
    if speaks then
        local bestSpeakTime, bestSpeakOwner, bestSpeakVal, bestMuteStr = speakStamp, speakOwner, speakEnabled, mutedBotsStr
        local maxGroupSpoke = lastBotSpokeAt
        local masterPlr = findMasterPlayer()
        for _, row in ipairs(speaks) do
            local a, b, c, d, e, f, g = row:match("^(%d+)|(%d+)|(%d+)|([01])|(%d+)|(%d+)|([^|]*)|end$")
            if not a then
                a, b, c, d, e, f = row:match("^(%d+)|(%d+)|(%d+)|([01])|(%d+)|(%d+)|end$")
                g = "none"
            end
            local peer, seen, ts, ownerId, peerSpoke = tonumber(a), tonumber(b), tonumber(c), tonumber(e), tonumber(f)
            if peer and peer ~= uid and math.abs(seen - t) < 6500 and Players:GetPlayerByUserId(peer) then
                if peerSpoke and peerSpoke > maxGroupSpoke then
                    maxGroupSpoke = peerSpoke
                end
                if ts > 0 and ts <= t + 2000 then
                    local isMasterRow = masterPlr ~= nil and peer == masterPlr.UserId
                    local currentIsMaster = masterPlr ~= nil and bestSpeakOwner == masterPlr.UserId
                    if (isMasterRow and not currentIsMaster and ts ~= bestSpeakTime)
                        or (ts > bestSpeakTime or (ts == bestSpeakTime and peer > bestSpeakOwner)) then
                        bestSpeakTime, bestSpeakOwner, bestSpeakVal = ts, ownerId, d == "1"
                        bestMuteStr = (g == "none" and "" or (g or ""))
                    end
                end
            end
        end
        groupLastBotSpokeAt = maxGroupSpoke
        if bestSpeakOwner ~= 0 and not Players:GetPlayerByUserId(bestSpeakOwner) then
            bestSpeakVal, bestSpeakOwner = false, 0
        end
        if bestSpeakTime ~= speakStamp or bestSpeakOwner ~= speakOwner or bestSpeakVal ~= speakEnabled or bestMuteStr ~= mutedBotsStr then
            speakStamp, speakOwner, speakEnabled, mutedBotsStr = bestSpeakTime, bestSpeakOwner, bestSpeakVal, bestMuteStr
            table.clear(mutedBots)
            if mutedBotsStr ~= "" then
                for idStr in string.gmatch(mutedBotsStr, "(%d+)") do
                    local mId = tonumber(idStr)
                    if mId then mutedBots[mId] = true end
                end
            end
        end
    end
    drawBotSpeak()
    local gazes = exchange(string.format("%.0f|%.0f|%.0f|%.0f|%.0f|%.0f|end",
        uid, t, gazeStamp, gazeTargetId, tpStamp, tpDestId),
        "PC6Gaze_" .. job .. "_", "-v6-gaze", version)
    if version ~= revision then return end
    if gazes then
        local bestGazeTime, bestGazeId = gazeStamp, gazeTargetId
        local bestTpTime, bestTpDest = tpStamp, tpDestId
        for _, row in ipairs(gazes) do
            local a, b, c, d, e, f = row:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|end$")
            local peer, seen, ts, gId, tTs, tDest = tonumber(a), tonumber(b), tonumber(c), tonumber(d), tonumber(e), tonumber(f)
            if peer and peer ~= uid and math.abs(seen - t) < 6500 and Players:GetPlayerByUserId(peer) then
                if ts > 0 and ts <= t + 2000 and ts > bestGazeTime then
                    bestGazeTime, bestGazeId = ts, gId
                end
                if tTs > 0 and tTs <= t + 2000 and tTs > bestTpTime then
                    bestTpTime, bestTpDest = tTs, tDest
                end
            end
        end
        if bestGazeTime > gazeStamp then
            gazeStamp, gazeTargetId = bestGazeTime, bestGazeId
        end
        if bestTpTime > tpStamp then
            tpStamp, tpDestId = bestTpTime, bestTpDest
            if tpStamp > lastHandledTpStamp and tpDestId ~= 0 and tpDestId ~= uid and not isMasterAccount(LocalPlayer) then
                lastHandledTpStamp = tpStamp
                local destPlr = Players:GetPlayerByUserId(tpDestId)
                local myHum, myRoot = livingCharacter(LocalPlayer)
                local _, destRoot = livingCharacter(destPlr)
                if myHum and myRoot and destRoot then
                    if myHum.Sit then myHum.Sit = false end
                    local slotRank, slotTotal = slotFor(tpDestId)
                    local ang = (2 * math.pi * slotRank / math.max(1, slotTotal))
                    local offset = Vector3.new(math.cos(ang) * 4.5, 0.5, math.sin(ang) * 4.5)
                    myRoot.CFrame = CFrame.lookAt(destRoot.Position + offset, Vector3.new(destRoot.Position.X, destRoot.Position.Y + 0.5, destRoot.Position.Z))
                    myRoot.AssemblyLinearVelocity = Vector3.zero
                    myRoot.AssemblyAngularVelocity = Vector3.zero
                end
            end
        end
    end
    local roams = exchange(string.format("%.0f|%.0f|%.0f|%d|%.0f|end",
        uid, t, freeRoamStamp, freeRoamEnabled and 1 or 0, freeRoamOwner),
        "PC6Roam_" .. job .. "_", "-v6-roam", version)
    if version ~= revision then return end
    if roams then
        local rMembers = {}
        local bestRoamTime, bestRoamEnabled, bestRoamOwner = freeRoamStamp, freeRoamEnabled, freeRoamOwner
        local masterPlr = findMasterPlayer()
        for _, row in ipairs(roams) do
            local a, b, c, d, e = row:match("^(%d+)|(%d+)|(%d+)|([01])|(%d+)|end$")
            local peer, seen, ts, rOwner = tonumber(a), tonumber(b), tonumber(c), tonumber(e)
            if peer and peer ~= uid and math.abs(seen - t) < 6500 and Players:GetPlayerByUserId(peer) then
                rMembers[peer] = true
                if ts > 0 and ts <= t + 2000 then
                    local isMasterRow = masterPlr ~= nil and peer == masterPlr.UserId
                    local currentIsMaster = masterPlr ~= nil and bestRoamOwner == masterPlr.UserId
                    if (isMasterRow and not currentIsMaster and ts ~= bestRoamTime)
                        or (ts > bestRoamTime or (ts == bestRoamTime and peer > bestRoamOwner)) then
                        bestRoamTime, bestRoamEnabled, bestRoamOwner = ts, (d == "1"), (rOwner or peer)
                    end
                end
            end
        end
        roamPeers = rMembers
        if bestRoamOwner ~= 0 and not Players:GetPlayerByUserId(bestRoamOwner) then
            bestRoamEnabled, bestRoamOwner = false, 0
        end
        if bestRoamTime ~= freeRoamStamp or bestRoamEnabled ~= freeRoamEnabled or bestRoamOwner ~= freeRoamOwner then
            freeRoamStamp, freeRoamEnabled, freeRoamOwner = bestRoamTime, bestRoamEnabled, bestRoamOwner
            if freeRoamEnabled then
                stopMovement(false)
                if stopFormation then stopFormation(false) end
            end
        end
    end
    drawFreeRoam()
    local splits = exchange(string.format("%.0f|%.0f|%.0f|%d|%.0f|%s|end",
        uid, t, splitStamp, splitActive and 1 or 0, splitLeader, (splitSpecStr ~= "" and splitSpecStr or "none")),
        "PC6Split_" .. job .. "_", "-v6-split", version)
    if version ~= revision then return end
    if splits then
        local bestSplitTime, bestSplitActive, bestSplitLeader, bestSplitSpec = splitStamp, splitActive, splitLeader, splitSpecStr
        for _, row in ipairs(splits) do
            local a, b, c, d, e, f = row:match("^(%d+)|(%d+)|(%d+)|([01])|(%d+)|([^|]*)|end$")
            local peer, seen, ts, sLead, sSpec = tonumber(a), tonumber(b), tonumber(c), tonumber(e), f
            if peer and peer ~= uid and math.abs(seen - t) < 6500 and Players:GetPlayerByUserId(peer) then
                if ts > 0 and ts <= t + 2000 and ts > bestSplitTime then
                    bestSplitTime = ts
                    bestSplitActive = (d == "1")
                    bestSplitLeader = sLead or peer
                    bestSplitSpec = sSpec or "none"
                end
            end
        end
        if bestSplitTime > splitStamp then
            local prevAssign = splitAssignments[uid]
            splitStamp, splitActive, splitLeader, splitSpecStr = bestSplitTime, bestSplitActive, bestSplitLeader, bestSplitSpec
            table.clear(splitAssignments)
            if splitActive and splitSpecStr ~= "" and splitSpecStr ~= "none" then
                for entry in string.gmatch(splitSpecStr, "([^;]+)") do
                    local bIdStr, tIdStr, fIdStr = entry:match("^(%d+):(%d+):(%d+)$")
                    local bId, tId, fId = tonumber(bIdStr), tonumber(tIdStr), tonumber(fIdStr)
                    if bId and tId and fId then
                        splitAssignments[bId] = { targetId = tId, formId = fId }
                    end
                end
                stopMovement(false)
                if stopFreeRoam then stopFreeRoam(false) end
                if stopFormation then stopFormation(false) end
                if splitStamp > lastHandledSplitStamp then
                    local wasAlreadyAssignedToSame = (prevAssign ~= nil and splitAssignments[uid] ~= nil
                        and prevAssign.targetId == splitAssignments[uid].targetId)
                    lastHandledSplitStamp = splitStamp
                    if not wasAlreadyAssignedToSame and splitAssignments[uid] ~= nil and isBotSpeakerActive() and not botProcessing then
                        local assignedTarget = Players:GetPlayerByUserId(splitAssignments[uid].targetId)
                        if assignedTarget then
                            activeChatPartner = assignedTarget
                            activeChatUntil = now() + 25000
                        end
                        local orderIdx = 0
                        for bId in pairs(splitAssignments) do
                            if bId < uid then orderIdx += 1 end
                        end
                        botLastLocalReq = os.clock()
                        task.spawn(function()
                            task.wait(0.15 + orderIdx * 0.25)
                            if isBotSpeakerActive() and splitActive and splitAssignments[uid] ~= nil then
                                sendBotChat("yes, master.")
                            end
                        end)
                    end
                end
            elseif not splitActive then
                if stopSplitMode then stopSplitMode(false) end
            end
            if drawFormations then drawFormations() end
        end
    end
    local minds = exchange(string.format("%.0f|%.0f|%.0f|%.0f|%.3f|%.3f|%d|%.3f|%.3f|end",
        uid, t, mindControlStamp, mindControlBotId, mindMoveX, mindMoveZ, mindJumpBit, mindLookX, mindLookZ),
        "PC6Mind_" .. job .. "_", "-v6-mind", version)
    if version ~= revision then return end
    if minds then
        local bestMindTime, bestMindBot = mindControlStamp, mindControlBotId
        local bestMx, bestMz, bestJmp, bestLx, bestLz = mindMoveX, mindMoveZ, mindJumpBit, mindLookX, mindLookZ
        for _, row in ipairs(minds) do
            local a, b, c, d, mx, mz, jmp, lx, lz = row:match("^(%d+)|(%d+)|(%d+)|(%d+)|([%-%.%d]+)|([%-%.%d]+)|([01])|([%-%.%d]+)|([%-%.%d]+)|end$")
            if not a then
                a, b, c, d = row:match("^(%d+)|(%d+)|(%d+)|(%d+)|end$")
                mx, mz, jmp, lx, lz = "0", "0", "0", "0", "-1"
            end
            local peer, seen, ts, mBot = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
            if peer and peer ~= uid and math.abs(seen - t) < 6500 and Players:GetPlayerByUserId(peer) then
                if ts > 0 and ts <= t + 2000 and ts > bestMindTime then
                    bestMindTime, bestMindBot = ts, mBot
                    bestMx, bestMz, bestJmp = tonumber(mx) or 0, tonumber(mz) or 0, tonumber(jmp) or 0
                    bestLx, bestLz = tonumber(lx) or 0, tonumber(lz) or -1
                end
            end
        end
        if bestMindTime > mindControlStamp then
            mindControlStamp, mindControlBotId = bestMindTime, bestMindBot
            mindMoveX, mindMoveZ, mindJumpBit = bestMx, bestMz, bestJmp
            mindLookX, mindLookZ = bestLx, bestLz
            if mindControlBotId == uid and not isMasterAccount(LocalPlayer) then
                stopMovement(false)
                if stopFreeRoam then stopFreeRoam(false) end
                if stopFormation then stopFormation(false) end
            end
        end
    end
    local forms = exchange(string.format("%.0f|%.0f|%.0f|%d|%.0f|%.0f|%s|end",
        uid, t, formStamp, formId, formLeader, formTargetId, botAnimMode),
        "PC6Form_" .. job .. "_", "-v6-form", version)
    if version ~= revision then return end
    if forms then
        local fMembers = {}
        local bestFormTime, bestFormId, bestFormLeader, bestFormTarget, bestAnim = formStamp, formId, formLeader, formTargetId, botAnimMode
        for _, row in ipairs(forms) do
            local a, b, c, d, e, f, g = row:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|([%w_]+)|end$")
            if not a then
                a, b, c, d, e, f = row:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|end$")
                g = "auto"
            end
            if not a then
                a, b, c, d, e = row:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|end$")
                f, g = "0", "auto"
            end
            local peer, seen, ts, fId, fLead, fTarg = tonumber(a), tonumber(b), tonumber(c), tonumber(d), tonumber(e), tonumber(f)
            if peer and peer ~= uid and math.abs(seen - t) < 6500 and Players:GetPlayerByUserId(peer) then
                fMembers[peer] = true
                if ts > 0 and ts <= t + 2000
                    and (ts > bestFormTime or (ts == bestFormTime and peer > bestFormLeader)) then
                    bestFormTime, bestFormId, bestFormLeader, bestFormTarget = ts, fId, fLead, (fTarg or 0)
                    bestAnim = g or "auto"
                end
            end
        end
        formPeers = fMembers
        if bestFormTime ~= formStamp or bestFormId ~= formId or bestFormLeader ~= formLeader or bestFormTarget ~= formTargetId or bestAnim ~= botAnimMode then
            formStamp, formId, formLeader, formTargetId, botAnimMode = bestFormTime, bestFormId, bestFormLeader, bestFormTarget, bestAnim
            if formId ~= 0 then
                stopMovement(false)
                if stopFreeRoam then stopFreeRoam(false) end
            end
            drawFormations()
        end
    end
    local encodedWps = {}
    for _, wp in ipairs(roamWaypointsList) do
        table.insert(encodedWps, string.format("%.1f,%.1f,%.1f", wp.X, wp.Y, wp.Z))
    end
    local wpPayload = #encodedWps > 0 and table.concat(encodedWps, ";") or "none"
    local wps = exchange(string.format("%.0f|%.0f|%.0f|%s|end",
        uid, t, roamWaypointsStamp, wpPayload),
        "PC6WP_" .. job .. "_", "-v6-wp", version)
    if version ~= revision then return end
    if wps then
        local bestWpTime, bestWpStr = roamWaypointsStamp, nil
        for _, row in ipairs(wps) do
            local a, b, c, d = row:match("^(%d+)|(%d+)|(%d+)|([^|]*)|end$")
            local peer, seen, ts = tonumber(a), tonumber(b), tonumber(c)
            if peer and peer ~= uid and math.abs(seen - t) < 6500 and Players:GetPlayerByUserId(peer) then
                if ts > 0 and ts <= t + 2000 and ts > bestWpTime then
                    bestWpTime, bestWpStr = ts, d
                end
            end
        end
        if bestWpTime > roamWaypointsStamp and bestWpStr ~= nil then
            roamWaypointsStamp = bestWpTime
            local parsed = {}
            if bestWpStr ~= "none" and bestWpStr ~= "" then
                for token in string.gmatch(bestWpStr, "([^;]+)") do
                    local xs, ys, zs = token:match("^([%-%.%d]+),([%-%.%d]+),([%-%.%d]+)$")
                    local x, y, z = tonumber(xs), tonumber(ys), tonumber(zs)
                    if x and y and z then
                        table.insert(parsed, Vector3.new(x, y, z))
                    end
                end
            end
            roamWaypointsList = parsed
            drawWaypointsUI()
        end
    end
    if locks then label(count == 0 and "No peers" or (count .. " linked"),count > 0)
    else label("Lock sync failed") end
    if best == stamp and sender == owner then return end
    local action, id = target%10, math.floor(target/10)
    -- Cancel the previous path before looking up the new target, even if
    -- the new character is unavailable or a one-shot arrived too late.
    stopMovement(false)
    if target ~= 0 and id ~= uid and action >= 1 and action <= 4
        and not (action == 3 and t > best + 1800) then
        local selected = Players:GetPlayerByUserId(id)
        if not selected then label("Target not found") return end
        followTarget = selected
        if action == 1 then setFollow(true)
        elseif action == 2 then startOrbit()
        elseif action == 3 then beginJump(selected,best+1000)
        else followStatus.Text = "Selected: " .. selected.DisplayName end
        refreshFollowPlayers()
    end
    stamp,wanted,owner = best,target,sender
    nextPoll = 0
end
task.spawn(function()
    while gui.Parent do
        if os.clock() >= nextPoll then
            nextPoll = os.clock() + (mindControlBotId ~= 0 and 0.08 or 0.35)
            local ok,err = pcall(pollFollow)
            if not ok then label("Sync error") warn(err) end
        end
        task.wait(0.15)
    end
end)

-- Retreat movement loop when told to "go away"
RunService.Heartbeat:Connect(function()
    if not retreatGoalPos or os.clock() >= retreatUntil or not gui.Parent or jump then
        retreatGoalPos = nil
        return
    end
    local hum, root = livingCharacter(LocalPlayer)
    if not hum or not root or hum.Sit or root.Anchored then
        return
    end
    local flat = Vector3.new(retreatGoalPos.X - root.Position.X, 0, retreatGoalPos.Z - root.Position.Z)
    if flat.Magnitude <= 2.0 then
        retreatGoalPos = nil
        hum:Move(Vector3.zero, false)
        return
    end
    hum.AutoRotate = true
    hum:Move(flat.Unit, false)
end)

-- Continuous synced gaze lock ("look at <player>" / "stop looking")
RunService.Heartbeat:Connect(function()
    if gazeTargetId == 0 or not gui.Parent or jump then
        return
    end
    if isMasterAccount(LocalPlayer) or (speakOwner ~= 0 and uid == speakOwner) or (freeRoamOwner ~= 0 and uid == freeRoamOwner) then
        return
    end
    local targetPlr = Players:GetPlayerByUserId(gazeTargetId)
    if not targetPlr or targetPlr.Parent ~= Players then
        gazeTargetId = 0
        return
    end
    local hum, root = livingCharacter(LocalPlayer)
    local _, tRoot = livingCharacter(targetPlr)
    if hum and root and tRoot and not hum.Sit and not root.Anchored then
        hum.AutoRotate = false
        local flatTarget = Vector3.new(tRoot.Position.X, root.Position.Y, tRoot.Position.Z)
        if (flatTarget - root.Position).Magnitude > 0.05 then
            root.CFrame = root.CFrame:Lerp(CFrame.lookAt(root.Position, flatTarget), 0.3)
        end
    end
end)

-- Synced Bot Gemini AI Engine (Peer-Aware, Master-Obedient, Anti-Bot-Chatter)
(function()
    local HttpService = game:GetService("HttpService")
    local TextChatService = game:GetService("TextChatService")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local MarketplaceService = game:GetService("MarketplaceService")

    local botHistory = {}
    local botRoomLog = {}
    local botPlayerNotes = {} -- [userId] = { name = string, lines = { string }, lastAt = number }
    local botMsgCache = {}

    local function recordPlayerMemory(plr, rolePrefix, text)
        if not plr or plr == LocalPlayer then return end
        local entry = botPlayerNotes[plr.UserId]
        if not entry then
            entry = { name = plr.DisplayName, lines = {}, lastAt = 0 }
            botPlayerNotes[plr.UserId] = entry
        end
        entry.name = plr.DisplayName
        entry.lastAt = now()
        local clean = string.gsub(text, "[\r\n]+", " ")
        if #clean > 95 then
            clean = string.sub(clean, 1, 95)
        end
        table.insert(entry.lines, string.format("%s: %s", rolePrefix, clean))
        while #entry.lines > 8 do
            table.remove(entry.lines, 1)
        end
    end

    local function buildPlayerMemoryBlock(speaker)
        local blocks = {}
        if speaker and botPlayerNotes[speaker.UserId] and #botPlayerNotes[speaker.UserId].lines > 0 then
            table.insert(blocks, string.format(
                "With %s:\n%s",
                botPlayerNotes[speaker.UserId].name,
                table.concat(botPlayerNotes[speaker.UserId].lines, "\n")
            ))
        end
        local masterPlr = findMasterPlayer()
        if masterPlr and masterPlr ~= speaker and botPlayerNotes[masterPlr.UserId] and #botPlayerNotes[masterPlr.UserId].lines > 0 then
            local mLines = botPlayerNotes[masterPlr.UserId].lines
            local startIdx = math.max(1, #mLines - 3)
            local recentMaster = {}
            for i = startIdx, #mLines do
                table.insert(recentMaster, mLines[i])
            end
            table.insert(blocks, string.format(
                "Master %s:\n%s",
                botPlayerNotes[masterPlr.UserId].name,
                table.concat(recentMaster, "\n")
            ))
        end
        if #blocks == 0 then
            return ""
        end
        return "\n[MEMORY]\n" .. table.concat(blocks, "\n")
    end
    local botLastLocalReq = 0
    local botProcessing = false
    local botGameName = "Unknown Roblox Experience"
    local botConns = {}

    task.spawn(function()
        local ok, info = pcall(function()
            return MarketplaceService:GetProductInfo(game.PlaceId)
        end)
        if ok and info and info.Name then
            botGameName = info.Name
        end
    end)

    local function isSyncedBotPeer(player)
        if not player or player == LocalPlayer then
            return false
        end
        if isMasterAccount(player) then
            return false
        end
        if speakOwner ~= 0 and player.UserId == speakOwner then
            return false
        end
        return (peers[player.UserId] == true) or (lockPeers[player.UserId] == true)
    end

    local function appendBotRoomLog(author, text)
        local clean = string.gsub(text, "[\r\n]+", " ")
        table.insert(botRoomLog, string.format("%s: %s", author, clean))
        while #botRoomLog > BOT_CONFIG.MaxRoomLogLines do
            table.remove(botRoomLog, 1)
        end
    end

    local function addBotHistory(role, text)
        table.insert(botHistory, {
            role = role,
            parts = { { text = text } }
        })
        while #botHistory > BOT_CONFIG.MaxHistoryTurns * 2 do
            table.remove(botHistory, 1)
        end
    end

    local function getBotRelDir(localRoot, targetPos)
        local toTarget = targetPos - localRoot.Position
        local flat = Vector3.new(toTarget.X, 0, toTarget.Z)
        if flat.Magnitude < 1.5 then
            return "right next to you"
        end
        local dir = flat.Unit
        local look = localRoot.CFrame.LookVector
        local flatLook = Vector3.new(look.X, 0, look.Z)
        if flatLook.Magnitude < 0.01 then
            return "nearby"
        end
        flatLook = flatLook.Unit
        local right = localRoot.CFrame.RightVector
        local flatRight = Vector3.new(right.X, 0, right.Z).Unit
        local fDot = flatLook:Dot(dir)
        local rDot = flatRight:Dot(dir)
        local horiz = "nearby"
        if fDot > 0.6 then
            horiz = "directly in front of you"
        elseif fDot < -0.6 then
            horiz = "right behind you"
        elseif rDot > 0 then
            horiz = "to your right"
        else
            horiz = "to your left"
        end
        if toTarget.Y > 8 then
            return horiz .. " (above)"
        elseif toTarget.Y < -8 then
            return horiz .. " (below)"
        end
        return horiz
    end

    local function isBotFacing(observerRoot, targetPos)
        local toTarget = targetPos - observerRoot.Position
        local flat = Vector3.new(toTarget.X, 0, toTarget.Z)
        if flat.Magnitude < 0.5 then
            return true
        end
        local look = observerRoot.CFrame.LookVector
        local flatLook = Vector3.new(look.X, 0, look.Z)
        if flatLook.Magnitude < 0.01 then
            return false
        end
        return flatLook.Unit:Dot(flat.Unit) > 0.75
    end

    local function getToolName(character)
        if not character then return nil end
        local tool = character:FindFirstChildOfClass("Tool")
        return tool and tool.Name or nil
    end

    local function buildBotSurroundings(speaker)
        local lines = {}
        local masterPlr = findMasterPlayer()
        local localChar = LocalPlayer.Character
        local localRoot = localChar and localChar:FindFirstChild("HumanoidRootPart")
        local localHum = localChar and localChar:FindFirstChildOfClass("Humanoid")

        if masterPlr then
            local mChar = masterPlr.Character
            local mRoot = mChar and mChar:FindFirstChild("HumanoidRootPart")
            if localRoot and mRoot then
                local mDist = math.floor((localRoot.Position - mRoot.Position).Magnitude + 0.5)
                local mDir = getBotRelDir(localRoot, mRoot.Position)
                table.insert(lines, string.format("Master %s: %dm %s", masterPlr.DisplayName, mDist, mDir))
            else
                table.insert(lines, "Master " .. masterPlr.DisplayName .. ": in server")
            end
        end

        local myTool = getToolName(localChar)
        local myState = (localHum and localHum.Sit and "sitting")
            or (localHum and localHum.MoveDirection.Magnitude > 0.1 and "moving")
            or "still"
        table.insert(lines, string.format("Game:%s | You:%s (%s%s)", botGameName, LocalPlayer.DisplayName, myState, myTool and (", " .. myTool) or ""))

        local sChar = speaker.Character
        local sRoot = sChar and sChar:FindFirstChild("HumanoidRootPart")
        local sTool = getToolName(sChar)
        local roleTag = isMasterAccount(speaker) and " [MASTER]" or ""

        if localRoot and sRoot then
            local dist = math.floor((localRoot.Position - sRoot.Position).Magnitude + 0.5)
            local dir = getBotRelDir(localRoot, sRoot.Position)
            local staring = isBotFacing(sRoot, localRoot.Position) and ", staring" or ""
            table.insert(lines, string.format("Speaker%s %s: %dm %s%s%s", roleTag, speaker.DisplayName, dist, dir, staring, sTool and (", holding " .. sTool) or ""))
        else
            table.insert(lines, string.format("Speaker%s %s%s", roleTag, speaker.DisplayName, sTool and (" holding " .. sTool) or ""))
        end

        if not localRoot then
            return table.concat(lines, "\n")
        end

        local nearby = {}
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer and plr ~= speaker and plr.Character and #nearby < 5 then
                local pRoot = plr.Character:FindFirstChild("HumanoidRootPart")
                if pRoot then
                    local d = (localRoot.Position - pRoot.Position).Magnitude
                    if d <= 55 then
                        local tag = isMasterAccount(plr) and "[M]" or (isSyncedBotPeer(plr) and "[Bot]" or "")
                        table.insert(nearby, string.format("%s%s(%dm)", plr.DisplayName, tag, math.floor(d)))
                    end
                end
            end
        end
        if #nearby > 0 then
            table.insert(lines, "Near: " .. table.concat(nearby, ", "))
        end

        local okScan, scanSummary = pcall(function()
            local params = OverlapParams.new()
            params.FilterType = Enum.RaycastFilterType.Exclude
            params.FilterDescendantsInstances = localChar and { localChar } or {}
            local parts = workspace:GetPartBoundsInRadius(localRoot.Position, 35, params)
            local seen = {}
            local things = {}
            local ignored = {
                Baseplate = true, Terrain = true, Part = true, Wedge = true, CornerWedge = true,
                TrussPart = true, Handle = true, Head = true, Torso = true, UpperTorso = true,
                LowerTorso = true, HumanoidRootPart = true, LeftArm = true, RightArm = true,
                LeftLeg = true, RightLeg = true
            }
            for _, part in ipairs(parts) do
                if #things >= 5 then break end
                local model = part:FindFirstAncestorOfClass("Model")
                if model and model ~= workspace and not seen[model] then
                    seen[model] = true
                    if not Players:GetPlayerFromCharacter(model) and not ignored[model.Name] then
                        table.insert(things, model.Name)
                    end
                elseif not model and not ignored[part.Name] and not seen[part] then
                    seen[part] = true
                    table.insert(things, part.Name)
                end
            end
            return #things > 0 and ("World: " .. table.concat(things, ", ")) or ""
        end)

        if okScan and scanSummary and scanSummary ~= "" then
            table.insert(lines, scanSummary)
        end

        return table.concat(lines, "\n")
    end

    local function sanitizeBotText(msg)
        msg = string.gsub(msg, "%[ACTION:[^%]]*%]", "")
        msg = string.gsub(msg, "[\r\n]+", " ")
        msg = string.gsub(msg, "[#*`~_]", "")
        msg = string.match(msg, "^%s*(.-)%s*$") or msg
        if #msg > BOT_CONFIG.MaxReplyLength then
            local cut = string.sub(msg, 1, BOT_CONFIG.MaxReplyLength)
            local lastSpace = string.match(cut, "^(.*)%s+%S*$")
            msg = (lastSpace and #lastSpace > 12) and lastSpace or cut
        end
        return msg
    end

    local FALLBACK_MASTER_GLOATS = {
        "you stand in the shadow of master lucifer.",
        "our master lucifer is leagues above all of you.",
        "none of you compare to master lucifer.",
        "we walk for master lucifer. watch closely.",
        "be grateful master lucifer lets us linger here.",
        "you wish you served a master like lucifer.",
    }

    local function sendBotChat(msg)
        local clean = sanitizeBotText(msg)
        if clean == "" then return end

        appendBotRoomLog(LocalPlayer.DisplayName .. " (You)", clean)
        lastBotSpokeAt = now()
        groupLastBotSpokeAt = math.max(groupLastBotSpokeAt, lastBotSpokeAt)
        revision += 1
        nextPoll = 0

        local channels = TextChatService:FindFirstChild("TextChannels")
        if channels then
            local target = channels:FindFirstChild("RBXGeneral")
            if not target then
                for _, ch in ipairs(channels:GetChildren()) do
                    if ch:IsA("TextChannel") and ch.Name ~= "RBXSystem" then
                        target = ch
                        break
                    end
                end
            end
            if target then
                local ok = pcall(function()
                    target:SendAsync(clean, "PC6BotAI")
                end)
                if ok then return end
            end
        end

        local chatEvents = ReplicatedStorage:FindFirstChild("DefaultChatSystemChatEvents")
        local sayMsg = chatEvents and chatEvents:FindFirstChild("SayMessageRequest")
        if sayMsg then
            sayMsg:FireServer(clean, "All")
        end
    end

    local function requestBotReply(sender, messageText)
        if type(send) ~= "function" then
            return nil
        end

        local url = string.format(
            "https://generativelanguage.googleapis.com/v1beta/models/%s:generateContent",
            BOT_CONFIG.Model
        )

        local surroundings = buildBotSurroundings(sender)
        local transcript = table.concat(botRoomLog, "\n")
        local speakerLabel = isMasterAccount(sender)
            and string.format("YOUR MASTER %s (@%s)", sender.DisplayName, sender.Name)
            or sender.DisplayName

        local memBlock = buildPlayerMemoryBlock(sender)
        local convoDirective = isMasterAccount(sender)
            and "Your MASTER is speaking to you. Acknowledge him as master/lucifer and obey."
            or string.format("Have a real, smart, natural conversation with %s. Focus on what they said and keep the chat going—do NOT randomly bring up or praise your master unless they asked.", sender.DisplayName)
        local userTurn = string.format(
            "[CHAT]\n%s\n[%s]\nReply to %s: \"%s\"",
            transcript, convoDirective, speakerLabel, messageText
        )

        local sysPrompt = BOT_CONFIG.SystemPrompt
        if surroundings ~= "" then
            sysPrompt = sysPrompt .. "\n[ENV]\n" .. surroundings
        end
        if memBlock ~= "" then
            sysPrompt = sysPrompt .. memBlock
        end

        local payload = {
            system_instruction = {
                parts = { { text = sysPrompt } }
            },
            contents = {
                {
                    role = "user",
                    parts = { { text = userTurn } }
                }
            },
            generationConfig = {
                temperature = 0.8,
                maxOutputTokens = 80,
                thinkingConfig = {
                    thinkingBudget = 0
                }
            }
        }

        local ok, response = pcall(function()
            return send({
                Url = url,
                Method = "POST",
                Headers = {
                    ["Content-Type"] = "application/json",
                    ["x-goog-api-key"] = BOT_CONFIG.ApiKey
                },
                Body = HttpService:JSONEncode(payload)
            })
        end)

        if not ok or not response or not response.Body then
            return nil
        end

        local decOk, data = pcall(function()
            return HttpService:JSONDecode(response.Body)
        end)

        if not decOk or not data or data.error then
            return nil
        end

        local replyText = data.candidates
            and data.candidates[1]
            and data.candidates[1].content
            and data.candidates[1].content.parts
            and data.candidates[1].content.parts[1]
            and data.candidates[1].content.parts[1].text

        if replyText and replyText ~= "" then
            return replyText
        end

        return nil
    end

    local function requestBotGloat(targetPlr, activityHint)
        local masterPlr = findMasterPlayer()
        local controllerPlr = freeRoamOwner ~= 0 and Players:GetPlayerByUserId(freeRoamOwner) or nil
        local masterName = (masterPlr and masterPlr.DisplayName)
            or (controllerPlr and controllerPlr.DisplayName)
            or "Lucifer"

        -- 50% of spontaneous walk-up gloats use zero-token built-in lines to keep API token usage low
        if type(send) ~= "function" or math.random(1, 100) <= 50 then
            return FALLBACK_MASTER_GLOATS[math.random(1, #FALLBACK_MASTER_GLOATS)]
        end

        local url = string.format(
            "https://generativelanguage.googleapis.com/v1beta/models/%s:generateContent",
            BOT_CONFIG.Model
        )

        local surroundings = targetPlr and buildBotSurroundings(targetPlr) or ""
        local memBlock = buildPlayerMemoryBlock(targetPlr)
        local targetLabel = targetPlr and targetPlr.DisplayName or "nearby players"
        local gloatPrompt = string.format(
            "Walked up to %s (%s). Write 1 short eerie lowercase line (under 85 chars) gloating about how unmatched your master %s is.",
            targetLabel,
            activityHint or "nearby",
            masterName
        )

        local sysPrompt = BOT_CONFIG.SystemPrompt
        if surroundings ~= "" then
            sysPrompt = sysPrompt .. "\n[ENV]\n" .. surroundings
        end
        if memBlock ~= "" then
            sysPrompt = sysPrompt .. memBlock
        end

        local payload = {
            system_instruction = {
                parts = { { text = sysPrompt } }
            },
            contents = {
                {
                    role = "user",
                    parts = { { text = gloatPrompt } }
                }
            },
            generationConfig = {
                temperature = 0.9,
                maxOutputTokens = 70,
                thinkingConfig = {
                    thinkingBudget = 0
                }
            }
        }

        local ok, response = pcall(function()
            return send({
                Url = url,
                Method = "POST",
                Headers = {
                    ["Content-Type"] = "application/json",
                    ["x-goog-api-key"] = BOT_CONFIG.ApiKey
                },
                Body = HttpService:JSONEncode(payload)
            })
        end)

        if ok and response and response.Body then
            local decOk, data = pcall(function()
                return HttpService:JSONDecode(response.Body)
            end)
            local replyText = decOk and data and data.candidates
                and data.candidates[1]
                and data.candidates[1].content
                and data.candidates[1].content.parts
                and data.candidates[1].content.parts[1]
                and data.candidates[1].content.parts[1].text
            if replyText and replyText ~= "" then
                return replyText
            end
        end

        return FALLBACK_MASTER_GLOATS[math.random(1, #FALLBACK_MASTER_GLOATS)]
    end

    triggerBotRoamGloat = function(targetPlr, activityHint)
        if not gui.Parent or botProcessing or not speakEnabled or mutedBots[uid] == true then
            return false
        end
        if uid == freeRoamOwner or isMasterAccount(LocalPlayer) then
            return false
        end
        -- Shared 13-second group cooldown so the 4 roaming bots take turns gloating naturally
        if (now() - groupLastBotSpokeAt) < 13000 then
            return false
        end
        if (os.clock() - botLastLocalReq) < 8.0 then
            return false
        end

        botProcessing = true
        botLastLocalReq = os.clock()
        groupLastBotSpokeAt = now()

        task.spawn(function()
            local line = requestBotGloat(targetPlr, activityHint)
            if line and gui.Parent and freeRoamEnabled and uid ~= freeRoamOwner then
                sendBotChat(line)
            end
            botProcessing = false
        end)
        return true
    end

    -- Collect ALL synced bots in deterministic #1..#N order (matches ESP numbers)
    local function getOrderedAllBots()
        local allBots = {}
        local seenIds = {}
        local masterPlr = findMasterPlayer()
        local masterUid = masterPlr and masterPlr.UserId or 0

        local function addBot(plr)
            if plr and not seenIds[plr.UserId] and not isMasterAccount(plr)
                and plr.UserId ~= masterUid and (speakOwner == 0 or plr.UserId ~= speakOwner) then
                seenIds[plr.UserId] = true
                table.insert(allBots, plr)
            end
        end

        addBot(LocalPlayer)
        for peerId in pairs(peers) do addBot(Players:GetPlayerByUserId(peerId)) end
        for peerId in pairs(lockPeers) do addBot(Players:GetPlayerByUserId(peerId)) end
        for peerId in pairs(formPeers) do addBot(Players:GetPlayerByUserId(peerId)) end
        for peerId in pairs(roamPeers) do addBot(Players:GetPlayerByUserId(peerId)) end

        table.sort(allBots, function(a, b)
            return a.UserId < b.UserId
        end)
        return allBots
    end

    -- Collect unmuted synced bots eligible to speak
    local function getActiveBotCohort()
        local allBots = getOrderedAllBots()
        local cohort = {}
        for _, plr in ipairs(allBots) do
            if not mutedBots[plr.UserId] then
                table.insert(cohort, plr)
            end
        end
        return cohort
    end

    -- Decide if THIS synced bot should answer so bots never pile on or talk over each other
    local function isSelectedResponder(sender, lowerText)
        local allBots = getOrderedAllBots()
        local cohort = getActiveBotCohort()
        if #cohort == 0 then
            return false, 0, false
        end

        -- 1. Check if the speaker explicitly named any bot by username, display name, short prefix (3+ chars), or bot number ("bot 1", "#2")
        local namedBots = {}
        local namedSet = {}
        local function addNamedBot(bPlr)
            if bPlr and not mutedBots[bPlr.UserId] and not namedSet[bPlr.UserId] then
                namedSet[bPlr.UserId] = true
                table.insert(namedBots, bPlr)
            end
        end

        for numStr in string.gmatch(lowerText, "bot%s*#?%s*(%d)") do
            local idx = tonumber(numStr)
            if idx and allBots[idx] then addNamedBot(allBots[idx]) end
        end
        for numStr in string.gmatch(lowerText, "#(%d)") do
            local idx = tonumber(numStr)
            if idx and allBots[idx] then addNamedBot(allBots[idx]) end
        end

        for _, botPlr in ipairs(allBots) do
            local bUser = string.lower(botPlr.Name)
            local bDisp = string.lower(botPlr.DisplayName)
            local uMatch = string.find(lowerText, bUser, 1, true)
            local dMatch = string.find(lowerText, bDisp, 1, true)
            if uMatch or dMatch then
                addNamedBot(botPlr)
            else
                for tok in string.gmatch(lowerText, "[%w_]+") do
                    if #tok >= 3 and (string.sub(bUser, 1, #tok) == tok or string.sub(bDisp, 1, #tok) == tok) then
                        addNamedBot(botPlr)
                        break
                    end
                end
            end
        end

        if #namedBots > 0 then
            for idx, botPlr in ipairs(namedBots) do
                if botPlr == LocalPlayer then
                    return true, (idx - 1) * 0.35, true
                end
            end
            return false, 0, false
        end

        if #cohort <= 1 then
            return cohort[1] == LocalPlayer, 0, true
        end

        -- 2. If Master speaks generally to the group, only the single closest unmuted bot replies so they don't spam
        if isMasterAccount(sender) then
            local sChar = sender.Character
            local sRoot = sChar and sChar:FindFirstChild("HumanoidRootPart")
            local ranked = {}
            for _, botPlr in ipairs(cohort) do
                local bRoot = botPlr.Character and botPlr.Character:FindFirstChild("HumanoidRootPart")
                local d = (sRoot and bRoot) and (bRoot.Position - sRoot.Position).Magnitude or math.huge
                table.insert(ranked, { plr = botPlr, dist = d })
            end
            table.sort(ranked, function(a, b)
                if math.abs(a.dist - b.dist) < 0.05 then return a.plr.UserId < b.plr.UserId end
                return a.dist < b.dist
            end)
            if ranked[1] and ranked[1].plr == LocalPlayer then
                return true, 0, true
            end
            return false, 0, false
        end

        -- 3. If this bot is specifically assigned to this player (via Split Squad, Follow, or Target Formation),
        --    this bot owns the conversation with them!
        if splitActive and splitAssignments[uid] and splitAssignments[uid].targetId == sender.UserId then
            -- If multiple bots were sent to the same player, only the closest one of that sub-group answers
            local sRoot = sender.Character and sender.Character:FindFirstChild("HumanoidRootPart")
            local myRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
            local myD = (sRoot and myRoot) and (myRoot.Position - sRoot.Position).Magnitude or math.huge
            local amClosestInSubgroup = true
            for bId, item in pairs(splitAssignments) do
                if bId ~= uid and item.targetId == sender.UserId then
                    local bp = Players:GetPlayerByUserId(bId)
                    local bRoot = bp and bp.Character and bp.Character:FindFirstChild("HumanoidRootPart")
                    local bd = (sRoot and bRoot) and (bRoot.Position - sRoot.Position).Magnitude or math.huge
                    if bd < myD - 0.05 or (math.abs(bd - myD) <= 0.05 and bId < uid) then
                        amClosestInSubgroup = false
                        break
                    end
                end
            end
            if amClosestInSubgroup then
                return true, 0, true
            end
            return false, 0, false
        end

        -- 4. If this bot is already in an active 1-on-1 conversation with this player, stay locked in and keep replying
        if activeChatPartner == sender and now() < activeChatUntil then
            return true, 0, true
        end

        -- 4. Otherwise, ONLY the single closest synced bot to the speaker responds
        local sChar = sender.Character
        local sRoot = sChar and sChar:FindFirstChild("HumanoidRootPart")
        if not sRoot then
            return cohort[1] == LocalPlayer, 0, false
        end

        local closestBot = cohort[1]
        local closestDist = math.huge
        for _, botPlr in ipairs(cohort) do
            local bChar = botPlr.Character
            local bRoot = bChar and bChar:FindFirstChild("HumanoidRootPart")
            if bRoot then
                local d = (bRoot.Position - sRoot.Position).Magnitude
                if d < closestDist or (math.abs(d - closestDist) < 0.05 and botPlr.UserId < closestBot.UserId) then
                    closestDist = d
                    closestBot = botPlr
                end
            end
        end

        local isDirectProximity = closestDist <= 14
        return closestBot == LocalPlayer, 0, isDirectProximity
    end

    local function isBotNoise(text)
        local stripped = string.gsub(text, "[#%s%p]", "")
        return #stripped == 0
    end

    local function isDuplicateBotMsg(sender, text)
        local t = os.clock()
        for k, at in pairs(botMsgCache) do
            if (t - at) > 2.0 then
                botMsgCache[k] = nil
            end
        end
        local key = tostring(sender.UserId) .. ":" .. text
        if botMsgCache[key] then
            return true
        end
        botMsgCache[key] = t
        return false
    end

    local function handleBotIncoming(sender, text, metadata)
        if not gui.Parent or not sender or not text or text == "" then
            return
        end
        if metadata == "PC5Copy" or metadata == "PC6BotAI" or metadata == "PC6BotEmote" then
            return
        end
        if isDuplicateBotMsg(sender, text) then
            return
        end

        -- Record room transcript & per-player memory even while busy so nothing is ever forgotten
        if sender ~= LocalPlayer and not isBotNoise(text) then
            local tag = sender.DisplayName
            if isMasterAccount(sender) then
                tag = string.format("%s [MASTER]", sender.DisplayName)
            elseif isSyncedBotPeer(sender) then
                tag = string.format("%s [Synced Entity]", sender.DisplayName)
            end
            appendBotRoomLog(tag, text)
            if not isSyncedBotPeer(sender) then
                recordPlayerMemory(sender, sender.DisplayName, text)
            end
        end

        -- ZERO-TOKEN CHAT-TRIGGERED COMMANDS (Strictly from Master or designated Main Controller; NEVER from bots!)
        local masterPlrNow = findMasterPlayer()
        local isSenderBot = isSyncedBotPeer(sender) or (sender == LocalPlayer and not isMasterAccount(LocalPlayer) and masterPlrNow ~= nil)
        local isSquadCommander = (not isSenderBot) and (
            isMasterAccount(sender)
            or (masterPlrNow == nil and (
                (speakOwner ~= 0 and sender.UserId == speakOwner)
                or (freeRoamOwner ~= 0 and sender.UserId == freeRoamOwner)
                or (sender == LocalPlayer)
            ))
        )

        if isSquadCommander and not isBotNoise(text) then
            local cmdText = string.lower(text)
            local cmdClean = string.gsub(cmdText, "^%s*(.-)%s*$", "%1")
            local cmdNoPunct = string.gsub(cmdClean, "[^%w%s@]", " ")
            cmdNoPunct = string.gsub(cmdNoPunct, "%s+", " ")
            cmdNoPunct = string.gsub(cmdNoPunct, "^%s*(.-)%s*$", "%1")

            -- Fuzzy / short-name player resolver: matches full names, @handles, prefixes ("joh" -> "johnny123"), substrings, or "target"
            local function resolvePlayerByQuery(queryText, allowBots)
                if not queryText or queryText == "" then return nil end
                local q = string.gsub(string.lower(queryText), "^@", "")
                q = string.gsub(q, "^%s*(.-)%s*$", "%1")
                if q == "" then return nil end

                if q == "me" or q == "myself" then
                    return sender
                end
                if q == "target" or q == "selected" then
                    if followTarget and followTarget.Parent == Players then
                        return followTarget
                    end
                    return nil
                end

                local stopWords = {
                    ["the"] = true, ["on"] = true, ["around"] = true, ["to"] = true,
                    ["at"] = true, ["a"] = true, ["an"] = true, ["up"] = true,
                    ["me"] = true, ["him"] = true, ["her"] = true, ["them"] = true,
                    ["player"] = true, ["guy"] = true, ["girl"] = true, ["bro"] = true,
                    ["circle"] = true, ["line"] = true, ["box"] = true, ["follow"] = true,
                    ["orbit"] = true, ["look"] = true, ["stare"] = true, ["watch"] = true,
                    ["surround"] = true, ["crowd"] = true, ["stalk"] = true, ["crown"] = true,
                }
                if stopWords[q] then return nil end

                local bestPlr, bestScore = nil, 0
                for _, plr in ipairs(Players:GetPlayers()) do
                    if plr ~= sender and (allowBots or (not isMasterAccount(plr) and not isSyncedBotPeer(plr))) then
                        local uName = string.lower(plr.Name)
                        local dName = string.lower(plr.DisplayName)
                        local score = 0

                        if uName == q or dName == q then
                            score = 100
                        elseif #q >= 2 and (string.sub(uName, 1, #q) == q or string.sub(dName, 1, #q) == q) then
                            score = 80 + math.min(15, #q)
                        else
                            -- Check individual words inside DisplayName (e.g., "shadow" in "Shadow King")
                            for word in string.gmatch(dName, "%S+") do
                                if word == q then
                                    score = math.max(score, 90)
                                elseif #q >= 2 and string.sub(word, 1, #q) == q then
                                    score = math.max(score, 75 + math.min(10, #q))
                                end
                            end
                            if score == 0 and #q >= 3 and (string.find(uName, q, 1, true) or string.find(dName, q, 1, true)) then
                                score = 60 + math.min(10, #q)
                            end
                        end

                        if score > bestScore then
                            bestScore = score
                            bestPlr = plr
                        end
                    end
                end
                return bestPlr
            end

            -- Extract candidate name tokens from the command and match against server players
            local function resolveChatTargetPlayer(allowBots)
                if string.find(cmdNoPunct, "on target", 1, true)
                    or string.find(cmdNoPunct, "around target", 1, true)
                    or string.find(cmdNoPunct, "surround target", 1, true)
                    or string.find(cmdNoPunct, "follow target", 1, true)
                    or string.find(cmdNoPunct, "orbit target", 1, true) then
                    if followTarget and followTarget.Parent == Players then
                        return followTarget
                    end
                end

                -- 1. Check explicit @mention first
                local atToken = string.match(cmdNoPunct, "@([%w_]+)")
                if atToken then
                    local hit = resolvePlayerByQuery(atToken, allowBots)
                    if hit then return hit end
                end

                -- 2. Check phrase after prepositions ("around X", "on X", "follow X", "orbit X", "surround X", "at X", "to X")
                local prepPatterns = {
                    "around%s+(.+)$",
                    "surround%s+(.+)$",
                    "follow%s+(.+)$",
                    "orbit%s+(.+)$",
                    "stalk%s+(.+)$",
                    "box%s+(.+)$",
                    "on%s+(.+)$",
                    "at%s+(.+)$",
                    "to%s+(.+)$",
                }
                for _, pat in ipairs(prepPatterns) do
                    local tail = string.match(cmdNoPunct, pat)
                    if tail then
                        local hit = resolvePlayerByQuery(tail, allowBots)
                        if hit then return hit end
                        local firstWord = string.match(tail, "^(%S+)")
                        if firstWord then
                            local hitWord = resolvePlayerByQuery(firstWord, allowBots)
                            if hitWord then return hitWord end
                        end
                    end
                end

                -- 3. Fallback: scan every word (length >= 2) in the message against player names/prefixes
                local bestPlr, bestLen = nil, 0
                for tok in string.gmatch(cmdNoPunct, "%S+") do
                    if #tok >= 2 then
                        local hit = resolvePlayerByQuery(tok, allowBots)
                        if hit and #tok > bestLen then
                            bestPlr = hit
                            bestLen = #tok
                        end
                    end
                end
                return bestPlr
            end

            -- Chat-triggered Follow / Orbit player by full or short name (e.g. "follow bob", "orbit joh")
            local isFollowCmd = (string.sub(cmdNoPunct, 1, 7) == "follow " or string.find(cmdNoPunct, "go follow ", 1, true))
                and not string.find(cmdNoPunct, "follow me", 1, true)
            local isOrbitCmd = (string.sub(cmdNoPunct, 1, 6) == "orbit " or string.find(cmdNoPunct, "go orbit ", 1, true))
                and not string.find(cmdNoPunct, "orbiting ring", 1, true)
                and not string.find(cmdNoPunct, "orbit ring", 1, true)

            if isFollowCmd or isOrbitCmd then
                local targetPlr = resolveChatTargetPlayer(false)
                if targetPlr and targetPlr.Parent == Players then
                    followTarget = targetPlr
                    if stopFormation then stopFormation(sender == LocalPlayer) end
                    if stopFreeRoam then stopFreeRoam(sender == LocalPlayer) end
                    if sender == LocalPlayer then
                        if isOrbitCmd then
                            startOrbit()
                            publishFollow(targetPlr.UserId, 2)
                        else
                            setFollow(true)
                            publishFollow(targetPlr.UserId, 1)
                        end
                        refreshFollowPlayers()
                    else
                        if isOrbitCmd then
                            startOrbit()
                        else
                            setFollow(true)
                        end
                        refreshFollowPlayers()
                        if isBotSpeakerActive() and not botProcessing then
                            local chosenAck = isSelectedResponder(sender, cmdNoPunct)
                            if chosenAck then
                                activeChatPartner = targetPlr
                                activeChatUntil = now() + 25000
                                botLastLocalReq = os.clock()
                                task.spawn(function()
                                    task.wait(0.15)
                                    if isBotSpeakerActive() then
                                        sendBotChat("yes, master.")
                                    end
                                end)
                            end
                        end
                    end
                    return
                end
            end

            local matchedFormId = nil
            if string.find(cmdNoPunct, "stop formation", 1, true) or cmdNoPunct == "break formation" or cmdNoPunct == "disperse" then
                matchedFormId = 0
            elseif string.find(cmdNoPunct, "conga", 1, true) or string.find(cmdNoPunct, "follow me", 1, true) or string.find(cmdNoPunct, "single file", 1, true) then
                matchedFormId = 1
            elseif string.find(cmdNoPunct, "formation swap", 1, true) or string.find(cmdNoPunct, "swap formation", 1, true) or string.find(cmdNoPunct, "cycle formation", 1, true) then
                matchedFormId = 6
            elseif string.find(cmdNoPunct, "red carpet", 1, true) or string.find(cmdNoPunct, "honor guard", 1, true) then
                matchedFormId = 5
            elseif string.find(cmdNoPunct, "v shape", 1, true) or string.find(cmdNoPunct, "wedge", 1, true) then
                matchedFormId = 4
            elseif string.find(cmdNoPunct, "bodyguard", 1, true) or string.find(cmdNoPunct, "box", 1, true) or string.find(cmdNoPunct, "diamond", 1, true) then
                matchedFormId = 7
            elseif string.find(cmdNoPunct, "firing squad", 1, true) or string.find(cmdNoPunct, "front wall", 1, true) then
                matchedFormId = 8
            elseif string.find(cmdNoPunct, "x cross", 1, true) or string.find(cmdNoPunct, "cross guard", 1, true) then
                matchedFormId = 9
            elseif string.find(cmdNoPunct, "royal crown", 1, true) or string.find(cmdNoPunct, "crown", 1, true) then
                matchedFormId = 10
            elseif string.find(cmdNoPunct, "orbiting ring", 1, true) or string.find(cmdNoPunct, "orbit ring", 1, true) then
                matchedFormId = 11
            elseif string.find(cmdNoPunct, "seraphim", 1, true) or string.find(cmdNoPunct, "angel wing", 1, true) or string.find(cmdNoPunct, "wings", 1, true) then
                matchedFormId = 17
            elseif string.find(cmdNoPunct, "orbital atom", 1, true) or string.find(cmdNoPunct, "atom", 1, true) then
                matchedFormId = 18
            elseif string.find(cmdNoPunct, "meteor", 1, true) or string.find(cmdNoPunct, "figure 8", 1, true) then
                matchedFormId = 19
            elseif string.find(cmdNoPunct, "sky citadel", 1, true) or string.find(cmdNoPunct, "citadel", 1, true) or string.find(cmdNoPunct, "throne", 1, true) then
                matchedFormId = 20
            elseif string.find(cmdNoPunct, "double helix", 1, true) or string.find(cmdNoPunct, "dna", 1, true) then
                matchedFormId = 21
            elseif string.find(cmdNoPunct, "phalanx", 1, true) or string.find(cmdNoPunct, "shield wall", 1, true) then
                matchedFormId = 22
            elseif string.find(cmdNoPunct, "hydra", 1, true) or string.find(cmdNoPunct, "ambush", 1, true) then
                matchedFormId = 23
            elseif string.find(cmdNoPunct, "ritual star", 1, true) or string.find(cmdNoPunct, "pentagram", 1, true) or string.find(cmdNoPunct, "star", 1, true) then
                matchedFormId = 24
            elseif string.find(cmdNoPunct, "sky halo", 1, true) or string.find(cmdNoPunct, "halo", 1, true) or string.find(cmdNoPunct, "fly ring", 1, true) then
                matchedFormId = 13
            elseif string.find(cmdNoPunct, "valkyrie", 1, true) or string.find(cmdNoPunct, "sky wedge", 1, true) then
                matchedFormId = 14
            elseif string.find(cmdNoPunct, "vortex", 1, true) or string.find(cmdNoPunct, "spiral", 1, true) or string.find(cmdNoPunct, "helix", 1, true) then
                matchedFormId = 15
            elseif string.find(cmdNoPunct, "phantom hover", 1, true) or string.find(cmdNoPunct, "hover", 1, true) or string.find(cmdNoPunct, "fly", 1, true) then
                matchedFormId = 16
            elseif string.find(cmdNoPunct, "shadow stalk", 1, true) or string.find(cmdNoPunct, "stalk", 1, true) then
                matchedFormId = 12
            elseif string.find(cmdNoPunct, "circle", 1, true) or string.find(cmdNoPunct, "surround", 1, true) then
                matchedFormId = 3
            elseif string.find(cmdNoPunct, "line", 1, true) then
                matchedFormId = 2
            end

            if matchedFormId ~= nil then
                if matchedFormId == 0 then
                    if stopFormation then stopFormation(sender == LocalPlayer) end
                else
                    local targetPlr = resolveChatTargetPlayer(false)
                    local targetUserId = targetPlr and targetPlr.UserId or 0
                    if targetPlr then
                        followTarget = targetPlr
                        refreshFollowPlayers()
                    end
                    stopMovement(false)
                    if stopFreeRoam then stopFreeRoam(sender == LocalPlayer) end
                    publishFormation(matchedFormId, sender.UserId, targetUserId, sender == LocalPlayer)
                end
                -- Zero-token instant obedience acknowledgment from closest bot if Bots Speak is ON
                if sender ~= LocalPlayer and isBotSpeakerActive() and not botProcessing then
                    local chosenAck = isSelectedResponder(sender, cmdNoPunct)
                    if chosenAck then
                        local acks = { "yes, master.", "right away, master.", "as you command, lucifer.", "moving now, master." }
                        botLastLocalReq = os.clock()
                        task.spawn(function()
                            task.wait(0.18)
                            if isBotSpeakerActive() then
                                sendBotChat(acks[math.random(1, #acks)])
                            end
                        end)
                    end
                end
                return
            end

            -- Chat-triggered Free Roam & Waypoint controls (0 tokens)
            if string.find(cmdClean, "free roam", 1, true) or cmdClean == "roam" then
                local turnOff = string.find(cmdClean, "stop", 1, true) or string.find(cmdClean, "off", 1, true)
                if turnOff then
                    if stopFreeRoam then stopFreeRoam(sender == LocalPlayer) end
                else
                    stopMovement(false)
                    if stopFormation then stopFormation(sender == LocalPlayer) end
                    freeRoamEnabled = true
                    freeRoamOwner = sender.UserId
                    freeRoamStamp = math.max(now(), freeRoamStamp + 1)
                    if sender == LocalPlayer and mode ~= "Off" then
                        revision += 1
                        nextPoll = 0
                    end
                    drawFreeRoam()
                end
                return
            elseif string.find(cmdClean, "add waypoint", 1, true) or string.find(cmdClean, "drop waypoint", 1, true) or string.find(cmdClean, "set waypoint", 1, true) then
                if sender == LocalPlayer then
                    addRoamWaypoint()
                end
                return
            elseif string.find(cmdClean, "clear waypoint", 1, true) or string.find(cmdClean, "reset waypoint", 1, true) then
                if sender == LocalPlayer then
                    clearRoamWaypoints(true)
                end
                return
            end

            -- Helper to resolve targeted bots in a voice/mute command ("bot 1", "#2", "@name", "closest")
            local function resolveTargetBotsInText(txt)
                local allBots = getOrderedAllBots()
                local picked = {}
                local seen = {}
                local function addP(b)
                    if b and not seen[b.UserId] then
                        seen[b.UserId] = true
                        table.insert(picked, b)
                    end
                end
                for n in string.gmatch(txt, "bot%s*#?%s*(%d)") do
                    local idx = tonumber(n)
                    if idx and allBots[idx] then addP(allBots[idx]) end
                end
                for n in string.gmatch(txt, "#(%d)") do
                    local idx = tonumber(n)
                    if idx and allBots[idx] then addP(allBots[idx]) end
                end
                for _, bPlr in ipairs(allBots) do
                    local bu = string.lower(bPlr.Name)
                    local bd = string.lower(bPlr.DisplayName)
                    if (#bu >= 3 and string.find(txt, bu, 1, true)) or (#bd >= 3 and string.find(txt, bd, 1, true)) then
                        addP(bPlr)
                    end
                end
                if string.find(txt, "closest", 1, true) and #allBots > 0 then
                    local sRoot = sender.Character and sender.Character:FindFirstChild("HumanoidRootPart")
                    local bestB, bestD = nil, math.huge
                    for _, bPlr in ipairs(allBots) do
                        local bRoot = bPlr.Character and bPlr.Character:FindFirstChild("HumanoidRootPart")
                        local d = (sRoot and bRoot) and (bRoot.Position - sRoot.Position).Magnitude or bPlr.UserId
                        if d < bestD then bestD, bestB = d, bPlr end
                    end
                    if bestB then addP(bestB) end
                end
                return picked, allBots
            end

            local function syncMutedBotsTable()
                local ids = {}
                for mId, isM in pairs(mutedBots) do
                    if isM then table.insert(ids, string.format("%.0f", mId)) end
                end
                table.sort(ids)
                mutedBotsStr = table.concat(ids, ",")
                speakStamp = math.max(now(), speakStamp + 1)
                if sender == LocalPlayer and mode ~= "Off" then
                    revision += 1
                    nextPoll = 0
                end
                drawBotSpeak()
            end

            local isMutePhrase = string.find(cmdNoPunct, "shut up", 1, true)
                or string.find(cmdNoPunct, "be quiet", 1, true)
                or string.find(cmdNoPunct, "stop talking", 1, true)
                or string.find(cmdNoPunct, "stop speaking", 1, true)
                or string.find(cmdNoPunct, "dont speak", 1, true)
                or string.find(cmdNoPunct, "dont talk", 1, true)
                or cmdNoPunct == "silence"
                or cmdNoPunct == "quiet"
                or cmdNoPunct == "mute"

            local isSpeakPhrase = cmdNoPunct == "speak"
                or cmdNoPunct == "talk"
                or cmdNoPunct == "unmute"
                or string.find(cmdNoPunct, "you can speak", 1, true)
                or string.find(cmdNoPunct, "you can talk", 1, true)
                or string.find(cmdNoPunct, "start talking", 1, true)
                or string.find(cmdNoPunct, "start speaking", 1, true)
                or (string.find(cmdNoPunct, "speak", 1, true) and not string.find(cmdNoPunct, "stop", 1, true) and not string.find(cmdNoPunct, "dont", 1, true))
                or (string.find(cmdNoPunct, "talk", 1, true) and not string.find(cmdNoPunct, "stop", 1, true) and not string.find(cmdNoPunct, "dont", 1, true))

            -- Per-bot or squad-wide Mute ("bot 1 shut up", "bot 2, 3 be quiet", or "shut up" for all)
            if isMutePhrase then
                local targetedBots = resolveTargetBotsInText(cmdNoPunct)
                if #targetedBots > 0 and not string.find(cmdNoPunct, "all", 1, true) then
                    for _, bPlr in ipairs(targetedBots) do
                        mutedBots[bPlr.UserId] = true
                        if bPlr == LocalPlayer then
                            activeChatPartner = nil
                            activeChatUntil = 0
                        end
                    end
                    syncMutedBotsTable()
                else
                    speakEnabled = false
                    speakOwner = 0
                    table.clear(mutedBots)
                    activeChatPartner = nil
                    activeChatUntil = 0
                    syncMutedBotsTable()
                end
                return
            end

            -- "go away" / "leave" / "back off" / "get away" -> bot backs far away from Master AND the player Master is next to
            local isGoAwayPhrase = string.find(cmdNoPunct, "go away", 1, true)
                or string.find(cmdNoPunct, "get away", 1, true)
                or string.find(cmdNoPunct, "back off", 1, true)
                or string.find(cmdNoPunct, "step back", 1, true)
                or string.find(cmdNoPunct, "leave us", 1, true)
                or string.find(cmdNoPunct, "leave me alone", 1, true)
                or cmdNoPunct == "leave"
                or cmdNoPunct == "shoo"

            if isGoAwayPhrase then
                local targetedBots, allBots = resolveTargetBotsInText(cmdNoPunct)
                local sendAllAway = string.find(cmdNoPunct, "all", 1, true) ~= nil
                    or string.find(cmdNoPunct, "everyone", 1, true) ~= nil
                    or string.find(cmdNoPunct, "you guys", 1, true) ~= nil

                if #targetedBots == 0 and not sendAllAway and #allBots > 0 then
                    local sRoot = sender.Character and sender.Character:FindFirstChild("HumanoidRootPart")
                    local bestB, bestD = nil, math.huge
                    for _, bPlr in ipairs(allBots) do
                        local bRoot = bPlr.Character and bPlr.Character:FindFirstChild("HumanoidRootPart")
                        local d = (sRoot and bRoot) and (bRoot.Position - sRoot.Position).Magnitude or bPlr.UserId
                        if d < bestD then bestD, bestB = d, bPlr end
                    end
                    if bestB then table.insert(targetedBots, bestB) end
                end

                local affectsMe = sendAllAway
                for _, bPlr in ipairs(targetedBots) do
                    if bPlr == LocalPlayer then affectsMe = true end
                end

                if affectsMe and not isMasterAccount(LocalPlayer) then
                    activeChatPartner = nil
                    activeChatUntil = 0
                    if splitActive and splitAssignments[uid] then
                        splitAssignments[uid] = nil
                        if next(splitAssignments) == nil and stopSplitMode then
                            stopSplitMode(false)
                        end
                    end
                    if followEnabled then setFollow(false) end
                    if orbitEnabled then stopOrbit() end
                    if formId ~= 0 and formLeader ~= uid and stopFormation then
                        stopFormation(false)
                    end

                    local _, myRoot = livingCharacter(LocalPlayer)
                    local _, sRoot = livingCharacter(sender)
                    if myRoot then
                        local avoidCenter = sRoot and sRoot.Position or myRoot.Position
                        if sRoot then
                            local nearPlrRoot, nearDist = nil, 22
                            for _, plr in ipairs(Players:GetPlayers()) do
                                if plr ~= sender and plr ~= LocalPlayer and not isMasterAccount(plr) and not isSyncedBotPeer(plr) then
                                    local pRoot = plr.Character and plr.Character:FindFirstChild("HumanoidRootPart")
                                    if pRoot then
                                        local d = (pRoot.Position - sRoot.Position).Magnitude
                                        if d < nearDist then
                                            nearDist = d
                                            nearPlrRoot = pRoot
                                        end
                                    end
                                end
                            end
                            if nearPlrRoot then
                                avoidCenter = (sRoot.Position + nearPlrRoot.Position) * 0.5
                            end
                        end

                        local awayVec = Vector3.new(myRoot.Position.X - avoidCenter.X, 0, myRoot.Position.Z - avoidCenter.Z)
                        if awayVec.Magnitude < 0.5 then
                            local angle = ((uid % 7) / 7) * math.pi * 2
                            awayVec = Vector3.new(math.cos(angle), 0, math.sin(angle))
                        else
                            awayVec = awayVec.Unit
                        end
                        retreatGoalPos = avoidCenter + awayVec * 32
                        retreatUntil = os.clock() + 8.0
                    end
                end
                return
            end

            -- Per-bot or squad-wide Speak ("bot 1 speak to bob", "speak to bob", "only bot 2 speak", or "speak")
            if isSpeakPhrase then
                local targetedBots, allBots = resolveTargetBotsInText(cmdNoPunct)
                local talkTargetPlr = resolveChatTargetPlayer(false)
                local isAllMode = string.find(cmdNoPunct, "all", 1, true) ~= nil
                    or string.find(cmdNoPunct, "everyone", 1, true) ~= nil
                local isAdditive = string.find(cmdNoPunct, "also", 1, true) ~= nil
                    or string.find(cmdNoPunct, "too", 1, true) ~= nil

                if #targetedBots == 0 and talkTargetPlr and not isAllMode and #allBots > 0 then
                    local refRoot = (talkTargetPlr.Character and talkTargetPlr.Character:FindFirstChild("HumanoidRootPart"))
                        or (sender.Character and sender.Character:FindFirstChild("HumanoidRootPart"))
                    local bestB, bestD = nil, math.huge
                    for _, bPlr in ipairs(allBots) do
                        local bRoot = bPlr.Character and bPlr.Character:FindFirstChild("HumanoidRootPart")
                        local d = (refRoot and bRoot) and (bRoot.Position - refRoot.Position).Magnitude or bPlr.UserId
                        if d < bestD then bestD, bestB = d, bPlr end
                    end
                    if bestB then
                        table.insert(targetedBots, bestB)
                    end
                end

                speakEnabled = true
                speakOwner = sender.UserId

                if #targetedBots > 0 and not isAllMode then
                    if not isAdditive then
                        for _, bPlr in ipairs(allBots) do
                            mutedBots[bPlr.UserId] = true
                        end
                    end
                    local wasTarget = false
                    for _, bPlr in ipairs(targetedBots) do
                        mutedBots[bPlr.UserId] = nil
                        if bPlr == LocalPlayer then wasTarget = true end
                    end
                    syncMutedBotsTable()

                    if talkTargetPlr and talkTargetPlr ~= sender then
                        local batch = {}
                        for _, bPlr in ipairs(targetedBots) do
                            batch[bPlr.UserId] = { targetId = talkTargetPlr.UserId, formId = 3 }
                        end
                        applySplitAssignmentsBatch(batch, sender.UserId, sender == LocalPlayer)
                    end

                    if sender ~= LocalPlayer and wasTarget and isBotSpeakerActive() and not botProcessing then
                        if talkTargetPlr and talkTargetPlr ~= sender then
                            activeChatPartner = talkTargetPlr
                            activeChatUntil = now() + 30000
                        end
                        botLastLocalReq = os.clock()
                        task.spawn(function()
                            task.wait(0.15)
                            if isBotSpeakerActive() then
                                sendBotChat("yes, master.")
                            end
                        end)
                    end
                else
                    table.clear(mutedBots)
                    syncMutedBotsTable()
                    if sender ~= LocalPlayer and isBotSpeakerActive() and not botProcessing then
                        local chosenAck = isSelectedResponder(sender, cmdNoPunct)
                        if chosenAck then
                            botLastLocalReq = os.clock()
                            task.spawn(function()
                                task.wait(0.15)
                                if isBotSpeakerActive() then
                                    sendBotChat("yes, master.")
                                end
                            end)
                        end
                    end
                end
                return
            end

            -- "teleport to me" / "tp to me" / "come to me" / "summon" -> teleports all synced bots to commander
            if string.find(cmdClean, "teleport to me", 1, true)
                or string.find(cmdClean, "tp to me", 1, true)
                or string.find(cmdClean, "come to me", 1, true)
                or string.find(cmdClean, "bring bots", 1, true)
                or cmdClean == "summon"
                or cmdClean == "tp" then
                tpDestId = sender.UserId
                tpStamp = math.max(now(), tpStamp + 1)
                if sender == LocalPlayer then
                    lastHandledTpStamp = tpStamp
                    if mode ~= "Off" then
                        revision += 1
                        nextPoll = 0
                    end
                elseif not isMasterAccount(LocalPlayer) then
                    lastHandledTpStamp = tpStamp
                    local myHum, myRoot = livingCharacter(LocalPlayer)
                    local _, destRoot = livingCharacter(sender)
                    if myHum and myRoot and destRoot then
                        if myHum.Sit then myHum.Sit = false end
                        local slotRank, slotTotal = slotFor(sender.UserId)
                        local ang = (2 * math.pi * slotRank / math.max(1, slotTotal))
                        local offset = Vector3.new(math.cos(ang) * 4.5, 0.5, math.sin(ang) * 4.5)
                        myRoot.CFrame = CFrame.lookAt(destRoot.Position + offset, Vector3.new(destRoot.Position.X, destRoot.Position.Y + 0.5, destRoot.Position.Z))
                        myRoot.AssemblyLinearVelocity = Vector3.zero
                        myRoot.AssemblyAngularVelocity = Vector3.zero
                    end
                end
                return
            end

            -- Synchronized Domino Emotes ("domino wave", "wave", "domino dance", "dance wave", "cheer")
            if string.find(cmdNoPunct, "domino", 1, true)
                or string.find(cmdNoPunct, "dance wave", 1, true)
                or cmdNoPunct == "wave"
                or cmdNoPunct == "cheer" then
                local emoteStyle = "wave"
                if string.find(cmdNoPunct, "dance", 1, true) then
                    emoteStyle = "dance"
                elseif string.find(cmdNoPunct, "cheer", 1, true) then
                    emoteStyle = "cheer"
                end
                if type(triggerDominoEmote) == "function" then
                    triggerDominoEmote(emoteStyle, sender)
                end
                return
            end

            -- Unsplit / stop split squads ("unsplit", "stop split", "merge bots", "regroup split")
            if string.find(cmdNoPunct, "unsplit", 1, true)
                or string.find(cmdNoPunct, "stop split", 1, true)
                or string.find(cmdNoPunct, "merge bots", 1, true) then
                if stopSplitMode then
                    stopSplitMode(sender == LocalPlayer)
                end
                return
            end

            -- Split / Group Bot Dispatch by Number (1..4), Name, or "closest" with per-group formations
            -- Examples:
            --   "send bot 1 and 2 to bob in circle"
            --   "group a: bot 1,2 to bob circle; group b: bot 3,4 to ali line"
            --   "closest go to sam in box"
            --   "split bots to bob and ali"
            if string.find(cmdNoPunct, "split", 1, true)
                or string.find(cmdNoPunct, "group ", 1, true)
                or string.find(cmdNoPunct, "closest ", 1, true)
                or string.find(cmdNoPunct, "bot ", 1, true)
                or string.find(cmdNoPunct, "send ", 1, true) then

                local function detectFormationInClause(clause)
                    if string.find(clause, "conga", 1, true) or string.find(clause, "single file", 1, true) then return 1 end
                    if string.find(clause, "line", 1, true) then return 2 end
                    if string.find(clause, "circle", 1, true) or string.find(clause, "surround", 1, true) then return 3 end
                    if string.find(clause, "v shape", 1, true) or string.find(clause, "wedge", 1, true) then return 4 end
                    if string.find(clause, "red carpet", 1, true) or string.find(clause, "honor guard", 1, true) then return 5 end
                    if string.find(clause, "bodyguard", 1, true) or string.find(clause, "box", 1, true) or string.find(clause, "diamond", 1, true) then return 7 end
                    if string.find(clause, "firing squad", 1, true) or string.find(clause, "front wall", 1, true) then return 8 end
                    if string.find(clause, "x cross", 1, true) or string.find(clause, "cross guard", 1, true) then return 9 end
                    if string.find(clause, "royal crown", 1, true) or string.find(clause, "crown", 1, true) then return 10 end
                    if string.find(clause, "orbiting ring", 1, true) or string.find(clause, "orbit ring", 1, true) then return 11 end
                    if string.find(clause, "shadow stalk", 1, true) or string.find(clause, "stalk", 1, true) then return 12 end
                    return 3 -- default split formation: Circle / ring around target
                end

                -- Build ordered bot cohort (Bot #1 .. Bot #4)
                local botList = {}
                local seenBot = {}
                local function addSquadBot(p)
                    if p and not seenBot[p.UserId] and not isMasterAccount(p)
                        and (speakOwner == 0 or p.UserId ~= speakOwner)
                        and (freeRoamOwner == 0 or p.UserId ~= freeRoamOwner) then
                        seenBot[p.UserId] = true
                        table.insert(botList, p)
                    end
                end
                if uid ~= speakOwner and uid ~= freeRoamOwner and not isMasterAccount(LocalPlayer) then
                    addSquadBot(LocalPlayer)
                end
                for peerId in pairs(peers) do addSquadBot(Players:GetPlayerByUserId(peerId)) end
                for peerId in pairs(lockPeers) do addSquadBot(Players:GetPlayerByUserId(peerId)) end
                table.sort(botList, function(a, b) return a.UserId < b.UserId end)

                local function matchBotsInClause(clause, anchorPos)
                    local picked = {}
                    local pickedSet = {}
                    local function pickBot(bPlr)
                        if bPlr and not pickedSet[bPlr.UserId] then
                            pickedSet[bPlr.UserId] = true
                            table.insert(picked, bPlr)
                        end
                    end

                    -- 1. Check bot numbers ("bot 1", "bots 1,2", "#2", "1 and 2")
                    for numStr in string.gmatch(clause, "bot%s*#?%s*(%d)") do
                        local idx = tonumber(numStr)
                        if idx and botList[idx] then pickBot(botList[idx]) end
                    end
                    for numStr in string.gmatch(clause, "#(%d)") do
                        local idx = tonumber(numStr)
                        if idx and botList[idx] then pickBot(botList[idx]) end
                    end

                    -- 2. Check bot names / short names
                    for _, bPlr in ipairs(botList) do
                        local bu = string.lower(bPlr.Name)
                        local bd = string.lower(bPlr.DisplayName)
                        if (#bu >= 2 and string.find(clause, bu, 1, true))
                            or (#bd >= 2 and string.find(clause, bd, 1, true)) then
                            pickBot(bPlr)
                        end
                    end

                    -- 3. Check "closest" keyword -> picks closest bot to anchorPos or to the target player
                    if string.find(clause, "closest", 1, true) then
                        local refPos = anchorPos
                        local sRoot = sender.Character and sender.Character:FindFirstChild("HumanoidRootPart")
                        if not refPos and sRoot then refPos = sRoot.Position end
                        local bestBot, bestD = nil, math.huge
                        for _, bPlr in ipairs(botList) do
                            if not pickedSet[bPlr.UserId] then
                                local bRoot = bPlr.Character and bPlr.Character:FindFirstChild("HumanoidRootPart")
                                local d = (refPos and bRoot) and (bRoot.Position - refPos).Magnitude or bPlr.UserId
                                if d < bestD then bestD, bestBot = d, bPlr end
                            end
                        end
                        if bestBot then pickBot(bestBot) end
                    end

                    return picked
                end

                local function matchTargetInClause(clause)
                    local subClean = string.gsub(clause, "[^%w%s@]", " ")
                    subClean = string.gsub(subClean, "%s+", " ")
                    local atTok = string.match(subClean, "@([%w_]+)")
                    if atTok then
                        local h = resolvePlayerByQuery(atTok, false)
                        if h then return h end
                    end
                    local afterTo = string.match(subClean, "%s+to%s+([%w_@]+)")
                    if afterTo then
                        local h = resolvePlayerByQuery(afterTo, false)
                        if h then return h end
                    end
                    local afterAround = string.match(subClean, "%s+around%s+([%w_@]+)")
                    if afterAround then
                        local h = resolvePlayerByQuery(afterAround, false)
                        if h then return h end
                    end
                    for tok in string.gmatch(subClean, "%S+") do
                        if #tok >= 2 and tok ~= "bot" and tok ~= "bots" and tok ~= "group"
                            and tok ~= "closest" and tok ~= "and" and tok ~= "go" then
                            local h = resolvePlayerByQuery(tok, false)
                            if h then return h end
                        end
                    end
                    return nil
                end

                -- Split clause string by ';' or ' and then ' or ' then '
                local clauses = {}
                local normalizedSep = string.gsub(cmdClean, "%s+then%s+", ";")
                for part in string.gmatch(normalizedSep, "([^;]+)") do
                    local trimmed = string.gsub(part, "^%s*(.-)%s*$", "%1")
                    if trimmed ~= "" then
                        table.insert(clauses, trimmed)
                    end
                end

                local builtMap = {} -- [botUserId] = { targetId = number, formId = number }
                for _, cl in ipairs(clauses) do
                    local tPlr = matchTargetInClause(cl)
                    local tRoot = tPlr and tPlr.Character and tPlr.Character:FindFirstChild("HumanoidRootPart")
                    local botsInCl = matchBotsInClause(cl, tRoot and tRoot.Position or nil)
                    if tPlr and #botsInCl > 0 then
                        local fId = detectFormationInClause(cl)
                        for _, bPlr in ipairs(botsInCl) do
                            builtMap[bPlr.UserId] = { targetId = tPlr.UserId, formId = fId }
                        end
                    end
                end

                -- Fallback for "split bots to bob and ali": evenly split bots across named targets
                if next(builtMap) == nil and string.find(cmdNoPunct, "split", 1, true) then
                    local namedTargets = {}
                    local seenT = {}
                    for tok in string.gmatch(cmdNoPunct, "%S+") do
                        if #tok >= 2 and tok ~= "split" and tok ~= "bots" and tok ~= "bot" and tok ~= "and" and tok ~= "to" then
                            local h = resolvePlayerByQuery(tok, false)
                            if h and not seenT[h.UserId] then
                                seenT[h.UserId] = true
                                table.insert(namedTargets, h)
                            end
                        end
                    end
                    if #namedTargets > 0 and #botList > 0 then
                        local fId = detectFormationInClause(cmdNoPunct)
                        for idx, bPlr in ipairs(botList) do
                            local chosenT = namedTargets[((idx - 1) % #namedTargets) + 1]
                            builtMap[bPlr.UserId] = { targetId = chosenT.UserId, formId = fId }
                        end
                    end
                end

                if next(builtMap) ~= nil then
                    applySplitAssignmentsBatch(builtMap, sender.UserId, sender == LocalPlayer)
                    -- ONLY the specific bot(s) dispatched in this command acknowledge with "yes, master."
                    if sender ~= LocalPlayer and builtMap[uid] ~= nil and isBotSpeakerActive() and not botProcessing then
                        local assignedTarget = Players:GetPlayerByUserId(builtMap[uid].targetId)
                        if assignedTarget then
                            activeChatPartner = assignedTarget
                            activeChatUntil = now() + 25000
                        end
                        local orderIdx = 0
                        for bId in pairs(builtMap) do
                            if bId < uid then orderIdx += 1 end
                        end
                        botLastLocalReq = os.clock()
                        task.spawn(function()
                            task.wait(0.15 + orderIdx * 0.25)
                            if isBotSpeakerActive() and splitActive and splitAssignments[uid] ~= nil then
                                sendBotChat("yes, master.")
                            end
                        end)
                    end
                    return
                end
            end

            -- Bot Replicating Animation override via chat ("bot anim float", "bot anim ninja", "bot anim zombie", "bot anim dance", "bot anim auto")
            if string.find(cmdNoPunct, "bot anim", 1, true) or string.find(cmdNoPunct, "set anim", 1, true) then
                if string.find(cmdNoPunct, "float", 1, true) or string.find(cmdNoPunct, "fly", 1, true) then
                    botAnimMode = "float"
                elseif string.find(cmdNoPunct, "ninja", 1, true) then
                    botAnimMode = "ninja"
                elseif string.find(cmdNoPunct, "zombie", 1, true) then
                    botAnimMode = "zombie"
                elseif string.find(cmdNoPunct, "dance", 1, true) then
                    botAnimMode = "dance"
                elseif string.find(cmdNoPunct, "cheer", 1, true) or string.find(cmdNoPunct, "salute", 1, true) then
                    botAnimMode = "cheer"
                elseif string.find(cmdNoPunct, "off", 1, true) or string.find(cmdNoPunct, "stop", 1, true) then
                    botAnimMode = "off"
                else
                    botAnimMode = "auto"
                end
                formStamp = math.max(now(), formStamp + 1)
                if sender == LocalPlayer and mode ~= "Off" then revision += 1; nextPoll = 0 end
                drawFormations()
                return
            end

            -- Mind Control chat commands ("mind control bot 1", "control bot 2", "release mind control")
            if string.find(cmdNoPunct, "release mind", 1, true)
                or string.find(cmdNoPunct, "stop mind", 1, true)
                or string.find(cmdNoPunct, "uncontrol", 1, true) then
                setMindControlBot(nil, sender == LocalPlayer)
                return
            elseif string.find(cmdNoPunct, "mind control", 1, true)
                or string.find(cmdNoPunct, "control bot", 1, true) then
                local pickedBots = resolveTargetBotsInText(cmdNoPunct)
                local chosenBot = pickedBots[1] or pickClosestBotToCommander(sender, false)
                if chosenBot then
                    setMindControlBot(chosenBot, sender == LocalPlayer)
                end
                return
            end

            -- "stop looking" -> clears synced gaze target
            if string.find(cmdClean, "stop looking", 1, true)
                or string.find(cmdClean, "stop staring", 1, true)
                or string.find(cmdClean, "look away", 1, true) then
                gazeTargetId = 0
                gazeStamp = math.max(now(), gazeStamp + 1)
                local myHum = livingCharacter(LocalPlayer)
                if myHum then myHum.AutoRotate = true end
                if sender == LocalPlayer and mode ~= "Off" then
                    revision += 1
                    nextPoll = 0
                end
                return
            end

            -- "look at <player>" / "stare at <player>" / "watch <player>" -> locks all bots' gaze onto that player (supports short names)
            if string.find(cmdNoPunct, "look at", 1, true)
                or string.find(cmdNoPunct, "stare at", 1, true)
                or string.find(cmdNoPunct, "watch ", 1, true) then
                local chosenGazeId = 0
                if string.find(cmdNoPunct, "look at me", 1, true) or string.find(cmdNoPunct, "stare at me", 1, true) then
                    chosenGazeId = sender.UserId
                else
                    local gazePlr = resolveChatTargetPlayer(true)
                    if gazePlr then
                        chosenGazeId = gazePlr.UserId
                    end
                end
                if chosenGazeId ~= 0 then
                    gazeTargetId = chosenGazeId
                    gazeStamp = math.max(now(), gazeStamp + 1)
                    if sender == LocalPlayer and mode ~= "Off" then
                        revision += 1
                        nextPoll = 0
                    end
                    return
                end
            end

            -- ============================================================================
            -- GEMINI AI NATURAL-LANGUAGE COMMAND ROUTER (Runs on Commander/Main Client Only)
            -- Understands any slang, typos, multi-group splits, flings, or complex orders
            -- ============================================================================
            if sender == LocalPlayer and type(send) == "function" and #cmdClean >= 3 then
                task.spawn(function()
                    -- Build compact live roster of bots (#1..#4) and server players with distances
                    local myRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
                    local botCohort = {}
                    local seenB = {}
                    local function addB(p)
                        if p and not seenB[p.UserId] and not isMasterAccount(p) and p ~= LocalPlayer then
                            seenB[p.UserId] = true
                            table.insert(botCohort, p)
                        end
                    end
                    for peerId in pairs(peers) do addB(Players:GetPlayerByUserId(peerId)) end
                    for peerId in pairs(lockPeers) do addB(Players:GetPlayerByUserId(peerId)) end
                    table.sort(botCohort, function(a, b) return a.UserId < b.UserId end)

                    local botDesc = {}
                    for idx, bPlr in ipairs(botCohort) do
                        local bRoot = bPlr.Character and bPlr.Character:FindFirstChild("HumanoidRootPart")
                        local d = (myRoot and bRoot) and math.floor((bRoot.Position - myRoot.Position).Magnitude + 0.5) or -1
                        local mTag = mutedBots[bPlr.UserId] and ",muted" or ""
                        table.insert(botDesc, string.format("#%d:%s(%s,%dm%s)", idx, bPlr.Name, bPlr.DisplayName, d, mTag))
                    end

                    local plrDesc = {}
                    for _, plr in ipairs(Players:GetPlayers()) do
                        if plr ~= LocalPlayer and not seenB[plr.UserId] then
                            local pChar = plr.Character
                            local pRoot = pChar and pChar:FindFirstChild("HumanoidRootPart")
                            local pHum = pChar and pChar:FindFirstChildOfClass("Humanoid")
                            local tool = pChar and pChar:FindFirstChildOfClass("Tool")
                            local d = (myRoot and pRoot) and math.floor((pRoot.Position - myRoot.Position).Magnitude + 0.5) or -1
                            local rel = (myRoot and pRoot) and getBotRelDir(myRoot, pRoot.Position) or ""
                            local st = (pHum and pHum.Sit and "sitting")
                                or (pHum and (pHum.Jump or pHum:GetState() == Enum.HumanoidStateType.Jumping) and "jumping")
                                or (pHum and pHum.MoveDirection.Magnitude > 0.1 and "moving")
                                or "still"
                            local toolStr = tool and (",holding:" .. tool.Name) or ""
                            table.insert(plrDesc, string.format("%s(%s,%dm,%s,%s%s)", plr.Name, plr.DisplayName, d, rel, st, toolStr))
                        end
                    end

                    local stateDesc = string.format(
                        "Speak:%s | Roam:%s | Split:%s | Form:%d",
                        speakEnabled and "ON" or "OFF",
                        freeRoamEnabled and "ON" or "OFF",
                        splitActive and "ON" or "OFF",
                        formId
                    )

                    local routerSys = [[You parse a Roblox squad commander's chat message into ONE JSON action using full surroundings context.
Formations: 1=conga, 2=line, 3=circle, 4=v_shape, 5=red_carpet, 6=swaps, 7=box, 8=firing_squad, 9=x_cross, 10=crown, 11=orbit_ring, 12=stalk, 13=sky_halo_fly, 14=valkyrie_fly, 15=spiral_vortex_fly, 16=phantom_hover_fly, 17=seraphim_wings_fly, 18=orbital_atom_fly, 19=meteor_swarm_fly, 20=sky_citadel_fly, 21=double_helix_fly, 22=phalanx_wall, 23=hydra_ambush, 24=ritual_star.
Return ONLY valid JSON matching:
{"action":"formation|follow|orbit|teleport|look|stop_look|freeroam|stop_roam|mute|unmute|mute_bots|unmute_bots|only_speak|go_away|mind_control|release_mind|domino|split|stop_all|chat","target":"player_or_me_or_empty","bots":[1,2],"form_id":3,"emote":"wave|dance|cheer","splits":[{"bots":[1,2],"target":"player","form_id":3}]}
Rules:
- Match partial/short/misspelled names OR surroundings descriptions (e.g. "the guy holding Sword", "person behind me", "guy jumping", "closest player") against Players list and put exact Username in target.
- "closest" bot means lowest distance bot number from Bots list.
- Whenever specific bot(s) or "closest" are sent to a player (e.g. "closest go to bob", "send bot 2 to ali", "have 1 and 2 box joh while 3,4 stalk ali"), ALWAYS use action="split" with exact bot numbers in splits.
- If telling specific bot(s) to shut up/mute (e.g. "bot 1 and 3 zip it"), use action="mute_bots" with "bots":[1,3].
- If telling specific bot(s) to speak (especially to a player, e.g. "have bot 2 talk to ali", "bot 1 speak to bob", "only bot 2 speak"), use action="only_speak" with "bots":[2] and "target":"ali" if a player was named.
- If telling bot(s) to go away / leave / back off (e.g. "go away", "bot 2 leave us alone"), use action="go_away" with "bots":[2] (or empty "bots":[] for closest).
- If it's a squad-wide order, use formation/follow/orbit/teleport/look/freeroam/mute/unmute/mind_control/release_mind/domino/stop_all.
- If it's just normal chat/question not ordering the bots to act, return {"action":"chat"}.]]

                    local userMsg = string.format(
                        "State:[%s]\nBots:[%s]\nPlayers:[%s]\nMsg: %s",
                        stateDesc,
                        table.concat(botDesc, ", "),
                        table.concat(plrDesc, ", "),
                        text
                    )

                    local url = string.format(
                        "https://generativelanguage.googleapis.com/v1beta/models/%s:generateContent",
                        BOT_CONFIG.Model
                    )
                    local payload = {
                        system_instruction = { parts = { { text = routerSys } } },
                        contents = { { role = "user", parts = { { text = userMsg } } } },
                        generationConfig = {
                            temperature = 0.1,
                            maxOutputTokens = 140,
                            responseMimeType = "application/json",
                            thinkingConfig = { thinkingBudget = 0 }
                        }
                    }

                    local ok, resp = pcall(function()
                        return send({
                            Url = url,
                            Method = "POST",
                            Headers = {
                                ["Content-Type"] = "application/json",
                                ["x-goog-api-key"] = BOT_CONFIG.ApiKey
                            },
                            Body = HttpService:JSONEncode(payload)
                        })
                    end)
                    if not ok or not resp or not resp.Body then return end

                    local decOk, data = pcall(function() return HttpService:JSONDecode(resp.Body) end)
                    local rawJson = decOk and data and data.candidates
                        and data.candidates[1] and data.candidates[1].content
                        and data.candidates[1].content.parts and data.candidates[1].content.parts[1]
                        and data.candidates[1].content.parts[1].text
                    if not rawJson or rawJson == "" then return end

                    local pOk, intent = pcall(function() return HttpService:JSONDecode(rawJson) end)
                    if not pOk or type(intent) ~= "table" or not intent.action or intent.action == "chat" then
                        return
                    end

                    local act = tostring(intent.action)
                    local targPlr = nil
                    if type(intent.target) == "string" and intent.target ~= "" then
                        if string.lower(intent.target) == "me" then
                            targPlr = LocalPlayer
                        else
                            targPlr = resolvePlayerByQuery(intent.target, act == "look")
                        end
                    end

                    if act == "stop_all" then
                        stopMovement(true)
                        if stopFormation then stopFormation(true) end
                        if stopFreeRoam then stopFreeRoam(true) end
                        if stopSplitMode then stopSplitMode(true) end
                    elseif act == "mute" then
                        speakEnabled, speakOwner = false, 0
                        table.clear(mutedBots)
                        mutedBotsStr = ""
                        speakStamp = math.max(now(), speakStamp + 1)
                        if mode ~= "Off" then revision += 1; nextPoll = 0 end
                        drawBotSpeak()
                    elseif act == "unmute" then
                        speakEnabled, speakOwner = true, uid
                        table.clear(mutedBots)
                        mutedBotsStr = ""
                        speakStamp = math.max(now(), speakStamp + 1)
                        if mode ~= "Off" then revision += 1; nextPoll = 0 end
                        drawBotSpeak()
                    elseif (act == "mute_bots" or act == "unmute_bots" or act == "only_speak") and type(intent.bots) == "table" then
                        if act == "only_speak" then
                            for _, bPlr in ipairs(botCohort) do
                                mutedBots[bPlr.UserId] = true
                            end
                        end
                        local pickedForTalk = {}
                        for _, bNum in ipairs(intent.bots) do
                            local bPlr = botCohort[tonumber(bNum) or 0]
                            if bPlr then
                                if act == "mute_bots" then
                                    mutedBots[bPlr.UserId] = true
                                else
                                    mutedBots[bPlr.UserId] = nil
                                    table.insert(pickedForTalk, bPlr)
                                end
                            end
                        end
                        if act ~= "mute_bots" then
                            speakEnabled, speakOwner = true, uid
                        end
                        local mIds = {}
                        for mId, isM in pairs(mutedBots) do
                            if isM then table.insert(mIds, string.format("%.0f", mId)) end
                        end
                        table.sort(mIds)
                        mutedBotsStr = table.concat(mIds, ",")
                        speakStamp = math.max(now(), speakStamp + 1)
                        if targPlr and targPlr ~= LocalPlayer and #pickedForTalk > 0 then
                            local batch = {}
                            for _, bPlr in ipairs(pickedForTalk) do
                                batch[bPlr.UserId] = { targetId = targPlr.UserId, formId = 3 }
                            end
                            applySplitAssignmentsBatch(batch, uid, false)
                        end
                        if mode ~= "Off" then revision += 1; nextPoll = 0 end
                        drawBotSpeak()
                        if drawFormations then drawFormations() end
                    elseif act == "freeroam" then
                        stopMovement(false)
                        if stopFormation then stopFormation(true) end
                        if stopSplitMode then stopSplitMode(true) end
                        freeRoamEnabled, freeRoamOwner = true, uid
                        freeRoamStamp = math.max(now(), freeRoamStamp + 1)
                        if mode ~= "Off" then revision += 1; nextPoll = 0 end
                        drawFreeRoam()
                    elseif act == "stop_roam" then
                        if stopFreeRoam then stopFreeRoam(true) end
                    elseif act == "mind_control" then
                        local bNum = (type(intent.bots) == "table" and tonumber(intent.bots[1])) or 1
                        local bPlr = botCohort[bNum] or pickClosestBotToCommander(LocalPlayer, false)
                        if bPlr then
                            setMindControlBot(bPlr, true)
                        end
                    elseif act == "release_mind" then
                        setMindControlBot(nil, true)
                    elseif act == "go_away" then
                        -- Remove targeted bots from splitAssignments so they back away from Master & nearby player
                        local awayNums = type(intent.bots) == "table" and intent.bots or {}
                        if #awayNums == 0 then
                            local closestB = pickClosestBotToCommander(LocalPlayer, false)
                            if closestB and splitAssignments[closestB.UserId] then
                                splitAssignments[closestB.UserId] = nil
                            end
                        else
                            for _, bNum in ipairs(awayNums) do
                                local bPlr = botCohort[tonumber(bNum) or 0]
                                if bPlr and splitAssignments[bPlr.UserId] then
                                    splitAssignments[bPlr.UserId] = nil
                                end
                            end
                        end
                        if next(splitAssignments) == nil then
                            if stopSplitMode then stopSplitMode(true) end
                        else
                            local partsOut = {}
                            for bId, assign in pairs(splitAssignments) do
                                table.insert(partsOut, string.format("%.0f:%.0f:%d", bId, assign.targetId, assign.formId))
                            end
                            splitSpecStr = table.concat(partsOut, ";")
                            splitStamp = math.max(now(), splitStamp + 1)
                            if mode ~= "Off" then revision += 1; nextPoll = 0 end
                        end
                    elseif act == "teleport" then
                        tpDestId = uid
                        tpStamp = math.max(now(), tpStamp + 1)
                        lastHandledTpStamp = tpStamp
                        if mode ~= "Off" then revision += 1; nextPoll = 0 end
                    elseif act == "look" and targPlr then
                        gazeTargetId = targPlr.UserId
                        gazeStamp = math.max(now(), gazeStamp + 1)
                        if mode ~= "Off" then revision += 1; nextPoll = 0 end
                    elseif act == "stop_look" then
                        gazeTargetId = 0
                        gazeStamp = math.max(now(), gazeStamp + 1)
                        if mode ~= "Off" then revision += 1; nextPoll = 0 end
                    elseif act == "domino" then
                        triggerDominoEmote(tostring(intent.emote or "wave"), LocalPlayer)
                    elseif act == "follow" and targPlr and targPlr ~= LocalPlayer then
                        followTarget = targPlr
                        if stopFormation then stopFormation(true) end
                        if stopFreeRoam then stopFreeRoam(true) end
                        if stopSplitMode then stopSplitMode(true) end
                        setFollow(true)
                        publishFollow(targPlr.UserId, 1)
                        refreshFollowPlayers()
                    elseif act == "orbit" and targPlr and targPlr ~= LocalPlayer then
                        followTarget = targPlr
                        if stopFormation then stopFormation(true) end
                        if stopFreeRoam then stopFreeRoam(true) end
                        if stopSplitMode then stopSplitMode(true) end
                        startOrbit()
                        publishFollow(targPlr.UserId, 2)
                        refreshFollowPlayers()
                    elseif act == "formation" then
                        local fId = math.clamp(tonumber(intent.form_id) or 3, 1, 24)
                        local tUid = (targPlr and targPlr ~= LocalPlayer) and targPlr.UserId or 0
                        if tUid ~= 0 then
                            followTarget = targPlr
                            refreshFollowPlayers()
                        end
                        stopMovement(false)
                        if stopFreeRoam then stopFreeRoam(true) end
                        if stopSplitMode then stopSplitMode(true) end
                        publishFormation(fId, uid, tUid, true)
                    elseif act == "split" and type(intent.splits) == "table" then
                        local batch = {}
                        local hasAny = false
                        for _, grp in ipairs(intent.splits) do
                            if type(grp) == "table" and type(grp.bots) == "table" and type(grp.target) == "string" then
                                local gTarg = (string.lower(grp.target) == "me") and LocalPlayer or resolvePlayerByQuery(grp.target, false)
                                local gForm = math.clamp(tonumber(grp.form_id) or 3, 1, 24)
                                if gTarg then
                                    for _, bNum in ipairs(grp.bots) do
                                        local bPlr = botCohort[tonumber(bNum) or 0]
                                        if bPlr then
                                            batch[bPlr.UserId] = { targetId = gTarg.UserId, formId = gForm }
                                            hasAny = true
                                        end
                                    end
                                end
                            end
                        end
                        if hasAny then
                            applySplitAssignmentsBatch(batch, uid, true)
                        end
                    end
                end)
            end
        end

        if not isBotSpeakerActive() or botProcessing then
            return
        end
        if sender == LocalPlayer or isBotNoise(text) then
            return
        end
        -- Wait until sync roster is ready so bots never accidentally reply to each other on startup
        if not rosterReady then
            return
        end
        -- Never reply to another synced bot
        if isSyncedBotPeer(sender) then
            return
        end

        local senderIsMaster = isMasterAccount(sender)
        local lowerText = string.lower(text)
        local chosen, staggerDelay, isDirectAddress = isSelectedResponder(sender, lowerText)
        if not chosen then
            return
        end

        local isOngoingConvo = (activeChatPartner == sender and now() < activeChatUntil)
        local tClock = os.clock()
        local localCd = senderIsMaster and BOT_CONFIG.MasterCooldownSeconds
            or ((isDirectAddress or isOngoingConvo) and 0.95 or BOT_CONFIG.CooldownSeconds)
        if (tClock - botLastLocalReq) < localCd then
            return
        end

        -- Bypass group cooldown when someone is directly talking to this bot in a 1-on-1 conversation
        if not senderIsMaster and not isDirectAddress and not isOngoingConvo
            and (now() - groupLastBotSpokeAt) < (BOT_CONFIG.GroupBotCooldownSeconds * 1000) then
            return
        end

        if not senderIsMaster and BOT_CONFIG.MaxDistance < math.huge then
            local lChar = LocalPlayer.Character
            local sChar = sender.Character
            local lRoot = lChar and lChar:FindFirstChild("HumanoidRootPart")
            local sRoot = sChar and sChar:FindFirstChild("HumanoidRootPart")
            if not lRoot or not sRoot then
                return
            end
            if (lRoot.Position - sRoot.Position).Magnitude > BOT_CONFIG.MaxDistance then
                return
            end
        end

        -- Pin this player as our active conversation partner for 20s so Free Roam stays put & faces them
        if not senderIsMaster then
            activeChatPartner = sender
            activeChatUntil = now() + 20000
        end

        botProcessing = true
        botLastLocalReq = tClock

        task.spawn(function()
            if staggerDelay > 0 then
                task.wait(staggerDelay)
            end
            if not isBotSpeakerActive() then
                botProcessing = false
                return
            end
            local reply = requestBotReply(sender, text)
            if reply and isBotSpeakerActive() then
                -- Fast, snappy human-like reaction delay
                task.wait(math.clamp(#reply * 0.005, 0.1, 0.35))
                if isBotSpeakerActive() then
                    recordPlayerMemory(sender, "You", reply)
                    sendBotChat(reply)
                    if not senderIsMaster then
                        activeChatPartner = sender
                        activeChatUntil = now() + 20000
                    end
                end
            end
            botProcessing = false
        end)
    end

    pcall(function()
        table.insert(botConns, TextChatService.MessageReceived:Connect(function(m)
            if m.TextSource then
                local sender = Players:GetPlayerByUserId(m.TextSource.UserId)
                handleBotIncoming(sender, m.Text, m.Metadata)
            end
        end))
    end)

    local function hookBotChannel(ch)
        if ch:IsA("TextChannel") then
            table.insert(botConns, ch.MessageReceived:Connect(function(m)
                if m.TextSource then
                    local sender = Players:GetPlayerByUserId(m.TextSource.UserId)
                    handleBotIncoming(sender, m.Text, m.Metadata)
                end
            end))
        end
    end

    local existingCh = TextChatService:FindFirstChild("TextChannels")
    if existingCh then
        for _, ch in ipairs(existingCh:GetChildren()) do
            hookBotChannel(ch)
        end
        table.insert(botConns, existingCh.ChildAdded:Connect(hookBotChannel))
    end
    table.insert(botConns, TextChatService.ChildAdded:Connect(function(child)
        if child.Name == "TextChannels" then
            for _, ch in ipairs(child:GetChildren()) do
                hookBotChannel(ch)
            end
            table.insert(botConns, child.ChildAdded:Connect(hookBotChannel))
        end
    end))

    local function hookBotPlayer(plr)
        table.insert(botConns, plr.Chatted:Connect(function(msg)
            handleBotIncoming(plr, msg, nil)
        end))
    end

    for _, plr in ipairs(Players:GetPlayers()) do
        hookBotPlayer(plr)
    end
    table.insert(botConns, Players.PlayerAdded:Connect(hookBotPlayer))

    task.spawn(function()
        local chatEvents = ReplicatedStorage:FindFirstChild("DefaultChatSystemChatEvents")
        local doneFiltering = chatEvents and chatEvents:FindFirstChild("OnMessageDoneFiltering")
        if doneFiltering and doneFiltering:IsA("RemoteEvent") then
            table.insert(botConns, doneFiltering.OnClientEvent:Connect(function(data)
                if type(data) == "table" and data.FromSpeaker and data.Message then
                    local sender = Players:FindFirstChild(data.FromSpeaker)
                    handleBotIncoming(sender, data.Message, nil)
                end
            end))
        end
    end)

    gui.Destroying:Connect(function()
        for _, c in ipairs(botConns) do
            pcall(function() c:Disconnect() end)
        end
        table.clear(botConns)
    end)
end)()

-- Only stop near the target when there is a clear route between characters.
local function closeEnough(root, targetRoot)
    local offset = targetRoot.Position - root.Position
    if offset.Magnitude > FOLLOW_DISTANCE then return false end
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = {root.Parent, targetRoot.Parent}
    params.RespectCanCollide = true
    return workspace:Raycast(root.Position, offset, params) == nil
end

-- Compute paths in a separate task so the render loop never yields.
task.spawn(function()
    while gui.Parent do
        task.wait(0.15)
        if not followEnabled or orbitEnabled or jump then continue end
        local hum, root = livingCharacter(LocalPlayer)
        local _, targetRoot = livingCharacter(followTarget)
        if not root or not targetRoot then
            if route then clearRoute() end
            followStatus.Text = "Waiting for character..."
            continue
        end
        if closeEnough(root, targetRoot) then
            if route then clearRoute() end
            followStatus.Text = "Near: " .. followTarget.DisplayName
            continue
        end

        local now = os.clock()
        if now - lastPlan < REPATH_INTERVAL then continue end
        local goal = targetRoot.Position
        local needsPath = not route or routeBlocked
            or routeRoot ~= root or routeTargetRoot ~= targetRoot
            or waypointIndex > #waypoints
            or not routeGoal
            or (goal - routeGoal).Magnitude >= TARGET_MOVE_THRESHOLD
            or now - lastProgress > 1.5
        if not needsPath then continue end

        lastPlan = now
        local token = generation
        local selected = followTarget
        local newPath = PathfindingService:CreatePath({
            AgentRadius = 2,
            AgentHeight = 5,
            AgentCanJump = true,
            AgentCanClimb = true,
            WaypointSpacing = 4
        })
        local ok = pcall(function()
            newPath:ComputeAsync(root.Position, goal)
        end)
        local _, currentRoot = livingCharacter(LocalPlayer)
        local _, currentTargetRoot = livingCharacter(selected)
        if token ~= generation or not followEnabled
            or followTarget ~= selected or currentRoot ~= root
            or currentTargetRoot ~= targetRoot then
            newPath:Destroy()
            continue
        end
        clearRoute()
        if not ok or newPath.Status ~= Enum.PathStatus.Success then
            newPath:Destroy()
            followStatus.Text = "No path - retrying..."
            continue
        end

        route = newPath
        waypoints = route:GetWaypoints()
        waypointIndex = #waypoints > 1 and 2 or 1
        routeGoal = goal
        routeRoot = root
        routeTargetRoot = targetRoot
        lastProgress = os.clock()
        lastProgressPosition = root.Position
        blockedConnection = route.Blocked:Connect(function(index)
            if index >= waypointIndex then routeBlocked = true end
        end)
        followStatus.Text = "Following: " .. selected.DisplayName
    end
end)

-- Move after Roblox's default input controller has updated.
RunService:BindToRenderStep(
    "PlayerControlsFollow", Enum.RenderPriority.Camera.Value + 2,
    function()
        if not followEnabled or orbitEnabled or jump then return end
        local hum, root = livingCharacter(LocalPlayer)
        if not hum then return end
        hum.AutoRotate = true
        local _, targetRoot = livingCharacter(followTarget)
        if not targetRoot or closeEnough(root, targetRoot)
            or routeBlocked or routeRoot ~= root
            or routeTargetRoot ~= targetRoot then
            hum:Move(Vector3.zero, false)
            return
        end

        if not lastProgressPosition
            or (root.Position - lastProgressPosition).Magnitude > 1.5 then
            lastProgressPosition = root.Position
            lastProgress = os.clock()
        end

        while waypointIndex <= #waypoints do
            local waypoint = waypoints[waypointIndex]
            local delta = waypoint.Position - root.Position
            local horizontal = Vector3.new(delta.X, 0, delta.Z)
            if waypoint.Action == Enum.PathWaypointAction.Jump
                and jumpedIndex ~= waypointIndex then
                hum.Jump = true
                jumpedIndex = waypointIndex
            end
            if horizontal.Magnitude <= 2 and math.abs(delta.Y) <= 5 then
                waypointIndex += 1
                lastProgress = os.clock()
            else
                local direction = horizontal.Magnitude > 0.05
                    and horizontal.Unit or Vector3.zero
                -- Climbing also needs a direction when the waypoint is above us.
                if hum:GetState() == Enum.HumanoidStateType.Climbing
                    and delta.Magnitude > 0.05 then
                    direction = delta.Unit
                end
                hum:Move(direction, false)
                return
            end
        end
        hum:Move(Vector3.zero, false)
    end
)

-- Manual character movement cancels following; freecam keys remain independent.
UIS.InputBegan:Connect(function(input, processed)
    if processed or not (followEnabled or orbitEnabled) or freecam then return end
    local key = input.KeyCode
    if key == Enum.KeyCode.W or key == Enum.KeyCode.A
        or key == Enum.KeyCode.S or key == Enum.KeyCode.D
        or key == Enum.KeyCode.Up or key == Enum.KeyCode.Down
        or key == Enum.KeyCode.Left or key == Enum.KeyCode.Right
        or key == Enum.KeyCode.Space then
        stopMovement(true)
    end
end)

LocalPlayer.CharacterRemoving:Connect(resetFollowRoute)
LocalPlayer.CharacterAdded:Connect(function()
    resetFollowRoute()
end)

-- ============================================================================
-- SEPARATE SCROLLABLE FORMATIONS PANEL & SYNCED SQUAD ENGINE (4 Bots + 1 Main)
-- ============================================================================
(function()

local FORMATIONS = {
    { id = 1,  name = "Follow Me (Conga)",    desc = "Single-file chain behind leader" },
    { id = 2,  name = "Line",                 desc = "Side-by-side horizontal row" },
    { id = 3,  name = "Circle",               desc = "360° protective ring around you" },
    { id = 4,  name = "V Shape",              desc = "Flying-V tactical wedge" },
    { id = 5,  name = "Red Carpet",           desc = "Twin honor-guard rows facing in" },
    { id = 6,  name = "Formation Swaps",      desc = "Cycles Line/Circle/V/Carpet (5s)" },
    { id = 7,  name = "Bodyguard Box",        desc = "4-corner VIP diamond around you" },
    { id = 8,  name = "Firing Squad",         desc = "Front shoulder-to-shoulder wall" },
    { id = 9,  name = "X-Cross Guard",        desc = "Diagonal X spokes around leader" },
    { id = 10, name = "Royal Crown",          desc = "Crescent arc framing behind you" },
    { id = 11, name = "Orbiting Ring",        desc = "Walking 360° guard loop" },
    { id = 12, name = "Shadow Stalk",         desc = "Tight cluster in your blind spot" },
    { id = 13, name = "Sky Halo (Fly)",       desc = "Soaring aerial ring 15 studs up" },
    { id = 14, name = "Valkyrie Wings (Fly)", desc = "Elevated soaring V-wing squad" },
    { id = 15, name = "Spiral Vortex (Fly)",  desc = "Ascending helix flight vortex" },
    { id = 16, name = "Phantom Hover (Fly)",  desc = "Floating perimeter sentry ring" },
    { id = 17, name = "Seraphim Wings (Fly)", desc = "Wide twin angel wings behind you" },
    { id = 18, name = "Orbital Atom (Fly)",   desc = "Crisscrossing 3D electron rings" },
    { id = 19, name = "Meteor Swarm (Fly)",   desc = "High-speed figure-8 sky swoop" },
    { id = 20, name = "Sky Citadel (Fly)",    desc = "Twin front pillars + high watch" },
    { id = 21, name = "Double Helix (Fly)",   desc = "Counter-rotating DNA sky spiral" },
    { id = 22, name = "Phalanx Shield Wall",  desc = "Front + rear staggered guard" },
    { id = 23, name = "Hydra Ambush",         desc = "Pulsing low-to-high ambush ring" },
    { id = 24, name = "Ritual Star",          desc = "Ceremonial star geometry around" },
}

local FLYING_FORMATIONS = {
    [13] = true,
    [14] = true,
    [15] = true,
    [16] = true,
    [17] = true,
    [18] = true,
    [19] = true,
    [20] = true,
    [21] = true,
}

local savedCollideParts = {}

local function setCharacterNoCollide(char, enableNoCollide)
    if not char then return end
    if enableNoCollide then
        for _, part in ipairs(char:GetDescendants()) do
            if part:IsA("BasePart") then
                if savedCollideParts[part] == nil then
                    savedCollideParts[part] = part.CanCollide
                end
                part.CanCollide = false
            end
        end
    else
        for part, orig in pairs(savedCollideParts) do
            if part and part.Parent then
                part.CanCollide = orig
            end
        end
        table.clear(savedCollideParts)
    end
end

local function clearFlightConstraint(root)
    if not root then return end
    for _, child in ipairs(root:GetChildren()) do
        if child.Name == "PC6_FlightPos" or child.Name == "PC6_FlightGyro" then
            pcall(function() child:Destroy() end)
        end
    end
    if root.Parent then
        setCharacterNoCollide(root.Parent, false)
    end
end

local function applyFlightHover(root, hum, desiredPos, lookAtPos)
    if not root or not hum then return end
    hum.PlatformStand = true
    if root.Parent then
        setCharacterNoCollide(root.Parent, true)
    end

    local delta = desiredPos - root.Position
    if delta.Magnitude > 45 then
        root.CFrame = CFrame.new(desiredPos)
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
    end

    local bp = root:FindFirstChild("PC6_FlightPos")
    if not bp then
        bp = Instance.new("BodyPosition")
        bp.Name = "PC6_FlightPos"
        bp.MaxForce = Vector3.new(math.huge, math.huge, math.huge)
        bp.P = 42000
        bp.D = 2400
        bp.Parent = root
    end
    bp.Position = desiredPos

    local bg = root:FindFirstChild("PC6_FlightGyro")
    if not bg then
        bg = Instance.new("BodyGyro")
        bg.Name = "PC6_FlightGyro"
        bg.MaxTorque = Vector3.new(math.huge, math.huge, math.huge)
        bg.P = 28000
        bg.D = 1400
        bg.Parent = root
    end
    if lookAtPos and (lookAtPos - root.Position).Magnitude > 0.05 then
        bg.CFrame = CFrame.lookAt(root.Position, lookAtPos)
    end
end

-- Server-visible Roblox Catalog Animations (R15 & R6)
local BOT_ANIM_LIST = { "auto", "float", "ninja", "zombie", "dance", "cheer", "off" }
local BOT_ANIM_LABELS = {
    auto   = "Anim: Auto (Form)",
    float  = "Anim: Sky Float",
    ninja  = "Anim: Ninja Prowl",
    zombie = "Anim: Zombie Stalk",
    dance  = "Anim: Ritual Dance",
    cheer  = "Anim: Royal Salute",
    off    = "Anim: OFF",
}

local REPLICATED_ANIM_IDS = {
    R15 = {
        float  = "rbxassetid://616158929",
        ninja  = "rbxassetid://656118852",
        zombie = "rbxassetid://616160636",
        dance  = "rbxassetid://507771019",
        cheer  = "rbxassetid://507770677",
    },
    R6 = {
        float  = "rbxassetid://180436148",
        ninja  = "rbxassetid://180435571",
        zombie = "rbxassetid://180435571",
        dance  = "rbxassetid://182435998",
        cheer  = "rbxassetid://129423030",
    },
}

local currentAnimKey = ""
local currentAnimTrack = nil

local function stopCustomBotAnim()
    if currentAnimTrack then
        pcall(function()
            currentAnimTrack:Stop(0.2)
            currentAnimTrack:Destroy()
        end)
        currentAnimTrack = nil
    end
    currentAnimKey = ""
end

local function resolveDesiredAnimStyle()
    if botAnimMode == "off" then
        return nil
    end
    if botAnimMode ~= "auto" then
        return botAnimMode
    end
    if formId == 0 then
        return nil
    end
    if FLYING_FORMATIONS[formId] then
        return "float"
    end
    if formId == 12 or formId == 22 or formId == 23 then
        return "ninja"
    end
    if formId == 5 or formId == 10 then
        return "cheer"
    end
    if formId == 6 or formId == 24 then
        return "dance"
    end
    return nil
end

local function updateBotReplicatedAnimation()
    if isMasterAccount(LocalPlayer) or (speakOwner ~= 0 and uid == speakOwner) or (freeRoamOwner ~= 0 and uid == freeRoamOwner) then
        stopCustomBotAnim()
        return
    end
    if mindControlBotId == uid then
        stopCustomBotAnim()
        return
    end

    local desiredStyle = resolveDesiredAnimStyle()
    local hum = livingCharacter(LocalPlayer)
    if not desiredStyle or not hum then
        stopCustomBotAnim()
        return
    end

    if not FLYING_FORMATIONS[formId] and hum.MoveDirection.Magnitude > 0.15 then
        stopCustomBotAnim()
        return
    end

    local rigKey = (hum.RigType == Enum.HumanoidRigType.R15) and "R15" or "R6"
    local animAsset = REPLICATED_ANIM_IDS[rigKey] and REPLICATED_ANIM_IDS[rigKey][desiredStyle]
    if not animAsset then
        stopCustomBotAnim()
        return
    end

    local fullKey = tostring(hum) .. ":" .. animAsset
    if currentAnimKey == fullKey and currentAnimTrack and currentAnimTrack.IsPlaying then
        return
    end

    stopCustomBotAnim()
    local animator = hum:FindFirstChildOfClass("Animator") or Instance.new("Animator", hum)
    local animObj = Instance.new("Animation")
    animObj.AnimationId = animAsset
    local ok, track = pcall(function()
        return animator:LoadAnimation(animObj)
    end)
    animObj:Destroy()

    if ok and track then
        track.Priority = Enum.AnimationPriority.Action
        track.Looped = true
        track:Play(0.25, 1.0, desiredStyle == "float" and 0.65 or 1.0)
        currentAnimTrack = track
        currentAnimKey = fullKey
    end
end

local SWAP_CYCLE_IDS = { 2, 3, 4, 5 }
local SWAP_NAMES = {
    [2] = "Line",
    [3] = "Circle",
    [4] = "V Shape",
    [5] = "Red Carpet",
}

local PANEL_FULL_H = 540
local formPanel = Instance.new("Frame")
formPanel.Name = "FormationsPanel"
formPanel.Size = UDim2.fromOffset(230, PANEL_FULL_H)
formPanel.Position = UDim2.new(0, 272, 0.5, -PANEL_FULL_H / 2)
formPanel.BackgroundColor3 = Color3.fromRGB(22, 22, 26)
formPanel.BorderSizePixel = 0
formPanel.Active = true
formPanel.Draggable = true
formPanel.Parent = gui
round(formPanel, 10)

local formStroke = Instance.new("UIStroke")
formStroke.Color = Color3.fromRGB(60, 60, 65)
formStroke.Parent = formPanel

local formTitle = Instance.new("TextLabel")
formTitle.Size = UDim2.new(1, -48, 0, 34)
formTitle.Position = UDim2.fromOffset(12, 2)
formTitle.BackgroundTransparency = 1
formTitle.Text = "Formations"
formTitle.TextColor3 = Color3.fromRGB(255, 255, 255)
formTitle.Font = Enum.Font.GothamBold
formTitle.TextSize = 16
formTitle.TextXAlignment = Enum.TextXAlignment.Left
formTitle.Parent = formPanel

local formCollapseBtn = Instance.new("TextButton")
formCollapseBtn.Size = UDim2.fromOffset(26, 24)
formCollapseBtn.Position = UDim2.new(1, -34, 0, 7)
formCollapseBtn.BackgroundColor3 = Color3.fromRGB(35, 35, 41)
formCollapseBtn.TextColor3 = Color3.fromRGB(210, 210, 220)
formCollapseBtn.Font = Enum.Font.GothamBold
formCollapseBtn.TextSize = 14
formCollapseBtn.Text = "-"
formCollapseBtn.Parent = formPanel
round(formCollapseBtn, 6)

local formStatus = Instance.new("TextLabel")
formStatus.Size = UDim2.new(1, -24, 0, 18)
formStatus.Position = UDim2.fromOffset(12, 34)
formStatus.BackgroundTransparency = 1
formStatus.Text = "Idle • Ready"
formStatus.TextColor3 = Color3.fromRGB(165, 165, 175)
formStatus.Font = Enum.Font.Gotham
formStatus.TextSize = 11
formStatus.TextXAlignment = Enum.TextXAlignment.Left
formStatus.TextTruncate = Enum.TextTruncate.AtEnd
formStatus.Parent = formPanel

local formCenterModeTarget = false
local formCenterBtn = Instance.new("TextButton")
formCenterBtn.Size = UDim2.new(1, -16, 0, 26)
formCenterBtn.Position = UDim2.fromOffset(8, 54)
formCenterBtn.BackgroundColor3 = Color3.fromRGB(35, 35, 43)
formCenterBtn.TextColor3 = Color3.fromRGB(160, 215, 255)
formCenterBtn.Font = Enum.Font.GothamBold
formCenterBtn.TextSize = 11
formCenterBtn.TextTruncate = Enum.TextTruncate.AtEnd
formCenterBtn.Text = "Center: Leader (You)"
formCenterBtn.Parent = formPanel
round(formCenterBtn, 6)

local addWpBtn = Instance.new("TextButton")
addWpBtn.Size = UDim2.new(0.66, -10, 0, 26)
addWpBtn.Position = UDim2.fromOffset(8, 84)
addWpBtn.BackgroundColor3 = Color3.fromRGB(34, 48, 62)
addWpBtn.TextColor3 = Color3.fromRGB(130, 225, 255)
addWpBtn.Font = Enum.Font.GothamBold
addWpBtn.TextSize = 11
addWpBtn.Text = "+ Waypoint (0/6)"
addWpBtn.Parent = formPanel
round(addWpBtn, 6)

local clearWpBtn = Instance.new("TextButton")
clearWpBtn.Size = UDim2.new(0.34, -10, 0, 26)
clearWpBtn.Position = UDim2.new(0.66, 2, 0, 84)
clearWpBtn.BackgroundColor3 = Color3.fromRGB(58, 36, 42)
clearWpBtn.TextColor3 = Color3.fromRGB(255, 150, 150)
clearWpBtn.Font = Enum.Font.GothamBold
clearWpBtn.TextSize = 11
clearWpBtn.Text = "Clear"
clearWpBtn.Parent = formPanel
round(clearWpBtn, 6)

local formScroll = Instance.new("ScrollingFrame")
formScroll.Size = UDim2.new(1, -16, 0, 270)
formScroll.Position = UDim2.fromOffset(8, 114)
formScroll.BackgroundColor3 = Color3.fromRGB(17, 17, 21)
formScroll.BackgroundTransparency = 0.35
formScroll.BorderSizePixel = 0
formScroll.ScrollBarThickness = 4
formScroll.ScrollBarImageColor3 = Color3.fromRGB(115, 115, 130)
formScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
formScroll.CanvasSize = UDim2.new()
formScroll.Parent = formPanel
round(formScroll, 8)

local formPad = Instance.new("UIPadding")
formPad.PaddingTop = UDim.new(0, 5)
formPad.PaddingBottom = UDim.new(0, 5)
formPad.PaddingLeft = UDim.new(0, 5)
formPad.PaddingRight = UDim.new(0, 7)
formPad.Parent = formScroll

local formLayout = Instance.new("UIListLayout")
formLayout.Padding = UDim.new(0, 5)
formLayout.SortOrder = Enum.SortOrder.LayoutOrder
formLayout.Parent = formScroll

-- Bottom Row 1 (y = 390): Domino Wave + Split Squad
local dominoBtn = Instance.new("TextButton")
dominoBtn.Size = UDim2.new(0.5, -10, 0, 26)
dominoBtn.Position = UDim2.fromOffset(8, 390)
dominoBtn.BackgroundColor3 = Color3.fromRGB(45, 42, 72)
dominoBtn.TextColor3 = Color3.fromRGB(205, 185, 255)
dominoBtn.Font = Enum.Font.GothamBold
dominoBtn.TextSize = 11
dominoBtn.Text = "Domino Wave"
dominoBtn.Parent = formPanel
round(dominoBtn, 6)

local splitBtn = Instance.new("TextButton")
splitBtn.Size = UDim2.new(0.5, -10, 0, 26)
splitBtn.Position = UDim2.new(0.5, 2, 0, 390)
splitBtn.BackgroundColor3 = Color3.fromRGB(36, 56, 68)
splitBtn.TextColor3 = Color3.fromRGB(130, 225, 255)
splitBtn.Font = Enum.Font.GothamBold
splitBtn.TextSize = 11
splitBtn.Text = "Split Squad"
splitBtn.Parent = formPanel
round(splitBtn, 6)

-- Bottom Row 2 (y = 420): Bot Replicating Animation Selector
local animBtn = Instance.new("TextButton")
animBtn.Size = UDim2.new(1, -16, 0, 26)
animBtn.Position = UDim2.fromOffset(8, 420)
animBtn.BackgroundColor3 = Color3.fromRGB(34, 52, 66)
animBtn.TextColor3 = Color3.fromRGB(150, 235, 255)
animBtn.Font = Enum.Font.GothamBold
animBtn.TextSize = 11
animBtn.Text = BOT_ANIM_LABELS[botAnimMode] or "Anim: Auto (Form)"
animBtn.Parent = formPanel
round(animBtn, 6)

-- Bottom Row 3 (y = 450): Mind Control Toggle + Bot Slot Selector (#1..#4)
local selectedMindSlot = 1
local mindBtn = Instance.new("TextButton")
mindBtn.Size = UDim2.new(0.70, -10, 0, 28)
mindBtn.Position = UDim2.fromOffset(8, 450)
mindBtn.BackgroundColor3 = Color3.fromRGB(58, 38, 86)
mindBtn.TextColor3 = Color3.fromRGB(220, 185, 255)
mindBtn.Font = Enum.Font.GothamBold
mindBtn.TextSize = 11
mindBtn.TextTruncate = Enum.TextTruncate.AtEnd
mindBtn.Text = "Mind Control: OFF"
mindBtn.Parent = formPanel
round(mindBtn, 6)

local mindCycleBtn = Instance.new("TextButton")
mindCycleBtn.Size = UDim2.new(0.30, -8, 0, 28)
mindCycleBtn.Position = UDim2.new(0.70, 0, 0, 450)
mindCycleBtn.BackgroundColor3 = Color3.fromRGB(44, 34, 62)
mindCycleBtn.TextColor3 = Color3.fromRGB(215, 195, 255)
mindCycleBtn.Font = Enum.Font.GothamBold
mindCycleBtn.TextSize = 11
mindCycleBtn.Text = "Bot #1 ↻"
mindCycleBtn.Parent = formPanel
round(mindCycleBtn, 6)

-- Bottom Row 4 (y = 484): Stop Formation
local stopFormButton = Instance.new("TextButton")
stopFormButton.Size = UDim2.new(1, -16, 0, 36)
stopFormButton.Position = UDim2.fromOffset(8, 484)
stopFormButton.BackgroundColor3 = Color3.fromRGB(105, 36, 46)
stopFormButton.TextColor3 = Color3.fromRGB(255, 150, 150)
stopFormButton.Font = Enum.Font.GothamBold
stopFormButton.TextSize = 13
stopFormButton.Text = "Stop Formation"
stopFormButton.Parent = formPanel
round(stopFormButton, 6)

local function rebuildWaypointMarkers()
    for _, part in ipairs(roamWaypointParts) do
        pcall(function() part:Destroy() end)
    end
    table.clear(roamWaypointParts)

    for idx, wp in ipairs(roamWaypointsList) do
        local ok, marker = pcall(function()
            local p = Instance.new("Part")
            p.Name = "PC6_Waypoint_" .. idx
            p.Shape = Enum.PartType.Cylinder
            p.Size = Vector3.new(0.4, 3.2, 3.2)
            p.CFrame = CFrame.new(wp + Vector3.new(0, -2.6, 0)) * CFrame.Angles(0, 0, math.rad(90))
            p.Anchored = true
            p.CanCollide = false
            p.CanQuery = false
            p.Material = Enum.Material.Neon
            p.Color = Color3.fromRGB(90, 210, 255)
            p.Transparency = 0.45
            p.Parent = workspace

            local bb = Instance.new("BillboardGui")
            bb.Size = UDim2.fromOffset(64, 22)
            bb.StudsOffset = Vector3.new(0, 2.5, 0)
            bb.AlwaysOnTop = true
            bb.Parent = p

            local lbl = Instance.new("TextLabel")
            lbl.Size = UDim2.fromScale(1, 1)
            lbl.BackgroundTransparency = 1
            lbl.Text = "WP #" .. idx
            lbl.TextColor3 = Color3.fromRGB(130, 230, 255)
            lbl.TextStrokeTransparency = 0.4
            lbl.Font = Enum.Font.GothamBold
            lbl.TextSize = 12
            lbl.Parent = bb
            return p
        end)
        if ok and marker then
            table.insert(roamWaypointParts, marker)
        end
    end
end

drawWaypointsUI = function()
    local cnt = #roamWaypointsList
    addWpBtn.Text = string.format("+ Waypoint (%d/6)", cnt)
    clearWpBtn.BackgroundColor3 = cnt > 0
        and Color3.fromRGB(115, 42, 50)
        or Color3.fromRGB(48, 36, 40)
    rebuildWaypointMarkers()
end

addRoamWaypoint = function()
    local _, root = livingCharacter(LocalPlayer)
    if not root then
        formStatus.Text = "Need living character for WP"
        return
    end
    if #roamWaypointsList >= 6 then
        table.remove(roamWaypointsList, 1)
    end
    table.insert(roamWaypointsList, root.Position)
    roamWaypointsStamp = math.max(now(), roamWaypointsStamp + 1)
    if mode ~= "Off" then
        revision += 1
        nextPoll = 0
    end
    drawWaypointsUI()
    formStatus.Text = string.format("Added Patrol WP #%d", #roamWaypointsList)
end

clearRoamWaypoints = function(broadcast)
    table.clear(roamWaypointsList)
    if broadcast then
        roamWaypointsStamp = math.max(now(), roamWaypointsStamp + 1)
        if mode ~= "Off" then
            revision += 1
            nextPoll = 0
        end
    end
    drawWaypointsUI()
end

addWpBtn.Activated:Connect(function()
    addRoamWaypoint()
end)

clearWpBtn.Activated:Connect(function()
    clearRoamWaypoints(true)
    formStatus.Text = "Cleared Patrol Waypoints"
end)

gui.Destroying:Connect(function()
    stopCustomBotAnim()
    local _, rClean = livingCharacter(LocalPlayer)
    clearFlightConstraint(rClean)
    for _, part in ipairs(roamWaypointParts) do
        pcall(function() part:Destroy() end)
    end
    table.clear(roamWaypointParts)
end)

local function drawFormCenterBtn()
    if formTargetId ~= 0 then
        local tPlr = Players:GetPlayerByUserId(formTargetId)
        formCenterBtn.Text = tPlr and ("Center: Target (@" .. tPlr.Name .. ")") or "Center: Target"
        formCenterBtn.BackgroundColor3 = Color3.fromRGB(58, 42, 92)
        formCenterBtn.TextColor3 = Color3.fromRGB(210, 175, 255)
    elseif formCenterModeTarget then
        if followTarget and followTarget.Parent == Players then
            formCenterBtn.Text = "Center: Target (@" .. followTarget.Name .. ")"
            formCenterBtn.BackgroundColor3 = Color3.fromRGB(58, 42, 92)
            formCenterBtn.TextColor3 = Color3.fromRGB(210, 175, 255)
        else
            formCenterBtn.Text = "Center: Target (Select First)"
            formCenterBtn.BackgroundColor3 = Color3.fromRGB(68, 52, 34)
            formCenterBtn.TextColor3 = Color3.fromRGB(255, 205, 130)
        end
    else
        formCenterBtn.Text = "Center: Leader (You)"
        formCenterBtn.BackgroundColor3 = Color3.fromRGB(35, 35, 43)
        formCenterBtn.TextColor3 = Color3.fromRGB(160, 215, 255)
    end
end

formCenterBtn.Activated:Connect(function()
    formCenterModeTarget = not formCenterModeTarget
    if formCenterModeTarget and (not followTarget or followTarget.Parent ~= Players) then
        followOpen = true
        resizeFollowPanel()
        formStatus.Text = "Select a player in left panel"
    end
    if formId ~= 0 and formLeader == uid then
        local newTarg = (formCenterModeTarget and followTarget and followTarget.Parent == Players) and followTarget.UserId or 0
        publishFormation(formId, uid, newTarg, true)
    end
    drawFormCenterBtn()
end)
drawFormCenterBtn()

local formCollapsed = false
formCollapseBtn.Activated:Connect(function()
    formCollapsed = not formCollapsed
    formCollapseBtn.Text = formCollapsed and "+" or "-"
    local vis = not formCollapsed
    formStatus.Visible = vis
    formCenterBtn.Visible = vis
    addWpBtn.Visible = vis
    clearWpBtn.Visible = vis
    formScroll.Visible = vis
    dominoBtn.Visible = vis
    splitBtn.Visible = vis
    animBtn.Visible = vis
    mindBtn.Visible = vis
    mindCycleBtn.Visible = vis
    stopFormButton.Visible = vis
    formPanel.Size = formCollapsed and UDim2.fromOffset(230, 38) or UDim2.fromOffset(230, PANEL_FULL_H)
end)

local formButtons = {}

-- Formation Pathfinding & Movement State
local formGen = 0
local formRoute = nil
local formBlockedConn = nil
local formWaypoints = {}
local formWaypointIdx = 1
local formJumpedIdx = nil
local formRouteBlocked = false
local formRouteGoal = nil
local formRouteRoot = nil
local formLastPlan = 0
local formLastProg = 0
local formLastProgPos = nil

local function clearFormRoute()
    if formBlockedConn then
        formBlockedConn:Disconnect()
        formBlockedConn = nil
    end
    if formRoute then
        pcall(function() formRoute:Destroy() end)
    end
    formRoute = nil
    formWaypoints = {}
    formWaypointIdx = 1
    formJumpedIdx = nil
    formRouteBlocked = false
    formRouteGoal = nil
    formRouteRoot = nil
    formLastProgPos = nil
end

local function resetFormRoute()
    formGen += 1
    clearFormRoute()
    formLastPlan = 0
end

local function getFormationNameById(id)
    for _, item in ipairs(FORMATIONS) do
        if item.id == id then
            return item.name
        end
    end
    return "Formation"
end

-- Deterministic sorted list of synced follower accounts (excluding the leader who pressed the button)
local function getFormationFollowers(leaderId)
    local list = {}
    local seen = {}

    local function addIfValid(plr)
        if plr and not seen[plr.UserId] and plr.UserId ~= leaderId then
            seen[plr.UserId] = true
            table.insert(list, plr)
        end
    end

    if uid ~= leaderId then
        addIfValid(LocalPlayer)
    end
    if mode ~= "Off" then
        for peerId in pairs(peers) do
            addIfValid(Players:GetPlayerByUserId(peerId))
        end
        for peerId in pairs(lockPeers) do
            addIfValid(Players:GetPlayerByUserId(peerId))
        end
        for peerId in pairs(formPeers) do
            addIfValid(Players:GetPlayerByUserId(peerId))
        end
    end

    table.sort(list, function(a, b)
        return a.UserId < b.UserId
    end)

    local mySlot = nil
    for i, plr in ipairs(list) do
        if plr == LocalPlayer then
            mySlot = i
            break
        end
    end

    return list, mySlot
end

local function drawMindBtn()
    local followers = getFormationFollowers(uid)
    if #followers > 0 and selectedMindSlot > #followers then
        selectedMindSlot = 1
    end
    local previewBot = followers[selectedMindSlot]
    mindCycleBtn.Text = previewBot and string.format("Bot #%d ↻", selectedMindSlot) or "Bot #1 ↻"

    if mindControlBotId ~= 0 then
        local mPlr = Players:GetPlayerByUserId(mindControlBotId)
        mindBtn.Text = mPlr and ("Possessing: @" .. mPlr.Name) or "Mind Control: ON"
        mindBtn.BackgroundColor3 = Color3.fromRGB(130, 45, 165)
        mindBtn.TextColor3 = Color3.fromRGB(255, 230, 255)
    else
        mindBtn.Text = previewBot and ("Mind Control: Bot #" .. selectedMindSlot) or "Mind Control: OFF"
        mindBtn.BackgroundColor3 = Color3.fromRGB(58, 38, 86)
        mindBtn.TextColor3 = Color3.fromRGB(220, 185, 255)
    end
end

drawFormations = function()
    drawFormCenterBtn()
    drawMindBtn()
    animBtn.Text = BOT_ANIM_LABELS[botAnimMode] or "Anim: Auto (Form)"

    for id, btnData in pairs(formButtons) do
        local active = (formId == id)
        btnData.Button.BackgroundColor3 = active
            and Color3.fromRGB(34, 78, 52)
            or Color3.fromRGB(34, 34, 41)
        btnData.Title.TextColor3 = active
            and Color3.fromRGB(100, 255, 150)
            or Color3.fromRGB(240, 240, 245)
        btnData.Desc.TextColor3 = active
            and Color3.fromRGB(170, 235, 190)
            or Color3.fromRGB(150, 152, 165)
    end

    if formId == 0 or formLeader == 0 then
        local linkedCount = 0
        for _ in pairs(peers) do linkedCount += 1 end
        formStatus.Text = linkedCount > 0
            and string.format("Idle • %d synced account(s)", linkedCount + 1)
            or "Idle • Select a formation"
        stopFormButton.BackgroundColor3 = Color3.fromRGB(65, 34, 38)
        stopFormButton.TextColor3 = Color3.fromRGB(195, 130, 135)
        return
    end

    stopFormButton.BackgroundColor3 = Color3.fromRGB(130, 38, 48)
    stopFormButton.TextColor3 = Color3.fromRGB(255, 175, 175)

    local anchorId = (formTargetId ~= 0) and formTargetId or formLeader
    local anchorPlr = Players:GetPlayerByUserId(anchorId)
    local anchorLabel = anchorPlr and anchorPlr.DisplayName or "Leader"
    local followers, mySlot = getFormationFollowers(formLeader)

    local activeLabel = getFormationNameById(formId)
    if formId == 6 then
        local elapsedMs = math.max(0, now() - formStamp)
        local stepIdx = (math.floor(elapsedMs / 5000) % #SWAP_CYCLE_IDS) + 1
        local subId = SWAP_CYCLE_IDS[stepIdx]
        local secsLeft = 5 - math.floor((elapsedMs % 5000) / 1000)
        activeLabel = string.format("Swaps: %s (%ds)", SWAP_NAMES[subId] or "Line", secsLeft)
    end

    if formTargetId ~= 0 then
        if uid == formLeader then
            formStatus.Text = string.format("Target %s -> @%s", activeLabel, anchorLabel)
        elseif mySlot then
            formStatus.Text = string.format("%s @%s • %d/%d", activeLabel, anchorLabel, mySlot, #followers)
        else
            formStatus.Text = string.format("%s @%s", activeLabel, anchorLabel)
        end
    else
        if uid == formLeader then
            formStatus.Text = string.format("Leading: %s (%d bots)", activeLabel, #followers)
        elseif mySlot then
            formStatus.Text = string.format("%s • Slot %d/%d (@%s)", activeLabel, mySlot, #followers, anchorLabel)
        else
            formStatus.Text = string.format("%s (@%s)", activeLabel, anchorLabel)
        end
    end
end

publishFormation = function(newId, newLeader, newTargetId, shouldBroadcast)
    if newId == 0 then
        formId, formLeader, formTargetId = 0, 0, 0
    else
        formId = newId
        formLeader = newLeader or uid
        formTargetId = newTargetId or 0
    end
    formStamp = math.max(now(), formStamp + 1)
    resetFormRoute()
    local _, rNow = livingCharacter(LocalPlayer)
    clearFlightConstraint(rNow)
    local hum = livingCharacter(LocalPlayer)
    if hum and formId == 0 then
        hum.PlatformStand = false
        hum:Move(Vector3.zero, false)
        hum.AutoRotate = followEnabled or not lockOn
    end
    if shouldBroadcast ~= false and mode ~= "Off" then
        revision += 1
        nextPoll = 0
    end
    drawFormations()
end

stopFormation = function(broadcast)
    local wasActive = (formId ~= 0)
    formId, formLeader, formTargetId = 0, 0, 0
    resetFormRoute()
    stopCustomBotAnim()
    local _, rStop = livingCharacter(LocalPlayer)
    clearFlightConstraint(rStop)
    local hum = livingCharacter(LocalPlayer)
    if hum and wasActive then
        hum.PlatformStand = false
        hum:Move(Vector3.zero, false)
        hum.AutoRotate = followEnabled or not lockOn
    end
    if broadcast then
        formStamp = math.max(now(), formStamp + 1)
        if mode ~= "Off" then
            revision += 1
            nextPoll = 0
        end
    end
    drawFormations()
end

stopFormButton.Activated:Connect(function()
    stopFormation(true)
    if mindControlBotId ~= 0 then
        setMindControlBot(nil, true)
    end
end)

animBtn.Activated:Connect(function()
    local curIdx = 1
    for idx, k in ipairs(BOT_ANIM_LIST) do
        if k == botAnimMode then curIdx = idx break end
    end
    botAnimMode = BOT_ANIM_LIST[(curIdx % #BOT_ANIM_LIST) + 1]
    formStamp = math.max(now(), formStamp + 1)
    if mode ~= "Off" then
        revision += 1
        nextPoll = 0
    end
    drawFormations()
end)

-- ============================================================================
-- MIND CONTROL ENGINE (Body Possession + Camera Switch + WASD/Jump Steering)
-- ============================================================================
local mindKeys = {}
local mindBound = false

local function mindInputAction(_, state, input)
    if state == Enum.UserInputState.Begin then
        mindKeys[input.KeyCode] = true
    elseif state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
        mindKeys[input.KeyCode] = nil
    end
    return Enum.ContextActionResult.Sink
end

local function restoreCommanderCameraAndInput()
    if mindBound then
        CAS:UnbindAction("PC6_MindControlMove")
        mindBound = false
    end
    table.clear(mindKeys)
    if not freecam then
        local cam = workspace.CurrentCamera
        local hum = livingCharacter(LocalPlayer)
        if cam and hum and cam.CameraSubject ~= hum then
            cam.CameraSubject = hum
            cam.CameraType = Enum.CameraType.Custom
        end
    end
end

setMindControlBot = function(botPlrOrNil, shouldBroadcast)
    local prevId = mindControlBotId
    mindControlBotId = botPlrOrNil and botPlrOrNil.UserId or 0
    mindMoveX, mindMoveZ, mindJumpBit = 0, 0, 0
    mindControlStamp = math.max(now(), mindControlStamp + 1)

    if mindControlBotId ~= 0 then
        if not mindBound then
            mindBound = true
            CAS:BindActionAtPriority(
                "PC6_MindControlMove",
                mindInputAction,
                false,
                3500,
                Enum.KeyCode.W,
                Enum.KeyCode.A,
                Enum.KeyCode.S,
                Enum.KeyCode.D,
                Enum.KeyCode.Up,
                Enum.KeyCode.Down,
                Enum.KeyCode.Left,
                Enum.KeyCode.Right,
                Enum.KeyCode.Space
            )
        end
        if botPlrOrNil then
            formStatus.Text = "Possessing: @" .. botPlrOrNil.Name
        end
    else
        restoreCommanderCameraAndInput()
        if prevId ~= 0 then
            formStatus.Text = "Released Mind Control"
        end
    end

    if shouldBroadcast then
        lastHandledMindStamp = mindControlStamp
        if mode ~= "Off" then
            revision += 1
            nextPoll = 0
        end
    end
    drawMindBtn()
end

mindCycleBtn.Activated:Connect(function()
    local followers = getFormationFollowers(uid)
    local maxSlots = math.max(1, #followers)
    selectedMindSlot = (selectedMindSlot % maxSlots) + 1
    if mindControlBotId ~= 0 and followers[selectedMindSlot] then
        setMindControlBot(followers[selectedMindSlot], true)
    else
        drawMindBtn()
    end
end)

mindBtn.Activated:Connect(function()
    if mode == "Off" then
        formStatus.Text = "Turn Follow Sync ON first!"
        return
    end
    if mindControlBotId ~= 0 then
        setMindControlBot(nil, true)
        return
    end
    local followers = getFormationFollowers(uid)
    local chosen = followers[selectedMindSlot] or pickClosestBotToCommander(LocalPlayer, false)
    if chosen then
        setMindControlBot(chosen, true)
    else
        formStatus.Text = "No synced bot available"
    end
end)

gui.Destroying:Connect(restoreCommanderCameraAndInput)

local lastMindSendClock = 0
RunService.RenderStepped:Connect(function()
    if mindControlBotId == 0 or not gui.Parent then
        if mindBound then
            restoreCommanderCameraAndInput()
        end
        return
    end

    -- Commander client side
    if mindControlBotId ~= uid then
        local targetBot = Players:GetPlayerByUserId(mindControlBotId)
        if not targetBot or targetBot.Parent ~= Players then
            setMindControlBot(nil, true)
            return
        end

        local cam = workspace.CurrentCamera
        local bHum = targetBot.Character and targetBot.Character:FindFirstChildOfClass("Humanoid")
        if cam and bHum and not freecam and cam.CameraSubject ~= bHum then
            cam.CameraSubject = bHum
            cam.CameraType = Enum.CameraType.Custom
        end

        local lookVec = cam and cam.CFrame.LookVector or Vector3.new(0, 0, -1)
        local flatFwd = Vector3.new(lookVec.X, 0, lookVec.Z)
        if flatFwd.Magnitude < 0.01 then
            flatFwd = Vector3.new(0, 0, -1)
        else
            flatFwd = flatFwd.Unit
        end
        local flatRight = Vector3.new(-flatFwd.Z, 0, flatFwd.X)

        local moveVec = Vector3.zero
        if mindKeys[Enum.KeyCode.W] or mindKeys[Enum.KeyCode.Up] then moveVec += flatFwd end
        if mindKeys[Enum.KeyCode.S] or mindKeys[Enum.KeyCode.Down] then moveVec -= flatFwd end
        if mindKeys[Enum.KeyCode.D] or mindKeys[Enum.KeyCode.Right] then moveVec += flatRight end
        if mindKeys[Enum.KeyCode.A] or mindKeys[Enum.KeyCode.Left] then moveVec -= flatRight end
        if moveVec.Magnitude > 0.05 then
            moveVec = moveVec.Unit
        end

        local jmpBit = mindKeys[Enum.KeyCode.Space] and 1 or 0
        local changed = (math.abs(moveVec.X - mindMoveX) > 0.05)
            or (math.abs(moveVec.Z - mindMoveZ) > 0.05)
            or (jmpBit ~= mindJumpBit)

        mindMoveX, mindMoveZ, mindJumpBit = moveVec.X, moveVec.Z, jmpBit
        mindLookX, mindLookZ = flatFwd.X, flatFwd.Z

        local tClock = os.clock()
        if changed or (tClock - lastMindSendClock) >= 0.09 then
            lastMindSendClock = tClock
            mindControlStamp = math.max(now(), mindControlStamp + 1)
            if mode ~= "Off" then
                revision += 1
                nextPoll = 0
            end
        end
        return
    end

    -- Possessed bot client side (`mindControlBotId == uid`)
    if isMasterAccount(LocalPlayer) then return end
    local bHum, bRoot = livingCharacter(LocalPlayer)
    if not bHum or not bRoot or bHum.Sit or bRoot.Anchored then
        return
    end
    clearFlightConstraint(bRoot)
    bHum.PlatformStand = false

    local desiredMove = Vector3.new(mindMoveX, 0, mindMoveZ)
    if desiredMove.Magnitude > 0.05 then
        bHum.AutoRotate = true
        bHum:Move(desiredMove.Unit, false)
    else
        bHum:Move(Vector3.zero, false)
        local flatLook = Vector3.new(bRoot.Position.X + mindLookX * 10, bRoot.Position.Y, bRoot.Position.Z + mindLookZ * 10)
        if (flatLook - bRoot.Position).Magnitude > 0.05 then
            bHum.AutoRotate = false
            bRoot.CFrame = bRoot.CFrame:Lerp(CFrame.lookAt(bRoot.Position, flatLook), 0.25)
        end
    end
    if mindJumpBit == 1 then
        bHum.Jump = true
    end
end)

for idx, item in ipairs(FORMATIONS) do
    local btn = Instance.new("TextButton")
    btn.Name = string.format("%02d_%s", idx, item.name)
    btn.LayoutOrder = idx
    btn.Size = UDim2.new(1, 0, 0, 40)
    btn.BackgroundColor3 = Color3.fromRGB(34, 34, 41)
    btn.Text = ""
    btn.AutoButtonColor = true
    btn.Parent = formScroll
    round(btn, 6)

    local lblTitle = Instance.new("TextLabel")
    lblTitle.Size = UDim2.new(1, -14, 0, 18)
    lblTitle.Position = UDim2.fromOffset(8, 3)
    lblTitle.BackgroundTransparency = 1
    lblTitle.Text = item.name
    lblTitle.TextColor3 = Color3.fromRGB(240, 240, 245)
    lblTitle.Font = Enum.Font.GothamBold
    lblTitle.TextSize = 12
    lblTitle.TextXAlignment = Enum.TextXAlignment.Left
    lblTitle.TextTruncate = Enum.TextTruncate.AtEnd
    lblTitle.Parent = btn

    local lblDesc = Instance.new("TextLabel")
    lblDesc.Size = UDim2.new(1, -14, 0, 15)
    lblDesc.Position = UDim2.fromOffset(8, 21)
    lblDesc.BackgroundTransparency = 1
    lblDesc.Text = item.desc
    lblDesc.TextColor3 = Color3.fromRGB(150, 152, 165)
    lblDesc.Font = Enum.Font.Gotham
    lblDesc.TextSize = 10
    lblDesc.TextXAlignment = Enum.TextXAlignment.Left
    lblDesc.TextTruncate = Enum.TextTruncate.AtEnd
    lblDesc.Parent = btn

    formButtons[item.id] = {
        Button = btn,
        Title = lblTitle,
        Desc = lblDesc,
    }

    btn.Activated:Connect(function()
        if formCenterModeTarget and (not followTarget or followTarget.Parent ~= Players) then
            formStatus.Text = "Select a target player first!"
            followOpen = true
            resizeFollowPanel()
            return
        end
        stopMovement(false)
        if stopFreeRoam then stopFreeRoam(true) end
        local targetUserId = (formCenterModeTarget and followTarget and followTarget.Parent == Players) and followTarget.UserId or 0
        publishFormation(item.id, uid, targetUserId, true)
    end)
end

-- Compute exact world slot position and facing target for this bot
local function getFormationAnchorPlayer(leaderPlr)
    if formTargetId ~= 0 then
        local tPlr = Players:GetPlayerByUserId(formTargetId)
        if tPlr and tPlr.Parent == Players then
            return tPlr
        end
    end
    return leaderPlr
end

local function computeFormationSlotPose(leaderPlr, followers, mySlot)
    local anchorPlr = getFormationAnchorPlayer(leaderPlr)
    local _, leaderRoot = livingCharacter(anchorPlr)
    if not leaderRoot or not mySlot then
        return nil, nil
    end

    local effectiveId = formId
    if effectiveId == 6 then
        local elapsedMs = math.max(0, now() - formStamp)
        local stepIdx = (math.floor(elapsedMs / 5000) % #SWAP_CYCLE_IDS) + 1
        effectiveId = SWAP_CYCLE_IDS[stepIdx]
    end

    local N = math.max(1, #followers)
    local i = mySlot
    local lPos = leaderRoot.Position

    local v = leaderRoot.CFrame.LookVector
    local forward = Vector3.new(v.X, 0, v.Z)
    if forward.Magnitude < 0.001 then
        forward = Vector3.new(0, 0, -1)
    end
    forward = forward.Unit
    local right = Vector3.new(-forward.Z, 0, forward.X)

    -- 1: Follow Me (Conga) -> Each bot walks directly behind the person ahead of them in the chain
    if effectiveId == 1 then
        local aheadRoot = leaderRoot
        for k = i - 1, 1, -1 do
            local _, candRoot = livingCharacter(followers[k])
            if candRoot then
                aheadRoot = candRoot
                break
            end
        end
        local av = aheadRoot.CFrame.LookVector
        local aFwd = Vector3.new(av.X, 0, av.Z)
        if aFwd.Magnitude < 0.001 then
            aFwd = forward
        else
            aFwd = aFwd.Unit
        end
        local targetPos = aheadRoot.Position - aFwd * 4.5
        return targetPos, aheadRoot.Position
    end

    -- 2: Line -> Spaced horizontal line behind the leader
    if effectiveId == 2 then
        local spacing = 4.8
        local lateral = (i - (N + 1) / 2) * spacing
        local targetPos = lPos - forward * 5.2 + right * lateral
        return targetPos, targetPos + forward * 10
    end

    -- 3: Circle -> Evenly spaced 360° ring around anchor
    if effectiveId == 3 then
        local radius = math.max(7.0, N * 5.0 / (2 * math.pi))
        local angle = (2 * math.pi * (i - 1) / N)
        local localOffset = (right * math.sin(angle) + forward * math.cos(angle)) * radius
        local targetPos = lPos + localOffset
        local lookAt = (formTargetId ~= 0) and lPos or (targetPos + localOffset.Unit * 10)
        return targetPos, lookAt
    end

    -- 4: V Shape -> Flying-V wedge behind the leader
    if effectiveId == 4 then
        local rank = math.ceil(i / 2)
        local side = (i % 2 == 1) and -1 or 1
        local targetPos = lPos + right * (side * rank * 4.5) - forward * (rank * 4.8)
        return targetPos, targetPos + forward * 10
    end

    -- 5: Red Carpet -> Parallel honor-guard rows in front of the leader facing inward toward the aisle
    if effectiveId == 5 then
        local side = (i % 2 == 1) and -1 or 1
        local row = math.ceil(i / 2)
        local forwardDist = 6.0 + (row - 1) * 5.5
        local centerPoint = lPos + forward * forwardDist
        local targetPos = centerPoint + right * (side * 4.8)
        return targetPos, centerPoint
    end

    -- 7: Bodyguard Box -> 4-corner protective diamond/square around the leader
    if effectiveId == 7 then
        local corners = {
            { r = -5.0, f =  5.0 },
            { r =  5.0, f =  5.0 },
            { r = -5.0, f = -5.0 },
            { r =  5.0, f = -5.0 },
        }
        local c = corners[((i - 1) % #corners) + 1]
        local ring = math.floor((i - 1) / #corners) + 1
        local outVec = (right * c.r + forward * c.f) * ring
        local targetPos = lPos + outVec
        local lookAt = (formTargetId ~= 0) and lPos or (targetPos + outVec.Unit * 10)
        return targetPos, lookAt
    end

    -- 8: Firing Squad -> Shoulder-to-shoulder front wall ahead of the leader
    if effectiveId == 8 then
        local spacing = 4.6
        local lateral = (i - (N + 1) / 2) * spacing
        local targetPos = lPos + forward * 6.8 + right * lateral
        return targetPos, targetPos + forward * 10
    end

    -- 9: X-Cross Guard -> Diagonal X formation around the leader
    if effectiveId == 9 then
        local arm = ((i - 1) % 4) + 1
        local tier = math.floor((i - 1) / 4) + 1
        local diagAngles = {
            math.rad(45),
            math.rad(135),
            math.rad(225),
            math.rad(315),
        }
        local ang = diagAngles[arm]
        local dirVec = (right * math.sin(ang) + forward * math.cos(ang))
        local targetPos = lPos + dirVec * (6.2 * tier)
        return targetPos, targetPos + dirVec * 10
    end

    -- 10: Royal Crown -> Semi-circular arc behind and flanking the leader
    if effectiveId == 10 then
        local frac = (N == 1) and 0 or ((i - 1) / (N - 1) * 2 - 1)
        local ang = frac * math.rad(78)
        local arcVec = right * math.sin(ang) - forward * math.cos(ang)
        local targetPos = lPos + arcVec * 6.8
        return targetPos, targetPos + forward * 10
    end

    -- 11: Orbiting Ring -> Continuous synchronized walking loop around the leader
    if effectiveId == 11 then
        local radius = math.max(7.2, N * 5.0 / (2 * math.pi))
        local phase = ((now() % 4500) / 4500) * 2 * math.pi
        local angle = phase + (2 * math.pi * (i - 1) / N)
        local outVec = (right * math.sin(angle) + forward * math.cos(angle)) * radius
        local targetPos = lPos + outVec
        return targetPos, targetPos + outVec.Unit * 10
    end

    -- 13: Sky Halo (Flying) -> Wide aerial ring 15 studs overhead
    if effectiveId == 13 then
        local radius = math.max(10.0, N * 6.0 / (2 * math.pi))
        local angle = (2 * math.pi * (i - 1) / N) + os.clock() * 0.6
        local localOffset = (right * math.sin(angle) + forward * math.cos(angle)) * radius
        local targetPos = lPos + Vector3.new(0, 15, 0) + localOffset
        return targetPos, lPos + Vector3.new(0, 6, 0)
    end

    -- 14: Valkyrie Wings (Flying) -> Wide elevated V-wing soaring 13+ studs up
    if effectiveId == 14 then
        local rank = math.ceil(i / 2)
        local side = (i % 2 == 1) and -1 or 1
        local targetPos = lPos + Vector3.new(0, 13 + rank * 2.2, 0) + right * (side * rank * 6.5) - forward * (rank * 5.2)
        return targetPos, targetPos + forward * 14
    end

    -- 15: Spiral Vortex (Flying) -> Wide staggered helix ascent around the anchor
    if effectiveId == 15 then
        local angle = (2 * math.pi * (i - 1) / N) + os.clock() * 0.95
        local alt = 8 + (i - 1) * 4.5
        local radius = 9.5
        local targetPos = lPos + Vector3.new(math.cos(angle) * radius, alt, math.sin(angle) * radius)
        return targetPos, lPos + Vector3.new(0, alt, 0)
    end

    -- 16: Phantom Hover (Flying) -> Wide floating sentry perimeter 11 studs up
    if effectiveId == 16 then
        local angle = (2 * math.pi * (i - 1) / N)
        local hoverBob = math.sin(os.clock() * 2.2 + i * 1.4) * 1.4
        local targetPos = lPos + Vector3.new(math.cos(angle) * 10.5, 11 + hoverBob, math.sin(angle) * 10.5)
        return targetPos, lPos + Vector3.new(0, 8, 0)
    end

    -- 17: Seraphim Wings (Flying) -> Symmetrical twin angel wings spreading wide left & right
    if effectiveId == 17 then
        local wingSide = (i % 2 == 1) and -1 or 1
        local featherTier = math.ceil(i / 2)
        local flap = math.sin(os.clock() * 2.8 + featherTier * 0.6) * (1.2 * featherTier)
        local lateral = wingSide * (6.5 + (featherTier - 1) * 6.5)
        local alt = 9.5 + (featherTier - 1) * 4.0 + flap
        local backOffset = -3.2 - (featherTier - 1) * 2.5
        local targetPos = lPos + right * lateral + forward * backOffset + Vector3.new(0, alt, 0)
        return targetPos, targetPos + forward * 14
    end

    -- 18: Orbital Atom (Flying) -> Two tilted crisscrossing 3D orbital shells
    if effectiveId == 18 then
        local shell = (i % 2 == 1) and 1 or -1
        local phaseOffset = (i <= 2) and 0 or math.pi
        local theta = os.clock() * 1.35 + phaseOffset
        local r = 10.5
        local horiz = math.cos(theta) * r
        local diag = math.sin(theta) * r
        local targetPos = lPos
            + right * horiz
            + forward * (diag * 0.65 * shell)
            + Vector3.new(0, 13 + diag * 0.75, 0)
        return targetPos, lPos + Vector3.new(0, 6, 0)
    end

    -- 19: Meteor Swarm (Flying) -> High-altitude figure-8 aerial swoop
    if effectiveId == 19 then
        local tPhase = os.clock() * 1.1 + (i - 1) * (math.pi * 0.5)
        local xOff = math.sin(tPhase) * 13.5
        local zOff = math.sin(tPhase * 2) * 8.0
        local yOff = 14 + math.cos(tPhase + i) * 3.0
        local targetPos = lPos + right * xOff + forward * zOff + Vector3.new(0, yOff, 0)
        return targetPos, lPos + Vector3.new(0, 5, 0)
    end

    -- 20: Sky Citadel (Flying) -> Two front aerial pillars + two high rear watchguards
    if effectiveId == 20 then
        local citadelSlots = {
            { r = -7.5, f =  7.5, y =  9.5 },
            { r =  7.5, f =  7.5, y =  9.5 },
            { r = -8.5, f = -7.5, y = 16.0 },
            { r =  8.5, f = -7.5, y = 16.0 },
        }
        local s = citadelSlots[((i - 1) % #citadelSlots) + 1]
        local targetPos = lPos + right * s.r + forward * s.f + Vector3.new(0, s.y, 0)
        return targetPos, targetPos + forward * 12
    end

    -- 21: Double Helix (Flying) -> Twin counter-rotating DNA spiral columns
    if effectiveId == 21 then
        local strand = (i % 2 == 1) and 0 or math.pi
        local level = math.ceil(i / 2)
        local angle = os.clock() * 1.25 + strand + (level - 1) * 1.1
        local alt = 7.5 + (level - 1) * 6.5
        local targetPos = lPos + Vector3.new(math.cos(angle) * 8.5, alt, math.sin(angle) * 8.5)
        return targetPos, lPos + Vector3.new(0, alt, 0)
    end

    -- 22: Phalanx Shield Wall -> Front + rear staggered tactical shield wall
    if effectiveId == 22 then
        local isFront = (i % 2 == 1)
        local side = (i <= 2) and -1 or 1
        local fDist = isFront and 5.5 or -5.5
        local rDist = side * (isFront and 3.2 or 5.2)
        local targetPos = lPos + forward * fDist + right * rDist
        return targetPos, targetPos + (isFront and forward or -forward) * 10
    end

    -- 23: Hydra Ambush -> Pulsing inward-outward surround ring
    if effectiveId == 23 then
        local pulse = 6.2 + math.sin(os.clock() * 2.2 + i) * 2.4
        local angle = (2 * math.pi * (i - 1) / N) + os.clock() * 0.45
        local targetPos = lPos + (right * math.sin(angle) + forward * math.cos(angle)) * pulse
        return targetPos, lPos
    end

    -- 24: Ritual Star -> Ceremonial wide star points around the anchor
    if effectiveId == 24 then
        local angle = (2 * math.pi * (i - 1) / N) + math.rad(45)
        local radius = 8.8
        local targetPos = lPos + (right * math.sin(angle) + forward * math.cos(angle)) * radius
        return targetPos, lPos
    end

    -- 12: Shadow Stalk -> Tight cluster creeping directly behind the leader's blind spot
    local row = math.ceil(i / 2)
    local side = (i % 2 == 1) and -1 or 1
    local targetPos = lPos - forward * (5.4 + (row - 1) * 3.6) + right * (side * 2.4)
    return targetPos, lPos
end

local function hasClearLine(root, targetPos)
    local flatDelta = Vector3.new(targetPos.X - root.Position.X, 0, targetPos.Z - root.Position.Z)
    if flatDelta.Magnitude > 20 then
        return false
    end
    local rayVec = Vector3.new(targetPos.X, root.Position.Y, targetPos.Z) - root.Position
    if rayVec.Magnitude < 0.2 then
        return true
    end
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = { root.Parent }
    params.RespectCanCollide = true
    return workspace:Raycast(root.Position, rayVec, params) == nil
end

-- Background pathfinder & animation updater for formations
task.spawn(function()
    while gui.Parent do
        task.wait(0.15)
        drawFormations()
        updateBotReplicatedAnimation()

        if formId == 0 or formLeader == 0 or formLeader == uid or jump or mindControlBotId == uid then
            if formRoute then clearFormRoute() end
            continue
        end

        if FLYING_FORMATIONS[formId] then
            if formRoute then clearFormRoute() end
            continue
        end

        local leaderPlr = Players:GetPlayerByUserId(formLeader)
        if not leaderPlr or leaderPlr.Parent ~= Players then
            stopFormation(false)
            continue
        end

        local hum, root = livingCharacter(LocalPlayer)
        if not hum or not root then
            if formRoute then clearFormRoute() end
            continue
        end

        local followers, mySlot = getFormationFollowers(formLeader)
        local slotPos = computeFormationSlotPose(leaderPlr, followers, mySlot)
        if not slotPos then
            if formRoute then clearFormRoute() end
            continue
        end

        if hasClearLine(root, slotPos) then
            if formRoute then clearFormRoute() end
            continue
        end

        local tNow = os.clock()
        if tNow - formLastPlan < 0.65 then
            continue
        end

        local needsPath = not formRoute or formRouteBlocked
            or formRouteRoot ~= root
            or formWaypointIdx > #formWaypoints
            or not formRouteGoal
            or (slotPos - formRouteGoal).Magnitude >= 4
            or tNow - formLastProg > 1.5

        if not needsPath then
            continue
        end

        formLastPlan = tNow
        local token = formGen
        local newPath = PathfindingService:CreatePath({
            AgentRadius = 2,
            AgentHeight = 5,
            AgentCanJump = true,
            AgentCanClimb = true,
            WaypointSpacing = 4,
        })
        local ok = pcall(function()
            newPath:ComputeAsync(root.Position, slotPos)
        end)
        local _, curRoot = livingCharacter(LocalPlayer)
        if token ~= formGen or formId == 0 or formLeader == uid or curRoot ~= root then
            newPath:Destroy()
            continue
        end
        clearFormRoute()
        if not ok or newPath.Status ~= Enum.PathStatus.Success then
            newPath:Destroy()
            continue
        end

        formRoute = newPath
        formWaypoints = formRoute:GetWaypoints()
        formWaypointIdx = #formWaypoints > 1 and 2 or 1
        formRouteGoal = slotPos
        formRouteRoot = root
        formLastProg = os.clock()
        formLastProgPos = root.Position
        formBlockedConn = formRoute.Blocked:Connect(function(idx)
            if idx >= formWaypointIdx then
                formRouteBlocked = true
            end
        end)
    end
end)

-- Smooth formation slot movement & alignment loop
RunService:BindToRenderStep(
    "PlayerControlsFormation",
    Enum.RenderPriority.Camera.Value + 3,
    function()
        if formId == 0 or formLeader == 0 or formLeader == uid or jump or mindControlBotId == uid then
            return
        end

        local hum, root = livingCharacter(LocalPlayer)
        if not hum or not root or hum.Sit or root.Anchored then
            return
        end

        local leaderPlr = Players:GetPlayerByUserId(formLeader)
        if not leaderPlr then
            return
        end

        local followers, mySlot = getFormationFollowers(formLeader)
        local slotPos, lookPos = computeFormationSlotPose(leaderPlr, followers, mySlot)
        if not slotPos then
            clearFlightConstraint(root)
            hum.PlatformStand = false
            hum:Move(Vector3.zero, false)
            return
        end

        if FLYING_FORMATIONS[formId] then
            applyFlightHover(root, hum, slotPos, lookPos)
            return
        else
            clearFlightConstraint(root)
            hum.PlatformStand = false
        end

        local flatToSlot = Vector3.new(slotPos.X - root.Position.X, 0, slotPos.Z - root.Position.Z)
        local distToSlot = flatToSlot.Magnitude

        if distToSlot <= 1.25 then
            hum:Move(Vector3.zero, false)
            hum.AutoRotate = false
            if lookPos then
                local flatLook = Vector3.new(lookPos.X, root.Position.Y, lookPos.Z)
                if (flatLook - root.Position).Magnitude > 0.05 then
                    root.CFrame = root.CFrame:Lerp(CFrame.lookAt(root.Position, flatLook), 0.25)
                end
            end
            return
        end

        hum.AutoRotate = true

        if hasClearLine(root, slotPos) then
            hum:Move(flatToSlot.Unit, false)
            return
        end

        if formRouteBlocked or formRouteRoot ~= root then
            hum:Move(flatToSlot.Unit, false)
            return
        end

        if not formLastProgPos or (root.Position - formLastProgPos).Magnitude > 1.5 then
            formLastProgPos = root.Position
            formLastProg = os.clock()
        end

        while formWaypointIdx <= #formWaypoints do
            local wp = formWaypoints[formWaypointIdx]
            local delta = wp.Position - root.Position
            local horiz = Vector3.new(delta.X, 0, delta.Z)
            if wp.Action == Enum.PathWaypointAction.Jump and formJumpedIdx ~= formWaypointIdx then
                hum.Jump = true
                formJumpedIdx = formWaypointIdx
            end
            if horiz.Magnitude <= 2 and math.abs(delta.Y) <= 5 then
                formWaypointIdx += 1
                formLastProg = os.clock()
            else
                local dir = horiz.Magnitude > 0.05 and horiz.Unit or Vector3.zero
                if hum:GetState() == Enum.HumanoidStateType.Climbing and delta.Magnitude > 0.05 then
                    dir = delta.Unit
                end
                hum:Move(dir, false)
                return
            end
        end

        hum:Move(Vector3.zero, false)
    end
)

-- Manual WASD movement on a follower bot cancels its local formation; leader stays free to walk & lead
UIS.InputBegan:Connect(function(input, processed)
    if processed or freecam or mindControlBotId ~= 0 then return end
    if formId == 0 or formLeader == uid then return end
    local key = input.KeyCode
    if key == Enum.KeyCode.W or key == Enum.KeyCode.A
        or key == Enum.KeyCode.S or key == Enum.KeyCode.D
        or key == Enum.KeyCode.Up or key == Enum.KeyCode.Down
        or key == Enum.KeyCode.Left or key == Enum.KeyCode.Right
        or key == Enum.KeyCode.Space then
        stopFormation(false)
    end
end)

Players.PlayerRemoving:Connect(function(plr)
    if plr.UserId == mindControlBotId then
        setMindControlBot(nil, false)
    end
    if plr.UserId == formLeader or (formTargetId ~= 0 and plr.UserId == formTargetId) then
        stopFormation(false)
    end
    drawFormations()
end)

LocalPlayer.CharacterRemoving:Connect(function()
    stopCustomBotAnim()
    resetFormRoute()
end)
LocalPlayer.CharacterAdded:Connect(function()
    resetFormRoute()
end)

-- Synchronized Domino Emote helper (staggers emotes by 0.25s per bot slot)
triggerDominoEmote = function(style, commanderPlr)
    local cohort = getFormationFollowers(commanderPlr and commanderPlr.UserId or 0)
    local mySlot = 1
    for idx, p in ipairs(cohort) do
        if p == LocalPlayer then mySlot = idx break end
    end
    local pool = { "/e wave" }
    if style == "dance" then
        pool = { "/e dance", "/e dance2", "/e dance3" }
    elseif style == "cheer" then
        pool = { "/e cheer", "/e wave" }
    end
    local cmd = pool[((mySlot - 1) % #pool) + 1]
    task.spawn(function()
        task.wait(math.max(0, (mySlot - 1) * 0.25))
        local hum = livingCharacter(LocalPlayer)
        if hum then hum:Move(Vector3.zero, false) end
        local chs = game:GetService("TextChatService"):FindFirstChild("TextChannels")
        local gen = chs and chs:FindFirstChild("RBXGeneral")
        if gen and gen:IsA("TextChannel") then
            pcall(function() gen:SendAsync(cmd, "PC6BotEmote") end)
        else
            local ev = game:GetService("ReplicatedStorage"):FindFirstChild("DefaultChatSystemChatEvents")
            local sm = ev and ev:FindFirstChild("SayMessageRequest")
            if sm then pcall(function() sm:FireServer(cmd, "All") end) end
        end
    end)
end

dominoBtn.Activated:Connect(function()
    triggerDominoEmote("wave", LocalPlayer)
end)

splitBtn.Activated:Connect(function()
    if splitActive then
        if stopSplitMode then stopSplitMode(true) end
        splitBtn.Text = "Split Squad"
        return
    end
    local botList = getFormationFollowers(uid)
    local targets = {}
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer and not isMasterAccount(plr) and not peers[plr.UserId] and not lockPeers[plr.UserId] then
            table.insert(targets, plr)
        end
    end
    if #botList == 0 or #targets == 0 then
        formStatus.Text = "Need bots & other players to split"
        return
    end
    table.clear(splitAssignments)
    local partsOut = {}
    local defaultForms = { 3, 7, 2, 12 }
    for idx, bPlr in ipairs(botList) do
        local tPlr = targets[((idx - 1) % #targets) + 1]
        local fId = defaultForms[((idx - 1) % #defaultForms) + 1]
        splitAssignments[bPlr.UserId] = { targetId = tPlr.UserId, formId = fId }
        table.insert(partsOut, string.format("%.0f:%.0f:%d", bPlr.UserId, tPlr.UserId, fId))
    end
    splitActive = true
    splitLeader = uid
    splitSpecStr = table.concat(partsOut, ";")
    splitStamp = math.max(now(), splitStamp + 1)
    lastHandledSplitStamp = splitStamp
    splitBtn.Text = "Unsplit Squad"
    splitBtn.BackgroundColor3 = Color3.fromRGB(120, 48, 56)
    stopMovement(false)
    if stopFreeRoam then stopFreeRoam(true) end
    if stopFormation then stopFormation(true) end
    if mode ~= "Off" then
        revision += 1
        nextPoll = 0
    end
    formStatus.Text = string.format("Split %d bots -> %d target(s)", #botList, #targets)
end)

stopSplitMode = function(broadcast)
    splitActive = false
    splitLeader = 0
    splitSpecStr = ""
    table.clear(splitAssignments)
    splitBtn.Text = "Split Squad"
    splitBtn.BackgroundColor3 = Color3.fromRGB(36, 56, 68)
    local hum = livingCharacter(LocalPlayer)
    if hum then
        hum:Move(Vector3.zero, false)
        hum.AutoRotate = followEnabled or not lockOn
    end
    if broadcast then
        splitStamp = math.max(now(), splitStamp + 1)
        if mode ~= "Off" then
            revision += 1
            nextPoll = 0
        end
    end
end

-- Per-group / per-bot split formation movement loop
RunService:BindToRenderStep(
    "PlayerControlsSplitSquads",
    Enum.RenderPriority.Camera.Value + 5,
    function()
        if not splitActive or jump or isMasterAccount(LocalPlayer) or mindControlBotId == uid then
            return
        end
        local assign = splitAssignments[uid]
        if not assign then
            return
        end
        local hum, root = livingCharacter(LocalPlayer)
        local targetPlr = Players:GetPlayerByUserId(assign.targetId)
        local _, tRoot = livingCharacter(targetPlr)
        if not hum or not root or not tRoot or hum.Sit or root.Anchored then
            return
        end

        local groupBots = {}
        for bId, item in pairs(splitAssignments) do
            if item.targetId == assign.targetId then
                local bp = Players:GetPlayerByUserId(bId)
                if bp then table.insert(groupBots, bp) end
            end
        end
        table.sort(groupBots, function(a, b) return a.UserId < b.UserId end)
        local myGroupSlot = 1
        for idx, bp in ipairs(groupBots) do
            if bp == LocalPlayer then myGroupSlot = idx break end
        end
        local gCount = math.max(1, #groupBots)
        local gForm = assign.formId or 3
        local angle = (2 * math.pi * (myGroupSlot - 1) / gCount)
        local radius = (gForm == 12) and 4.2 or math.max(5.5, gCount * 3.8 / (2 * math.pi))
        local offset = Vector3.new(math.cos(angle) * radius, 0, math.sin(angle) * radius)
        if gForm == 2 then
            offset = Vector3.new((myGroupSlot - (gCount + 1) / 2) * 4.2, 0, -5.0)
        end

        local desiredPos = tRoot.Position + offset
        local flatDelta = Vector3.new(desiredPos.X - root.Position.X, 0, desiredPos.Z - root.Position.Z)
        if flatDelta.Magnitude <= 1.6 then
            hum:Move(Vector3.zero, false)
            hum.AutoRotate = false
            local lookAtFlat = Vector3.new(tRoot.Position.X, root.Position.Y, tRoot.Position.Z)
            if (lookAtFlat - root.Position).Magnitude > 0.05 then
                root.CFrame = root.CFrame:Lerp(CFrame.lookAt(root.Position, lookAtFlat), 0.22)
            end
        else
            hum.AutoRotate = true
            hum:Move(flatDelta.Unit, false)
        end
    end
)

drawFormations()
end)()

-- ============================================================================
-- SMART FREE ROAM ENGINE (Squad Cohesion + Player Mingling + Dancing/Emoting + Gloating)
-- ============================================================================
(function()
    local ROAM_COHESION_RADIUS = 32   -- Max comfortable distance from the bot squad centroid
    local ROAM_HARD_LEASH = 42        -- Immediate regroup threshold so bots stay decently close together
    local ROAM_PLAYER_SCAN = 48       -- Radius around squad centroid to spot nearby players to mingle with
    local ROAM_MIN_BOT_SPACING = 4.5  -- Keep bots from stacking on the exact same spot

    local roamGen = 0
    local roamRoute = nil
    local roamBlockedConn = nil
    local roamWaypoints = {}
    local roamWaypointIdx = 1
    local roamJumpedIdx = nil
    local roamRouteBlocked = false
    local roamRouteGoal = nil
    local roamRouteRoot = nil
    local roamLastPlan = 0
    local roamLastProg = 0
    local roamLastProgPos = nil

    local roamAnchorPos = nil
    local roamGoalPos = nil
    local roamLookTarget = nil       -- Vector3 or Player
    local roamSocialPlayer = nil     -- Player the bot walked up to
    local roamAction = "idle"        -- "wander" | "patrol" | "socialize" | "chill" | "dance" | "converse" | "regroup" | "idle"
    local roamNextDecisionAt = 0
    local roamArrivedAt = 0
    local roamLastEmoteAt = 0
    local roamLastMasterAckAt = 0
    local roamDidGloatForVisit = false
    local roamLastVisitedPlayerId = 0
    local roamWaypointIndex = 1
    local wasFreeRoamActive = false

    local EMOTE_DANCES = { "/e dance", "/e dance2", "/e dance3" }
    local EMOTE_SOCIAL = { "/e wave", "/e point" }

    local function clearRoamRoute()
        if roamBlockedConn then
            roamBlockedConn:Disconnect()
            roamBlockedConn = nil
        end
        if roamRoute then
            pcall(function() roamRoute:Destroy() end)
        end
        roamRoute = nil
        roamWaypoints = {}
        roamWaypointIdx = 1
        roamJumpedIdx = nil
        roamRouteBlocked = false
        roamRouteGoal = nil
        roamRouteRoot = nil
        roamLastProgPos = nil
    end

    local function resetRoamRoute()
        roamGen += 1
        clearRoamRoute()
        roamLastPlan = 0
    end

    local function isFreeRoamBotActive()
        if mode == "Off" or not freeRoamEnabled or freeRoamOwner == 0 then
            return false
        end
        if uid == freeRoamOwner or isMasterAccount(LocalPlayer) then
            return false
        end
        return true
    end

    local function getRoamCohort()
        local list = {}
        local seen = {}
        local function addPlr(plr)
            if plr and not seen[plr.UserId] and plr.UserId ~= freeRoamOwner and not isMasterAccount(plr) then
                seen[plr.UserId] = true
                table.insert(list, plr)
            end
        end
        if uid ~= freeRoamOwner and not isMasterAccount(LocalPlayer) then
            addPlr(LocalPlayer)
        end
        for peerId in pairs(peers) do addPlr(Players:GetPlayerByUserId(peerId)) end
        for peerId in pairs(lockPeers) do addPlr(Players:GetPlayerByUserId(peerId)) end
        for peerId in pairs(formPeers) do addPlr(Players:GetPlayerByUserId(peerId)) end
        for peerId in pairs(roamPeers) do addPlr(Players:GetPlayerByUserId(peerId)) end
        table.sort(list, function(a, b) return a.UserId < b.UserId end)
        return list
    end

    local function computeSquadCentroid(myRoot)
        local cohort = getRoamCohort()
        local sum = Vector3.zero
        local count = 0
        for _, plr in ipairs(cohort) do
            local r = plr.Character and plr.Character:FindFirstChild("HumanoidRootPart")
            if r then
                sum += r.Position
                count += 1
            end
        end
        if count > 0 then
            return sum / count
        end
        return myRoot and myRoot.Position or roamAnchorPos
    end

    local function isAlliedRoamPlayer(plr)
        if not plr or plr == LocalPlayer then return true end
        if isMasterAccount(plr) then return true end
        if freeRoamOwner ~= 0 and plr.UserId == freeRoamOwner then return true end
        if speakOwner ~= 0 and plr.UserId == speakOwner then return true end
        if peers[plr.UserId] or lockPeers[plr.UserId] or formPeers[plr.UserId] or roamPeers[plr.UserId] then
            return true
        end
        return false
    end

    local function sendBotEmote(emoteCmd)
        local hum, _ = livingCharacter(LocalPlayer)
        if hum then
            hum:Move(Vector3.zero, false)
        end
        task.wait(0.22)
        if not isFreeRoamBotActive() then
            return
        end

        local TextChatService = game:GetService("TextChatService")
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local channels = TextChatService:FindFirstChild("TextChannels")
        if channels then
            local general = channels:FindFirstChild("RBXGeneral")
            if general and general:IsA("TextChannel") then
                local ok = pcall(function()
                    general:SendAsync(emoteCmd, "PC6BotEmote")
                end)
                if ok then
                    roamLastEmoteAt = os.clock()
                    return
                end
            end
        end

        local chatEvents = ReplicatedStorage:FindFirstChild("DefaultChatSystemChatEvents")
        local sayMsg = chatEvents and chatEvents:FindFirstChild("SayMessageRequest")
        if sayMsg then
            pcall(function()
                sayMsg:FireServer(emoteCmd, "All")
            end)
            roamLastEmoteAt = os.clock()
        end
    end

    local function hasGroundAt(pos)
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        local ignore = {}
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr.Character then
                table.insert(ignore, plr.Character)
            end
        end
        params.FilterDescendantsInstances = ignore
        params.RespectCanCollide = true
        local hit = workspace:Raycast(pos + Vector3.new(0, 6, 0), Vector3.new(0, -18, 0), params)
        return hit ~= nil
    end

    local function isSpotCrowdedByBots(candidatePos)
        for _, plr in ipairs(getRoamCohort()) do
            if plr ~= LocalPlayer and plr.Character then
                local r = plr.Character:FindFirstChild("HumanoidRootPart")
                if r and (Vector3.new(r.Position.X - candidatePos.X, 0, r.Position.Z - candidatePos.Z)).Magnitude < ROAM_MIN_BOT_SPACING then
                    return true
                end
            end
        end
        return false
    end

    local function pickNearbySocialPlayer(centroid, myRoot, preferDistinctSlot)
        local candidates = {}
        local cohort = getRoamCohort()
        local myCohortIdx = 1
        for idx, bPlr in ipairs(cohort) do
            if bPlr == LocalPlayer then
                myCohortIdx = idx
                break
            end
        end

        for _, plr in ipairs(Players:GetPlayers()) do
            if not isAlliedRoamPlayer(plr) and plr.Character then
                local pHum = plr.Character:FindFirstChildOfClass("Humanoid")
                local pRoot = plr.Character:FindFirstChild("HumanoidRootPart")
                if pHum and pRoot and pHum.Health > 0 then
                    local distFromSquad = (pRoot.Position - centroid).Magnitude
                    if distFromSquad <= (ROAM_PLAYER_SCAN + 20) then
                        local nearbyBots = 0
                        for _, bPlr in ipairs(cohort) do
                            if bPlr ~= LocalPlayer and bPlr.Character then
                                local bRoot = bPlr.Character:FindFirstChild("HumanoidRootPart")
                                if bRoot and (bRoot.Position - pRoot.Position).Magnitude < 10 then
                                    nearbyBots += 1
                                end
                            end
                        end
                        local myDist = (pRoot.Position - myRoot.Position).Magnitude
                        local repeatPenalty = (plr.UserId == roamLastVisitedPlayerId) and 28 or 0
                        local score = myDist + (nearbyBots * 35) + repeatPenalty
                        table.insert(candidates, { player = plr, root = pRoot, score = score, uid = plr.UserId })
                    end
                end
            end
        end

        if #candidates == 0 then
            return nil
        end

        table.sort(candidates, function(a, b)
            if math.abs(a.score - b.score) < 1.0 then
                return a.uid < b.uid
            end
            return a.score < b.score
        end)

        -- On immediate disband, assign each bot slot (1..4) to a different player if multiple players exist
        if preferDistinctSlot and #candidates > 1 then
            local pickIdx = ((myCohortIdx - 1) % #candidates) + 1
            return candidates[pickIdx].player, candidates[pickIdx].root
        end

        return candidates[1].player, candidates[1].root
    end

    local function computeStandPosNearPlayer(targetRoot, myRoot)
        local v = targetRoot.CFrame.LookVector
        local fwd = Vector3.new(v.X, 0, v.Z)
        if fwd.Magnitude < 0.01 then
            fwd = Vector3.new(0, 0, -1)
        else
            fwd = fwd.Unit
        end
        local right = Vector3.new(-fwd.Z, 0, fwd.X)

        -- Try spots slightly in front-left, front-right, or front of the player so the bot faces them naturally
        local offsets = {
            fwd * 5.2 + right * 2.2,
            fwd * 5.2 - right * 2.2,
            fwd * 5.6,
            right * 5.0 + fwd * 2.0,
            -right * 5.0 + fwd * 2.0,
        }
        -- Rotate preference by userId so multiple bots pick different angles
        local startIdx = (uid % #offsets) + 1
        for k = 0, #offsets - 1 do
            local idx = ((startIdx + k - 1) % #offsets) + 1
            local cand = targetRoot.Position + offsets[idx]
            if hasGroundAt(cand) and not isSpotCrowdedByBots(cand) then
                return cand
            end
        end
        local toMe = myRoot.Position - targetRoot.Position
        local flat = Vector3.new(toMe.X, 0, toMe.Z)
        local dir = flat.Magnitude > 0.1 and flat.Unit or fwd
        return targetRoot.Position + dir * 5.2
    end

    local function pickWanderPoint(centroid, myRoot)
        for _ = 1, 10 do
            local angle = math.random() * math.pi * 2
            local radius = math.random(7, ROAM_COHESION_RADIUS - 4)
            local cand = centroid + Vector3.new(math.cos(angle) * radius, 0, math.sin(angle) * radius)
            cand = Vector3.new(cand.X, myRoot.Position.Y, cand.Z)
            if (cand - myRoot.Position).Magnitude >= 5 and hasGroundAt(cand) and not isSpotCrowdedByBots(cand) then
                return cand
            end
        end
        return centroid
    end

    local function chooseNextRoamAction(myRoot, isInitialDisband)
        local centroid = computeSquadCentroid(myRoot)
        roamAnchorPos = centroid
        roamDidGloatForVisit = false
        roamArrivedAt = 0
        resetRoamRoute()

        local hasWaypoints = (#roamWaypointsList > 0)
        local activeCenter = centroid
        if hasWaypoints then
            if roamWaypointIndex > #roamWaypointsList then
                roamWaypointIndex = 1
            end
            activeCenter = roamWaypointsList[roamWaypointIndex]
        end

        local distFromCenter = (Vector3.new(myRoot.Position.X - activeCenter.X, 0, myRoot.Position.Z - activeCenter.Z)).Magnitude

        -- 1. If drifted too far from the squad/patrol zone, regroup first
        if not hasWaypoints and distFromCenter > ROAM_HARD_LEASH then
            roamAction = "regroup"
            roamSocialPlayer = nil
            roamGoalPos = pickWanderPoint(centroid, myRoot)
            roamLookTarget = centroid
            roamNextDecisionAt = os.clock() + math.random(5, 8)
            return
        end

        -- 2. If actively conversing with a player, stay right with them instead of wandering off
        if activeChatPartner and activeChatPartner.Parent == Players and now() < activeChatUntil then
            local _, pRoot = livingCharacter(activeChatPartner)
            if pRoot and (pRoot.Position - activeCenter).Magnitude <= (ROAM_PLAYER_SCAN + 14) then
                roamAction = "converse"
                roamSocialPlayer = activeChatPartner
                roamGoalPos = computeStandPosNearPlayer(pRoot, myRoot)
                roamLookTarget = activeChatPartner
                roamNextDecisionAt = os.clock() + 4
                return
            else
                activeChatPartner = nil
                activeChatUntil = 0
            end
        end

        -- On initial disband, immediately split each bot toward a different player (or spread out to distinct wander angles)
        if isInitialDisband then
            local targetPlr, targetRoot = pickNearbySocialPlayer(activeCenter, myRoot, true)
            if targetPlr and targetRoot then
                roamAction = "socialize"
                roamSocialPlayer = targetPlr
                roamGoalPos = computeStandPosNearPlayer(targetRoot, myRoot)
                roamLookTarget = targetPlr
                roamNextDecisionAt = os.clock() + 12
                return
            else
                local cohort = getRoamCohort()
                local slotIdx = 1
                for idx, bPlr in ipairs(cohort) do
                    if bPlr == LocalPlayer then slotIdx = idx break end
                end
                local spreadAngle = (2 * math.pi * (slotIdx - 1) / math.max(1, #cohort)) + 0.4
                local spreadPos = activeCenter + Vector3.new(math.cos(spreadAngle) * 16, 0, math.sin(spreadAngle) * 16)
                roamAction = "wander"
                roamSocialPlayer = nil
                roamGoalPos = hasGroundAt(spreadPos) and spreadPos or pickWanderPoint(activeCenter, myRoot)
                roamLookTarget = roamGoalPos
                roamNextDecisionAt = os.clock() + math.random(5, 8)
                return
            end
        end

        local roll = math.random(1, 100)

        -- 3. Walk up to a nearby player around the squad/waypoint to mingle, observe, or gloat about Master (55% chance)
        if roll <= 55 then
            local targetPlr, targetRoot = pickNearbySocialPlayer(activeCenter, myRoot, false)
            if targetPlr and targetRoot then
                roamAction = "socialize"
                roamSocialPlayer = targetPlr
                roamGoalPos = computeStandPosNearPlayer(targetRoot, myRoot)
                roamLookTarget = targetPlr
                roamNextDecisionAt = os.clock() + 14
                return
            end
        end

        -- 4. Chill / stand watch calmly while looking at Master or nearby players (25% chance)
        if roll <= 70 then
            roamAction = "chill"
            roamSocialPlayer = nil
            roamGoalPos = nil
            local masterPlr = findMasterPlayer()
            local cohort = getRoamCohort()
            local buddy = #cohort > 1 and cohort[math.random(1, #cohort)] or nil
            if masterPlr and math.random(1, 100) <= 60 then
                roamLookTarget = masterPlr
            else
                roamLookTarget = (buddy and buddy ~= LocalPlayer) and buddy or activeCenter
            end
            roamNextDecisionAt = os.clock() + math.random(5, 8)
            return
        end

        -- 5. Occasional dance / subtle emote (10% chance)
        if roll <= 80 and (os.clock() - roamLastEmoteAt) > 16 then
            roamAction = "dance"
            roamSocialPlayer = nil
            roamGoalPos = nil
            local cohort = getRoamCohort()
            local buddy = #cohort > 1 and cohort[math.random(1, #cohort)] or nil
            roamLookTarget = (buddy and buddy ~= LocalPlayer) and buddy or activeCenter
            roamNextDecisionAt = os.clock() + math.random(5, 8)
            task.spawn(function()
                local pool = (math.random(1, 100) <= 55) and EMOTE_DANCES or EMOTE_SOCIAL
                sendBotEmote(pool[math.random(1, #pool)])
            end)
            return
        end

        -- 6. Patrol along dropped waypoints (if any exist) or casual stroll within the squad's cohesion zone
        if hasWaypoints then
            roamAction = "patrol"
            roamSocialPlayer = nil
            if distFromCenter <= 7.5 then
                roamWaypointIndex = (roamWaypointIndex % #roamWaypointsList) + 1
            end
            local wpPos = roamWaypointsList[roamWaypointIndex]
            -- Spread bots slightly around the waypoint marker so all 4 don't stand on one pixel
            local cohort = getRoamCohort()
            local slotIdx = 1
            for idx, bPlr in ipairs(cohort) do
                if bPlr == LocalPlayer then slotIdx = idx break end
            end
            local spreadAngle = (2 * math.pi * (slotIdx - 1) / math.max(1, #cohort))
            local spreadOffset = Vector3.new(math.cos(spreadAngle) * 4.2, 0, math.sin(spreadAngle) * 4.2)
            roamGoalPos = wpPos + spreadOffset
            roamLookTarget = wpPos
            roamNextDecisionAt = os.clock() + math.random(7, 11)
            return
        end

        roamAction = "wander"
        roamSocialPlayer = nil
        roamGoalPos = pickWanderPoint(centroid, myRoot)
        roamLookTarget = roamGoalPos
        roamNextDecisionAt = os.clock() + math.random(5, 9)
    end

    stopFreeRoam = function(broadcast)
        local wasActive = freeRoamEnabled
        freeRoamEnabled, freeRoamOwner = false, 0
        roamAction = "idle"
        roamGoalPos = nil
        roamSocialPlayer = nil
        roamAnchorPos = nil
        activeChatPartner = nil
        activeChatUntil = 0
        resetRoamRoute()
        local hum = livingCharacter(LocalPlayer)
        if hum and wasActive then
            hum:Move(Vector3.zero, false)
            hum.AutoRotate = followEnabled or (formId ~= 0 and formLeader ~= uid) or not lockOn
        end
        if broadcast then
            freeRoamStamp = math.max(now(), freeRoamStamp + 1)
            if mode ~= "Off" then
                revision += 1
                nextPoll = 0
            end
        end
        if drawFreeRoam then
            drawFreeRoam()
        end
    end

    local function hasClearRoamLine(root, targetPos)
        local flat = Vector3.new(targetPos.X - root.Position.X, 0, targetPos.Z - root.Position.Z)
        if flat.Magnitude > 22 then
            return false
        end
        local rayVec = Vector3.new(targetPos.X, root.Position.Y, targetPos.Z) - root.Position
        if rayVec.Magnitude < 0.2 then
            return true
        end
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        params.FilterDescendantsInstances = { root.Parent }
        params.RespectCanCollide = true
        return workspace:Raycast(root.Position, rayVec, params) == nil
    end

    -- Background decision & pathfinding brain for Free Roam
    task.spawn(function()
        while gui.Parent do
            task.wait(0.25)

            if not isFreeRoamBotActive() or jump then
                wasFreeRoamActive = false
                if roamRoute then clearRoamRoute() end
                continue
            end

            local hum, root = livingCharacter(LocalPlayer)
            if not hum or not root then
                if roamRoute then clearRoamRoute() end
                continue
            end

            local tNow = os.clock()
            local centroid = computeSquadCentroid(root)
            local distFromSquad = (Vector3.new(root.Position.X - centroid.X, 0, root.Position.Z - centroid.Z)).Magnitude

            -- Immediate disband the moment Free Roam turns ON
            if not wasFreeRoamActive then
                wasFreeRoamActive = true
                chooseNextRoamAction(root, true)
            end

            -- Priority 1: If a player is actively talking to this bot, immediately lock into conversation mode and stay put
            local hasActiveConvo = (activeChatPartner ~= nil and activeChatPartner.Parent == Players and now() < activeChatUntil)
            if hasActiveConvo then
                local cHum, cRoot = livingCharacter(activeChatPartner)
                if cHum and cRoot and (cRoot.Position - centroid).Magnitude <= (ROAM_PLAYER_SCAN + 16) then
                    roamAction = "converse"
                    roamSocialPlayer = activeChatPartner
                    roamLookTarget = activeChatPartner
                    local flatToPartner = Vector3.new(cRoot.Position.X - root.Position.X, 0, cRoot.Position.Z - root.Position.Z).Magnitude
                    if flatToPartner > 8.0 then
                        roamGoalPos = computeStandPosNearPlayer(cRoot, root)
                    else
                        roamGoalPos = nil
                    end
                else
                    activeChatPartner = nil
                    activeChatUntil = 0
                    hasActiveConvo = false
                end
            end

            -- Priority 2: Force regroup if the squad drifted apart (when not patrolling waypoints), or pick next smart action
            if not hasActiveConvo then
                if #roamWaypointsList == 0 and distFromSquad > ROAM_HARD_LEASH and roamAction ~= "regroup" then
                    chooseNextRoamAction(root)
                elseif roamAction == "patrol" and roamGoalPos and (Vector3.new(roamGoalPos.X - root.Position.X, 0, roamGoalPos.Z - root.Position.Z)).Magnitude <= 2.2 then
                    chooseNextRoamAction(root)
                elseif tNow >= roamNextDecisionAt or roamAction == "idle" then
                    chooseNextRoamAction(root)
                end
            end

            -- Priority 3: If Master walks close to a chilling/wandering bot in Free Roam, respectfully acknowledge him
            if not hasActiveConvo and (tNow - roamLastMasterAckAt) > 35 then
                local masterPlr = findMasterPlayer()
                if masterPlr and masterPlr.Character then
                    local mRoot = masterPlr.Character:FindFirstChild("HumanoidRootPart")
                    if mRoot and (mRoot.Position - root.Position).Magnitude <= 14 and math.random(1, 100) <= 35 then
                        roamLastMasterAckAt = tNow
                        roamLookTarget = masterPlr
                        if type(triggerBotRoamGloat) == "function" then
                            triggerBotRoamGloat(masterPlr, "your master just walked right beside you; greet him respectfully as master")
                        end
                    end
                end
            end

            -- Update destination dynamically if socializing with a moving player
            if roamAction == "socialize" then
                local sPlr = roamSocialPlayer
                local sHum, sRoot = livingCharacter(sPlr)
                if not sHum or not sRoot or (sRoot.Position - centroid).Magnitude > (ROAM_PLAYER_SCAN + 20) then
                    chooseNextRoamAction(root, false)
                else
                    local desired = computeStandPosNearPlayer(sRoot, root)
                    if not roamGoalPos or (desired - roamGoalPos).Magnitude > 3.5 then
                        roamGoalPos = desired
                    end

                    local flatDist = (Vector3.new(sRoot.Position.X - root.Position.X, 0, sRoot.Position.Z - root.Position.Z)).Magnitude
                    if flatDist <= 8.5 then
                        if roamArrivedAt == 0 then
                            roamArrivedAt = tNow
                        end

                        local playerIsJumping = (sHum.Jump or sHum:GetState() == Enum.HumanoidStateType.Jumping
                            or sHum:GetState() == Enum.HumanoidStateType.Freefall)
                        local playerChattingWithMe = (activeChatPartner == sPlr and now() < activeChatUntil)

                        -- If the player isn't interacting (not chatting and not jumping/emoting) within 5 seconds of arrival, move on!
                        if not playerChattingWithMe and not playerIsJumping and (tNow - roamArrivedAt) >= 5.0 then
                            roamLastVisitedPlayerId = sPlr.UserId
                            chooseNextRoamAction(root, false)
                        else
                            if not roamDidGloatForVisit and math.random(1, 100) <= 75 then
                                roamDidGloatForVisit = true
                                if type(triggerBotRoamGloat) == "function" then
                                    triggerBotRoamGloat(sPlr, playerIsJumping and "jumping/dancing nearby" or "standing nearby")
                                end
                            elseif playerIsJumping and (tNow - roamLastEmoteAt) > 15 and math.random(1, 100) <= 45 then
                                task.spawn(function()
                                    sendBotEmote(EMOTE_DANCES[math.random(1, #EMOTE_DANCES)])
                                end)
                            elseif (tNow - roamLastEmoteAt) > 20 and math.random(1, 100) <= 20 then
                                task.spawn(function()
                                    sendBotEmote(EMOTE_SOCIAL[math.random(1, #EMOTE_SOCIAL)])
                                end)
                            end
                        end
                    end
                end
            end

            if not roamGoalPos then
                continue
            end

            if hasClearRoamLine(root, roamGoalPos) then
                if roamRoute then clearRoamRoute() end
                continue
            end

            if tNow - roamLastPlan < 0.75 then
                continue
            end

            local needsPath = not roamRoute or roamRouteBlocked
                or roamRouteRoot ~= root
                or roamWaypointIdx > #roamWaypoints
                or not roamRouteGoal
                or (roamGoalPos - roamRouteGoal).Magnitude >= 4
                or tNow - roamLastProg > 1.6

            if not needsPath then
                continue
            end

            roamLastPlan = tNow
            local token = roamGen
            local goalCopy = roamGoalPos
            local newPath = PathfindingService:CreatePath({
                AgentRadius = 2,
                AgentHeight = 5,
                AgentCanJump = true,
                AgentCanClimb = true,
                WaypointSpacing = 4,
            })
            local ok = pcall(function()
                newPath:ComputeAsync(root.Position, goalCopy)
            end)
            local _, curRoot = livingCharacter(LocalPlayer)
            if token ~= roamGen or not isFreeRoamBotActive() or curRoot ~= root then
                newPath:Destroy()
                continue
            end
            clearRoamRoute()
            if not ok or newPath.Status ~= Enum.PathStatus.Success then
                newPath:Destroy()
                -- Pick a new spot if unreachable
                roamNextDecisionAt = 0
                continue
            end

            roamRoute = newPath
            roamWaypoints = roamRoute:GetWaypoints()
            roamWaypointIdx = #roamWaypoints > 1 and 2 or 1
            roamRouteGoal = goalCopy
            roamRouteRoot = root
            roamLastProg = os.clock()
            roamLastProgPos = root.Position
            roamBlockedConn = roamRoute.Blocked:Connect(function(idx)
                if idx >= roamWaypointIdx then
                    roamRouteBlocked = true
                end
            end)
        end
    end)

    -- Smooth Free Roam movement & gaze alignment loop
    RunService:BindToRenderStep(
        "PlayerControlsFreeRoam",
        Enum.RenderPriority.Camera.Value + 4,
        function()
            if not isFreeRoamBotActive() or jump then
                return
            end

            local hum, root = livingCharacter(LocalPlayer)
            if not hum or not root or hum.Sit or root.Anchored then
                return
            end

            -- Resolve gaze target position if standing/dancing
            local lookAtPos = nil
            if typeof(roamLookTarget) == "Instance" and roamLookTarget:IsA("Player") then
                local _, lRoot = livingCharacter(roamLookTarget)
                if lRoot then
                    lookAtPos = lRoot.Position
                end
            elseif typeof(roamLookTarget) == "Vector3" then
                lookAtPos = roamLookTarget
            end

            if not roamGoalPos then
                hum:Move(Vector3.zero, false)
                if lookAtPos then
                    hum.AutoRotate = false
                    local flatLook = Vector3.new(lookAtPos.X, root.Position.Y, lookAtPos.Z)
                    if (flatLook - root.Position).Magnitude > 0.1 then
                        root.CFrame = root.CFrame:Lerp(CFrame.lookAt(root.Position, flatLook), 0.15)
                    end
                else
                    hum.AutoRotate = true
                end
                return
            end

            local flatToGoal = Vector3.new(roamGoalPos.X - root.Position.X, 0, roamGoalPos.Z - root.Position.Z)
            if flatToGoal.Magnitude <= 1.6 then
                hum:Move(Vector3.zero, false)
                if lookAtPos then
                    hum.AutoRotate = false
                    local flatLook = Vector3.new(lookAtPos.X, root.Position.Y, lookAtPos.Z)
                    if (flatLook - root.Position).Magnitude > 0.1 then
                        root.CFrame = root.CFrame:Lerp(CFrame.lookAt(root.Position, flatLook), 0.18)
                    end
                else
                    hum.AutoRotate = true
                end
                return
            end

            hum.AutoRotate = true

            if hasClearRoamLine(root, roamGoalPos) or roamRouteBlocked or roamRouteRoot ~= root then
                hum:Move(flatToGoal.Unit, false)
                return
            end

            if not roamLastProgPos or (root.Position - roamLastProgPos).Magnitude > 1.5 then
                roamLastProgPos = root.Position
                roamLastProg = os.clock()
            end

            while roamWaypointIdx <= #roamWaypoints do
                local wp = roamWaypoints[roamWaypointIdx]
                local delta = wp.Position - root.Position
                local horiz = Vector3.new(delta.X, 0, delta.Z)
                if wp.Action == Enum.PathWaypointAction.Jump and roamJumpedIdx ~= roamWaypointIdx then
                    hum.Jump = true
                    roamJumpedIdx = roamWaypointIdx
                end
                if horiz.Magnitude <= 2 and math.abs(delta.Y) <= 5 then
                    roamWaypointIdx += 1
                    roamLastProg = os.clock()
                else
                    local dir = horiz.Magnitude > 0.05 and horiz.Unit or Vector3.zero
                    if hum:GetState() == Enum.HumanoidStateType.Climbing and delta.Magnitude > 0.05 then
                        dir = delta.Unit
                    end
                    hum:Move(dir, false)
                    return
                end
            end

            hum:Move(Vector3.zero, false)
        end
    )

    -- Manual WASD movement on a bot client cancels its local Free Roam; main controller walks freely
    UIS.InputBegan:Connect(function(input, processed)
        if processed or freecam then return end
        if not isFreeRoamBotActive() then return end
        local key = input.KeyCode
        if key == Enum.KeyCode.W or key == Enum.KeyCode.A
            or key == Enum.KeyCode.S or key == Enum.KeyCode.D
            or key == Enum.KeyCode.Up or key == Enum.KeyCode.Down
            or key == Enum.KeyCode.Left or key == Enum.KeyCode.Right
            or key == Enum.KeyCode.Space then
            stopFreeRoam(false)
        end
    end)

    Players.PlayerRemoving:Connect(function(plr)
        if plr.UserId == freeRoamOwner then
            stopFreeRoam(false)
        else
            if plr == roamSocialPlayer then
                roamSocialPlayer = nil
                roamNextDecisionAt = 0
            end
            if plr == activeChatPartner then
                activeChatPartner = nil
                activeChatUntil = 0
            end
        end
    end)

    LocalPlayer.CharacterRemoving:Connect(resetRoamRoute)
    LocalPlayer.CharacterAdded:Connect(function()
        resetRoamRoute()
    end)
end)()

-- ============================================================================
-- BOT NUMBER ESP (#1..#4) & AUTO-JOIN MASTER (masterforgeangel7) ON LOAD
-- ============================================================================
(function()
    local TeleportService = game:GetService("TeleportService")
    local HttpService = game:GetService("HttpService")
    local StarterGui = game:GetService("StarterGui")

    local MASTER_NAME = "masterforgeangel7"
    local espFolders = {}

    local function isMasterLocal()
        return string.lower(LocalPlayer.Name) == string.lower(MASTER_NAME)
    end

    local function getSortedBotSquad()
        local list = {}
        local seen = {}
        local function addP(plr)
            if plr and not seen[plr.UserId] and string.lower(plr.Name) ~= string.lower(MASTER_NAME) then
                seen[plr.UserId] = true
                table.insert(list, plr)
            end
        end
        if not isMasterLocal() then
            addP(LocalPlayer)
        end
        for peerId in pairs(peers) do addP(Players:GetPlayerByUserId(peerId)) end
        for peerId in pairs(lockPeers) do addP(Players:GetPlayerByUserId(peerId)) end
        for peerId in pairs(formPeers) do addP(Players:GetPlayerByUserId(peerId)) end
        for peerId in pairs(roamPeers) do addP(Players:GetPlayerByUserId(peerId)) end
        table.sort(list, function(a, b) return a.UserId < b.UserId end)
        return list
    end

    local function clearEspForUserId(uId)
        local bundle = espFolders[uId]
        if bundle then
            if bundle.Billboard then pcall(function() bundle.Billboard:Destroy() end) end
            if bundle.Highlight then pcall(function() bundle.Highlight:Destroy() end) end
            espFolders[uId] = nil
        end
    end

    -- Refresh lightweight Bot #1..#4 ESP badges on the Main / Master screen
    task.spawn(function()
        while gui.Parent do
            task.wait(0.5)
            local showEsp = isMasterLocal() or (speakOwner ~= 0 and uid == speakOwner) or (freeRoamOwner ~= 0 and uid == freeRoamOwner)
            if not showEsp then
                for uId in pairs(espFolders) do
                    clearEspForUserId(uId)
                end
                continue
            end

            local squad = getSortedBotSquad()
            local activeIds = {}
            for idx, botPlr in ipairs(squad) do
                if botPlr ~= LocalPlayer then
                    activeIds[botPlr.UserId] = true
                    local char = botPlr.Character
                    local head = char and (char:FindFirstChild("Head") or char:FindFirstChild("HumanoidRootPart"))
                    if char and head then
                        local bundle = espFolders[botPlr.UserId]
                        if not bundle or not bundle.Billboard or bundle.Billboard.Parent ~= head then
                            clearEspForUserId(botPlr.UserId)

                            local bb = Instance.new("BillboardGui")
                            bb.Name = "PC6_BotNameESP"
                            bb.Size = UDim2.fromOffset(180, 24)
                            bb.StudsOffset = Vector3.new(0, 2.3, 0)
                            bb.AlwaysOnTop = true
                            bb.MaxDistance = 300
                            bb.Adornee = head
                            bb.Parent = head

                            local lbl = Instance.new("TextLabel")
                            lbl.Name = "Tag"
                            lbl.Size = UDim2.fromScale(1, 1)
                            lbl.BackgroundTransparency = 1
                            lbl.Font = Enum.Font.GothamBold
                            lbl.TextSize = 13
                            lbl.TextColor3 = Color3.fromRGB(245, 245, 255)
                            lbl.TextStrokeTransparency = 0.25
                            lbl.TextStrokeColor3 = Color3.fromRGB(15, 15, 20)
                            lbl.Parent = bb

                            espFolders[botPlr.UserId] = { Billboard = bb, Label = lbl }
                            bundle = espFolders[botPlr.UserId]
                        end

                        bundle.Label.Text = string.format("Bot %d - %s", idx, botPlr.Name)
                    end
                end
            end

            for uId in pairs(espFolders) do
                if not activeIds[uId] then
                    clearEspForUserId(uId)
                end
            end
        end
    end)

    gui.Destroying:Connect(function()
        for uId in pairs(espFolders) do
            clearEspForUserId(uId)
        end
    end)

    -- Auto-Join `masterforgeangel7` when loaded on a bot account if not already in the same server
    if not isMasterLocal() then
        task.spawn(function()
            task.wait(1.5)
            local function isMasterInServer()
                for _, plr in ipairs(Players:GetPlayers()) do
                    if string.lower(plr.Name) == string.lower(MASTER_NAME) then
                        return true
                    end
                end
                return false
            end

            if isMasterInServer() then
                return
            end

            local okId, masterUserId = pcall(function()
                return Players:GetUserIdFromNameAsync(MASTER_NAME)
            end)
            if not okId or not masterUserId then
                return
            end

            pcall(function()
                StarterGui:SetCore("SendNotification", {
                    Title = "Squad Auto-Join",
                    Text = "Searching for " .. MASTER_NAME .. "'s server...",
                    Duration = 4
                })
            end)

            for attempt = 1, 6 do
                if not gui.Parent or isMasterInServer() then
                    return
                end

                -- Method 1: TeleportService:GetPlayerPlaceInstanceAsync (works directly in-experience / same universe)
                local okInst, currentInstance, _, placeId, jobId = pcall(function()
                    return TeleportService:GetPlayerPlaceInstanceAsync(masterUserId)
                end)
                if okInst and placeId and jobId and jobId ~= "" then
                    if placeId == game.PlaceId and jobId == game.JobId then
                        return
                    end
                    pcall(function()
                        StarterGui:SetCore("SendNotification", {
                            Title = "Squad Auto-Join",
                            Text = "Joining " .. MASTER_NAME .. "...",
                            Duration = 3
                        })
                    end)
                    local tpOk = pcall(function()
                        TeleportService:TeleportToPlaceInstance(placeId, jobId, LocalPlayer)
                    end)
                    if tpOk then
                        task.wait(6)
                    end
                end

                -- Method 2: Fallback via Roblox Presence API if executor HTTP `send` is available
                if not isMasterInServer() and type(send) == "function" then
                    local okPres, resp = pcall(function()
                        return send({
                            Url = "https://presence.roblox.com/v1/presence/users",
                            Method = "POST",
                            Headers = { ["Content-Type"] = "application/json" },
                            Body = HttpService:JSONEncode({ userIds = { masterUserId } })
                        })
                    end)
                    if okPres and resp and resp.Body then
                        local decOk, pData = pcall(function()
                            return HttpService:JSONDecode(resp.Body)
                        end)
                        local info = decOk and pData and pData.userPresences and pData.userPresences[1]
                        if info and info.placeId and info.placeId > 0 then
                            if info.gameId and info.gameId ~= "" and (info.placeId ~= game.PlaceId or info.gameId ~= game.JobId) then
                                pcall(function()
                                    TeleportService:TeleportToPlaceInstance(info.placeId, info.gameId, LocalPlayer)
                                end)
                                task.wait(6)
                            elseif info.placeId ~= game.PlaceId then
                                pcall(function()
                                    TeleportService:Teleport(info.placeId, LocalPlayer)
                                end)
                                task.wait(6)
                            end
                        end
                    end
                end

                task.wait(4)
            end
        end)
    end
end)()
