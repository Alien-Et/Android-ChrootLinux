#!/system/bin/sh
#chroot Ubuntu 26.04.1 LTS 启动脚本

#参数：--no-shell 只挂载并启动 sshd，不进入交互 shell（供 WebUI / 自动化调用）
NO_SHELL=0
for _a in "$@"; do [ "$_a" = "--no-shell" ] && NO_SHELL=1; done

#基础路径
LINUX_DIR=/data/local/linux
mnt=$LINUX_DIR/ubuntu
# 兼容旧目录名（改名前的安装）
if [ ! -d "$mnt" ] && [ -d "$LINUX_DIR/chroot-linux-ubuntu" ]; then
    mnt=$LINUX_DIR/chroot-linux-ubuntu
fi
MODULE_DIR=$(cd "$(dirname "$0")" && pwd)

# 若脚本被拷到 /sdcard 运行，回退到模块目录寻找 functions.sh
if [ ! -f "$MODULE_DIR/functions.sh" ]; then
    for d in /data/adb/modules/ChrootLinux /data/adb/modules_update/ChrootLinux; do
        if [ -f "$d/functions.sh" ]; then MODULE_DIR="$d"; break; fi
    done
fi

#检查路径是否存在
if [ ! -d "$LINUX_DIR" ] || [ ! -d "$mnt" ]; then
    echo "错误: Linux 目录不存在"
    echo "  请先安装 Magisk 模块"
    exit 1
fi

#加载公共函数库
if [ ! -f "$MODULE_DIR/functions.sh" ]; then
    echo "错误: functions.sh 不存在"
    exit 1
fi
. "$MODULE_DIR/functions.sh"

#SSH 端口：安装时随机写入 chroot.conf；缺失则现场随机生成并写回
PORT=$(chroot_port_ensure)

#检测root方式
ROOT_NAME=$(detect_root)
bllog "[*] 检测到Root方式: $ROOT_NAME"

#检测busybox
busybox=$(detect_busybox)
if [ -z "$busybox" ] || [ ! -x "$busybox" ]; then
    bllog "[-] 错误: 未找到可用的busybox"
    bllog "    请确保已安装以下任一root管理器的busybox模块:"
    bllog "    - Magisk: BusyBox for Android-NDK"
    bllog "    - KernelSU: KernelSU Manager 内置"
    bllog "    - APatch: APatch Manager 内置"
    exit 1
fi
bllog "[*] 使用busybox: $busybox"

#禁用休眠
dumpsys deviceidle disable 2>/dev/null
echo "PowerManagerService.noSuspend" > /sys/power/wake_lock

#Sysfile创建
create_sysfiles

#挂载chroot
echo "========================================="
echo "  Linux Chroot 启动中..."
echo "  Root: $ROOT_NAME"
echo "  Rootfs: $mnt"
echo "========================================="
mount_linux_chroot

#导出环境变量
export bin=/system/bin
export mnt=$mnt
PRESERVED_PATH=$PATH
export PATH=/usr/bin:/usr/sbin:/bin:/usr/local/bin:/usr/local/sbin:$bin:$PATH
export TERM=xterm-256color
export HOME=/root
export USER=root
export LOGNAME=root
export ANDROID_DATA=/data
export ANDROID_ROOT=/system
export ANDROID_ART_ROOT=/apex/com.android.art
export ANDROID_RUNTIME_ROOT=/apex/com.android.runtime
export ANDROID_I18N_ROOT=/apex/com.android.i18n
export ANDROID_TZDATA_ROOT=/apex/com.android.tzdata
unset LD_PRELOAD
unset PREFIX

#启动SSH服务 - 直接启动sshd
mkdir -p $mnt/run/sshd 2>/dev/null
mkdir -p $mnt/var/run/sshd 2>/dev/null
chmod 755 $mnt/run/sshd 2>/dev/null
mkdir -p $mnt/var/log 2>/dev/null
mkdir -p $mnt/tmp 2>/dev/null
chmod 1777 $mnt/tmp 2>/dev/null

# chroot 内的统一执行包装：清掉从 Android 继承的 TMPDIR/TMP/TEMP
# （它们指向 /data/user/0/<pkg>/cache，chroot 内不存在），并固定 PATH
_crun() {
    $busybox chroot $mnt /usr/bin/env -i \
        PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
        HOME=/root TERM=dumb TMPDIR=/tmp TMP=/tmp TEMP=/tmp \
        /bin/sh -c "$1"
}

#确保sshd_config正确
if [ -f "$mnt/etc/ssh/sshd_config" ]; then
    grep -q "^Port $PORT" $mnt/etc/ssh/sshd_config || sed -i "s/^#\?Port .*/Port $PORT/" $mnt/etc/ssh/sshd_config
    grep -q "^Port $PORT" $mnt/etc/ssh/sshd_config || echo "Port $PORT" >> $mnt/etc/ssh/sshd_config
    grep -q "^PasswordAuthentication yes" $mnt/etc/ssh/sshd_config || sed -i 's/^#\?PasswordAuthentication .*/PasswordAuthentication yes/' $mnt/etc/ssh/sshd_config
    grep -q "^PermitRootLogin yes" $mnt/etc/ssh/sshd_config || sed -i 's/^#\?PermitRootLogin .*/PermitRootLogin yes/' $mnt/etc/ssh/sshd_config
    # sftp 子系统：缺失则补，重复则去重（重复定义会让 sshd 拒绝启动）
    # 注意 toybox grep 的 BRE 不支持 \+，必须用 grep -E，否则每次都判成「缺失」重复追加
    if grep -qE '^Subsystem[[:space:]]+sftp' $mnt/etc/ssh/sshd_config; then
        if [ "$(grep -cE '^Subsystem[[:space:]]+sftp' $mnt/etc/ssh/sshd_config)" -gt 1 ]; then
            awk '/^Subsystem[[:space:]]+sftp/ { if (seen++) next } { print }' \
                $mnt/etc/ssh/sshd_config > $mnt/etc/ssh/sshd_config.new \
                && mv $mnt/etc/ssh/sshd_config.new $mnt/etc/ssh/sshd_config
            bllog "[*] sshd_config 里 Subsystem sftp 有重复，已去重"
        fi
    else
        echo 'Subsystem sftp /usr/lib/openssh/sftp-server' >> $mnt/etc/ssh/sshd_config
    fi
else
    bllog "[-] 警告: $mnt/etc/ssh/sshd_config 不存在（安装时 openssh-server 可能未配置成功）"
    bllog "[-] 进入 chroot 后执行 set.sh 可补齐，或重装模块"
fi

#生成host keys
if [ ! -f "$mnt/etc/ssh/ssh_host_rsa_key" ]; then
    echo "[*] 生成SSH host keys..."
    _crun "ssh-keygen -A"
fi

# 启动前先做语法自检，把失败原因直接打到日志里
if [ -f "$mnt/etc/ssh/sshd_config" ]; then
    if ! _crun "/usr/sbin/sshd -t" 2>/dev/null; then
        bllog "[-] sshd 配置自检失败，详情："
        _crun "/usr/sbin/sshd -t" 2>&1 | while read -r l; do bllog "    $l"; done
    fi
fi

#先杀掉已有的sshd（killall 不一定存在，用 pkill 兜底）
_crun "pkill -x sshd 2>/dev/null || killall sshd 2>/dev/null" 2>/dev/null
sleep 1

#启动sshd（带重试）
ssh_retries=3
ssh_delay=2
for ssh_i in $(seq 1 $ssh_retries); do
    _crun "/usr/sbin/sshd -D -p $PORT -E /var/log/sshd.log" 2>/dev/null &
    sleep 3

    if _crun "pgrep -x sshd >/dev/null 2>&1 || pgrep sshd >/dev/null 2>&1"; then
        bllog "[+] SSH服务已启动 (端口$PORT)"
        break
    fi

    bllog "[*] 尝试daemon模式启动..."
    _crun "/usr/sbin/sshd -p $PORT -E /var/log/sshd.log" 2>/dev/null
    sleep 3

    if _crun "pgrep -x sshd >/dev/null 2>&1 || pgrep sshd >/dev/null 2>&1"; then
        bllog "[+] SSH服务已启动 (daemon模式, 端口$PORT)"
        break
    fi

    if [ $ssh_i -lt $ssh_retries ]; then
        bllog "[*] SSH启动失败，${ssh_delay}秒后重试 ($ssh_i/$ssh_retries)..."
        sleep $ssh_delay
        ssh_delay=$((ssh_delay * 2))
    else
        bllog "[-] SSH服务启动失败，已重试${ssh_retries}次"
        bllog "[-] 查看日志: cat $mnt/var/log/sshd.log"
        [ -s "$mnt/var/log/sshd.log" ] && tail -20 "$mnt/var/log/sshd.log"
    fi
done

#启动chroot
if [ "$NO_SHELL" = "1" ]; then
    bllog "[*] --no-shell：不进入交互 shell（sshd 已在后台）"
else
    echo ""
    echo "========================================="
    echo "  进入 Linux Shell"
    echo "========================================="
    $busybox chroot $mnt /usr/bin/env su -l
fi

#chroot退出后
sleep 3
unset LD_PRELOAD

#显示IP地址
IP=$(get_device_ip)
if [ -n "$IP" ]; then
    echo ""
    echo "========================================="
    echo "  SSH连接: ssh root@$IP -p $PORT"
    echo "========================================="
fi

#按当前网络刷新模块描述（移动网络=127.0.0.1，局域网=实际 IP）
update_module_desc "$PORT" "$IP"
