#!/system/bin/sh
# WebUI 刷新 module.prop 描述（IP:端口 + 密码）
# WEBUI_B64=1 时输出单行 base64（ksu.exec 只回传最后一行）
M=/data/adb/modules/ChrootLinux
[ -d "$M" ] || M=/data/adb/modules_update/ChrootLinux

P=$(grep '^PORT=' "$M/chroot.conf" 2>/dev/null | cut -d= -f2)
W=""
[ -f "$M/chroot-password.txt" ] && W=$(tr -d '\r\n' < "$M/chroot-password.txt" 2>/dev/null)

LAN=""
for d in wlan0 eth0 wlan1; do
    ip=$(ip -4 addr show "$d" 2>/dev/null | awk '/inet /{print $2}' | cut -d/ -f1 | head -1)
    [ -z "$ip" ] && continue
    case "$ip" in
        192.168.*|10.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*) LAN="$ip"; break ;;
    esac
done

if [ -n "$LAN" ]; then I="$LAN"; T="局域网"; else I="127.0.0.1"; T="仅本机"; fi

OS=""
[ -f /data/local/linux/rootfs-version.txt ] && OS=$(tr -d '\r\n' < /data/local/linux/rootfs-version.txt 2>/dev/null)
[ -z "$OS" ] && [ -f "$M/rootfs-version.txt" ] && OS=$(tr -d '\r\n' < "$M/rootfs-version.txt" 2>/dev/null)
[ -z "$OS" ] && [ -r /data/local/linux/ubuntu/etc/os-release ] && OS=$(grep '^PRETTY_NAME=' /data/local/linux/ubuntu/etc/os-release 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"')
[ -z "$OS" ] && OS="Ubuntu 26.04.1 LTS arm64"

sed -i '/^description=/d' "$M/module.prop" 2>/dev/null
echo "description=连接$I:$P($T),用户root,密码:$W［$OS］" >> "$M/module.prop"

OUT="DESC=$I:$P($T)
LAN=$LAN
PORT=$P"

if [ -n "$WEBUI_B64" ]; then
    printf '%s' "$OUT" | base64 | tr -d '\n'
    printf '\n'
else
    printf '%s\n' "$OUT"
fi
