"""校验并打包公开版配置与羊皮纸皮肤。"""
import argparse
import hashlib
import re
import sys
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

import build_en_spell
from check_skin_config import check, check_source, read

ROOT = Path(__file__).resolve().parents[2]
OWN_PROCESSORS = ("lua_processor@*t9_backspace_guard", "t9_processor", "lua_processor@*en_auto_space_processor")


def version(value):
    if not re.fullmatch(r"\d+\.\d+(?:\.\d+)?", value):
        raise argparse.ArgumentTypeError("版本号格式应为 5.6 或 5.6.1")
    return value


def text(path, content):
    path.write_text(content, encoding="utf-8", newline="\n")


def archive(folder, target, prefix=""):
    for path in folder.rglob("*"):
        relative = path.relative_to(folder)
        if (path.is_symlink() or set(relative.parts) & {"sync", "build", "personal_dict", "test"}
                or path.name.endswith((".gram", ".userdb", ".userdb.txt", ".zip", ".pem", ".key"))
                or path.name in ("installation.yaml", "user.yaml", ".env")):
            raise ValueError(f"公开目录中有非发布文件 {relative}")
    temporary = target.with_suffix(".zip.tmp")
    files = {prefix + p.relative_to(folder).as_posix(): p for p in folder.rglob("*")
             if p.is_file() and not p.is_symlink() and "__pycache__" not in p.parts and not p.name.startswith(".")}
    with ZipFile(temporary, "w", ZIP_DEFLATED) as out:
        for name, path in sorted(files.items()):
            out.write(path, name)
    # 验证每个文件的实际字节，不只检查 zip 能否打开。
    with ZipFile(temporary) as zipped:
        assert zipped.testzip() is None, f"损坏的压缩包 {temporary}"
        for name, path in files.items():
            assert hashlib.sha256(zipped.read(name)).digest() == hashlib.sha256(path.read_bytes()).digest(), name
    temporary.replace(target)
    print(f"PACK {target.relative_to(ROOT)} ({len(files)} files)")


def upstream_processors(schema):
    """上游方案的 engine/processors。雾凇的方案文件里有制表符，PyYAML 读不了，按行取。"""
    lines = schema.read_text(encoding="utf-8").split("\n")
    found = []
    for line in lines[lines.index("  processors:") + 1:]:
        if line.startswith("    - "):
            found.append(line[6:].split("#")[0].strip())
        elif line.strip() and not line.lstrip().startswith("#"):
            break
    return found


def strip_t9(raw):
    skip = False
    lines = []
    for line in raw.splitlines(keepends=True):
        if "T9-ONLY BEGIN" in line:
            skip = True
        if not skip:
            lines.append(line)
        if "T9-ONLY END" in line:
            skip = False
    return "".join(lines)


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--public", required=True, type=version)
    pub = parser.parse_args().public
    for directory in (ROOT / "dist/rime", ROOT / "dist/rime-android"):
        patch = read(directory / "rime_ice.custom.yaml")["patch"]
        if patch.get("drop_words") != []:
            raise ValueError("公开包的过滤列表必须为空")
        raw = (ROOT / "src/patches/rime_ice.custom.yaml").read_text(encoding="utf-8")
        if directory.name == "rime-android":
            raw = strip_t9(raw)
        assert (directory / "rime_ice.custom.yaml").read_text(encoding="utf-8") == raw
        upstream = ROOT / "vendor/rime-ice/cn_dicts"
        dictionaries = {p.name for p in upstream.glob("*.dict.yaml")}
        if not dictionaries or {p.name for p in (directory / "cn_dicts").iterdir() if not p.name.startswith(".")} != dictionaries:
            raise ValueError("词库目录与公开上游不一致")
        for source in upstream.glob("*.dict.yaml"):
            assert (directory / "cn_dicts" / source.name).read_bytes() == source.read_bytes(), source
    # 禁止源码已改但 dist 尚未构建时打出旧包。
    shared = [(ROOT / "src/patches" / name, name) for name in
              ("default.custom.yaml", "melt_eng.custom.yaml")]
    shared += [(source, "lua/" + source.name) for source in (ROOT / "src/lua").glob("*.lua")]
    shared += [(ROOT / "src/en_dicts/en_merged.dict.yaml", "en_dicts/en_merged.dict.yaml"),
               (ROOT / "src/melt_eng.dict.yaml", "melt_eng.dict.yaml"),
               (ROOT / "src/custom_phrase.txt", "custom_phrase.txt")]
    for directory in (ROOT / "dist/rime", ROOT / "dist/rime-android"):
        for source, relative in shared:
            assert (directory / relative).read_bytes() == source.read_bytes(), f"产物落后于源码，请重新构建：{directory / relative}"
        for schema in ("rime_ice", "melt_eng"):
            actual = read(directory / f"{schema}.custom.yaml")["patch"].get("schema/version")
            assert actual == pub, f"公开版号不一致：{schema} 为 {actual}，打包参数为 {pub}"
    # 纠错词表是从英文词库生成的：词库改了没重新生成就拦下来。
    assert build_en_spell.TARGET.read_text(encoding="utf-8") == build_en_spell.render()[0], \
        "lua/en_spell_words.lua 与英文词库不一致，请先运行 src/tools/build_en_spell.py 再重新构建"
    # 处理器是整表重定义的：上游若增删了处理器，这里拦下来，先同步补丁再打包。
    processors = read(ROOT / "src/patches/rime_ice.custom.yaml")["patch"]["engine/processors"]
    assert list(processors[:3]) == list(OWN_PROCESSORS), processors
    assert processors[3:] == upstream_processors(ROOT / "dist/rime/rime_ice.schema.yaml"), \
        "上游的 engine/processors 变了，请先同步 src/patches/rime_ice.custom.yaml 里的整表"
    skin = ROOT / "skin"
    check_source(skin)
    check(ROOT / "dist/rime", skin)
    release = f"# 羊皮纸 {pub}\n\n支持英文拼写建议。默认保留完整词库。安卓配置不含元书专用九宫格处理器。\n"
    for kind, name in (("rime", "rime-config"), ("rime-android", "rime-android")):
        directory = ROOT / "dist" / kind
        text(directory / "RELEASE.md", release)
        archive(directory, ROOT / "dist" / f"{name}-V{pub}.zip")
    archive(skin, ROOT / "dist" / f"parchment-skin-V{pub}.zip", prefix="中英双打羊皮纸/")


if __name__ == "__main__":
    main()
