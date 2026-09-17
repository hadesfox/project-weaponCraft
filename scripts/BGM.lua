-- ============================================================================
-- BGM.lua - 背景音乐系统（从 main.lua 抽取）
-- 战前准备/试炼场战斗两条音轨 + 音效避让（Duck）平滑过渡
-- ============================================================================

local BGM = {}

local bgmScene_ = nil
local bgmNode_ = nil
local bgmPrepSource_ = nil   -- 战前准备音乐
local bgmBattleSource_ = nil -- 试炼场战斗音乐
local bgmPrepSound_ = nil
local bgmBattleSound_ = nil
local bgmPrepBaseGain_ = 0.35  -- 战前准备基础音量（低于音效）
local bgmPrepTargetGain_ = 0.35
local bgmPrepCurrentGain_ = 0.35
local bgmDuckGain_ = 0.15      -- 音效播放时压低到的音量
local bgmDuckTimer_ = 0        -- 短暂压低计时器（>0 时处于压低状态）
local bgmBattleGain_ = 0.55    -- 试炼场战斗音量

--- 初始化（游戏启动时调用一次）
function BGM.Init()
    bgmScene_ = Scene()
    bgmNode_ = bgmScene_:CreateChild("BGM")

    -- 加载音乐资源
    bgmPrepSound_ = cache:GetResource("Sound", "audio/bgm_battle_prep.ogg")
    if bgmPrepSound_ then
        bgmPrepSound_.looped = true
    end
    bgmBattleSound_ = cache:GetResource("Sound", "audio/bgm_arena_battle.ogg")
    if bgmBattleSound_ then
        bgmBattleSound_.looped = true
    end

    -- 创建音源
    bgmPrepSource_ = bgmNode_:CreateComponent("SoundSource")
    bgmPrepSource_.soundType = SOUND_MUSIC
    bgmPrepSource_.gain = 0.0

    bgmBattleSource_ = bgmNode_:CreateComponent("SoundSource")
    bgmBattleSource_.soundType = SOUND_MUSIC
    bgmBattleSource_.gain = 0.0
end

--- 关闭（游戏退出时调用）
function BGM.Shutdown()
    BGM.StopAll()
    if bgmNode_ then
        bgmNode_:Remove()
        bgmNode_ = nil
    end
    if bgmScene_ then
        bgmScene_:Dispose()
        bgmScene_ = nil
    end
end

--- 播放战前准备音乐（贯穿五个锻造环节）
function BGM.PlayPrep()
    if not bgmPrepSource_ or not bgmPrepSound_ then return end
    -- 如果已经在播放，不重复启动
    if bgmPrepSource_.playing then return end
    bgmPrepSource_.gain = bgmPrepBaseGain_
    bgmPrepCurrentGain_ = bgmPrepBaseGain_
    bgmPrepTargetGain_ = bgmPrepBaseGain_
    bgmPrepSource_:Play(bgmPrepSound_)
end

--- 停止战前准备音乐
function BGM.StopPrep()
    if bgmPrepSource_ then
        bgmPrepSource_:Stop()
        bgmPrepSource_.gain = 0.0
    end
end

--- 播放试炼场战斗音乐
function BGM.PlayBattle()
    if not bgmBattleSource_ or not bgmBattleSound_ then return end
    BGM.StopPrep()  -- 停掉准备音乐
    bgmBattleSource_.gain = bgmBattleGain_
    bgmBattleSource_:Play(bgmBattleSound_)
end

--- 停止试炼场战斗音乐
function BGM.StopBattle()
    if bgmBattleSource_ then
        bgmBattleSource_:Stop()
        bgmBattleSource_.gain = 0.0
    end
end

--- 停止所有BGM
function BGM.StopAll()
    BGM.StopPrep()
    BGM.StopBattle()
end

--- 压低战前准备音乐（音效播放时调用）
function BGM.DuckPrep()
    bgmPrepTargetGain_ = bgmDuckGain_
end

--- 恢复战前准备音乐音量
function BGM.UnduckPrep()
    bgmPrepTargetGain_ = bgmPrepBaseGain_
    bgmDuckTimer_ = 0
end

--- 短暂压低战前准备音乐（音效播放时调用，duration 秒后自动恢复）
function BGM.DuckForSFX(duration)
    bgmPrepTargetGain_ = bgmDuckGain_
    bgmDuckTimer_ = duration or 0.5
end

--- 平滑更新音量（每帧调用）
function BGM.Update(dt)
    if not bgmPrepSource_ then return end
    -- 短暂压低计时器：到期自动恢复
    if bgmDuckTimer_ > 0 then
        bgmDuckTimer_ = bgmDuckTimer_ - dt
        if bgmDuckTimer_ <= 0 then
            bgmDuckTimer_ = 0
            bgmPrepTargetGain_ = bgmPrepBaseGain_
        end
    end
    -- 平滑过渡准备音乐音量
    if math.abs(bgmPrepCurrentGain_ - bgmPrepTargetGain_) > 0.001 then
        local speed = 3.0  -- 音量过渡速度
        if bgmPrepCurrentGain_ < bgmPrepTargetGain_ then
            bgmPrepCurrentGain_ = math.min(bgmPrepCurrentGain_ + speed * dt, bgmPrepTargetGain_)
        else
            bgmPrepCurrentGain_ = math.max(bgmPrepCurrentGain_ - speed * dt, bgmPrepTargetGain_)
        end
        bgmPrepSource_.gain = bgmPrepCurrentGain_
    end
end

return BGM
