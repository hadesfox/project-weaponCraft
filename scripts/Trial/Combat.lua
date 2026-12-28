-- ============================================================================
-- Trial/Combat.lua - 战斗系统（攻击、碰撞检测、木桩AI、武器格挡）
-- 职责：管理玩家攻击流程、碰撞判定、木桩攻击AI、武器碰撞特效
-- ============================================================================

local Config = require("Config")

local Combat = {}

-- ============================================================================
-- 内部状态
-- ============================================================================

-- 玩家攻击
local attacks_ = {}
local attacking_ = false
local attackTimer_ = 0
local attackDuration_ = 0
local currentAttack_ = nil
local attackHitTargets_ = {}
local attackHitDummy_ = false

-- 木桩AI攻击
local dummyAttacking_ = false
local dummyAttackTimer_ = 0
local dummyAttackDuration_ = 0
local dummyCurrentAttack_ = nil
local dummyAttackCooldown_ = 0
local dummyAttackProgress_ = 0
local dummyFacingRight_ = false
local dummyHitPlayer_ = false
local dummyAttacks_ = {}
local dummyMoving_ = false
local dummyVx_ = 0

-- 武器碰撞
local weaponClashAnim_ = 0
local weaponClashX_ = 0
local weaponClashY_ = 0
local weaponClashCooldown_ = 0

-- 格挡弹开
local deflecting_ = false
local deflectTimer_ = 0
local deflectDuration_ = 0.4
local deflectStartX_ = 0
local deflectStartY_ = 0
local deflectAngle_ = 0
local deflectSpin_ = 0
local deflectWeaponAngle_ = 0.0
local deflectTarget_ = "player"  -- "player" 或 "dummy"，标识被击飞武器归属

-- 可复用返回 table（避免每帧分配）
local deflectData_ = {}
local colliderData_ = {}

-- 攻击开始时间戳（用于判断先后出手）
local playerAttackStartTime_ = 0
local dummyAttackStartTime_ = 0
local globalTime_ = 0

-- 木桩武器
local dummyWeapon_ = nil

-- ============================================================================
-- 外部依赖引用（通过 Init 注入，分组管理）
-- ============================================================================
local ctx_ = {
    entities = nil,      -- 实体引用: { player, dummy, targets, hitEffects }
    score = nil,         -- 分数接口: { getCombo, setCombo, getScore, setScore, getTotalDamage, setTotalDamage }
    gameData = nil,      -- 游戏数据: { getGameData, getMaterialEffect, getMaterialAtkMod, getGrowthBonus, setGrowthBonus }
    attacks = nil,       -- 攻击接口: { getAttacks, getDummyAttacks }
    config = nil,        -- 配置接口: { getPhysScale, getScreenW }
    state = nil,         -- 状态接口: { isTrialEnded }
}

-- ============================================================================
-- 初始化
-- ============================================================================

--- 初始化战斗系统
--- @param ctx table 游戏上下文（分组格式）：
--- { entities: { player, dummy, targets, hitEffects },
---   score: { getCombo, setCombo, getScore, setScore, getTotalDamage, setTotalDamage },
---   gameData: { getGameData, getMaterialEffect, getMaterialAtkMod, getMaterialSpdMod, getGrowthBonus, setGrowthBonus },
---   attacks: { getAttacks, getDummyAttacks },
---   config: { getPhysScale, getScreenW },
---   state: { isTrialEnded } }
function Combat.Init(ctx)
    ctx_.entities = ctx.entities
    ctx_.score = ctx.score
    ctx_.gameData = ctx.gameData
    ctx_.attacks = ctx.attacks
    ctx_.config = ctx.config
    ctx_.state = ctx.state
    
    attacks_ = ctx_.attacks.getAttacks()
    dummyAttacks_ = ctx_.attacks.getDummyAttacks()
    attacking_ = false
    attackTimer_ = 0
    attackDuration_ = 0
    currentAttack_ = nil
    attackHitTargets_ = {}
    attackHitDummy_ = false
    dummyAttacking_ = false
    dummyAttackTimer_ = 0
    dummyAttackDuration_ = 0
    dummyCurrentAttack_ = nil
    dummyAttackCooldown_ = 0
    dummyAttackProgress_ = 0
    dummyFacingRight_ = false
    dummyHitPlayer_ = false
    dummyMoving_ = false
    dummyVx_ = 0
    weaponClashAnim_ = 0
    weaponClashX_ = 0
    weaponClashY_ = 0
    weaponClashCooldown_ = 0
    deflecting_ = false
    deflectTimer_ = 0
    deflectTarget_ = "player"
    playerAttackStartTime_ = 0
    dummyAttackStartTime_ = 0
    globalTime_ = 0
    dummyWeapon_ = nil
    Combat.InitDummyWeapon()
end

--- 重新同步攻击组（变形后调用）
function Combat.SyncAttacks()
    attacks_ = ctx_.attacks.getAttacks()
end

-- ============================================================================
-- 公开查询接口
-- ============================================================================

function Combat.IsAttacking() return attacking_ end
function Combat.GetCurrentAttack() return currentAttack_ end
function Combat.GetAttackTimer() return attackTimer_ end
function Combat.GetAttackDuration() return attackDuration_ end
function Combat.GetAttackProgress()
    if not attacking_ or attackDuration_ == 0 then return 0 end
    return attackTimer_ / attackDuration_
end
function Combat.IsDeflecting() return deflecting_ end
function Combat.GetDeflectProgress()
    if not deflecting_ then return 0 end
    return deflectTimer_ / deflectDuration_
end
function Combat.GetDeflectData()
    local d = deflectData_
    d.startX = deflectStartX_
    d.startY = deflectStartY_
    d.angle = deflectAngle_
    d.spin = deflectSpin_
    d.weaponAngle = deflectWeaponAngle_
    d.timer = deflectTimer_
    d.duration = deflectDuration_
    d.target = deflectTarget_
    return d
end
function Combat.GetWeaponClashAnim() return weaponClashAnim_ end
function Combat.GetWeaponClashPos() return weaponClashX_, weaponClashY_ end
function Combat.IsDummyAttacking() return dummyAttacking_ end
function Combat.GetDummyAttackProgress() return dummyAttackProgress_ end
function Combat.GetDummyCurrentAttack() return dummyCurrentAttack_ end
function Combat.IsDummyMoving() return dummyMoving_ end
function Combat.GetDummyVx() return dummyVx_ end
function Combat.IsDummyFacingRight() return dummyFacingRight_ end
function Combat.GetDummyWeapon() return dummyWeapon_ end

-- ============================================================================
-- 攻击轨迹计算（碰撞判定与渲染共用的唯一实现，防止两者不同步）
-- ============================================================================

--- 突刺缓动类型
local THRUST_EASING_ENVELOPE = "envelope"  -- 玩家突刺：伸出/保持/收回三段包络
local THRUST_EASING_SINE = "sine"          -- 木桩突刺：正弦包络

--- 计算突刺伸出长度（玩家包络型）
---@param atk table 攻击配置
---@param progress number 攻击进度 0~1
---@param physScale number 物理缩放
---@return number
function Combat.GetThrustLength(atk, progress, physScale)
    local len = atk.range * physScale
    if progress < 0.3 then
        return len * (progress / 0.3)
    elseif progress < 0.7 then
        return len
    else
        return len * (1.0 - (progress - 0.7) / 0.3)
    end
end

--- 挥砍缓动进度（easeOut：出手快、收尾慢）
---@param progress number 攻击进度 0~1
---@return number
function Combat.GetSwingEasedProgress(progress)
    return 1.0 - (1.0 - progress) * (1.0 - progress)
end

--- 计算攻击轨迹终点（挥砍返回弧线终点与角度，突刺返回伸缩线终点）
---@param atk table 攻击配置
---@param progress number 攻击进度 0~1
---@param originX number 出手点X
---@param originY number 出手点Y
---@param facingRight boolean 是否面朝右
---@param physScale number 物理缩放
---@param thrustEasing string|nil 突刺缓动：默认 envelope（玩家）；木桩传 "sine"
---@return number tipX 终点X
---@return number tipY 终点Y
---@return number currentAngle 轨迹当前角度
function Combat.ComputeAttackTip(atk, progress, originX, originY, facingRight, physScale, thrustEasing)
    if atk.isThrust then
        local len
        if thrustEasing == THRUST_EASING_SINE then
            len = atk.range * physScale * math.sin(progress * math.pi)
        else
            len = Combat.GetThrustLength(atk, progress, physScale)
        end
        local dir = facingRight and 1 or -1
        local angle = facingRight and 0 or math.pi
        return originX + dir * len, originY, angle
    end

    local easedProgress = Combat.GetSwingEasedProgress(progress)
    local arcDir = (atk.direction or 1)
    local startAngle = math.rad(atk.startAngle or -60)
    local sweepAngle = math.rad(atk.arc) * arcDir * easedProgress
    local currentAngle
    if facingRight then
        currentAngle = startAngle + sweepAngle
    else
        currentAngle = math.pi - (startAngle + sweepAngle)
    end
    local range = atk.range * physScale
    return originX + math.cos(currentAngle) * range, originY + math.sin(currentAngle) * range, currentAngle
end

-- ============================================================================
-- 玩家攻击逻辑
-- ============================================================================

--- 计算最终武器伤害（纯函数，供 HitTarget / CheckDummyCollision 与单元测试共用）
---@param baseDmg number|nil 招式基础伤害
---@param gameData table|nil 游戏数据（读取 forgeScore / isComposite）
---@param materialAtkMod number|nil 材质攻击修正
---@param growthBonus number|nil 灵木连击成长加成
---@return number 最终伤害值（至少为 1）
function Combat.ComputeWeaponDamage(baseDmg, gameData, materialAtkMod, growthBonus)
    local rawScore = (gameData and gameData.forgeScore) or 0
    local forgeScore = math.max(0, math.min(100, rawScore))
    local forgeMult = 1.0 + forgeScore / 100
    local compositeBonus = (Config.Forge and Config.Forge.CompositeAtkBonus) or 1.3
    local compositeMult = (gameData and gameData.isComposite) and compositeBonus or 1.0
    local atkMod = materialAtkMod or 0
    local growth = growthBonus or 0
    return math.max(1, math.floor((baseDmg or 150) * forgeMult * compositeMult * (1.0 + atkMod) * (1.0 + growth)))
end

--- 发起攻击
function Combat.StartAttack(index)
    if attacking_ then return end
    if #attacks_ == 0 then return end
    if ctx_.state.isTrialEnded() then return end

    local idx = index or 1
    if idx > #attacks_ then idx = 1 end

    currentAttack_ = attacks_[idx]
    attacking_ = true
    attackTimer_ = 0
    playerAttackStartTime_ = globalTime_
    local gameData = ctx_.gameData.getGameData()
    local speedBonus = gameData.attackSpeedBonus or 0
    local totalSpeedMod = speedBonus + ctx_.gameData.getMaterialSpdMod()
    local minFactor = (Config.Forge and Config.Forge.MinAttackDurationFactor) or 0.35
    local durationScale = math.max(minFactor, 1.0 - totalSpeedMod)
    attackDuration_ = currentAttack_.duration * durationScale
    attackHitTargets_ = {}
    attackHitDummy_ = false
end

--- 更新攻击进度
function Combat.UpdateAttack(dt)
    globalTime_ = globalTime_ + dt
    if not attacking_ then return end

    attackTimer_ = attackTimer_ + dt
    local progress = attackTimer_ / attackDuration_

    if progress >= 1.0 then
        attacking_ = false
        currentAttack_ = nil
        attackHitTargets_ = {}
        return
    end

    -- 冲撞前移
    local player = ctx_.entities.player
    local physScale = ctx_.config.getPhysScale()
    if currentAttack_ and currentAttack_.isCharge then
        local dir = player.facingRight and 1 or -1
        local chargeDist = (currentAttack_.chargeDistance or 40) * physScale * dt / attackDuration_
        player.x = player.x + dir * chargeDist
    end

    Combat.CheckAttackCollision(progress)
end

--- 停止攻击（外部强制中断）
function Combat.StopAttack()
    attacking_ = false
    currentAttack_ = nil
    attackHitTargets_ = {}
end

-- ============================================================================
-- 碰撞检测
-- ============================================================================

--- 点到线段距离
local function PointToSegmentDist(px, py, ax, ay, bx, by)
    local abx = bx - ax
    local aby = by - ay
    local apx = px - ax
    local apy = py - ay
    local ab2 = abx * abx + aby * aby
    if ab2 < 0.01 then return math.sqrt(apx * apx + apy * apy) end
    local t = math.max(0, math.min(1, (apx * abx + apy * aby) / ab2))
    local cx = ax + t * abx
    local cy = ay + t * aby
    return math.sqrt((px - cx) * (px - cx) + (py - cy) * (py - cy))
end

--- 线段-线段最短距离
local function SegmentToSegmentDist(ax1, ay1, ax2, ay2, bx1, by1, bx2, by2)
    local function ptSegDist(px, py, sx1, sy1, sx2, sy2)
        local dx = sx2 - sx1
        local dy = sy2 - sy1
        local len2 = dx * dx + dy * dy
        if len2 < 0.01 then
            return math.sqrt((px - sx1) * (px - sx1) + (py - sy1) * (py - sy1))
        end
        local t2 = math.max(0, math.min(1, ((px - sx1) * dx + (py - sy1) * dy) / len2))
        local cx = sx1 + t2 * dx
        local cy = sy1 + t2 * dy
        return math.sqrt((px - cx) * (px - cx) + (py - cy) * (py - cy))
    end

    local midAx = (ax1 + ax2) / 2
    local midAy = (ay1 + ay2) / 2
    local d1 = ptSegDist(ax1, ay1, bx1, by1, bx2, by2)
    local d2 = ptSegDist(ax2, ay2, bx1, by1, bx2, by2)
    local d3 = ptSegDist(midAx, midAy, bx1, by1, bx2, by2)

    local midBx = (bx1 + bx2) / 2
    local midBy = (by1 + by2) / 2
    local d4 = ptSegDist(bx1, by1, ax1, ay1, ax2, ay2)
    local d5 = ptSegDist(bx2, by2, ax1, ay1, ax2, ay2)
    local d6 = ptSegDist(midBx, midBy, ax1, ay1, ax2, ay2)

    return math.min(d1, d2, d3, d4, d5, d6)
end

--- 命中靶子
local function HitTarget(index, target, atk, dir)
    attackHitTargets_[index] = true

    local materialEffect = ctx_.gameData.getMaterialEffect()
    local materialAtkMod = ctx_.gameData.getMaterialAtkMod()
    local growthBonus = ctx_.gameData.getGrowthBonus()
    local player = ctx_.entities.player
    local hitEffects = ctx_.entities.hitEffects

    local dmg = Combat.ComputeWeaponDamage(atk.damage, ctx_.gameData.getGameData(), materialAtkMod, growthBonus)
    target.hp = target.hp - dmg
    target.hitAnim = 0.5

    local kb = atk.knockback or 8
    if materialEffect == "heavy_blow" then
        kb = kb * 1.5
    end
    target.knockX = dir * math.abs(kb)
    target.knockY = -math.abs(kb) * 0.5

    if materialEffect == "lifesteal" then
        local healAmt = math.floor(dmg * 0.15)
        player.hp = math.min(player.maxHp or player.hp, (player.hp or 0) + healAmt)
        hitEffects[#hitEffects + 1] = {
            x = player.x, y = player.y - 10,
            text = "+" .. healAmt,
            timer = 0.8,
            color = { 80, 255, 80 },
        }
        player.healShield = (player.healShield or 0) + healAmt * 0.3
    end

    if materialEffect == "growth" then
        local newBonus = math.min(0.50, growthBonus + 0.05)
        ctx_.gameData.setGrowthBonus(newBonus)
    end

    hitEffects[#hitEffects + 1] = {
        x = target.x, y = target.y - (target.size or 30),
        text = "-" .. dmg,
        timer = Config.Combat.DamageNumberDuration,
        color = dmg >= 200 and Config.Colors.Danger or { 255, 200, 100 },
    }

    local combo = ctx_.score.getCombo()
    if target.hp <= 0 then
        target.alive = false
        target.hp = 0
        target.hitAnim = 1.0
        combo = combo + 1
        ctx_.score.setCombo(combo)
        local points = Config.Trial.ComboMultiplier * combo
        ctx_.score.setScore(ctx_.score.getScore() + points)
        hitEffects[#hitEffects + 1] = {
            x = target.x, y = target.y - (target.size or 30) - 20,
            text = "+" .. points,
            timer = 1.0,
            color = combo >= 5 and Config.Colors.Gold or Config.Colors.Success,
        }
    else
        combo = combo + 1
        ctx_.score.setCombo(combo)
    end
end

--- 检测攻击碰撞（靶子 + 武器格挡 + 木桩）
function Combat.CheckAttackCollision(progress)
    if not currentAttack_ then return end

    local player = ctx_.entities.player
    local targets = ctx_.entities.targets
    local physScale = ctx_.config.getPhysScale()

    local dir = player.facingRight and 1 or -1
    local originX = player.x + player.width / 2 + dir * 10 * physScale
    local originY = player.y + player.height * 0.4
    local range = currentAttack_.range * physScale

    if currentAttack_.isThrust then
        local tipX, tipY = Combat.ComputeAttackTip(currentAttack_, progress, originX, originY, player.facingRight, physScale)

        for i = 1, #targets do
            local t = targets[i]
            if t.alive and not attackHitTargets_[i] then
                local dist = PointToSegmentDist(t.x, t.y, originX, originY, tipX, tipY)
                local hr = t.hitRadius or (t.size / 2)
                if dist < hr + 12 then
                    HitTarget(i, t, currentAttack_, dir)
                end
            end
        end
    else
        for i = 1, #targets do
            local t = targets[i]
            if t.alive and not attackHitTargets_[i] then
                local dx = t.x - originX
                local dy = t.y - originY
                local dist = math.sqrt(dx * dx + dy * dy)
                local hr = t.hitRadius or (t.size / 2)
                if dist < range + hr then
                    local inFront = (player.facingRight and dx > -20)
                        or (not player.facingRight and dx < 20)
                    local vertOk = math.abs(dy) < range * 0.8
                    if inFront and vertOk then
                        HitTarget(i, t, currentAttack_, dir)
                    end
                end
            end
        end
    end

    -- 先检测武器格挡
    Combat.CheckWeaponClash(progress)

    -- 未被格挡才检测木桩（格挡后双方均不造成伤害）
    if not deflecting_ then
        Combat.CheckDummyCollision(progress)
    end
end

--- 检测木桩碰撞
function Combat.CheckDummyCollision(progress)
    local dummy = ctx_.entities.dummy
    if not dummy or not currentAttack_ then return end
    if attackHitDummy_ then return end

    local player = ctx_.entities.player
    local physScale = ctx_.config.getPhysScale()
    local hitEffects = ctx_.entities.hitEffects

    local atk = currentAttack_
    local dir = player.facingRight and 1 or -1
    local originX = player.x + player.width / 2 + dir * 10 * physScale
    local originY = player.y + player.height * 0.4
    local range = atk.range * physScale

    local dCx = dummy.x
    local dCy = dummy.y - dummy.height / 2
    local dRadius = dummy.width / 2 + 10

    local hit = false
    if atk.isThrust then
        local tipX, tipY = Combat.ComputeAttackTip(atk, progress, originX, originY, player.facingRight, physScale)
        local dist = PointToSegmentDist(dCx, dCy, originX, originY, tipX, tipY)
        hit = dist < dRadius + 8
    else
        local dx = dCx - originX
        local dy = dCy - originY
        local dist = math.sqrt(dx * dx + dy * dy)
        if dist < range + dRadius then
            local inFront = (player.facingRight and dx > -20)
                or (not player.facingRight and dx < 20)
            hit = inFront and math.abs(dy) < range * 0.8
        end
    end

    if hit then
        attackHitDummy_ = true
        dummy.hitAnim = 1.0
        dummy.hitDir = dir
        local materialEffect = ctx_.gameData.getMaterialEffect()
        local materialAtkMod = ctx_.gameData.getMaterialAtkMod()
        local growthBonus = ctx_.gameData.getGrowthBonus()
        local dmg = Combat.ComputeWeaponDamage(atk.damage, ctx_.gameData.getGameData(), materialAtkMod, growthBonus)
        dummy.hp = math.max(0, dummy.hp - dmg)
        local totalDmg = ctx_.score.getTotalDamage() + dmg
        ctx_.score.setTotalDamage(totalDmg)

        if materialEffect == "lifesteal" then
            local healAmt = math.floor(dmg * 0.15)
            player.hp = math.min(player.maxHp or player.hp, (player.hp or 0) + healAmt)
            hitEffects[#hitEffects + 1] = {
                x = player.x, y = player.y - 10,
                text = "+" .. healAmt,
                timer = 0.8,
                color = { 80, 255, 80 },
            }
            player.healShield = (player.healShield or 0) + healAmt * 0.3
        elseif materialEffect == "growth" then
            local newBonus = math.min(0.50, growthBonus + 0.05)
            ctx_.gameData.setGrowthBonus(newBonus)
        elseif materialEffect == "burn" then
            dummy.burnRemaining = (Config.Combat and Config.Combat.BurnDuration) or 5.0
        end

        hitEffects[#hitEffects + 1] = {
            x = dCx, y = dCy - dummy.height * 0.6,
            text = "-" .. dmg,
            timer = Config.Combat.DamageNumberDuration,
            color = dmg >= 200 and Config.Colors.Danger or { 255, 200, 100 },
        }
        local combo = ctx_.score.getCombo() + 1
        ctx_.score.setCombo(combo)
        ctx_.score.setScore(ctx_.score.getScore() + Config.Trial.ComboMultiplier * combo)
    end
end

-- ============================================================================
-- 木桩AI（攻击 + 移动）
-- ============================================================================

--- 更新木桩攻击AI
function Combat.UpdateDummyAttack(dt)
    local dummy = ctx_.entities.dummy
    if not dummy or not dummyWeapon_ then return end
    if #dummyAttacks_ == 0 then return end

    local player = ctx_.entities.player
    dummyFacingRight_ = player.x > dummy.x

    if dummyAttacking_ then
        dummyMoving_ = false
        dummyVx_ = 0
        dummyAttackTimer_ = dummyAttackTimer_ + dt
        dummyAttackProgress_ = dummyAttackTimer_ / dummyAttackDuration_

        if dummyAttackProgress_ >= 1.0 then
            dummyAttacking_ = false
            dummyCurrentAttack_ = nil
            dummyAttackProgress_ = 0
            dummyHitPlayer_ = false
            dummyAttackCooldown_ = Config.Combat.DummyAttackIntervalMin
                + math.random() * (Config.Combat.DummyAttackIntervalMax - Config.Combat.DummyAttackIntervalMin)
        else
            Combat.CheckDummyAttackHitPlayer()
        end
        return
    end

    if dummyAttackCooldown_ > 0 then
        dummyAttackCooldown_ = dummyAttackCooldown_ - dt
        Combat.UpdateDummyMovement(dt)
        if dummyAttackCooldown_ > 0 then return end
    end

    Combat.UpdateDummyMovement(dt)
    local idx = math.random(1, #dummyAttacks_)
    dummyCurrentAttack_ = dummyAttacks_[idx]
    dummyAttacking_ = true
    dummyAttackTimer_ = 0
    dummyAttackProgress_ = 0
    dummyHitPlayer_ = false
    dummyAttackStartTime_ = globalTime_
    -- 随机攻速（区间见 Config.Combat.DummyAttackDuration*）
    dummyAttackDuration_ = Config.Combat.DummyAttackDurationMin
        + math.random() * (Config.Combat.DummyAttackDurationMax - Config.Combat.DummyAttackDurationMin)
end

--- 锻造师移动追击
function Combat.UpdateDummyMovement(dt)
    local dummy = ctx_.entities.dummy
    if not dummy then return end

    local player = ctx_.entities.player
    local physScale = ctx_.config.getPhysScale()
    local screenW = ctx_.config.getScreenW()

    local distToPlayer = math.abs(player.x - dummy.x)
    local atkRange = Config.Combat.DummyAttackRange * physScale

    if distToPlayer <= atkRange then
        dummyMoving_ = false
        dummyVx_ = 0
        return
    end

    dummyMoving_ = true
    -- 累计移动时间供渲染层做走路摆动动画（帧率无关）
    dummy.moveTime = (dummy.moveTime or 0) + dt
    local speed = Config.Combat.DummyMoveSpeed * physScale
    local dir = dummyFacingRight_ and 1 or -1
    dummyVx_ = dir * speed
    dummy.x = dummy.x + dummyVx_ * dt

    local margin = dummy.width * 0.5
    if dummy.x < margin then dummy.x = margin end
    if dummy.x > screenW - margin then dummy.x = screenW - margin end
end

--- 检测木桩攻击命中玩家
function Combat.CheckDummyAttackHitPlayer()
    if not dummyAttacking_ or not dummyCurrentAttack_ then return end
    if dummyHitPlayer_ then return end

    local dummy = ctx_.entities.dummy
    if not dummy then return end

    local player = ctx_.entities.player
    local physScale = ctx_.config.getPhysScale()
    local hitEffects = ctx_.entities.hitEffects
    local materialEffect = ctx_.gameData.getMaterialEffect()

    local atk = dummyCurrentAttack_
    local dir = dummyFacingRight_ and 1 or -1
    local originX = dummy.x + dir * 10 * physScale
    local originY = dummy.y - dummy.height * 0.6
    local progress = dummyAttackProgress_

    -- 木桩突刺使用正弦缓动（保持原有手感）
    local tipX, tipY = Combat.ComputeAttackTip(atk, progress, originX, originY, dummyFacingRight_, physScale, THRUST_EASING_SINE)

    local pw = player.width
    local ph = player.height
    local pcx = player.x + pw / 2
    local pcy = player.y + ph / 2

    local midX = (originX + tipX) / 2
    local midY = (originY + tipY) / 2
    local dx = math.abs(midX - pcx)
    local dy = math.abs(midY - pcy)
    local range = atk.range * physScale
    local hitRadius = range * 0.5 + pw * 0.3

    if dx < hitRadius and dy < ph * 0.6 then
        dummyHitPlayer_ = true
        local knockDir = dummyFacingRight_ and 1 or -1
        local kb = (atk.knockback or 8) * physScale
        local dmg = atk.damage or 150

        if materialEffect == "shatter" then
            kb = kb * 1.2
            dmg = math.floor(dmg * 1.2)
        end

        local shield = player.healShield or 0
        if shield > 0 then
            local reduction = math.min(shield, kb * 0.3)
            kb = kb - reduction
            player.healShield = shield - reduction
        end

        player.hp = math.max(0, player.hp - dmg)
        player.hitAnim = 0.5

        player.vx = knockDir * kb * 6
        player.vy = -kb * 2.5
        player.onGround = false

        hitEffects[#hitEffects + 1] = {
            x = pcx + 25 * physScale,
            y = pcy - 15,
            text = "-" .. dmg,
            timer = Config.Combat.DamageNumberDuration,
            color = { 255, 80, 80 },
        }
        hitEffects[#hitEffects + 1] = {
            x = pcx - 25 * physScale,
            y = pcy - 15,
            text = atk.name .. "!",
            timer = 1.0,
            color = { 255, 100, 80 },
        }
    end
end

-- ============================================================================
-- 武器碰撞系统
-- ============================================================================

--- 初始化木桩武器
function Combat.InitDummyWeapon()
    dummyWeapon_ = {
        localOffsetX = 0,
        localOffsetY = -0.6,
        angle = -0.3,
        length = 60,          -- 剑比斧更长
        width = 5,            -- 剑更窄
        force = 10,
        forceDir = 1,
        rootX = 0, rootY = 0,
        tipX = 0, tipY = 0,
    }
end

--- 更新木桩武器位置
function Combat.UpdateDummyWeapon(dt)
    if not dummyWeapon_ then return end
    local dummy = ctx_.entities.dummy
    if not dummy then return end

    local physScale = ctx_.config.getPhysScale()
    local dw = dummyWeapon_
    local dh = dummy.height

    local shakeX = 0
    if dummy.hitAnim > 0 then
        shakeX = math.sin(dummy.hitAnim * 20) * 4 * dummy.hitAnim * dummy.hitDir
    end

    local len = dw.length * physScale
    local dir = dummyFacingRight_ and 1 or -1
    dw.forceDir = dir
    dw.rootX = dummy.x + shakeX + dir * 10 * physScale
    dw.rootY = dummy.y + dw.localOffsetY * dh

    if dummyAttacking_ and dummyCurrentAttack_ then
        local atk = dummyCurrentAttack_
        -- 木桩突刺使用正弦缓动（保持原有手感）
        dw.tipX, dw.tipY, dw.angle = Combat.ComputeAttackTip(atk, dummyAttackProgress_, dw.rootX, dw.rootY, dummyFacingRight_, physScale, THRUST_EASING_SINE)
    else
        local idleAngle = dummyFacingRight_ and (-0.3) or (math.pi + 0.3)
        dw.angle = idleAngle
        dw.tipX = dw.rootX + math.cos(idleAngle) * len
        dw.tipY = dw.rootY + math.sin(idleAngle) * len
    end
end

--- 获取玩家武器碰撞体
function Combat.GetPlayerWeaponCollider(progress)
    if not attacking_ or not currentAttack_ then return nil end

    local player = ctx_.entities.player
    local physScale = ctx_.config.getPhysScale()
    local atk = currentAttack_
    local dir = player.facingRight and 1 or -1
    local originX = player.x + player.width / 2 + dir * 10 * physScale
    local originY = player.y + player.height * 0.4

    local tipX, tipY = Combat.ComputeAttackTip(atk, progress, originX, originY, player.facingRight, physScale)

    local c = colliderData_
    c.rootX = originX
    c.rootY = originY
    c.tipX = tipX
    c.tipY = tipY
    c.width = 12 * physScale
    c.force = atk.knockback or 8
    c.forceDir = dir
    return c
end

--- 检测武器碰撞（格挡）
function Combat.CheckWeaponClash(progress)
    local dummy = ctx_.entities.dummy
    if not dummyWeapon_ or not dummy then return end
    if not dummyAttacking_ then return end
    if weaponClashCooldown_ > 0 then return end

    local playerWeapon = Combat.GetPlayerWeaponCollider(progress)
    if not playerWeapon then return end

    local dw = dummyWeapon_
    local physScale = ctx_.config.getPhysScale()
    local player = ctx_.entities.player
    local hitEffects = ctx_.entities.hitEffects
    local gameData = ctx_.gameData.getGameData()

    local dist = SegmentToSegmentDist(
        playerWeapon.rootX, playerWeapon.rootY, playerWeapon.tipX, playerWeapon.tipY,
        dw.rootX, dw.rootY, dw.tipX, dw.tipY
    )

    local collisionThreshold = (playerWeapon.width + dw.width * physScale) / 2

    if dist < collisionThreshold then
        weaponClashCooldown_ = 0.4

        local midPX = (playerWeapon.rootX + playerWeapon.tipX) / 2
        local midPY = (playerWeapon.rootY + playerWeapon.tipY) / 2
        local midDX = (dw.rootX + dw.tipX) / 2
        local midDY = (dw.rootY + dw.tipY) / 2
        weaponClashX_ = (midPX + midDX) / 2
        weaponClashY_ = (midPY + midDY) / 2
        weaponClashAnim_ = 1.0

        -- 判断先后出手：先出手的武器被击飞
        local playerFirst = (playerAttackStartTime_ <= dummyAttackStartTime_)

        if playerFirst then
            -- 玩家先出手 → 玩家武器被击飞，玩家被推回
            deflectTarget_ = "player"
            local pushDir = player.facingRight and -1 or 1
            player.vx = pushDir * dw.force * physScale * 8
            player.vy = -dw.force * physScale * 3
            player.onGround = false

            dummy.hitAnim = 0.6
            dummy.hitDir = playerWeapon.forceDir

            -- 弹飞角度：玩家武器被向玩家方向弹开
            deflectAngle_ = math.atan(
                playerWeapon.tipY - weaponClashY_,
                playerWeapon.tipX - weaponClashX_
            )
            local pdir = player.facingRight and 1 or -1
            deflectWeaponAngle_ = pdir * math.pi / 4
            deflectSpin_ = pdir * (-12)

            -- 取消玩家攻击
            attacking_ = false
            currentAttack_ = nil
        else
            -- 锻造师先出手 → 锻造师武器被击飞，锻造师被推回
            deflectTarget_ = "dummy"
            local pushDir = dummyFacingRight_ and -1 or 1
            dummy.hitAnim = 0.8
            dummy.hitDir = pushDir * (-1)

            player.vx = 0  -- 玩家不被推回

            -- 弹飞角度：锻造师武器被向锻造师方向弹开
            deflectAngle_ = math.atan(
                dw.tipY - weaponClashY_,
                dw.tipX - weaponClashX_
            )
            local ddir = dummyFacingRight_ and 1 or -1
            deflectWeaponAngle_ = ddir * math.pi / 4
            deflectSpin_ = ddir * (-12)

            -- 取消锻造师攻击
            dummyAttacking_ = false
            dummyCurrentAttack_ = nil
            dummyAttackProgress_ = 0
            dummyHitPlayer_ = false
            dummyAttackCooldown_ = 0.5
        end

        -- 格挡后双方本次攻击均不造成伤害
        attackHitDummy_ = true
        dummyHitPlayer_ = true

        hitEffects[#hitEffects + 1] = {
            x = weaponClashX_, y = weaponClashY_ - 20,
            text = "格挡!",
            timer = 1.0,
            color = { 255, 200, 80 },
        }

        local mat = gameData and gameData.material or nil
        if mat and mat.effect == "thorns" then
            local thornsDmg = 100
            dummy.hp = math.max(0, dummy.hp - thornsDmg)
            ctx_.score.setTotalDamage(ctx_.score.getTotalDamage() + thornsDmg)
            if dummy.hp <= 0 then
                dummy.alive = false
            end
            hitEffects[#hitEffects + 1] = {
                x = dummy.x,
                y = dummy.y - (dummy.height or 60) * 0.7,
                text = "反伤-" .. thornsDmg,
                timer = 1.2,
                color = { 255, 160, 50 },
            }
        end

        deflecting_ = true
        deflectTimer_ = 0
        deflectStartX_ = weaponClashX_
        deflectStartY_ = weaponClashY_
    end
end

--- 更新武器碰撞（动画衰减 + 弹开）
function Combat.UpdateWeaponClash(dt)
    if weaponClashAnim_ > 0 then
        weaponClashAnim_ = weaponClashAnim_ - dt * 3
    end
    if weaponClashCooldown_ > 0 then
        weaponClashCooldown_ = weaponClashCooldown_ - dt
    end
    if deflecting_ then
        deflectTimer_ = deflectTimer_ + dt
        if deflectTimer_ >= deflectDuration_ then
            deflecting_ = false
            deflectTimer_ = 0
        end
    end
end

-- ============================================================================
-- 供外部使用的工具函数
-- ============================================================================

Combat.PointToSegmentDist = PointToSegmentDist

return Combat
