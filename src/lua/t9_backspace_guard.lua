-- 26 键打字时，把退格从元书的 t9_processor 手里接过来
--
-- 【毛病】九宫格并入 rime_ice 之后（5.0），t9_processor 对 26 键同样生效。它把输入框
-- 里的字母一律看成「九宫格上从拼音栏选定的拼音」，按退格时先撤销选定 —— 把字母
-- 还原成键位数字。于是 26 键上打 surprise 再按退格，输入变成 78777473，整串按九宫格
-- 重新解读：候选全是中文，预编辑区显示 ruqsshsd（「如前所述」ru q s sh，再加 s d）。
-- 你打对的字母一个都没留下。
--
-- 【做法】排在 t9_processor 前面。这一段输入里没按过数字键（= 是 26 键打出来的），
-- 退格就在这里处理掉，不再往下传；处理方式照抄 librime express_editor 的退格。
-- 按过数字键的输入（九宫格）原样交给 t9_processor，包括它「撤销拼音选定」的那一步。
--
-- 没挂 t9_processor 的地方（安卓、电脑端）本组件整个不工作，退格仍由 librime 自己处理。
--
-- 挂法：engine/processors 里排在 t9_processor 之前  - lua_processor@*t9_backspace_guard

local P = {}

local BACKSPACE = 0xff08

local function has_t9_processor(config)
    local list = config:get_list('engine/processors')
    if not list then
        return false
    end
    for i = 0, list.size - 1 do
        if list:get_value_at(i).value == 't9_processor' then
            return true
        end
    end
    return false
end

function P.init(env)
    env.active = has_t9_processor(env.engine.schema.config)
    -- 这一段输入里按过数字键。从拼音栏选定拼音后输入框里可以一个数字都不剩，
    -- 所以不能只看输入框当前的内容
    env.digits = false
end

function P.func(key, env)
    if not env.active or key:release() then
        return 2
    end
    local ctx = env.engine.context
    local keycode = key.keycode

    if not ctx:is_composing() then
        env.digits = false
    end
    if keycode >= 0x30 and keycode <= 0x39 then
        env.digits = true
        return 2
    end

    if keycode ~= BACKSPACE or key:shift() or key:ctrl() or key:alt() or key:super() then
        return 2
    end
    if env.digits or not ctx:is_composing() or ctx.input:find('%d') then
        return 2
    end

    -- 与 express_editor 的退格同一顺序：先撤回上一次选词，否则删光标前一个字符
    if not ctx:reopen_previous_selection() then
        if ctx:pop_input(1) then
            ctx:reopen_previous_segment()
        end
    end
    return 1
end

return P
