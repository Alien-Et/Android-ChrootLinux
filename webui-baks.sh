#!/system/bin/sh
# 兼容入口：WebUI 继续调用 webui-baks.sh，实际逻辑在公共 rootfs-bak.sh
M=/data/adb/modules/ChrootLinux
[ -d "$M" ] || M=/data/adb/modules_update/ChrootLinux
# 用 sh 拉起不依赖执行位：zip 内脚本权限是 644，靠安装时 set_perm 修正，
# 手动解压/覆盖部署时也能跑
exec sh "$M/rootfs-bak.sh" --webui "$@"
