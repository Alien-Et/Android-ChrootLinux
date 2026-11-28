#!/system/bin/sh
# WebUI 列出所有 chroot 相关挂载点
# 每项：相对路径|fstype|设备，一行一项
# WEBUI_B64=1 时整段 base64 成单行（ksu.exec 只回传最后一行）
BASE=/data/local/linux/ubuntu

OUT=$(awk -v base="$BASE" '
    index($2, base) == 1 {
        p = $2
        sub("^" base, "", p)
        if (p == "") p = "/"
        printf "%s|%s|%s\n", p, $3, $1
    }
' /proc/mounts 2>/dev/null | sort)

CNT=$(printf '%s\n' "$OUT" | grep -c . 2>/dev/null)
[ -z "$CNT" ] && CNT=0

OUT="COUNT=$CNT
$OUT"

if [ -n "$WEBUI_B64" ]; then
    printf '%s' "$OUT" | base64 | tr -d '\n'
    printf '\n'
else
    printf '%s\n' "$OUT"
fi
