#!/system/bin/sh
# 兼容入口：WebUI 继续调用 webui-baks.sh，实际逻辑在公共 rootfs-bak.sh
M=/data/adb/modules/ChrootLinux
[ -d "$M" ] || M=/data/adb/modules_update/ChrootLinux
exec "$M/rootfs-bak.sh" --webui "$@"
