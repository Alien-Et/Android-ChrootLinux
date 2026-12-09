#!/system/bin/sh
# ChrootLinux 卸载脚本
# Magisk / KernelSU / APatch 在移除模块前自动执行，不需要手动运行。
#
# 默认行为：卸载时只删除 rootfs（/data/local/linux/ubuntu 及旧目录名），
# 保留外面的持久目录与备份：
#   /data/local/linux/{root_home,workspace,usr_local,opt,etc_ssh,bak}
# 绝不删除 sdcard 用户数据（/data/media/0 等）。
#
# 执行顺序（必须先卸挂载、再删目录）：
#   1) 终止 chroot 内所有进程
#   2) 卸载 chroot 的宿主挂载（/dev、/proc、/sys、/system、/vendor、/data/*、
#      /sdcard、/storage/emulated/0、四个持久区…）
#   3) 按 /proc/mounts 兜底清理残留，确认目标 rootfs 下 0 挂载
#   4) 0 残留才删 rootfs；有任何残留就拒绝删除
#   5) 清理安装/回滚临时目录与 rootfs 版本记录
#
# 为什么必须先卸挂载：bind 挂载还在时 rm -rf 会穿透到宿主，
# 把 /data/data、/system、/sdcard 当成 rootfs 子目录处理（历史上翻过车）。
#
# 想保留 rootfs（只卸模块、不动系统）：
#   touch /data/adb/modules/ChrootLinux/.keep_rootfs_on_uninstall
# 或手动执行：sh uninstall.sh --keep-rootfs

MODDIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
[ -n "$MODDIR" ] || MODDIR=/data/adb/modules/ChrootLinux
# 脚本可能被拷到别处执行，回退到模块安装目录找 functions.sh
for _d in "$MODDIR" /data/adb/modules/ChrootLinux /data/adb/modules_update/ChrootLinux; do
    [ -f "$_d/functions.sh" ] && { MODDIR=$_d; break; }
done

LINUX_DIR=/data/local/linux
LOGF=/data/local/tmp/chrootlinux-uninstall.log

# 是否保留 rootfs：默认删除（只删根，保留持久目录与备份）
KEEP_ROOTFS=0
[ -f "$MODDIR/.keep_rootfs_on_uninstall" ] && KEEP_ROOTFS=1
for _a in "$@"; do [ "$_a" = "--keep-rootfs" ] && KEEP_ROOTFS=1; done

log() {
    _line="$(date '+%Y-%m-%d %H:%M:%S') $*"
    echo "$_line"
    echo "$_line" >> "$LOGF" 2>/dev/null
}

mkdir -p /data/local/tmp 2>/dev/null
: > "$LOGF" 2>/dev/null
log "=== ChrootLinux 卸载开始 ==="

# ---------- busybox 与公共函数 ----------
busybox=""
if [ -f "$MODDIR/functions.sh" ]; then
    . "$MODDIR/functions.sh"
    busybox=$(detect_busybox)
fi
if [ -z "$busybox" ] || [ ! -x "$busybox" ]; then
    for _bb in /data/adb/magisk/busybox /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox; do
        [ -x "$_bb" ] && { busybox=$_bb; break; }
    done
fi
if [ -z "$busybox" ]; then
    busybox=$(command -v busybox 2>/dev/null)
fi
if [ -n "$busybox" ] && [ -x "$busybox" ]; then
    log "[*] busybox: $busybox"
else
    busybox=""
    log "[!] 未找到 busybox，改用系统 umount"
fi

do_umount() {
    if [ -n "$busybox" ]; then
        "$busybox" umount "$@" 2>/dev/null
    else
        umount "$@" 2>/dev/null
    fi
}

# 按挂载表把某目录下的挂载按深度逆序卸掉（functions.sh 不可用时的兜底）
unmount_tree() {
    _base="$1"
    _round=0
    [ -d "$_base" ] || return 0
    while [ "$_round" -lt 3 ]; do
        _list=$(awk -v p="$_base" 'index($2, p) == 1 { print length($2), $2 }' /proc/mounts 2>/dev/null \
            | sort -rn | cut -d' ' -f2-)
        [ -z "$_list" ] && break
        echo "$_list" | while read -r _mp; do
            do_umount "$_mp" || do_umount -l "$_mp"
        done
        _round=$((_round + 1))
    done
}

# 统计某路径下（含自身）的挂载数，按路径边界匹配，避免 ubuntu 命中 ubuntu-xxx
mounts_under() {
    awk -v p="$1" '
        $2 == p || index($2, p "/") == 1 { n++ }
        END { print n + 0 }
    ' /proc/mounts 2>/dev/null
}

# ---------- 1) 终止 chroot 进程 ----------
# 用 shell 内建 test -ef 比较 dev+inode：逐个 readlink/stat 都要 fork，
# 958 个进程实测 10 秒；内建 -ef 是毫秒级（与 webui-procs.sh 同款）
stop_chroot_procs() {
    _m="$1"
    _killed=0
    _has_ef=0
    [ "/proc/$$/root" -ef "/" ] 2>/dev/null && _has_ef=1
    if [ "$_has_ef" = "1" ]; then
        for _p in /proc/[0-9]*; do
            _pid=${_p#/proc/}
            [ "$_pid" = "$$" ] && continue
            if [ "$_p/root" -ef "$_m" ] 2>/dev/null; then
                kill -9 "$_pid" 2>/dev/null && _killed=$((_killed + 1))
            fi
        done
    else
        # test 不支持 -ef 时退回 readlink
        for _p in /proc/[0-9]*; do
            _pid=${_p#/proc/}
            [ "$_pid" = "$$" ] && continue
            _root=$(readlink "$_p/root" 2>/dev/null) || continue
            case "$_root" in
                "$_m"|"$_m"/*|"$_m (deleted)")
                    kill -9 "$_pid" 2>/dev/null && _killed=$((_killed + 1))
                    ;;
            esac
        done
    fi
    [ "$_killed" != "0" ] && log "[*] $_m: 终止 $_killed 个 chroot 进程"
    return 0
}

# ---------- 2) 卸载挂载 ----------
unmount_all_for() {
    _m="$1"
    if [ -n "$busybox" ] && type unmount_linux_chroot >/dev/null 2>&1; then
        mnt="$_m"
        unmount_linux_chroot 2>&1 | while read -r _l; do log "    $_l"; done
        unmount_leftover_mounts "$_m"
    else
        unmount_tree "$_m"
    fi
}

_roots=""
for _m in "$LINUX_DIR/ubuntu" "$LINUX_DIR/chroot-linux-ubuntu"; do
    [ -d "$_m" ] && _roots="$_roots $_m"
done
if [ -z "$_roots" ]; then
    log "[*] 未发现 rootfs 目录，跳过进程清理与挂载卸载"
else
    for _m in $_roots; do
        log "[*] 停止 chroot: $_m"
        stop_chroot_procs "$_m"
    done
    # 等进程退出、释放挂载引用
    sleep 1
    for _m in $_roots; do
        log "[*] 卸载宿主挂载: $_m"
        unmount_all_for "$_m"
    done
fi

# ---------- 3) 兜底清理 + 校验残留 ----------
log "[*] 按挂载表兜底清理残留…"
if [ -n "$busybox" ] && type unmount_leftover_mounts >/dev/null 2>&1; then
    unmount_leftover_mounts "$LINUX_DIR"
else
    unmount_tree "$LINUX_DIR"
fi

_left=$(mounts_under "$LINUX_DIR")
_i=0
while [ "$_left" != "0" ] && [ "$_i" -lt 3 ]; do
    log "[!] 仍有 $_left 个挂载点，重试 ($((_i + 1))/3)…"
    sleep 1
    if [ -n "$busybox" ] && type unmount_leftover_mounts >/dev/null 2>&1; then
        unmount_leftover_mounts "$LINUX_DIR"
    else
        unmount_tree "$LINUX_DIR"
    fi
    _left=$(mounts_under "$LINUX_DIR")
    _i=$((_i + 1))
done

if [ "$_left" != "0" ]; then
    log "[!] 警告: 仍有 $_left 个挂载点未卸载："
    awk -v p="$LINUX_DIR" '
        $2 == p || index($2, p "/") == 1 { print "      " $2 }
    ' /proc/mounts 2>/dev/null | while read -r _l; do log "$_l"; done
    log "[!] 为保护宿主数据，本次不删除任何 rootfs"
else
    log "[+] 挂载已全部清理"
fi

# ---------- 4) 删除 rootfs（只删根） ----------
if [ "$KEEP_ROOTFS" = "1" ]; then
    log "[*] 按要求保留 rootfs：$LINUX_DIR/ubuntu"
    log "[*] 持久目录与备份同样保留"
elif [ "$_left" != "0" ]; then
    log "[!] rootfs 已保留（卸载不完整，见上方残留挂载）"
else
    for _r in "$LINUX_DIR/ubuntu" "$LINUX_DIR/chroot-linux-ubuntu"; do
        [ -d "$_r" ] || continue
        # 删除前再针对 sdcard / 持久区做一次定向卸载，双保险
        for _sm in "$_r/storage/emulated/0" "$_r/sdcard" "$_r/external_sd" \
                   "$_r/root" "$_r/workspace" "$_r/usr/local" "$_r/opt"; do
            do_umount "$_sm" || do_umount -l "$_sm"
        done
        if [ "$(mounts_under "$_r")" != "0" ]; then
            log "[!] $_r 下仍有挂载，跳过删除（防止穿透到 sdcard/持久区）"
            continue
        fi
        log "[*] 删除 rootfs: $_r"
        rm -rf "$_r" 2>/dev/null
        if [ -d "$_r" ]; then
            log "[!] 删除未完成: $_r"
        else
            log "[+] 已删除: $_r"
        fi
    done

    # 根相关的记录与安装/回滚临时目录（不属于用户数据）
    rm -rf "$LINUX_DIR/.rootfs_stage" "$LINUX_DIR/.rollback_stage" 2>/dev/null
    rm -rf "$LINUX_DIR"/.ubuntu-old.* 2>/dev/null
    rm -f "$LINUX_DIR/.rootfs-bak.log" "$LINUX_DIR/rootfs-version.txt" 2>/dev/null
    rm -f "$LINUX_DIR/.install-mode" "$LINUX_DIR/.no_auto_stop" 2>/dev/null
    log "[*] 已清理安装/回滚临时文件"

    log "[*] 持久目录已保留：$LINUX_DIR/{root_home,workspace,usr_local,opt,etc_ssh,bak}"
    log "[*] sdcard 用户数据未触碰"
fi

# ---------- 5) 清理通用临时文件 ----------
rm -f /data/local/tmp/rootfs-bak.log /data/local/tmp/rootfs-bak.size /data/local/tmp/rootfs-bak.prog 2>/dev/null
log "[*] 已清理临时文件"

log "=== ChrootLinux 卸载结束 ==="
exit 0
