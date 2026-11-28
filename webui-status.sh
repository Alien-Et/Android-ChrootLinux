#!/system/bin/sh
# WebUI 状态采集
# KSU 的 ksu.exec 只回传「最后一行」，所以 WEBUI_B64=1 时整段 base64 成单行。
M=/data/adb/modules/ChrootLinux
[ -d "$M" ] || M=/data/adb/modules_update/ChrootLinux

P=$(grep '^PORT=' "$M/chroot.conf" 2>/dev/null | cut -d= -f2)
[ -z "$P" ] && P="?"

W=""
[ -f "$M/chroot-password.txt" ] && W=$(tr -d '\r\n' < "$M/chroot-password.txt" 2>/dev/null)

U=$(grep '^USER=' "$M/chroot.conf" 2>/dev/null | cut -d= -f2)
[ -z "$U" ] && U=root

LAN=""
for d in wlan0 eth0 wlan1; do
    ip=$(ip -4 addr show "$d" 2>/dev/null | awk '/inet /{print $2}' | cut -d/ -f1 | head -1)
    [ -z "$ip" ] && continue
    case "$ip" in
        192.168.*|10.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*) LAN="$ip"; break ;;
    esac
done

R=0
pgrep -f "sshd -D -p" >/dev/null 2>&1 && R=1

N=$(awk 'index($2,"/data/local/linux/ubuntu")==1' /proc/mounts 2>/dev/null | wc -l | tr -d ' ')
[ -z "$N" ] && N=0

OS=""
[ -f /data/local/linux/rootfs-version.txt ] && OS=$(tr -d '\r\n' < /data/local/linux/rootfs-version.txt 2>/dev/null)
[ -z "$OS" ] && [ -r /data/local/linux/ubuntu/etc/os-release ] && OS=$(grep '^PRETTY_NAME=' /data/local/linux/ubuntu/etc/os-release 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"')
[ -z "$OS" ] && OS="未知"

OUT="RUN=$R
PORT=$P
USER=$U
PW=$W
LAN=$LAN
MNT=$N
OS=$OS"

if [ -n "$WEBUI_B64" ]; then
    printf '%s' "$OUT" | base64 | tr -d '\n'
    printf '\n'
else
    printf '%s\n' "$OUT"
fi
