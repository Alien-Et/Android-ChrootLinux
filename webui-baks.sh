#!/system/bin/sh
# WebUI RootFS 备份管理：list / delete:<name> / rollback:<name>
M=/data/adb/modules/ChrootLinux
[ -d "$M" ] || M=/data/adb/modules_update/ChrootLinux
LINUX_DIR=/data/local/linux
BAK_DIR="$LINUX_DIR/bak"
MNT="$LINUX_DIR/ubuntu"
rootfs_name=ubuntu
OUT=""
busybox=""

for bb in /data/adb/ksu/bin/busybox /data/adb/magisk/busybox /data/adb/ap/bin/busybox; do
    [ -x "$bb" ] && busybox="$bb" && break
done
[ -z "$busybox" ] && busybox=$(command -v busybox 2>/dev/null)

emit() {
    if [ -n "$WEBUI_B64" ]; then
        printf '%s\n' "$OUT" | base64 | tr -d '\n'
        printf '\n'
    else
        printf '%s\n' "$OUT"
    fi
}

die() {
    OUT="ERR=$1"
    emit
    exit 0
}

valid_name() {
    local n="$1"
    case "$n" in
        */*|..*) return 1 ;;
        ubuntu-*.tar.xz|ubuntu-*.tar.gz|pre-rollback-*.tar.xz|pre-rollback-*.tar.gz) return 0 ;;
        *) return 1 ;;
    esac
}

read_label() {
    local n="$1" v=""
    [ -f "$BAK_DIR/$n.version" ] && v=$(tr -d '\r\n' < "$BAK_DIR/$n.version" 2>/dev/null)
    [ -n "$v" ] && { printf '%s' "$v"; return 0; }
    case "$n" in
        ubuntu-24*) printf 'Ubuntu 24.04 LTS arm64' ;;
        ubuntu-26*) printf 'Ubuntu 26.04 LTS arm64' ;;
        *) printf '未知版本' ;;
    esac
}

current_label() {
    local v=""
    if [ -r "$MNT/etc/os-release" ]; then
        v=$(grep '^PRETTY_NAME=' "$MNT/etc/os-release" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"')
    fi
    [ -z "$v" ] && v=$(tr -d '\r\n' < "$LINUX_DIR/rootfs-version.txt" 2>/dev/null)
    case "$v" in
        *arm64*) printf '%s' "$v" ;;
        *) printf '%s arm64' "$v" ;;
    esac
}

stop_and_unmount() {
    local p root pid round mp
    for p in /proc/[0-9]*; do
        root=$(readlink "$p/root" 2>/dev/null) || continue
        case "$root" in
            "$MNT"|"$MNT"/*)
                pid=${p##*/}
                [ "$pid" = "$$" ] && continue
                kill -9 "$pid" 2>/dev/null
                ;;
        esac
    done
    sleep 1 2>/dev/null || true
    round=0
    while [ "$round" -lt 5 ]; do
        mp=$(awk -v p="$MNT" 'index($2,p)==1 { print length($2), $2 }' /proc/mounts 2>/dev/null | sort -rn | cut -d' ' -f2-)
        [ -z "$mp" ] && break
        printf '%s\n' "$mp" | while read -r m; do
            umount -l "$m" 2>/dev/null || umount "$m" 2>/dev/null
        done
        round=$((round + 1))
    done
    awk -v p="$MNT" 'index($2,p)==1 { n++ } END { print n+0 }' /proc/mounts 2>/dev/null
}

backup_current() {
    local label ts name
    [ -d "$MNT/usr/bin" ] || return 0
    mkdir -p "$BAK_DIR" 2>/dev/null || return 1
    label=$(current_label | sed 's/[^A-Za-z0-9._-]/_/g')
    ts=$(date +%Y%m%d-%H%M%S)
    name="pre-rollback-$label-$ts.tar.gz"
    if [ -n "$busybox" ]; then
        PATH="/system/bin:$PATH" "$busybox" tar -czf "$BAK_DIR/$name" -C "$LINUX_DIR" "$rootfs_name" 2>/dev/null || return 1
    else
        PATH="/system/bin:$PATH" tar -czf "$BAK_DIR/$name" -C "$LINUX_DIR" "$rootfs_name" 2>/dev/null || return 1
    fi
    printf '%s\n' "$(current_label)" > "$BAK_DIR/$name.version" 2>/dev/null
    printf '%s' "$name"
}

ACTION="${1:-list}"
case "$ACTION" in
    list)
        mkdir -p "$BAK_DIR" 2>/dev/null
        OUT="EMPTY=1"
        for f in "$BAK_DIR"/*.tar.xz "$BAK_DIR"/*.tar.gz; do
            [ -f "$f" ] || continue
            n=${f##*/}
            v=$(read_label "$n")
            s=$(wc -c < "$f" 2>/dev/null | tr -d ' ')
            if [ "$OUT" = "EMPTY=1" ]; then OUT="BAK=$n|$v|$s"; else OUT="$OUT
BAK=$n|$v|$s"; fi
        done
        emit
        ;;
    delete:*)
        n=${ACTION#delete:}
        valid_name "$n" || die "非法备份名"
        [ -f "$BAK_DIR/$n" ] || die "备份不存在"
        rm -f "$BAK_DIR/$n" "$BAK_DIR/$n.version" 2>/dev/null
        OUT="OK=已删除 $n"
        emit
        ;;
    rollback:*)
        n=${ACTION#rollback:}
        valid_name "$n" || die "非法备份名"
        [ -f "$BAK_DIR/$n" ] || die "备份不存在"
        left=$(stop_and_unmount)
        [ "$left" = "0" ] || die "仍有 $left 个挂载点未卸载，回滚中止"
        saved=$(backup_current) || die "回滚前备份当前 rootfs 失败"
        [ -n "$saved" ] && OUT="INFO=已备份当前 rootfs：$saved"
        STAGE="$LINUX_DIR/.rollback_stage"
        rm -rf "$STAGE" 2>/dev/null
        mkdir -p "$STAGE" 2>/dev/null || die "无法创建回滚暂存目录"
        if [ -n "$busybox" ]; then
            "$busybox" tar -xf "$BAK_DIR/$n" -C "$STAGE" 2>/dev/null || die "备份解压失败"
        else
            tar -xf "$BAK_DIR/$n" -C "$STAGE" 2>/dev/null || die "备份解压失败"
        fi
        [ -d "$STAGE/$rootfs_name/usr/bin" ] || die "备份结构异常"
        rm -rf "$MNT" 2>/dev/null || die "旧 rootfs 删除失败"
        mv "$STAGE/$rootfs_name" "$MNT" 2>/dev/null || die "备份恢复失败"
        rm -rf "$STAGE" 2>/dev/null
        v=$(read_label "$n")
        [ -z "$v" ] && v=$(current_label)
        printf '%s\n' "$v" > "$LINUX_DIR/rootfs-version.txt" 2>/dev/null
        sh "$M/webui-desc.sh" >/dev/null 2>&1 || true
        OUT="${OUT}
OK=已回滚到 $n"
        emit
        ;;
    *)
        die "未知操作"
        ;;
esac
