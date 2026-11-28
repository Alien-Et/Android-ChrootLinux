#!/system/bin/sh
# WebUI 读 sshd 日志最近 40 行
# WEBUI_B64=1 时整段 base64 成单行（ksu.exec 只回传最后一行）
L=/data/local/linux/ubuntu/var/log/sshd.log

if [ -f "$L" ]; then
    OUT=$(tail -n 40 "$L" 2>/dev/null)
else
    OUT="（暂无 sshd.log）"
fi
[ -z "$OUT" ] && OUT="（日志为空）"

if [ -n "$WEBUI_B64" ]; then
    printf '%s' "$OUT" | base64 | tr -d '\n'
    printf '\n'
else
    printf '%s\n' "$OUT"
fi
