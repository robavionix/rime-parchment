-- 按本地 drop_words 列表隐藏包含指定字样的候选。空列表保留全部候选。
local F = {}

function F.init(env)
    env.words = {}
    local list = env.engine.schema.config:get_list('drop_words')
    if list then
        for i = 0, list.size - 1 do
            local word = list:get_value_at(i).value
            if word and word ~= '' then
                env.words[#env.words + 1] = word
            end
        end
    end
end

function F.func(input, env)
    local words = env.words
    local n = #words
    for cand in input:iter() do
        local text = cand.text
        local hit = false
        for i = 1, n do
            if text:find(words[i], 1, true) then
                hit = true
                break
            end
        end
        if not hit then
            yield(cand)
        end
    end
end

return F
