"""从英文词库生成纯英文键盘的纠错目标词表 src/lua/en_spell_words.lua。

    python src/tools/build_en_spell.py            生成
    python src/tools/build_en_spell.py --check    只核对现有文件是否与词库一致（打包前用）

英文词库（src/en_dicts/en_merged.dict.yaml）变了就要重新生成。不需要别的素材。

收哪些词：纯字母、编码就是它本身的词条（不收别名：Feb → February、dont → don't），
三个字母以上。同一个词大小写不同只留权重最高的那个写法。
按「首字母 + 长度」分桶，桶内按字母序，每条记录等宽：

    小写的词 空格 词库里的写法 空格 三位权重 换行        （词长 m 时共 2m + 6 字节）

lua/en_spell_filter.lua 只比对首字母相同、长度相近的桶，并且直接按字节在这些长字符串上
读，不把词拆出来建表（原因写在那个文件开头）。字母序让共用前缀的词挨在一起，前缀只算一遍。
"""
import collections
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "src/en_dicts/en_merged.dict.yaml"
TARGET = ROOT / "src/lua/en_spell_words.lua"
MIN_LENGTH = 3


def words():
    best = {}
    body = False
    for line in SOURCE.read_text(encoding="utf-8").split("\n"):
        if line == "...":
            body = True
            continue
        if not body or not line or line.startswith("#"):
            continue
        text, code, weight = line.split("\t")
        if len(text) < MIN_LENGTH or not re.fullmatch(r"[A-Za-z]+", text) or text.lower() != code.lower():
            continue
        key, weight = text.lower(), int(weight)
        # 权重相同时取小写的写法（字典序靠后），结果与词库里的先后无关
        if key not in best or (weight, text) > (best[key][1], best[key][0]):
            best[key] = (text, weight)
    return best


def render():
    buckets = collections.defaultdict(list)
    for key, (text, weight) in words().items():
        buckets[f"{key[0]}{len(key)}"].append((key, text, weight))
    out = ["-- 纯英文键盘的纠错目标词表，供 en_spell_filter.lua 使用。",
           "-- 由 src/tools/build_en_spell.py 从 en_dicts/en_merged.dict.yaml 生成，请勿手工编辑。",
           "-- 键是「首字母 + 长度」；值里每行一条等宽记录「小写的词 词库里的写法 三位权重」，按字母序。",
           "return {"]
    for name in sorted(buckets, key=lambda n: (n[0], int(n[1:]))):
        out.append(f"{name} = [[")
        for key, text, weight in sorted(buckets[name]):
            assert len(text) == len(key) and 0 <= weight <= 999, (text, weight)
            out.append(f"{key} {text} {weight:03d}")
        out.append("]],")
    out.append("}")
    return "\n".join(out) + "\n", sum(len(b) for b in buckets.values()), len(buckets)


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    content, count, groups = render()
    if "--check" in sys.argv[1:]:
        current = TARGET.read_text(encoding="utf-8") if TARGET.is_file() else ""
        if current != content:
            sys.exit(f"{TARGET.relative_to(ROOT)} 与英文词库不一致，请重新运行 build_en_spell.py")
        print(f"PASS 纠错词表与英文词库一致（{count} 个词，{groups} 个桶）")
        return
    TARGET.write_text(content, encoding="utf-8", newline="\n")
    print(f"WROTE {TARGET.relative_to(ROOT)}：{count} 个词，{groups} 个桶，{len(content.encode('utf-8')) / 1024:.0f} KB")


if __name__ == "__main__":
    main()
