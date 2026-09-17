-- ============================================================================
-- Analyzer 单元测试（纯 Lua，无引擎依赖）
-- 运行方式：在仓库根目录执行   lua tools/test_analyzer.lua
-- 依赖：任意 Lua 5.1+ 解释器；自动将 scripts/ 加入 package.path
-- 退出码：0 = 全部通过，1 = 存在失败
-- ============================================================================

local scriptDir = "scripts"
package.path = scriptDir .. "/?.lua;" .. scriptDir .. "/?/init.lua;" .. package.path

local Analyzer = require("Drawing.Analyzer")
local Templates = require("Drawing.Templates")

local failures = 0
local passed = 0

local function check(name, cond)
    if cond then
        passed = passed + 1
        print("  PASS  " .. name)
    else
        failures = failures + 1
        print("  FAIL  " .. name)
    end
end

-- 测试辅助：构造笔画
local function stroke(points, closed)
    return { points = points, closed = closed or false }
end

--- 直线段采样
local function line(x1, y1, x2, y2, step)
    local pts = {}
    local dx, dy = x2 - x1, y2 - y1
    local len = math.sqrt(dx * dx + dy * dy)
    local n = math.max(1, math.floor(len / (step or 8)))
    for i = 0, n do
        pts[#pts + 1] = { x = x1 + dx * i / n, y = y1 + dy * i / n }
    end
    return pts
end

--- 正多边形（闭合）
local function polygon(cx, cy, radius, sides)
    local pts = {}
    for i = 0, sides do
        local angle = math.pi * 2 * i / sides
        pts[#pts + 1] = { x = cx + math.cos(angle) * radius, y = cy + math.sin(angle) * radius }
    end
    return pts
end

print("== Analyzer 单元测试 ==")

-- 1. 边界情况
print("[边界]")

local r = Analyzer.Analyze(nil)
check("空输入返回 UNKNOWN", r.type == "UNKNOWN")
check("空输入非复合", r.isComposite == false)

r = Analyzer.Analyze({})
check("空数组 shapeCount=0", r.shapeCount == 0 and r.type == "UNKNOWN")

-- 2. 单一形状分类与分组
print("[分类/分组]")

-- 细长矛：高 280、宽 4，带尖端
local spear = stroke({
    { x = 198, y = 340 },
    { x = 198, y = 100 },
    { x = 200, y = 60 },   -- 尖端
    { x = 202, y = 100 },
    { x = 202, y = 340 },
})
r = Analyzer.Analyze({ spear })
check("细长带尖 → SPEAR", r.type == "SPEAR")

-- 闭合圆 → 盾
local shield = stroke(polygon(200, 200, 80, 24), true)
r = Analyzer.Analyze({ shield })
check("闭合圆形 → SHIELD", r.type == "SHIELD")

-- 复合分组单元测试
local g1, g2, closedCount = Analyzer.SplitCompositeForms(
    { shield, spear, stroke(line(0, 0, 10, 10)) }, true)
check("分组：闭合计数=2", closedCount == 2)
check("分组：奇数闭合 → 组1", g1[1] == shield)
check("分组：偶数闭合 → 组2", g2[1] == spear)
check("分组：开放笔画进入两组", g1[2] ~= nil and g2[2] ~= nil)

local g1b, g2b, cc2 = Analyzer.SplitCompositeForms({ shield, spear }, false)
check("分组（不含开放）：closedCount=2", cc2 == 2)
check("分组（不含开放）：开放不进组", #g1b == 1 and #g2b == 1)

-- 3. 官方模板回归测试（防止阈值调整后模板识别漂移）
print("[模板回归]")

r = Analyzer.Analyze(Templates.Sword.strokes)
check("模板: 直剑 → SWORD", r.type == "SWORD")

r = Analyzer.Analyze(Templates.Axe.strokes)
check("模板: 战斧 → AXE", r.type == "AXE")

r = Analyzer.Analyze(Templates.Shield.strokes)
check("模板: 圆盾 → SHIELD", r.type == "SHIELD")

-- 4. 复合武器（隐藏机制）
print("[复合武器]")

-- 两个相切（端点距离 < 30px）的闭合形状 → 复合
local shapeA = stroke(polygon(100, 100, 30, 16), true)
local shapeB = stroke(polygon(100, 158, 30, 16), true)
r = Analyzer.Analyze({ shapeA, shapeB })
check("相连双闭合形状 → 复合", r.isComposite == true)
check("复合形态1已分类", r.form1Type ~= nil)
check("复合形态2已分类", r.form2Type ~= nil)

-- 两个相距很远的闭合形状 → 非复合
local farA = stroke(polygon(60, 60, 30, 16), true)
local farB = stroke(polygon(340, 340, 30, 16), true)
r = Analyzer.Analyze({ farA, farB })
check("分离双闭合形状 → 非复合", r.isComposite == false)

-- 5. 结果汇总
print(string.format("== 结果: %d 通过 / %d 失败 ==", passed, failures))
if failures > 0 then
    os.exit(1)
end
