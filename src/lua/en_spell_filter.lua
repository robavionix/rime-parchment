-- 纯英文键盘：单词拼错时，在候选里给出纠正建议（5.4）
--
-- 打 reaturant 给出 restaurant，打 recieve 给出 receive。只挂在纯英文方案（melt_eng）
-- 的 engine/filters 里；混打（rime_ice）不挂，那边的候选一个都不变。
--
-- 【不改你打对的东西】这是摆在第一位的，纠错只在它之内做：
--     · 你打的串本身是词库里的词 → 不给任何建议（form 不会被提示成 from）
--     · 词库给得出补全（你多半还没打完）→ 补全照旧排前面，建议最多两个、排在最后，
--       而且只给「只差一处、又是极常用词」的（teh：Tehran 之后给 the）
--     · 词库什么都给不出 → 第一个候选是你打的原样，建议排在它后面。
--       按空格上屏的仍然是你打的那个串，和没有本组件时一模一样；要建议得自己点
--   所以词库没收的人名、品牌、术语不会被换掉，只是旁边可能多出两三个猜测。
--
-- 【怎么算】与词库里首字母相同、长度相近的词逐个比，数差几处（增、删、改一个字母，
-- 或相邻两个字母换位，各算一处）：
--     3 个字母        只认后两个字母换位（teh → the）
--     4 ~ 5 个字母    最多差一处
--     6 个字母以上    最多差两处（可用 en_spell/two_edits_from 改）
-- 先按差几处排，再按词频排，取前三个（en_spell/max_suggestions，设 0 关闭）。
-- 这组参数是在公开的错拼测试集上量出来定的，数字见 docs/NOTES.md 的「5.4」一节。
--
-- 【首字母必须对】打错首字母的建议不出（hte 出不了 the）。量过：放开这条命中率
-- 几乎不变，要比对的词却多十倍。
--
-- 【不在 Lua 里建表】词表 en_spell_words.lua 是三百多个长字符串（按首字母 + 长度分桶，
-- 桶内每条记录等宽），比对时直接按字节读，不拆成一个个词。试过把词解析成表常驻内存：
-- 速度一样（电脑上一次几毫秒），但打过几百个词之后 Lua 占的内存从 1.4 MB 涨到 5.7 MB。
-- 键盘扩展的内存本来就紧，而且 Lua 是各方案共用的，这笔内存混打时也得背着。
--
-- 词表由 src/tools/build_en_spell.py 从英文词库生成。
-- 挂法：engine/filters 里排在 en_auto_space_filter 之后、uniquifier 之前。

local words = require('en_spell_words')

local F = {}

local byte = string.byte

-- 词库给得出补全时，建议要过的词频门槛（词库权重是 log10(词频) × 100，中位数 281；
-- 过得了 500 的只有 the、their、again 这一级的几百个词）。量过：门槛放低到 300，
-- 打到一半的正常单词里有近三成会被追加建议（loadi → load），救回来的错拼却没几个
local COMMON = 500
-- 补全多于这个数就不算建议了：排在那么后面没人看得到
local FEW = 8

local BIG = 99
local LONGEST = 24   -- 再长的输入不猜

-- rows[i][j]：候选词的前 i 个字母与输入的前 j 个字母差几处。只算 |i - j| <= limit 的
-- 那一条带，带外的格子用 BIG 封住。几个表跨次复用，读到的都是本次写过的格子。
local rows = {}
for i = 0, LONGEST + 2 do
    rows[i] = {}
end

-- 桶 s 里每条记录是「小写的词 空格 词库里的写法 空格 三位权重 换行」，词长都是 m，
-- 所以等宽：2m + 6 字节。第 k 条从 (k - 1) × 宽度 处开始。
local function record(s, base, m, d)
    return {
        d = d,
        text = s:sub(base + m + 2, base + 2 * m + 1),
        weight = tonumber(s:sub(base + 2 * m + 3, base + 2 * m + 5)),
    }
end

-- 在一个桶里找与输入 a（字节数组，长 n）相差不超过 limit 处的词。
-- 桶内按字母序，相邻的词共用前缀：前缀对应的行只算一遍；某个前缀已经超限，
-- 共用它的词整批跳过。
local function scan(s, m, a, n, limit, found)
    local width = 2 * m + 6
    if #s % width ~= 0 then
        return   -- 词表不是生成器写出来的样子，宁可不猜
    end
    local last = 0       -- 上一个算过的词的起点
    local have = 0       -- rows[1..have] 是按它的前 have 个字母算的
    local dead = false   -- 第 have 行已经超限
    for base = 0, #s - width, width do
        local lcp = 0
        while lcp < have and byte(s, base + lcp + 1) == byte(s, last + lcp + 1) do
            lcp = lcp + 1
        end
        if not (dead and lcp == have) then
            dead = false
            local i = lcp + 1
            while i <= m do
                local ci = byte(s, base + i)
                local row, up = rows[i], rows[i - 1]
                local lo, hi = i - limit, i + limit
                if lo < 1 then
                    lo = 1
                end
                if hi > n then
                    hi = n
                end
                local best = BIG
                if i <= limit then
                    best = i
                end
                row[lo - 1] = best
                for j = lo, hi do
                    local aj = a[j]
                    local v = up[j - 1]
                    if ci ~= aj then
                        v = v + 1
                    end
                    local t = up[j] + 1
                    if t < v then
                        v = t
                    end
                    t = row[j - 1] + 1
                    if t < v then
                        v = t
                    end
                    -- 相邻两个字母换位
                    if i > 1 and j > 1 and ci == a[j - 1] and aj == byte(s, base + i - 1) then
                        t = rows[i - 2][j - 2] + 1
                        if t < v then
                            v = t
                        end
                    end
                    row[j] = v
                    if v < best then
                        best = v
                    end
                end
                if hi < n then
                    row[hi + 1] = BIG
                end
                if best > limit then
                    dead = true
                    break
                end
                i = i + 1
            end
            last = base
            have = dead and i or m
            if not dead then
                local d = rows[m][n]
                if d >= 1 and d <= limit then
                    found[#found + 1] = record(s, base, m, d)
                end
            end
        end
    end
end

local function better(x, y)
    if x.d ~= y.d then
        return x.d < y.d
    end
    if x.weight ~= y.weight then
        return x.weight > y.weight
    end
    return x.text < y.text
end

-- word 是全小写的输入。返回按好坏排好的 { d = 差几处, weight = 词频, text = 词库里的写法 }
local function suggest(word, two_edits_from)
    local n = #word
    local first = word:sub(1, 1)
    local found = {}
    if n < 3 or n > LONGEST then
        return found
    end
    if n == 3 then
        -- 首字母不动，后两个字母对调
        local s = words[first .. 3]
        local second, third = byte(word, 3), byte(word, 2)
        if s and second ~= third and #s % 12 == 0 then
            for base = 0, #s - 12, 12 do
                if byte(s, base + 2) == second and byte(s, base + 3) == third then
                    found[1] = record(s, base, 3, 1)
                    break
                end
            end
        end
        return found
    end

    local limit = n >= two_edits_from and 2 or 1
    local a = { byte(word, 1, n) }
    local top = rows[0]
    for j = 0, limit do
        top[j] = j
    end
    top[limit + 1] = BIG
    for m = math.max(3, n - limit), n + limit do
        local s = words[first .. m]
        if s then
            scan(s, m, a, n, limit, found)
        end
    end
    table.sort(found, better)
    return found
end

function F.init(env)
    local config = env.engine.schema.config
    env.max = config:get_int('en_spell/max_suggestions') or 3
    env.two_edits_from = config:get_int('en_spell/two_edits_from') or 6
    -- 纯英文方案的候选自带尾空格（见 en_auto_space_filter.lua），建议也照此办理
    env.trailing = config:get_string('en_auto_space/mode') == 'trailing'
end

function F.func(input, env)
    local exact, count = false, 0
    for cand in input:iter() do
        count = count + 1
        if cand.type ~= 'completion' then
            exact = true
        end
        yield(cand)
    end
    if exact or count > FEW or env.max <= 0 then
        return
    end

    -- 只管全小写、或仅首字母大写的纯字母输入。iPhone、NASA 这类写法不猜
    local code = env.engine.context.input
    local capital = code:match('^%u%l+$') ~= nil
    if not capital and not code:match('^%l+$') then
        return
    end

    local found = suggest(code:lower(), env.two_edits_from)
    local limit = env.max
    if count > 0 then
        limit = math.min(limit, 2)
    end
    local tail = env.trailing and ' ' or ''
    local shown = 0
    for _, s in ipairs(found) do
        if shown >= limit then
            break
        end
        if count == 0 or (s.d == 1 and s.weight >= COMMON) then
            if count == 0 and shown == 0 then
                -- 第一个候选是你打的原样，不带尾空格：按空格上屏的结果与没有本组件时相同
                yield(Candidate('raw', 0, #code, code, ''))
            end
            local text = s.text
            if capital then
                text = text:gsub('^%l', string.upper)
            end
            yield(Candidate('spell', 0, #code, text .. tail, ''))
            shown = shown + 1
        end
    end
end

return F
