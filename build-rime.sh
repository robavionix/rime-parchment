#!/usr/bin/env bash
# 组装 Rime 配置：干净上游雾凇 + 本项目补丁 - 无用文件
#
# 用法:
#   ./build-rime.sh            iOS 元书版  → dist/rime
#   ./build-rime.sh android    安卓版      → dist/rime-android
#
# 5.0 起不再有独立的 t9 方案：九宫格与 26 键共用 rime_ice
# （见 src/patches/rime_ice.custom.yaml 末尾）。
#
# 安卓版会剥离 rime_ice.custom.yaml 里 T9-ONLY 标记之间的内容：那几段依赖
# `t9_processor`，是仓/元书编译进 App 的原生组件，不属于 librime，安卓端
# 加载会失败。剥离后安卓拿到的是一份纯 26 键配置。
set -euo pipefail
cd "$(dirname "$0")"

TARGET="${1:-ios}"
case "$TARGET" in
  ios|android) ;;
  *) echo "错误：目标只能是 ios 或 android：$TARGET" >&2; exit 2 ;;
esac
if [ "$TARGET" = "android" ]; then
  OUT=dist/rime-android
else
  OUT=dist/rime
fi
# 先检查构建输入，缺文件时保留上一次可用产物。
for required in vendor/rime-ice/rime_ice.schema.yaml \
                vendor/rime-ice/melt_eng.schema.yaml \
                src/melt_eng.dict.yaml src/en_dicts/en_merged.dict.yaml \
                src/custom_phrase.txt src/patches/default.custom.yaml \
                src/patches/melt_eng.custom.yaml src/patches/rime_ice.custom.yaml \
                src/lua/en_auto_space_processor.lua src/lua/en_auto_space_filter.lua \
                src/lua/t9_backspace_guard.lua \
                src/lua/en_spell_filter.lua src/lua/en_spell_words.lua \
                src/lua/drop_words_filter.lua; do
  if [ ! -f "$required" ]; then
    echo "错误：缺少构建输入 $required（原产物未改动）" >&2
    exit 1
  fi
done
rm -rf "$OUT"
mkdir -p "$OUT"

echo "[1/4] 复制上游雾凇基底"
cp -r vendor/rime-ice/. "$OUT/"
rm -rf "$OUT/build" "$OUT/.git" "$OUT/.github"
find "$OUT" -name .DS_Store -delete

echo "[2/4] 精简无用文件"
# ── 其它平台的界面配置（本项目只面向 iOS 元书）──
rm -f  "$OUT/squirrel.yaml"          # macOS 鼠须管
rm -f  "$OUT/weasel.yaml"            # Windows 小狼毫
# ── 双拼方案（本项目用全拼）──
rm -f  "$OUT"/double_pinyin*.schema.yaml
rm -f  "$OUT"/en_dicts/cn_en_abc.txt \
       "$OUT"/en_dicts/cn_en_double_pinyin.txt \
       "$OUT"/en_dicts/cn_en_flypy.txt \
       "$OUT"/en_dicts/cn_en_jiajia.txt \
       "$OUT"/en_dicts/cn_en_mspy.txt \
       "$OUT"/en_dicts/cn_en_sogou.txt \
       "$OUT"/en_dicts/cn_en_ziguang.txt
# ── 部件拆字（反查 + 辅码）：源 2.1M，编译产物约 5.8M，用户确认不需要 ──
rm -f  "$OUT/radical_pinyin.dict.yaml" "$OUT/radical_pinyin.schema.yaml"
rm -f  "$OUT/lua/search.lua"
# ── 已合并进 en_merged 的英文分表 ──
rm -f  "$OUT/en_dicts/en.dict.yaml" "$OUT/en_dicts/en_ext.dict.yaml"
# ── 文档与素材（1.3 MB 截图，输入法运行不需要）──
rm -rf "$OUT/others"
rm -f  "$OUT/README.md" "$OUT/AGENTS.md" "$OUT/recipe.yaml"
# LICENSE 保留：雾凇为 GPLv3，署名与许可须随分发保留

echo "[3/4] 覆盖 / 追加本项目文件"
cp src/melt_eng.dict.yaml          "$OUT/"           # 覆盖：改挂 en_merged
cp src/en_dicts/en_merged.dict.yaml "$OUT/en_dicts/" # 新增：合并英文词库
cp src/custom_phrase.txt           "$OUT/"           # 覆盖：上游那份是其作者的个人示例（i → 一 等），会盖掉英文单词
cp src/lua/*.lua                   "$OUT/lua/"       # 新增：本项目自己的 Lua 组件（英文单词间自动补空格）
# 中文词库用上游原样的 rime_ice.dict.yaml，不另挂词库。
# 想挂自己的：建一份 cn_dicts/xxx.dict.yaml，再覆盖 rime_ice.dict.yaml，把它加进
# import_tables **最上面**（重复词条以最上面的权重为准）。两点要守住，否则会出怪事：
#   · 权重给 1000 左右。上游 ext / tencent 全是 100，给 100 等于没有排序依据
#   · 编码里的拉丁字母一律大写（t分布 → T fen bu）。小写的非拼音「音节」会让
#     同名简拼整个失效：一条 t fen bu 就能让单按 t 没有候选
cp src/patches/melt_eng.custom.yaml "$OUT/"
cp src/patches/default.custom.yaml  "$OUT/"

# 不在构建时修改上游词库。可选过滤仅作用于本地候选。
# t9 方案已废弃（5.0），其文件不再随包分发
rm -f "$OUT/t9.schema.yaml" "$OUT/lua/t9_preedit.lua"

if [ "$TARGET" = "android" ]; then
  # 剥离 T9-ONLY 段：t9_processor 等元书原生能力，librime 没有
  sed '/T9-ONLY BEGIN/,/T9-ONLY END/d'       src/patches/rime_ice.custom.yaml > "$OUT/rime_ice.custom.yaml"
else
  cp src/patches/rime_ice.custom.yaml "$OUT/"
fi

echo "[4/4] 统计"
printf '  产物目录 %s\n' "$OUT"
printf '  总体积   %s\n' "$(du -sh "$OUT" | cut -f1)"
printf '  文件数   %s\n' "$(find "$OUT" -type f | wc -l)"
echo
echo "  精简对比："
printf '    上游 %s / %s 文件\n' "$(du -sh vendor/rime-ice | cut -f1)" "$(find vendor/rime-ice -type f | wc -l)"
printf '    产物 %s / %s 文件\n' "$(du -sh "$OUT" | cut -f1)" "$(find "$OUT" -type f | wc -l)"
