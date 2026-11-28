echo "一键网络修复，ssh重置"

echo "nameserver 223.5.5.5" > /etc/resolv.conf
echo "nameserver 8.8.8.8" >> /etc/resolv.conf

horo=root
# 端口以现有 sshd_config 为准（安装时随机生成），取不到才现场随机
port=$(grep -E '^[[:space:]]*Port[[:space:]]+' /etc/ssh/sshd_config 2>/dev/null | awk '{print $2}' | head -1)
[ -z "$port" ] && port=$(( $(date +%s) % 40000 + 20000 ))

# 干净环境：清掉从 Android 带进来的 TMPDIR（指向 /data/user/0/.../cache，
# chroot 内不存在），否则 dpkg/apt 的 postinst 会因 mktemp 失败而中断，
# openssh-server 会停在 half-configured 且 sshd_config 不生成。
export TMPDIR=/tmp TMP=/tmp TEMP=/tmp
mkdir -p /tmp && chmod 1777 /tmp

# 添加与 Android 宿主一致的兼容组（已存在则跳过，避免报错中断）
groupadd -g 3001 android_bt 2>/dev/null
groupadd -g 3002 android_bt-net 2>/dev/null
groupadd -g 3003 android_inet 2>/dev/null
groupadd -g 3004 android_net-raw 2>/dev/null
groupadd -g 1015 sdcard-rw 2>/dev/null
groupadd -g 1028 sdcard-r 2>/dev/null

# 然后把 root 加入合适的组
gpasswd -a $horo android_bt
gpasswd -a $horo android_bt-net
gpasswd -a $horo android_inet
gpasswd -a $horo android_net-raw
gpasswd -a $horo sdcard-rw
gpasswd -a $horo sdcard-r

# 修复 _apt 无法解析DNS的问题：
# GID 3003 已被 android_inet 占用，不能重复创建 aid_inet，
# 改为把 _apt 附加进 android_inet（保持主组 nogroup 不变）
usermod -aG android_inet _apt 2>/dev/null

apt update
apt install apt-transport-https -y

#重新配置ssh（--reinstall 不会删除 /etc/ssh，host keys 保持不变）
DEBIAN_FRONTEND=noninteractive apt install --reinstall -y openssh-server

# 兜底：如果上面 postinst 中断，这里把半配置状态收尾，并确保 sshd_config 存在
dpkg --configure -a 2>/dev/null
if [ ! -f /etc/ssh/sshd_config ]; then
    echo "[!] sshd_config 缺失，强制重装 openssh-server"
    DEBIAN_FRONTEND=noninteractive apt install --reinstall -y --reinstall openssh-server 2>/dev/null
    dpkg --configure -a 2>/dev/null
fi

# 确保运行环境目录与 host key 齐备（缺 host key 时 sshd 同样起不来）
mkdir -p /run/sshd /var/run/sshd
chmod 755 /run/sshd 2>/dev/null
[ -f /etc/ssh/ssh_host_rsa_key ] || ssh-keygen -A 2>/dev/null

if [ -f /etc/ssh/sshd_config ]; then
    sed -i -E "s/^#?[[:space:]]*Port .*/Port ${port}/" /etc/ssh/sshd_config

    sed -i -E 's/^#?[[:space:]]*PasswordAuthentication .*/PasswordAuthentication yes/' /etc/ssh/sshd_config

    sed -i -E 's/^#?[[:space:]]*PermitRootLogin .*/PermitRootLogin yes/' /etc/ssh/sshd_config

    sed -i -E 's/^#?[[:space:]]*AcceptEnv .*/AcceptEnv LANG/' /etc/ssh/sshd_config

    # sftp 子系统去重（重复定义会让 sshd 直接拒绝启动）
    if grep -q '^Subsystem[[:space:]]\+sftp' /etc/ssh/sshd_config; then
        awk '/^Subsystem[ \t]+sftp/ { if (seen++) next } { print }' \
            /etc/ssh/sshd_config > /etc/ssh/sshd_config.new && mv /etc/ssh/sshd_config.new /etc/ssh/sshd_config
    else
        echo 'Subsystem sftp /usr/lib/openssh/sftp-server' >> /etc/ssh/sshd_config
    fi

    # 语法自检
    if sshd -t 2>/dev/null; then
        echo "[+] sshd 配置校验通过 (端口 ${port})"
    else
        echo "[!] sshd 配置校验失败，详情："
        sshd -t
    fi
fi

#以防ssh无法自启万一在来（追加而非覆盖 .bashrc）
grep -q "/etc/init.d/ssh start" /root/.bashrc 2>/dev/null || echo "/etc/init.d/ssh start" >> /root/.bashrc
