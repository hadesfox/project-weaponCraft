-- ============================================================================
-- Intro.lua - 开场动画系统（从 main.lua 抽取）
-- 视频淡入/播放/淡出 + 跳过按钮，期间阻塞所有游戏输入
-- ============================================================================

local NVG = require("NVG")

local Intro = {}

local introActive_ = false        -- 是否正在播放开场动画
local introPlayer_ = nil          -- VideoPlayer 实例
local introNvgImage_ = nil        -- NanoVG 视频纹理句柄
local introFadeAlpha_ = 0         -- 淡入淡出 alpha (0~1)
local introPhase_ = "none"        -- "fadein" | "playing" | "fadeout" | "none"
local introOnDone_ = nil          -- 完成后的回调
local introSkipHintAlpha_ = 0     -- 跳过按钮透明度
local introSkipBtnRect_ = nil     -- 跳过按钮点击区域 {x,y,w,h} 逻辑像素

local INTRO_VIDEO_PATH = "video/开场动画.mp4"
local INTRO_FADE_IN_TIME = 0.4
local INTRO_FADE_OUT_TIME = 0.5
local introTimer_ = 0

--- 开始播放开场动画
---@param onDone function 播放完成（或跳过）后的回调
function Intro.Start(onDone)
    introOnDone_ = onDone
    introActive_ = true
    introPhase_ = "fadein"
    introTimer_ = 0
    introFadeAlpha_ = 0
    introSkipHintAlpha_ = 0
    introSkipBtnRect_ = nil
    introNvgImage_ = nil

    -- 创建 VideoPlayer
    introPlayer_ = VideoPlayer:new()
    if introPlayer_ then
        local success = introPlayer_:Load(INTRO_VIDEO_PATH, 1280, 720)
        if success then
            introPlayer_:SetVolume(1.0)
            introPlayer_:SetLoop(false)
            print("[Intro] Video loaded: " .. INTRO_VIDEO_PATH)
        else
            print("[Intro] Video load failed, skipping intro")
            Intro.Finish()
            return
        end
    else
        print("[Intro] VideoPlayer not available, skipping intro")
        Intro.Finish()
        return
    end
end

--- 跳过动画（进入淡出阶段）
function Intro.Skip()
    if not introActive_ then return end
    print("[Intro] Skipped by user")
    introPhase_ = "fadeout"
    introTimer_ = 0
end

--- 结束并清理资源，执行完成回调
function Intro.Finish()
    -- 清理视频资源
    if introPlayer_ then
        introPlayer_:Stop()
        introPlayer_ = nil
    end
    -- 释放 NanoVG 视频纹理（避免 GPU 泄漏）
    if introNvgImage_ and introNvgImage_ > 0 then
        local vg = NVG.Get()
        if vg then
            nvgDeleteImage(vg, introNvgImage_)
        end
    end
    introNvgImage_ = nil
    introActive_ = false
    introPhase_ = "none"

    -- 执行回调
    if introOnDone_ then
        local cb = introOnDone_
        introOnDone_ = nil
        cb()
    end
end

--- 每帧更新
function Intro.Update(dt)
    if not introActive_ then return end

    introTimer_ = introTimer_ + dt

    if introPhase_ == "fadein" then
        introFadeAlpha_ = math.min(1.0, introTimer_ / INTRO_FADE_IN_TIME)
        if introTimer_ >= INTRO_FADE_IN_TIME then
            introPhase_ = "playing"
            introTimer_ = 0
            introFadeAlpha_ = 1.0
            -- 开始播放视频
            if introPlayer_ then
                introPlayer_:Play()
            end
        end
    elseif introPhase_ == "playing" then
        -- 更新视频帧
        if introPlayer_ then
            introPlayer_:Update()
            -- 检测视频是否播放完毕
            local duration = introPlayer_:GetDuration()
            local current = introPlayer_:GetCurrentTime()
            if duration > 0 and current >= duration - 0.1 then
                introPhase_ = "fadeout"
                introTimer_ = 0
            end
        end
        -- ESC跳过提示渐入（2秒后显示）
        if introTimer_ > 2.0 then
            introSkipHintAlpha_ = math.min(1.0, introSkipHintAlpha_ + dt * 2.0)
        end
    elseif introPhase_ == "fadeout" then
        introFadeAlpha_ = math.max(0, 1.0 - introTimer_ / INTRO_FADE_OUT_TIME)
        if introTimer_ >= INTRO_FADE_OUT_TIME then
            Intro.Finish()
        end
    end
end

--- 渲染（在 NanoVG 帧内调用）
function Intro.Render(vg)
    if not introActive_ then return end

    local w = graphics:GetWidth()
    local h = graphics:GetHeight()
    local dpr = graphics:GetDPR()
    local lw = w / dpr
    local lh = h / dpr

    -- 黑色背景
    nvgBeginPath(vg)
    nvgRect(vg, 0, 0, lw, lh)
    nvgFillColor(vg, nvgRGBA(0, 0, 0, 255))
    nvgFill(vg)

    -- 渲染视频画面（带 fade alpha）
    if introPlayer_ and introPlayer_:IsReady() and introPhase_ == "playing" then
        local texture = introPlayer_:GetTexture()
        if texture then
            if not introNvgImage_ and nvgCreateVideo then
                introNvgImage_ = nvgCreateVideo(vg, texture)
            end
            if introNvgImage_ and introNvgImage_ > 0 then
                local videoW = introPlayer_:GetVideoWidth()
                local videoH = introPlayer_:GetVideoHeight()
                -- Aspect fit
                local containerRatio = lw / lh
                local videoRatio = (videoW > 0 and videoH > 0) and (videoW / videoH) or (16 / 9)
                local drawW, drawH
                if videoRatio > containerRatio then
                    drawW = lw
                    drawH = lw / videoRatio
                else
                    drawH = lh
                    drawW = lh * videoRatio
                end
                local drawX = (lw - drawW) / 2
                local drawY = (lh - drawH) / 2

                local imgPaint = nvgImagePattern(vg, drawX, drawY, drawW, drawH, 0, introNvgImage_, introFadeAlpha_)
                nvgBeginPath(vg)
                nvgRect(vg, drawX, drawY, drawW, drawH)
                nvgFillPaint(vg, imgPaint)
                nvgFill(vg)
            end
        end
    elseif introPhase_ == "fadein" then
        -- fadein 阶段仅显示黑屏（已在上面绘制）
    end

    -- "跳过 >>" 按钮（右上角）
    if introSkipHintAlpha_ > 0.01 then
        local fontId = NVG.GetFont()
        if fontId ~= -1 then
            local btnText = "跳过 >>"
            local btnFontSize = 14
            local btnPadH = 14
            local btnPadV = 8
            local btnX = lw - 20   -- 右侧对齐（按钮右边缘）
            local btnY = 20        -- 顶部距离

            nvgFontFaceId(vg, fontId)
            nvgFontSize(vg, btnFontSize)
            nvgTextAlign(vg, NVG_ALIGN_LEFT + NVG_ALIGN_TOP)

            -- 测量文本宽度
            local _, bounds = nvgTextBounds(vg, 0, 0, btnText)
            local textW = (bounds and bounds[3] and bounds[1]) and (bounds[3] - bounds[1]) or (btnFontSize * 4)
            local textH = btnFontSize

            local btnW = textW + btnPadH * 2
            local btnH = textH + btnPadV * 2
            local bx = btnX - btnW
            local by = btnY

            -- 保存按钮区域供点击检测
            introSkipBtnRect_ = { x = bx, y = by, w = btnW, h = btnH }

            local a = math.floor(introSkipHintAlpha_ * 200)

            -- 按钮背景
            nvgBeginPath(vg)
            nvgRoundedRect(vg, bx, by, btnW, btnH, 6)
            nvgFillColor(vg, nvgRGBA(0, 0, 0, math.floor(a * 0.5)))
            nvgFill(vg)
            nvgStrokeColor(vg, nvgRGBA(200, 200, 200, a))
            nvgStrokeWidth(vg, 1)
            nvgStroke(vg)

            -- 按钮文字
            nvgFillColor(vg, nvgRGBA(220, 220, 220, a))
            nvgText(vg, bx + btnPadH, by + btnPadV, btnText, nil)
        end
    end
end

--- 是否正在播放
function Intro.IsActive()
    return introActive_
end

--- 检测点击/触摸是否命中跳过按钮（逻辑像素坐标）
function Intro.HitSkipButton(lx, ly)
    if not introActive_ then return false end
    if introSkipHintAlpha_ < 0.1 then return false end
    local r = introSkipBtnRect_
    if not r then return false end
    return lx >= r.x and lx <= r.x + r.w and ly >= r.y and ly <= r.y + r.h
end

--- 按键处理（开场动画期间吞掉所有按键，仅 ESC 触发跳过）
function Intro.OnKeyDown(key)
    if not introActive_ then return end
    if key == KEY_ESCAPE then
        Intro.Skip()
    end
end

return Intro
