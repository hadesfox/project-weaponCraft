-- ============================================================================
-- 锻造师 - 主入口
-- 玩家绘制武器 → 锻造体验 → 试炼场使用
-- BGM / 开场动画已拆分至 BGM.lua / Intro.lua 模块
-- ============================================================================

local UI = require("urhox-libs/UI")
local Config = require("Config")
local NVG = require("NVG")
local BGM = require("BGM")
local Intro = require("Intro")
local DrawState = require("States.DrawState")
local MaterialState = require("States.MaterialState")
local ForgeState = require("States.ForgeState")
local ResultState = require("States.ResultState")
local TrialState = require("States.TrialState")
local MenuState = require("States.MenuState")
local PhaseOverlay = require("PhaseOverlay")
local KeyBindings = require("KeyBindings")
local PauseMenu = require("PauseMenu")
local PhaseIntro = require("PhaseIntro")

-- ============================================================================
-- 全局状态
-- ============================================================================
---@type string
local currentState_ = Config.States.MENU
local uiRoot_ = nil

-- 游戏数据（跨状态共享）
local gameData_ = {}

--- 重置游戏数据到初始状态
local function ResetGameData()
    gameData_.strokes = {}
    gameData_.weaponType = nil
    gameData_.weaponData = nil
    gameData_.forgeScore = 0
    gameData_.quality = nil
    gameData_.isComposite = false
end

ResetGameData()

-- ============================================================================
-- 阶段倒数索引（PhaseOverlay 的阶段编号，数值递减表示流程推进）
-- ============================================================================
local PHASE = {
    FINAL_BREAK = 0,  -- 进入试炼场前的最终破碎
    GRIND = 1,        -- 砥砺
    QUENCH = 2,       -- 淬火
    HAMMER = 3,      -- 锤击
    MATERIAL = 4,    -- 选材
    DRAW = 5,        -- 绘制
}

--- 判断游戏逻辑是否应被阻塞（黑屏过渡/环节说明/暂停菜单期间）
local function IsGameplayBlocked()
    return PhaseOverlay.IsTransitioning()
        or PhaseIntro.IsActive()
        or PauseMenu.IsVisible()
end

--- 进入主菜单（DoSwitchState 与暂停菜单"返回主界面"共用同一入口）
local function EnterMenuState()
    BGM.StopAll()
    MenuState.Enter(function()
        -- 点击开始游戏 → 先播放开场动画 → 再进入绘制
        Intro.Start(function()
            SwitchState(Config.States.DRAW)
        end)
    end)
    uiRoot_ = MenuState.BuildUI()
    UI.SetRoot(uiRoot_)
end

-- ============================================================================
-- 生命周期
-- ============================================================================

function Start()
    graphics.windowTitle = Config.Title

    -- 1. 初始化 UI（内部会创建 NanoVG 用于 UI 渲染）
    InitUI()

    -- 2. 初始化共享 NanoVG 上下文（游戏自定义绘制用，只创建一次）
    NVG.Init()

    -- 3. 初始化按键绑定系统
    KeyBindings.Init()

    -- 4. 初始化阶段倒数系统与 BGM
    PhaseOverlay.Init()
    BGM.Init()

    -- 5. 订阅全局事件（一次订阅，永不重复）
    SubscribeToEvents()

    -- 6. 进入主菜单
    SwitchState(Config.States.MENU)

    print("=== 锻造师 启动 ===")
end

function Stop()
    BGM.Shutdown()
    PhaseOverlay.Shutdown()
    NVG.Shutdown()
    UI.Shutdown()
end

-- ============================================================================
-- UI 初始化
-- ============================================================================

function InitUI()
    UI.Init({
        fonts = {
            { family = "sans", weights = {
                normal = "Fonts/MiSans-Regular.ttf",
            } }
        },
        scale = UI.Scale.DEFAULT,
        theme = {
            colors = {
                -- 暗黑锻造风格按钮色
                primary = { 140, 100, 50, 255 },         -- 锻铁暗金
                primaryHover = { 170, 125, 60, 255 },    -- 悬停暖金
                primaryPressed = { 110, 80, 40, 255 },   -- 按下深铜

                secondary = { 70, 70, 75, 255 },         -- 铁灰
                secondaryHover = { 90, 90, 95, 255 },
                secondaryPressed = { 55, 55, 60, 255 },

                background = { 20, 22, 28, 255 },        -- 压抑黑蓝
                surface = { 40, 40, 45, 230 },           -- 深锻台面
                surfaceHover = { 55, 55, 60, 230 },

                text = { 200, 205, 210, 255 },           -- 哑光银
                textSecondary = { 120, 130, 140, 255 },  -- 钢灰
                textDisabled = { 60, 60, 65, 255 },

                border = { 70, 60, 45, 255 },            -- 暗褐边框
                borderFocus = { 150, 200, 255, 255 },    -- 冰霜蓝聚焦

                success = { 80, 160, 80, 255 },
                successHover = { 100, 180, 100, 255 },
                warning = { 160, 140, 90, 255 },         -- 旧金
                warningHover = { 180, 160, 110, 255 },
                error = { 200, 80, 40, 255 },            -- 炭火红
                errorHover = { 220, 100, 60, 255 },
                info = { 150, 200, 255, 255 },           -- 冰霜蓝

                disabled = { 45, 45, 50, 255 },
                disabledText = { 80, 80, 85, 255 },

                overlay = { 0, 0, 0, 180 },
                transparent = { 0, 0, 0, 0 },
                hover = { 255, 255, 255, 15 },
            },
        },
    })
end

-- ============================================================================
-- 状态切换（带阶段过渡）
-- ============================================================================

--- 直接切换（无黑屏过渡，内部使用）
local function DoSwitchState(newState)
    print("[State] " .. currentState_ .. " -> " .. newState)

    -- 离开旧状态
    LeaveState(currentState_)
    currentState_ = newState

    -- 进入新状态
    if newState == Config.States.MENU then
        EnterMenuState()
    elseif newState == Config.States.DRAW then
        PhaseIntro.Show(newState, function()
            BGM.PlayPrep()  -- 开始播放战前准备音乐（贯穿五个锻造环节）
            DrawState.Enter(gameData_, function()
                SwitchState(Config.States.MATERIAL)
            end)
            BuildDrawUI()
        end)
    elseif newState == Config.States.MATERIAL then
        PhaseIntro.Show(newState, function()
            MaterialState.Enter(gameData_, function()
                SwitchState(Config.States.FORGE)
            end)
            BuildMaterialUI()
        end)
    elseif newState == Config.States.FORGE then
        PhaseIntro.Show(newState, function()
            ForgeState.Enter(gameData_, function()
                SwitchState(Config.States.RESULT)
            end, function(forgePhase, resumeFn)
                -- ForgeState 内部阶段切换回调：显示子阶段说明黑屏
                -- forgePhase: "quench"/"grind", resumeFn: 黑屏结束后调用恢复游戏
                if forgePhase == "quench" then
                    PhaseOverlay.TransitionTo(PHASE.QUENCH, nil, false)
                    PhaseIntro.Show("forge_quench", function()
                        BuildForgeUI()
                        if resumeFn then resumeFn() end
                    end)
                elseif forgePhase == "grind" then
                    PhaseOverlay.TransitionTo(PHASE.GRIND, nil, false)
                    PhaseIntro.Show("forge_grind", function()
                        BuildForgeUI()
                        if resumeFn then resumeFn() end
                    end)
                end
            end)
            BuildForgeUI()
        end)
    elseif newState == Config.States.RESULT then
        PhaseIntro.Show(newState, function()
            ResultState.Enter(gameData_, function()
                -- 从 Result 进入 Trial 时触发最终破碎
                PhaseOverlay.TransitionTo(PHASE.FINAL_BREAK, function()
                    DoSwitchState(Config.States.TRIAL)
                end)
            end)
            BuildResultUI()
        end)
    elseif newState == Config.States.TRIAL then
        PhaseIntro.Show(newState, function()
            BGM.StopPrep()    -- 停止准备音乐
            BGM.PlayBattle()  -- 播放试炼场战斗音乐
            TrialState.Enter(gameData_, function()
                BGM.StopBattle()  -- 返回菜单时停止战斗音乐
                ResetGameData()
                SwitchState(Config.States.MENU)
            end)
            BuildTrialUI()
        end)
    end
end

--- 状态映射到阶段倒数
local STATE_TO_PHASE = {
    [Config.States.DRAW] = PHASE.DRAW,
    [Config.States.MATERIAL] = PHASE.MATERIAL,
    [Config.States.FORGE] = PHASE.HAMMER,  -- 锤击
}

--- 公共切换（带黑屏过渡）
function SwitchState(newState)
    local targetPhase = STATE_TO_PHASE[newState]

    -- 需要阶段过渡的状态
    if targetPhase then
        -- 首次进入绘制时，启动 PhaseOverlay
        if newState == Config.States.DRAW then
            PhaseOverlay.Start()
        end

        PhaseOverlay.TransitionTo(targetPhase, function()
            DoSwitchState(newState)
        end)
    else
        -- 不需要阶段过渡的直接切换（菜单、结果、试炼）
        DoSwitchState(newState)
    end
end

--- 离开状态时的清理（完整释放上一环节所有资源）
function LeaveState(state)
    if state == Config.States.MENU then
        MenuState.Leave()
    elseif state == Config.States.DRAW then
        DrawState.Leave()
    elseif state == Config.States.MATERIAL then
        MaterialState.Leave()
    elseif state == Config.States.FORGE then
        ForgeState.Leave()
    elseif state == Config.States.RESULT then
        ResultState.Leave()
    elseif state == Config.States.TRIAL then
        TrialState.Leave()
    end
    -- 分步 GC（增量回收上一环节释放的内存，避免全量回收造成的帧尖峰）
    collectgarbage("step")
end

-- ============================================================================
-- 各状态 UI 构建
-- ============================================================================

function BuildDrawUI()
    uiRoot_ = DrawState.BuildUI()
    UI.SetRoot(uiRoot_)
end

function BuildMaterialUI()
    uiRoot_ = MaterialState.BuildUI()
    UI.SetRoot(uiRoot_)
end

function BuildForgeUI()
    uiRoot_ = ForgeState.BuildUI()
    UI.SetRoot(uiRoot_)
end

function BuildResultUI()
    uiRoot_ = ResultState.BuildUI()
    UI.SetRoot(uiRoot_)
end

function BuildTrialUI()
    uiRoot_ = TrialState.BuildUI()
    UI.SetRoot(uiRoot_)
end

-- ============================================================================
-- 全局事件（只订阅一次，通过状态分发）
-- ============================================================================

--- 状态 → 模块的映射表（统一分发，无需逐事件硬编码）
local STATE_MODULES = {
    [Config.States.MENU]     = MenuState,
    [Config.States.DRAW]     = DrawState,
    [Config.States.MATERIAL] = MaterialState,
    [Config.States.FORGE]    = ForgeState,
    [Config.States.RESULT]   = ResultState,
    [Config.States.TRIAL]    = TrialState,
}

--- 获取当前活跃状态模块
local function GetActiveModule()
    return STATE_MODULES[currentState_]
end

function SubscribeToEvents()
    SubscribeToEvent("Update", "HandleUpdate")
    SubscribeToEvent("KeyDown", "HandleKeyDown")
    SubscribeToEvent("KeyUp", "HandleKeyUp")
    SubscribeToEvent("MouseButtonDown", "HandleMouseDown")
    SubscribeToEvent("MouseButtonUp", "HandleMouseUp")
    SubscribeToEvent("MouseMove", "HandleMouseMove")
    SubscribeToEvent("TouchBegin", "HandleTouchBegin")
    SubscribeToEvent("TouchMove", "HandleTouchMove")
    SubscribeToEvent("TouchEnd", "HandleTouchEnd")

    -- NanoVG 渲染事件（唯一一次订阅，内部根据状态分发）
    SubscribeToEvent(NVG.Get(), "NanoVGRender", "HandleNanoVGRender")
end

---@param eventType string
---@param eventData UpdateEventData
function HandleUpdate(eventType, eventData)
    local dt = eventData["TimeStep"]:GetFloat()

    -- 开场动画优先更新（激活时阻塞其他一切）
    if Intro.IsActive() then
        Intro.Update(dt)
        return
    end

    -- 更新 BGM 音量（平滑过渡）
    BGM.Update(dt)

    -- 更新 PhaseOverlay（始终更新，包括碎片和过渡动画）
    PhaseOverlay.Update(dt)

    -- 过渡/说明/暂停中不更新游戏状态（防止输入干扰）
    if IsGameplayBlocked() then return end

    local mod = GetActiveModule()
    if mod then mod.Update(dt) end
end

---@param eventType string
---@param eventData KeyDownEventData
function HandleKeyDown(eventType, eventData)
    local key = eventData["Key"]:GetInt()
    -- 开场动画激活时由 Intro 处理所有按键
    if Intro.IsActive() then
        Intro.OnKeyDown(key)
        return
    end
    -- 注意：暂停菜单可见时 ESC 仍需响应（用于关闭菜单），故此处不使用 IsGameplayBlocked
    if PhaseOverlay.IsTransitioning() then return end
    if PhaseIntro.IsActive() then return end

    -- ESC 暂停菜单拦截（非主菜单状态）
    if key == KEY_ESCAPE and currentState_ ~= Config.States.MENU then
        if PauseMenu.IsVisible() then
            -- 已在暂停菜单 → 关闭并恢复游戏 UI
            PauseMenu.Hide()
            UI.SetRoot(uiRoot_)
        else
            -- 打开暂停菜单
            local pauseOpts = {
                onResume = function()
                    -- 恢复游戏 UI
                    UI.SetRoot(uiRoot_)
                end,
                onReturnMenu = function()
                    -- 离开当前状态，重置并走统一状态切换回主菜单
                    PhaseOverlay.Stop()
                    ResetGameData()
                    SwitchState(Config.States.MENU)
                end,
            }
            -- 试炼场额外传入武器信息
            if currentState_ == Config.States.TRIAL then
                pauseOpts.weaponData = gameData_.weaponData
                pauseOpts.material = gameData_.material
                pauseOpts.quality = gameData_.quality
            end
            PauseMenu.Show(pauseOpts)
        end
        return
    end

    -- 暂停中不分发按键给游戏状态
    if PauseMenu.IsVisible() then return end

    local mod = GetActiveModule()
    if mod then mod.OnKeyDown(key) end
end

function HandleKeyUp(eventType, eventData)
    if Intro.IsActive() then return end
    if IsGameplayBlocked() then return end
    local key = eventData["Key"]:GetInt()
    local mod = GetActiveModule()
    if mod and mod.OnKeyUp then mod.OnKeyUp(key) end
end

function HandleMouseDown(eventType, eventData)
    if Intro.IsActive() then
        -- 检测跳过按钮点击
        local dpr = graphics:GetDPR()
        local mx = input:GetMousePosition().x / dpr
        local my = input:GetMousePosition().y / dpr
        if Intro.HitSkipButton(mx, my) then
            Intro.Skip()
        end
        return
    end
    if IsGameplayBlocked() then return end
    local button = eventData["Button"]:GetInt()
    local mod = GetActiveModule()
    if mod then mod.OnMouseDown(button) end
end

function HandleMouseUp(eventType, eventData)
    if Intro.IsActive() then return end
    if IsGameplayBlocked() then return end
    local button = eventData["Button"]:GetInt()
    local mod = GetActiveModule()
    if mod then mod.OnMouseUp(button) end
end

function HandleMouseMove(eventType, eventData)
    if Intro.IsActive() then return end
    if IsGameplayBlocked() then return end
    local mod = GetActiveModule()
    if mod then mod.OnMouseMove() end
end

function HandleTouchBegin(eventType, eventData)
    if Intro.IsActive() then
        -- 触摸也可跳过视频
        Intro.Skip()
        return
    end
    if IsGameplayBlocked() then return end
    local x = eventData["X"]:GetInt()
    local y = eventData["Y"]:GetInt()
    local touchID = eventData["TouchID"]:GetInt()
    local mod = GetActiveModule()
    if mod and mod.OnTouchBegin then mod.OnTouchBegin(x, y, touchID) end
end

function HandleTouchMove(eventType, eventData)
    if Intro.IsActive() then return end
    if IsGameplayBlocked() then return end
    local x = eventData["X"]:GetInt()
    local y = eventData["Y"]:GetInt()
    local touchID = eventData["TouchID"]:GetInt()
    local mod = GetActiveModule()
    if mod and mod.OnTouchMove then mod.OnTouchMove(x, y, touchID) end
end

function HandleTouchEnd(eventType, eventData)
    if Intro.IsActive() then return end
    if IsGameplayBlocked() then return end
    local x = eventData["X"]:GetInt()
    local y = eventData["Y"]:GetInt()
    local touchID = eventData["TouchID"]:GetInt()
    local mod = GetActiveModule()
    if mod and mod.OnTouchEnd then mod.OnTouchEnd(x, y, touchID) end
end

--- NanoVG 渲染分发（唯一渲染入口）
function HandleNanoVGRender(eventType, eventData)
    local vg = NVG.Get()
    if not vg then return end

    -- 开场动画激活时，只渲染视频画面
    if Intro.IsActive() then
        local w = graphics:GetWidth()
        local h = graphics:GetHeight()
        local dpr = graphics:GetDPR()
        nvgBeginFrame(vg, w, h, 1.0)
        nvgScale(vg, dpr, dpr)
        Intro.Render(vg)
        nvgResetTransform(vg)
        nvgEndFrame(vg)
        return
    end

    -- 环节说明界面显示中不渲染游戏状态
    if not PhaseIntro.IsActive() then
        local mod = GetActiveModule()
        if mod then mod.Render(vg) end
    end

    -- PhaseOverlay 在所有状态之上渲染（倒数+碎片+黑屏过渡）
    local w = graphics:GetWidth()
    local h = graphics:GetHeight()
    local dpr = graphics:GetDPR()

    nvgBeginFrame(vg, w, h, 1.0)
    nvgScale(vg, dpr, dpr)
    PhaseOverlay.Render(vg)
    nvgResetTransform(vg)
    nvgEndFrame(vg)

    -- 竖屏检测：宽 < 高时全屏覆盖提示旋转
    local lw = w / dpr
    local lh = h / dpr
    if lw < lh then
        nvgBeginFrame(vg, w, h, 1.0)
        nvgScale(vg, dpr, dpr)
        -- 全屏黑色遮罩
        nvgBeginPath(vg)
        nvgRect(vg, 0, 0, lw, lh)
        nvgFillColor(vg, nvgRGBA(15, 15, 20, 245))
        nvgFill(vg)
        -- 旋转图标（手机 + 旋转箭头简化表达）
        local cx, cy = lw / 2, lh / 2 - 30
        -- 手机矩形（竖向）
        nvgSave(vg)
        nvgTranslate(vg, cx, cy)
        nvgRotate(vg, math.rad(45))  -- 倾斜表示正在旋转
        nvgBeginPath(vg)
        nvgRoundedRect(vg, -18, -30, 36, 60, 5)
        nvgStrokeColor(vg, nvgRGBA(200, 200, 210, 200))
        nvgStrokeWidth(vg, 2.5)
        nvgStroke(vg)
        -- 屏幕内部
        nvgBeginPath(vg)
        nvgRoundedRect(vg, -14, -24, 28, 48, 2)
        nvgFillColor(vg, nvgRGBA(60, 60, 80, 150))
        nvgFill(vg)
        nvgRestore(vg)
        -- 旋转箭头（弧形）
        nvgBeginPath(vg)
        nvgArc(vg, cx, cy, 45, math.rad(-60), math.rad(60), 2) -- NVG_CW=2
        nvgStrokeColor(vg, nvgRGBA(150, 200, 255, 200))
        nvgStrokeWidth(vg, 2.5)
        nvgStroke(vg)
        -- 箭头尖端
        local arrowX = cx + 45 * math.cos(math.rad(60))
        local arrowY = cy + 45 * math.sin(math.rad(60))
        nvgBeginPath(vg)
        nvgMoveTo(vg, arrowX - 6, arrowY - 8)
        nvgLineTo(vg, arrowX, arrowY)
        nvgLineTo(vg, arrowX + 8, arrowY - 4)
        nvgStrokeColor(vg, nvgRGBA(150, 200, 255, 200))
        nvgStrokeWidth(vg, 2.5)
        nvgStroke(vg)
        -- 提示文字
        nvgFontFace(vg, "sans")
        nvgFontSize(vg, 20)
        nvgTextAlign(vg, NVG_ALIGN_CENTER + NVG_ALIGN_MIDDLE)
        nvgFillColor(vg, nvgRGBA(200, 205, 210, 230))
        nvgText(vg, lw / 2, lh / 2 + 50, "请将设备旋转至横屏")
        nvgFontSize(vg, 14)
        nvgFillColor(vg, nvgRGBA(140, 140, 150, 180))
        nvgText(vg, lw / 2, lh / 2 + 78, "本游戏仅支持横屏模式")
        nvgResetTransform(vg)
        nvgEndFrame(vg)
    end
end
