--[[
    ============================================================
    EXFILES - Custom Explorer for Roblox Studio Command Bar
    (Client / Play Test)
    ============================================================
    A complete, modern and optimized Explorer, built entirely
    through code (no plugins, external modules or extra files).

    HOW TO USE:
    1. Enter Play Test (Play Solo) in Roblox Studio.
    2. Switch the Command Bar context to "Client".
    3. Paste this entire script into the Command Bar and press Enter.

    SHORTCUTS:
    Ctrl+F -> focus the search bar
    F5     -> manually rebuild the tree
    Esc    -> close the window
    ============================================================
]]

--==============================================================
-- SERVICES
--==============================================================
local Players            = game:GetService("Players")
local RunService         = game:GetService("RunService")
local UserInputService   = game:GetService("UserInputService")
local TweenService       = game:GetService("TweenService")
local CoreGui            = game:GetService("CoreGui")
local CollectionService  = game:GetService("CollectionService")

local LocalPlayer = Players.LocalPlayer

--==============================================================
-- CONFIGURATION
--==============================================================
local CONFIG = {
    WINDOW_SIZE   = Vector2.new(920, 580),
    MIN_SIZE      = Vector2.new(520, 340),
    ROW_HEIGHT    = 24,
    INDENT        = 16,
    ANIM_TIME     = 0.15,
    POOL_BUFFER   = 8,

    ROOT_SERVICES = {
        "Workspace", "Players", "Lighting", "ReplicatedStorage", "ReplicatedFirst",
        "StarterGui", "StarterPlayer", "StarterPack", "SoundService", "Chat",
        "TextChatService", "MaterialService",
    },

    COLORS = {
        Background   = Color3.fromRGB(38, 38, 38),
        Panel        = Color3.fromRGB(46, 46, 46),
        PanelDark    = Color3.fromRGB(30, 30, 30),
        TitleBar     = Color3.fromRGB(24, 24, 24),
        Border       = Color3.fromRGB(18, 18, 18),
        Text         = Color3.fromRGB(225, 225, 225),
        TextDim      = Color3.fromRGB(145, 145, 145),
        Hover        = Color3.fromRGB(55, 55, 55),
        Selected     = Color3.fromRGB(42, 92, 145),
        Accent       = Color3.fromRGB(0, 162, 255),
        ScrollBar    = Color3.fromRGB(80, 80, 80),
        Input        = Color3.fromRGB(28, 28, 28),
        CloseHover   = Color3.fromRGB(196, 43, 43),
    },
}

--==============================================================
-- STATE VARIABLES
--==============================================================

-- Sentinel value that represents the virtual root ("game") of the tree
local ROOT = newproxy and newproxy(false) or {}

local knownInstances       = {}   -- [Instance] = true
local nodeChildren         = { [ROOT] = {} } -- [Instance|ROOT] = {Instance, ...} (insertion order)
local instanceParent       = {}   -- [Instance] = Instance|ROOT
local nodeExpanded         = {}   -- [Instance] = true/false
local instanceConnections  = {}   -- [Instance] = {RBXScriptConnection, ...}
local isRootService        = {}   -- [Instance] = true
local totalObjectCount     = 0

local globalConnections    = {}   -- DescendantAdded/Removing connections per root service
local uiConnections        = {}   -- misc interface connections (drag, resize, input...)
local propConnections      = {}   -- properties panel connections (selected instance)

local flatList             = {}   -- flat (visible) list rebuilt from the model
local rowPool               = {}  -- pool of reusable rows (virtualization)
local rowData                = {} -- [rowFrame] = {inst = Instance, depth = number}

local selectedInstance     = nil
local currentSearchLower   = ""
local isDirty               = true
local isMinimized           = false
local windowOpen             = true

local fps, frameAccum, frameCount = 0, 0, 0
local lastUpdateTimestamp = os.time()

--==============================================================
-- INTERFACE
--==============================================================

local guiParentOk, guiParent = pcall(function()
    return LocalPlayer:WaitForChild("PlayerGui", 5)
end)
if not guiParentOk or not guiParent then
    guiParent = CoreGui
end

-- Remove a previous instance, in case the script is executed again
local existing = guiParent:FindFirstChild("ExFilesGui")
if existing then
    existing:Destroy()
end

local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = "ExFilesGui"
ScreenGui.ResetOnSpawn = false
ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
ScreenGui.DisplayOrder = 1000
ScreenGui.IgnoreGuiInset = true
ScreenGui.Parent = guiParent

local MainFrame = Instance.new("Frame")
MainFrame.Name = "MainFrame"
MainFrame.Size = UDim2.fromOffset(CONFIG.WINDOW_SIZE.X, CONFIG.WINDOW_SIZE.Y)
MainFrame.Position = UDim2.new(0.5, -CONFIG.WINDOW_SIZE.X / 2, 0.5, -CONFIG.WINDOW_SIZE.Y / 2)
MainFrame.BackgroundColor3 = CONFIG.COLORS.Background
MainFrame.BorderSizePixel = 0
MainFrame.ClipsDescendants = true
MainFrame.Parent = ScreenGui

local mainCorner = Instance.new("UICorner")
mainCorner.CornerRadius = UDim.new(0, 8)
mainCorner.Parent = MainFrame

local mainStroke = Instance.new("UIStroke")
mainStroke.Color = CONFIG.COLORS.Border
mainStroke.Thickness = 1
mainStroke.Parent = MainFrame

-- ===== TITLE BAR =====
local TitleBar = Instance.new("Frame")
TitleBar.Name = "TitleBar"
TitleBar.Size = UDim2.new(1, 0, 0, 32)
TitleBar.BackgroundColor3 = CONFIG.COLORS.TitleBar
TitleBar.BorderSizePixel = 0
TitleBar.ZIndex = 5
TitleBar.Parent = MainFrame

local titleIcon = Instance.new("Frame")
titleIcon.Size = UDim2.fromOffset(8, 8)
titleIcon.Position = UDim2.new(0, 12, 0.5, -4)
titleIcon.BackgroundColor3 = CONFIG.COLORS.Accent
titleIcon.BorderSizePixel = 0
titleIcon.Parent = TitleBar
local titleIconCorner = Instance.new("UICorner")
titleIconCorner.CornerRadius = UDim.new(1, 0)
titleIconCorner.Parent = titleIcon

local TitleLabel = Instance.new("TextLabel")
TitleLabel.Text = "ExFiles"
TitleLabel.Font = Enum.Font.SourceSansBold
TitleLabel.TextSize = 15
TitleLabel.TextColor3 = CONFIG.COLORS.Text
TitleLabel.TextXAlignment = Enum.TextXAlignment.Left
TitleLabel.BackgroundTransparency = 1
TitleLabel.Position = UDim2.new(0, 28, 0, 0)
TitleLabel.Size = UDim2.new(1, -120, 1, 0)
TitleLabel.Parent = TitleBar

local function createTitleButton(text, xOffsetFromRight)
    local btn = Instance.new("TextButton")
    btn.Size = UDim2.fromOffset(28, 24)
    btn.Position = UDim2.new(1, xOffsetFromRight, 0, 4)
    btn.AnchorPoint = Vector2.new(0, 0)
    btn.BackgroundTransparency = 1
    btn.Font = Enum.Font.SourceSansBold
    btn.TextSize = 16
    btn.Text = text
    btn.TextColor3 = CONFIG.COLORS.TextDim
    btn.AutoButtonColor = false
    btn.ZIndex = 6
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, 5)
    c.Parent = btn
    btn.Parent = TitleBar
    return btn
end

local CloseButton = createTitleButton("X", -34)
local MinimizeButton = createTitleButton("-", -66)

local function styleHoverButton(btn, hoverColor)
    btn.MouseEnter:Connect(function()
        TweenService:Create(btn, TweenInfo.new(0.1), { BackgroundTransparency = 0, BackgroundColor3 = hoverColor }):Play()
    end)
    btn.MouseLeave:Connect(function()
        TweenService:Create(btn, TweenInfo.new(0.1), { BackgroundTransparency = 1 }):Play()
    end)
end
styleHoverButton(CloseButton, CONFIG.COLORS.CloseHover)
styleHoverButton(MinimizeButton, CONFIG.COLORS.Hover)

-- ===== CONTENT CONTAINER =====
local ContentFrame = Instance.new("Frame")
ContentFrame.Name = "ContentFrame"
ContentFrame.Position = UDim2.new(0, 0, 0, 32)
ContentFrame.Size = UDim2.new(1, 0, 1, -32 - 24)
ContentFrame.BackgroundTransparency = 1
ContentFrame.Parent = MainFrame

-- ===== SEARCH BAR =====
local SearchBar = Instance.new("Frame")
SearchBar.Size = UDim2.new(1, -16, 0, 30)
SearchBar.Position = UDim2.new(0, 8, 0, 8)
SearchBar.BackgroundColor3 = CONFIG.COLORS.Input
SearchBar.BorderSizePixel = 0
SearchBar.Parent = ContentFrame
local searchCorner = Instance.new("UICorner")
searchCorner.CornerRadius = UDim.new(0, 6)
searchCorner.Parent = SearchBar

local searchIconLabel = Instance.new("TextLabel")
searchIconLabel.Text = "Q"
searchIconLabel.Font = Enum.Font.SourceSansBold
searchIconLabel.TextSize = 13
searchIconLabel.TextColor3 = CONFIG.COLORS.TextDim
searchIconLabel.BackgroundTransparency = 1
searchIconLabel.Size = UDim2.fromOffset(24, 30)
searchIconLabel.Position = UDim2.new(0, 4, 0, 0)
searchIconLabel.Parent = SearchBar

local SearchBox = Instance.new("TextBox")
SearchBox.Name = "SearchBox"
SearchBox.PlaceholderText = "Search by Name or ClassName..."
SearchBox.Text = ""
SearchBox.ClearTextOnFocus = false
SearchBox.Font = Enum.Font.SourceSans
SearchBox.TextSize = 14
SearchBox.TextColor3 = CONFIG.COLORS.Text
SearchBox.PlaceholderColor3 = CONFIG.COLORS.TextDim
SearchBox.TextXAlignment = Enum.TextXAlignment.Left
SearchBox.BackgroundTransparency = 1
SearchBox.Position = UDim2.new(0, 28, 0, 0)
SearchBox.Size = UDim2.new(1, -34, 1, 0)
SearchBox.Parent = SearchBar

-- ===== SPLIT: TREE (left) + PROPERTIES (right) =====
local SplitContainer = Instance.new("Frame")
SplitContainer.Position = UDim2.new(0, 8, 0, 46)
SplitContainer.Size = UDim2.new(1, -16, 1, -54)
SplitContainer.BackgroundTransparency = 1
SplitContainer.Parent = ContentFrame

local TreePanel = Instance.new("Frame")
TreePanel.Name = "TreePanel"
TreePanel.Size = UDim2.new(0.62, -4, 1, 0)
TreePanel.BackgroundColor3 = CONFIG.COLORS.PanelDark
TreePanel.BorderSizePixel = 0
TreePanel.Parent = SplitContainer
local treeCorner = Instance.new("UICorner")
treeCorner.CornerRadius = UDim.new(0, 6)
treeCorner.Parent = TreePanel

local TreeScroll = Instance.new("ScrollingFrame")
TreeScroll.Name = "TreeScroll"
TreeScroll.Size = UDim2.new(1, 0, 1, 0)
TreeScroll.BackgroundTransparency = 1
TreeScroll.BorderSizePixel = 0
TreeScroll.ScrollingDirection = Enum.ScrollingDirection.Y
TreeScroll.ScrollBarThickness = 6
TreeScroll.ScrollBarImageColor3 = CONFIG.COLORS.ScrollBar
TreeScroll.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
TreeScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
TreeScroll.Parent = TreePanel

local TreeContent = Instance.new("Frame")
TreeContent.Name = "TreeContent"
TreeContent.BackgroundTransparency = 1
TreeContent.Size = UDim2.new(1, -8, 0, 0)
TreeContent.Parent = TreeScroll

local PropertiesPanel = Instance.new("Frame")
PropertiesPanel.Name = "PropertiesPanel"
PropertiesPanel.Position = UDim2.new(0.62, 4, 0, 0)
PropertiesPanel.Size = UDim2.new(0.38, -4, 1, 0)
PropertiesPanel.BackgroundColor3 = CONFIG.COLORS.PanelDark
PropertiesPanel.BorderSizePixel = 0
PropertiesPanel.Parent = SplitContainer
local propCorner = Instance.new("UICorner")
propCorner.CornerRadius = UDim.new(0, 6)
propCorner.Parent = PropertiesPanel

local PropertiesHeader = Instance.new("TextLabel")
PropertiesHeader.Text = "Properties"
PropertiesHeader.Font = Enum.Font.SourceSansBold
PropertiesHeader.TextSize = 14
PropertiesHeader.TextColor3 = CONFIG.COLORS.Text
PropertiesHeader.TextXAlignment = Enum.TextXAlignment.Left
PropertiesHeader.BackgroundTransparency = 1
PropertiesHeader.Position = UDim2.new(0, 10, 0, 6)
PropertiesHeader.Size = UDim2.new(1, -20, 0, 20)
PropertiesHeader.Parent = PropertiesPanel

local PropertiesScroll = Instance.new("ScrollingFrame")
PropertiesScroll.Position = UDim2.new(0, 0, 0, 30)
PropertiesScroll.Size = UDim2.new(1, 0, 1, -30)
PropertiesScroll.BackgroundTransparency = 1
PropertiesScroll.BorderSizePixel = 0
PropertiesScroll.ScrollingDirection = Enum.ScrollingDirection.Y
PropertiesScroll.ScrollBarThickness = 6
PropertiesScroll.ScrollBarImageColor3 = CONFIG.COLORS.ScrollBar
PropertiesScroll.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
PropertiesScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
PropertiesScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
PropertiesScroll.Parent = PropertiesPanel

local PropertiesContent = Instance.new("Frame")
PropertiesContent.Name = "PropertiesContent"
PropertiesContent.BackgroundTransparency = 1
PropertiesContent.AutomaticSize = Enum.AutomaticSize.Y
PropertiesContent.Size = UDim2.new(1, -12, 0, 0)
PropertiesContent.Position = UDim2.new(0, 6, 0, 0)
PropertiesContent.Parent = PropertiesScroll

local propListLayout = Instance.new("UIListLayout")
propListLayout.SortOrder = Enum.SortOrder.LayoutOrder
propListLayout.Padding = UDim.new(0, 2)
propListLayout.Parent = PropertiesContent

-- ===== STATUS BAR =====
local StatusBar = Instance.new("Frame")
StatusBar.Size = UDim2.new(1, 0, 0, 24)
StatusBar.Position = UDim2.new(0, 0, 1, -24)
StatusBar.BackgroundColor3 = CONFIG.COLORS.TitleBar
StatusBar.BorderSizePixel = 0
StatusBar.Parent = MainFrame

local function createStatusLabel(xPos, width)
    local lbl = Instance.new("TextLabel")
    lbl.Font = Enum.Font.SourceSans
    lbl.TextSize = 12
    lbl.TextColor3 = CONFIG.COLORS.TextDim
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.BackgroundTransparency = 1
    lbl.Position = UDim2.new(0, xPos, 0, 0)
    lbl.Size = UDim2.new(0, width, 1, 0)
    lbl.Text = ""
    lbl.Parent = StatusBar
    return lbl
end

local StatusObjectCount  = createStatusLabel(10, 160)
local StatusSelected     = createStatusLabel(180, 320)
local StatusUpdateTime   = createStatusLabel(520, 140)
local StatusFPS          = createStatusLabel(680, 100)

-- ===== RESIZE HANDLE =====
local ResizeGrip = Instance.new("TextButton")
ResizeGrip.Text = ""
ResizeGrip.AutoButtonColor = false
ResizeGrip.BackgroundTransparency = 1
ResizeGrip.Size = UDim2.fromOffset(18, 18)
ResizeGrip.Position = UDim2.new(1, -18, 1, -18)
ResizeGrip.ZIndex = 10
ResizeGrip.Parent = MainFrame

local gripVisual = Instance.new("TextLabel")
gripVisual.Text = "//"
gripVisual.Font = Enum.Font.SourceSansBold
gripVisual.TextSize = 13
gripVisual.Rotation = -45
gripVisual.TextColor3 = CONFIG.COLORS.TextDim
gripVisual.BackgroundTransparency = 1
gripVisual.Size = UDim2.new(1, 0, 1, 0)
gripVisual.Parent = ResizeGrip

--==============================================================
-- ICON SYSTEM
--==============================================================

-- Since there is no reliable public API for Studio's native icon
-- sprites, icons are represented through a self-contained system of
-- colored badges with short abbreviations, categorized via
-- Instance:IsA(). This keeps the UI visually consistent and 100%
-- compatible across any environment (no emojis, no external assets).
local function getIconData(inst)
    if isRootService[inst] then
        return { Color = Color3.fromRGB(255, 158, 45), Glyph = "SV" }
    end

    if inst:IsA("Folder") then
        return { Color = Color3.fromRGB(196, 169, 119), Glyph = "FD" }
    elseif inst:IsA("Model") then
        return { Color = Color3.fromRGB(139, 163, 204), Glyph = "MD" }
    elseif inst:IsA("MeshPart") then
        return { Color = Color3.fromRGB(88, 175, 145), Glyph = "MP" }
    elseif inst:IsA("UnionOperation") or inst:IsA("NegateOperation") then
        return { Color = Color3.fromRGB(88, 175, 145), Glyph = "UN" }
    elseif inst:IsA("SpawnLocation") then
        return { Color = Color3.fromRGB(210, 90, 90), Glyph = "SP" }
    elseif inst:IsA("Seat") or inst:IsA("VehicleSeat") then
        return { Color = Color3.fromRGB(180, 140, 100), Glyph = "ST" }
    elseif inst:IsA("BasePart") then
        return { Color = Color3.fromRGB(88, 175, 145), Glyph = "PT" }
    elseif inst:IsA("LocalScript") then
        return { Color = Color3.fromRGB(120, 170, 255), Glyph = "LS" }
    elseif inst:IsA("ModuleScript") then
        return { Color = Color3.fromRGB(190, 150, 255), Glyph = "MS" }
    elseif inst:IsA("Script") then
        return { Color = Color3.fromRGB(120, 220, 140), Glyph = "SC" }
    elseif inst:IsA("RemoteEvent") then
        return { Color = Color3.fromRGB(255, 190, 90), Glyph = "RE" }
    elseif inst:IsA("RemoteFunction") then
        return { Color = Color3.fromRGB(255, 150, 90), Glyph = "RF" }
    elseif inst:IsA("BindableEvent") then
        return { Color = Color3.fromRGB(255, 210, 130), Glyph = "BE" }
    elseif inst:IsA("BindableFunction") then
        return { Color = Color3.fromRGB(255, 170, 130), Glyph = "BF" }
    elseif inst:IsA("Tool") then
        return { Color = Color3.fromRGB(200, 160, 90), Glyph = "TL" }
    elseif inst:IsA("Humanoid") then
        return { Color = Color3.fromRGB(230, 120, 150), Glyph = "HM" }
    elseif inst:IsA("Camera") then
        return { Color = Color3.fromRGB(150, 150, 150), Glyph = "CM" }
    elseif inst:IsA("Terrain") then
        return { Color = Color3.fromRGB(100, 150, 100), Glyph = "TR" }
    elseif inst:IsA("ScreenGui") or inst:IsA("BillboardGui") or inst:IsA("SurfaceGui") then
        return { Color = Color3.fromRGB(200, 120, 220), Glyph = "GU" }
    elseif inst:IsA("TextButton") or inst:IsA("ImageButton") then
        return { Color = Color3.fromRGB(200, 120, 220), Glyph = "BT" }
    elseif inst:IsA("TextLabel") or inst:IsA("TextBox") then
        return { Color = Color3.fromRGB(200, 120, 220), Glyph = "TX" }
    elseif inst:IsA("ImageLabel") or inst:IsA("Decal") or inst:IsA("Texture") then
        return { Color = Color3.fromRGB(200, 120, 220), Glyph = "IM" }
    elseif inst:IsA("UIGridStyleLayout") or inst:IsA("UIListLayout") or inst:IsA("UIPadding") or inst:IsA("UIConstraint") then
        return { Color = Color3.fromRGB(160, 160, 200), Glyph = "UI" }
    elseif inst:IsA("GuiObject") or inst:IsA("LayerCollector") then
        return { Color = Color3.fromRGB(200, 120, 220), Glyph = "GO" }
    elseif inst:IsA("ValueBase") then
        return { Color = Color3.fromRGB(160, 160, 160), Glyph = "VL" }
    elseif inst:IsA("Sound") then
        return { Color = Color3.fromRGB(255, 200, 90), Glyph = "SD" }
    elseif inst:IsA("Light") then
        return { Color = Color3.fromRGB(255, 240, 150), Glyph = "LT" }
    elseif inst:IsA("ParticleEmitter") then
        return { Color = Color3.fromRGB(255, 240, 150), Glyph = "PE" }
    elseif inst:IsA("Attachment") then
        return { Color = Color3.fromRGB(160, 160, 220), Glyph = "AT" }
    elseif inst:IsA("Constraint") or inst:IsA("WeldConstraint") or inst:IsA("Motor6D") or inst:IsA("Weld") then
        return { Color = Color3.fromRGB(160, 200, 220), Glyph = "CN" }
    elseif inst:IsA("Animation") or inst:IsA("AnimationController") or inst:IsA("AnimationTrack") then
        return { Color = Color3.fromRGB(210, 150, 255), Glyph = "AN" }
    elseif inst:IsA("Team") then
        return { Color = Color3.fromRGB(210, 90, 90), Glyph = "TM" }
    elseif inst:IsA("Player") then
        return { Color = Color3.fromRGB(120, 200, 255), Glyph = "PL" }
    else
        return { Color = Color3.fromRGB(120, 120, 120), Glyph = "?" }
    end
end

--==============================================================
-- TREE SYSTEM (DATA MODEL)
--==============================================================

local registerInstance
local unregisterInstance
local onInstanceRenamed

local function markDirty()
    isDirty = true
end

local function connectInstanceEvents(inst)
    local conns = {}

    conns[#conns + 1] = inst:GetPropertyChangedSignal("Name"):Connect(function()
        onInstanceRenamed(inst)
    end)

    conns[#conns + 1] = inst.ChildAdded:Connect(function(child)
        registerInstance(child, inst)
    end)

    conns[#conns + 1] = inst.ChildRemoved:Connect(function(child)
        unregisterInstance(child)
    end)

    instanceConnections[inst] = conns
end

registerInstance = function(inst, parentKey)
    if inst == nil or knownInstances[inst] then
        return
    end

    knownInstances[inst] = true
    totalObjectCount += 1
    instanceParent[inst] = parentKey

    nodeChildren[parentKey] = nodeChildren[parentKey] or {}
    table.insert(nodeChildren[parentKey], inst)
    nodeChildren[inst] = nodeChildren[inst] or {}

    connectInstanceEvents(inst)
    markDirty()

    local ok, children = pcall(function()
        return inst:GetChildren()
    end)
    if ok then
        for _, child in ipairs(children) do
            registerInstance(child, inst)
        end
    end
end

unregisterInstance = function(inst)
    if not knownInstances[inst] then
        return
    end

    -- Recursively remove children first
    local kids = nodeChildren[inst]
    if kids then
        for i = #kids, 1, -1 do
            unregisterInstance(kids[i])
        end
    end

    -- Disconnect events
    local conns = instanceConnections[inst]
    if conns then
        for _, c in ipairs(conns) do
            c:Disconnect()
        end
        instanceConnections[inst] = nil
    end

    -- Remove from the parent's children list
    local parentKey = instanceParent[inst]
    if parentKey and nodeChildren[parentKey] then
        local arr = nodeChildren[parentKey]
        for i, v in ipairs(arr) do
            if v == inst then
                table.remove(arr, i)
                break
            end
        end
    end

    nodeChildren[inst] = nil
    instanceParent[inst] = nil
    nodeExpanded[inst] = nil
    knownInstances[inst] = nil
    totalObjectCount -= 1

    if selectedInstance == inst then
        selectedInstance = nil
    end

    markDirty()
end

local function toggleExpand(inst)
    local kids = nodeChildren[inst]
    if not kids or #kids == 0 then
        return
    end
    nodeExpanded[inst] = not nodeExpanded[inst]
    markDirty()
end

-- Builds the flat, visible list of nodes, respecting expansion state
-- and the active filter, using an explicit stack (supports unlimited
-- depth without recursion)
local function computeFlatList()
    local result = {}
    local hasFilter = currentSearchLower ~= ""
    local matchSet, ancestorSet

    if hasFilter then
        matchSet, ancestorSet = {}, {}
        for inst in pairs(knownInstances) do
            local nameLower = string.lower(inst.Name)
            local classLower = string.lower(inst.ClassName)
            if string.find(nameLower, currentSearchLower, 1, true)
                or string.find(classLower, currentSearchLower, 1, true) then
                matchSet[inst] = true
                local p = instanceParent[inst]
                while p and p ~= ROOT do
                    ancestorSet[p] = true
                    p = instanceParent[p]
                end
            end
        end
    end

    local rootChildren = nodeChildren[ROOT] or {}
    local frameStack = { { children = rootChildren, index = 1, depth = 0 } }

    while #frameStack > 0 do
        local top = frameStack[#frameStack]
        if top.index > #top.children then
            frameStack[#frameStack] = nil
        else
            local child = top.children[top.index]
            top.index += 1

            local show = true
            if hasFilter then
                show = matchSet[child] or ancestorSet[child]
            end

            if show then
                table.insert(result, { inst = child, depth = top.depth })

                local expanded
                if hasFilter then
                    expanded = (ancestorSet[child] or matchSet[child]) and true or false
                else
                    expanded = nodeExpanded[child] == true
                end

                if expanded then
                    local kids = nodeChildren[child]
                    if kids and #kids > 0 then
                        frameStack[#frameStack + 1] = { children = kids, index = 1, depth = top.depth + 1 }
                    end
                end
            end
        end
    end

    return result
end

--==============================================================
-- VIRTUALIZED TREE RENDERING
--==============================================================

local function updateRowVisual(row, inst, depth, isSelected)
    local hasChildren = nodeChildren[inst] and #nodeChildren[inst] > 0
    local expanded = nodeExpanded[inst] == true
    local indent = depth * CONFIG.INDENT

    local expandBtn = row:FindFirstChild("ExpandButton")
    local icon = row:FindFirstChild("Icon")
    local glyph = icon:FindFirstChild("Glyph")
    local nameLabel = row:FindFirstChild("NameLabel")

    expandBtn.Position = UDim2.new(0, indent, 0.5, -8)
    expandBtn.Text = hasChildren and (expanded and "v" or ">") or ""

    icon.Position = UDim2.new(0, indent + 18, 0.5, -8)
    local iconData = getIconData(inst)
    icon.BackgroundColor3 = iconData.Color
    glyph.Text = iconData.Glyph

    nameLabel.Position = UDim2.new(0, indent + 44, 0, 0)
    nameLabel.Size = UDim2.new(1, -(indent + 48), 1, 0)
    nameLabel.Text = string.format(
        '<b>%s</b>  <font color="#909090" size="12">%s</font>',
        inst.Name,
        inst.ClassName
    )

    if isSelected then
        row.BackgroundTransparency = 0
        row.BackgroundColor3 = CONFIG.COLORS.Selected
    else
        row.BackgroundTransparency = 1
    end
end

local function createRow()
    local row = Instance.new("TextButton")
    row.Name = "Row"
    row.Size = UDim2.new(1, 0, 0, CONFIG.ROW_HEIGHT)
    row.BackgroundColor3 = CONFIG.COLORS.Hover
    row.BackgroundTransparency = 1
    row.BorderSizePixel = 0
    row.AutoButtonColor = false
    row.Text = ""
    row.Visible = false
    row.ZIndex = 2
    row.Parent = TreeContent

    local rowCorner = Instance.new("UICorner")
    rowCorner.CornerRadius = UDim.new(0, 4)
    rowCorner.Parent = row

    local expandBtn = Instance.new("TextButton")
    expandBtn.Name = "ExpandButton"
    expandBtn.Size = UDim2.fromOffset(16, 16)
    expandBtn.BackgroundTransparency = 1
    expandBtn.Text = ""
    expandBtn.Font = Enum.Font.SourceSansBold
    expandBtn.TextSize = 13
    expandBtn.TextColor3 = CONFIG.COLORS.TextDim
    expandBtn.AutoButtonColor = false
    expandBtn.ZIndex = 3
    expandBtn.Parent = row

    local icon = Instance.new("Frame")
    icon.Name = "Icon"
    icon.Size = UDim2.fromOffset(20, 16)
    icon.BorderSizePixel = 0
    icon.ZIndex = 3
    icon.Parent = row
    local iconCorner = Instance.new("UICorner")
    iconCorner.CornerRadius = UDim.new(0, 4)
    iconCorner.Parent = icon

    local glyph = Instance.new("TextLabel")
    glyph.Name = "Glyph"
    glyph.Size = UDim2.new(1, 0, 1, 0)
    glyph.BackgroundTransparency = 1
    glyph.Font = Enum.Font.SourceSansBold
    glyph.TextSize = 9
    glyph.TextColor3 = Color3.new(1, 1, 1)
    glyph.ZIndex = 4
    glyph.Parent = icon

    local nameLabel = Instance.new("TextLabel")
    nameLabel.Name = "NameLabel"
    nameLabel.BackgroundTransparency = 1
    nameLabel.Font = Enum.Font.SourceSans
    nameLabel.TextSize = 14
    nameLabel.TextXAlignment = Enum.TextXAlignment.Left
    nameLabel.TextColor3 = CONFIG.COLORS.Text
    nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
    nameLabel.RichText = true
    nameLabel.ZIndex = 3
    nameLabel.Parent = row

    row.MouseEnter:Connect(function()
        local data = rowData[row]
        if data and data.inst ~= selectedInstance then
            TweenService:Create(row, TweenInfo.new(0.1), { BackgroundTransparency = 0, BackgroundColor3 = CONFIG.COLORS.Hover }):Play()
        end
    end)
    row.MouseLeave:Connect(function()
        local data = rowData[row]
        if data and data.inst ~= selectedInstance then
            TweenService:Create(row, TweenInfo.new(0.1), { BackgroundTransparency = 1 }):Play()
        end
    end)

    row.MouseButton1Click:Connect(function()
        local data = rowData[row]
        if data and data.inst then
            selectInstance(data.inst)
        end
    end)

    expandBtn.MouseButton1Click:Connect(function()
        local data = rowData[row]
        if data and data.inst then
            local wasExpanded = nodeExpanded[data.inst] == true
            toggleExpand(data.inst)
            TweenService:Create(expandBtn, TweenInfo.new(CONFIG.ANIM_TIME), {
                Rotation = wasExpanded and 0 or 90,
            }):Play()
        end
    end)

    return row
end

local function ensurePoolSize()
    local viewportHeight = TreeScroll.AbsoluteSize.Y
    local needed = math.ceil(viewportHeight / CONFIG.ROW_HEIGHT) + CONFIG.POOL_BUFFER
    for i = #rowPool + 1, needed do
        rowPool[i] = createRow()
    end
end

local function renderVisible()
    ensurePoolSize()

    local scrollY = TreeScroll.CanvasPosition.Y
    local firstIndex = math.max(1, math.floor(scrollY / CONFIG.ROW_HEIGHT) + 1 - 3)

    for k = 1, #rowPool do
        local idx = firstIndex + k - 1
        local row = rowPool[k]
        local data = flatList[idx]

        if data then
            row.Visible = true
            row.Position = UDim2.new(0, 0, 0, (idx - 1) * CONFIG.ROW_HEIGHT)
            rowData[row] = { inst = data.inst, depth = data.depth }
            updateRowVisual(row, data.inst, data.depth, data.inst == selectedInstance)
        else
            row.Visible = false
            rowData[row] = nil
        end
    end
end

local function rebuildFlatList()
    flatList = computeFlatList()
    TreeScroll.CanvasSize = UDim2.new(0, 0, 0, #flatList * CONFIG.ROW_HEIGHT)
    renderVisible()
end

--==============================================================
-- PROPERTIES PANEL
--==============================================================

local propLabels = {}

local function createPropRow(order, labelText)
    local row = Instance.new("Frame")
    row.Size = UDim2.new(1, 0, 0, 38)
    row.BackgroundTransparency = 1
    row.LayoutOrder = order
    row.Parent = PropertiesContent

    local title = Instance.new("TextLabel")
    title.Text = labelText
    title.Font = Enum.Font.SourceSansBold
    title.TextSize = 12
    title.TextColor3 = CONFIG.COLORS.TextDim
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.BackgroundTransparency = 1
    title.Size = UDim2.new(1, 0, 0, 16)
    title.Parent = row

    local value = Instance.new("TextLabel")
    value.Name = "Value"
    value.Font = Enum.Font.SourceSans
    value.TextSize = 13
    value.TextColor3 = CONFIG.COLORS.Text
    value.TextXAlignment = Enum.TextXAlignment.Left
    value.TextWrapped = true
    value.TextTruncate = Enum.TextTruncate.AtEnd
    value.BackgroundTransparency = 1
    value.Position = UDim2.new(0, 0, 0, 17)
    value.Size = UDim2.new(1, 0, 0, 20)
    value.Parent = row

    propLabels[labelText] = value
end

createPropRow(1, "Name")
createPropRow(2, "ClassName")
createPropRow(3, "Parent")
createPropRow(4, "Full Path")
createPropRow(5, "Children")
createPropRow(6, "Archivable")
createPropRow(7, "Tags")
createPropRow(8, "Reference")

local function getFullPath(inst)
    local parts = {}
    local current = inst
    while current and current ~= game do
        table.insert(parts, 1, current.Name)
        local ok, parent = pcall(function() return current.Parent end)
        current = ok and parent or nil
    end
    return "game." .. table.concat(parts, ".")
end

local function clearPropConnections()
    for _, c in ipairs(propConnections) do
        c:Disconnect()
    end
    propConnections = {}
end

local function updatePropertiesPanel(inst)
    clearPropConnections()

    if not inst then
        for _, lbl in pairs(propLabels) do
            lbl.Text = "-"
        end
        return
    end

    local function refresh()
        local okName, name = pcall(function() return inst.Name end)
        propLabels["Name"].Text = okName and name or "-"

        propLabels["ClassName"].Text = inst.ClassName

        local okParent, parent = pcall(function() return inst.Parent end)
        propLabels["Parent"].Text = (okParent and parent) and parent.Name or "nil"

        propLabels["Full Path"].Text = getFullPath(inst)

        local okChildren, children = pcall(function() return inst:GetChildren() end)
        propLabels["Children"].Text = okChildren and tostring(#children) or "N/A"

        local okArch, arch = pcall(function() return inst.Archivable end)
        propLabels["Archivable"].Text = okArch and tostring(arch) or "N/A"

        local okTags, tags = pcall(function() return CollectionService:GetTags(inst) end)
        propLabels["Tags"].Text = (okTags and #tags > 0) and table.concat(tags, ", ") or "None"

        propLabels["Reference"].Text = tostring(inst)
    end

    refresh()

    propConnections[#propConnections + 1] = inst:GetPropertyChangedSignal("Name"):Connect(refresh)
    propConnections[#propConnections + 1] = inst.AncestryChanged:Connect(refresh)
end

--==============================================================
-- STATUS BAR (UPDATES)
--==============================================================

local function updateStatusBar()
    StatusObjectCount.Text = "Objects: " .. totalObjectCount
    StatusSelected.Text = "Selected: " .. (selectedInstance and selectedInstance.Name or "None")
    StatusUpdateTime.Text = "Updated: " .. os.date("%H:%M:%S", lastUpdateTimestamp)
end

local function updateStatusFPS()
    StatusFPS.Text = "FPS: " .. fps
end

--==============================================================
-- SELECTION
--==============================================================

function selectInstance(inst)
    selectedInstance = inst

    -- Update selection visuals only on currently rendered rows
    for _, row in ipairs(rowPool) do
        local data = rowData[row]
        if data then
            if data.inst == inst then
                row.BackgroundTransparency = 0
                row.BackgroundColor3 = CONFIG.COLORS.Selected
            elseif row.BackgroundColor3 == CONFIG.COLORS.Selected then
                row.BackgroundTransparency = 1
            end
        end
    end

    updatePropertiesPanel(inst)
    updateStatusBar()
end

--==============================================================
-- SEARCH
--==============================================================

uiConnections[#uiConnections + 1] = SearchBox:GetPropertyChangedSignal("Text"):Connect(function()
    currentSearchLower = string.lower(SearchBox.Text)
    markDirty()
end)

--==============================================================
-- MODEL INITIALIZATION / REBUILD
--==============================================================

local function clearModel()
    local rootChildren = nodeChildren[ROOT]
    if rootChildren then
        for i = #rootChildren, 1, -1 do
            unregisterInstance(rootChildren[i])
        end
    end
    for _, c in ipairs(globalConnections) do
        c:Disconnect()
    end
    globalConnections = {}
    isRootService = {}
    totalObjectCount = 0
    selectedInstance = nil
end

local function initializeModel()
    clearModel()

    for _, serviceName in ipairs(CONFIG.ROOT_SERVICES) do
        local ok, service = pcall(function()
            return game:GetService(serviceName)
        end)
        if ok and service then
            isRootService[service] = true
            registerInstance(service, ROOT)
            nodeExpanded[service] = false

            -- Redundant watch over the entire subtree of the service,
            -- robustly covering deep additions/removals
            globalConnections[#globalConnections + 1] = service.DescendantAdded:Connect(function(descendant)
                if not knownInstances[descendant] then
                    local parent = descendant.Parent
                    if parent and knownInstances[parent] then
                        registerInstance(descendant, parent)
                    end
                end
            end)

            globalConnections[#globalConnections + 1] = service.DescendantRemoving:Connect(function(descendant)
                if knownInstances[descendant] then
                    unregisterInstance(descendant)
                end
            end)
        end
    end

    markDirty()
    lastUpdateTimestamp = os.time()
    updateStatusBar()
end

onInstanceRenamed = function(inst)
    if currentSearchLower ~= "" then
        markDirty()
        return
    end

    for _, row in ipairs(rowPool) do
        local data = rowData[row]
        if data and data.inst == inst and row.Visible then
            updateRowVisual(row, inst, data.depth, inst == selectedInstance)
        end
    end

    if selectedInstance == inst then
        updatePropertiesPanel(inst)
        updateStatusBar()
    end
end

--==============================================================
-- UI EVENTS (drag, resize, minimize, close)
--==============================================================

local function closeExplorer()
    windowOpen = false
    for _, c in ipairs(uiConnections) do
        c:Disconnect()
    end
    for _, c in ipairs(globalConnections) do
        c:Disconnect()
    end
    for _, conns in pairs(instanceConnections) do
        for _, c in ipairs(conns) do
            c:Disconnect()
        end
    end
    ScreenGui:Destroy()
end

CloseButton.MouseButton1Click:Connect(closeExplorer)

local MINI_SIZE = UDim2.fromOffset(44, 44)
local FULL_SIZE = UDim2.fromOffset(CONFIG.WINDOW_SIZE.X, CONFIG.WINDOW_SIZE.Y)

MinimizeButton.MouseButton1Click:Connect(function()
    isMinimized = not isMinimized
    local targetSize = isMinimized and MINI_SIZE or FULL_SIZE

    -- Hide all content, leaving only a small floating square
    ContentFrame.Visible = not isMinimized
    StatusBar.Visible = not isMinimized
    ResizeGrip.Visible = not isMinimized
    TitleLabel.Visible = not isMinimized
    CloseButton.Visible = not isMinimized
    titleIcon.Visible = not isMinimized

    if isMinimized then
        TitleBar.Size = UDim2.new(1, 0, 1, 0)
        MinimizeButton.Position = UDim2.new(0.5, -14, 0.5, -12)
        MinimizeButton.Text = "+"
    else
        TitleBar.Size = UDim2.new(1, 0, 0, 32)
        MinimizeButton.Position = UDim2.new(1, -66, 0, 4)
        MinimizeButton.Text = "-"
    end

    TweenService:Create(MainFrame, TweenInfo.new(CONFIG.ANIM_TIME, Enum.EasingStyle.Quad), { Size = targetSize }):Play()
end)

-- Drag the window by the title bar
do
    local dragging = false
    local dragStart, startPos

    uiConnections[#uiConnections + 1] = TitleBar.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = input.Position
            startPos = MainFrame.Position

            local changedConn
            changedConn = input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    dragging = false
                    changedConn:Disconnect()
                end
            end)
        end
    end)

    uiConnections[#uiConnections + 1] = UserInputService.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - dragStart
            MainFrame.Position = UDim2.new(
                startPos.X.Scale, startPos.X.Offset + delta.X,
                startPos.Y.Scale, startPos.Y.Offset + delta.Y
            )
        end
    end)
end

-- Resize the window using the bottom-right handle
do
    local resizing = false
    local resizeStart, startSize

    uiConnections[#uiConnections + 1] = ResizeGrip.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            resizing = true
            resizeStart = input.Position
            startSize = MainFrame.Size

            local changedConn
            changedConn = input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    resizing = false
                    changedConn:Disconnect()
                end
            end)
        end
    end)

    uiConnections[#uiConnections + 1] = UserInputService.InputChanged:Connect(function(input)
        if resizing and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - resizeStart
            local newWidth = math.max(CONFIG.MIN_SIZE.X, startSize.X.Offset + delta.X)
            local newHeight = math.max(CONFIG.MIN_SIZE.Y, startSize.Y.Offset + delta.Y)
            MainFrame.Size = UDim2.fromOffset(newWidth, newHeight)
        end
    end)
end

-- Re-render on scroll or when the tree viewport is resized
uiConnections[#uiConnections + 1] = TreeScroll:GetPropertyChangedSignal("CanvasPosition"):Connect(renderVisible)
uiConnections[#uiConnections + 1] = TreeScroll:GetPropertyChangedSignal("AbsoluteSize"):Connect(renderVisible)

-- Keyboard shortcuts: Ctrl+F, F5, Esc
uiConnections[#uiConnections + 1] = UserInputService.InputBegan:Connect(function(input, processed)
    if not windowOpen then
        return
    end

    if input.KeyCode == Enum.KeyCode.F5 then
        initializeModel()
        return
    end

    if input.KeyCode == Enum.KeyCode.Escape then
        closeExplorer()
        return
    end

    if processed then
        return
    end

    local ctrlHeld = UserInputService:IsKeyDown(Enum.KeyCode.LeftControl)
        or UserInputService:IsKeyDown(Enum.KeyCode.RightControl)

    if ctrlHeld and input.KeyCode == Enum.KeyCode.F then
        SearchBox:CaptureFocus()
    end
end)

--==============================================================
-- MAIN UPDATE LOOP (Heartbeat)
--==============================================================

local heartbeatConn = RunService.Heartbeat:Connect(function(dt)
    -- Approximate interface FPS calculation
    frameCount += 1
    frameAccum += dt
    if frameAccum >= 0.5 then
        fps = math.floor((frameCount / frameAccum) + 0.5)
        frameCount = 0
        frameAccum = 0
        updateStatusFPS()
    end

    -- Rebuilds only the flat list (not the entire UI) when needed
    if isDirty then
        isDirty = false
        rebuildFlatList()
        lastUpdateTimestamp = os.time()
        updateStatusBar()
    end
end)
uiConnections[#uiConnections + 1] = heartbeatConn

--==============================================================
-- INITIALIZATION
--==============================================================

initializeModel()
updatePropertiesPanel(nil)
renderVisible()

print("[ExFiles] Successfully initialized. " .. totalObjectCount .. " objects loaded.")
