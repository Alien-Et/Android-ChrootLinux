#!/system/bin/sh
# WebUI 列目录：每项 perms|size|mtime|path，一行一项
# WEBUI_B64=1 时整段 base64 成单行（ksu.exec 只回传最后一行）
# 最多 400 项，避免超大目录把 ksu.exec 输出撑爆
p="$1"
[ -z "$p" ] && p=/data/local/linux/ubuntu

if [ ! -d "$p" ]; then
    OUT="ERR=不是目录或不存在: $p"
else
    OUT=$(find "$p" -maxdepth 1 -mindepth 1 2>/dev/null | head -400 | while IFS= read -r f; do
        stat -c '%A|%s|%y|%n' "$f" 2>/dev/null
    done)
fi

if [ -n "$WEBUI_B64" ]; then
    printf '%s' "$OUT" | base64 | tr -d '\n'
    printf '\n'
else
    printf '%s\n' "$OUT"
fi
