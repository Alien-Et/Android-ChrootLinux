#!/system/bin/sh
# WebUI 仪表盘数据采集（单次采样，曲线由前端累积）
# 输出 KEY=VALUE，每行一个：
#   CPUTOT=总 jiffies  CPUIDLE=idle jiffies  CORES=核数
#   MEMTOTAL/MEMAVAIL/MEMUSED (kB)  SWAPTOTAL/SWAPUSED (kB)
#   GPUBUSY=百分比(-1 表示不可读)
#   DISKTOTAL/DISKUSED/DISKAVAIL (kB)
#   DSKREAD/DSKWRITE=累计扇区(512B)  NETRX/NETTX=累计字节
#   TEMP=摄氏度  CPUTEMP/GPUTEMP=CPU/GPU 摄氏度(-1 表示不可读)
#   LOAD1/LOAD5/LOAD15  UP=开机秒数  SOC=芯片
# WEBUI_B64=1 时整段 base64 成单行（ksu.exec 只回传最后一行）

emit() {
    if [ -n "$WEBUI_B64" ]; then
        printf '%s' "$OUT" | base64 | tr -d '\n'
        printf '\n'
    else
        printf '%s\n' "$OUT"
    fi
}

# ---- CPU：/proc/stat 第一行汇总 ----
# cpu user nice system idle iowait irq softirq steal
_cpu=$(awk '/^cpu /{
    tot = $2 + $3 + $4 + $5 + $6 + $7 + $8 + $9
    idle = $5 + $6
    printf "%d %d", tot, idle
}' /proc/stat 2>/dev/null)
CPUTOT=${_cpu%% *}
CPUIDLE=${_cpu##* }
case "$CPUTOT" in ''|*[!0-9]*) CPUTOT=0 ;; esac
case "$CPUIDLE" in ''|*[!0-9]*) CPUIDLE=0 ;; esac
CORES=$(grep -c '^processor' /proc/cpuinfo 2>/dev/null)
case "$CORES" in ''|*[!0-9]*) CORES=1 ;; esac

# ---- 内存 ----
_mem=$(awk '
    /^MemTotal:/     { t = $2 }
    /^MemAvailable:/ { a = $2 }
    /^SwapTotal:/    { st = $2 }
    /^SwapFree:/     { sf = $2 }
    END { printf "%d %d %d %d", t, a, st, sf }
' /proc/meminfo 2>/dev/null)
MEMTOTAL=$(echo "$_mem" | cut -d' ' -f1)
MEMAVAIL=$(echo "$_mem" | cut -d' ' -f2)
SWAPTOTAL=$(echo "$_mem" | cut -d' ' -f3)
SWAPFREE=$(echo "$_mem" | cut -d' ' -f4)
for v in MEMTOTAL MEMAVAIL SWAPTOTAL SWAPFREE; do
    eval "case \"\$$v\" in ''|*[!0-9]*) $v=0 ;; esac"
done
MEMUSED=$(( MEMTOTAL - MEMAVAIL ))
[ "$MEMUSED" -lt 0 ] && MEMUSED=0
SWAPUSED=$(( SWAPTOTAL - SWAPFREE ))
[ "$SWAPUSED" -lt 0 ] && SWAPUSED=0

# ---- GPU ----
# 高通走 kgsl；部分机型只有 /sys/kernel/gpu/gpu_busy（带 " %"）
GPUBUSY=-1
for _g in /sys/class/kgsl/kgsl-3d0/gpu_busy_percentage \
          /sys/kernel/gpu/gpu_busy \
          /sys/class/kgsl/kgsl-3d0/gpubusy; do
    [ -r "$_g" ] || continue
    _v=$(tr -d ' \r\n%' < "$_g" 2>/dev/null)
    case "$_v" in
        *[!0-9]*)
            # gpubusy 是 "busy total" 两个数，自己算比例
            _b=$(echo "$_v" | awk '{if ($2 + 0 > 0) printf "%d", $1 * 100 / $2; else print 0}')
            case "$_b" in ''|*[!0-9]*) _b=0 ;; esac
            GPUBUSY=$_b
            ;;
        '') ;;
        *) GPUBUSY=$_v ;;
    esac
    [ "$GPUBUSY" -ge 0 ] && break
done

# ---- CPU / GPU 温度 ----
# CPU：高通平台是每核一个 zone（cpu-N-M / cpuss-N），取最大值；
# GPU：优先 kgsl 自带 temp（毫摄氏度），读不到再回退 gpuss-N zone 取最大。
# 必须先按 type 过滤再读 temp：本机 pmr735d_l_tz / pm8010n_tz / wls-therm 等
# 音区读 temp 会让内核线程在驱动里空转卡死（实测卡死一个核，进程杀不掉直到退出），
# 绝不能遍历读所有 zone 的 temp。type 本身随便读，只读 temp 要挑音区。
CPUTEMP=-1
GPUTEMP=-1
for _z in /sys/class/thermal/thermal_zone*; do
    [ -r "$_z/type" ] && [ -r "$_z/temp" ] || continue
    _name=""
    read -r _name < "$_z/type" 2>/dev/null || true
    case "$_name" in
        cpu-*|cpuss-*) _want=cpu ;;
        gpuss*)        _want=gpu ;;
        *) continue ;;
    esac
    _t=""
    read -r _t < "$_z/temp" 2>/dev/null || true
    case "$_t" in ''|*[!0-9]*) continue ;; esac
    _t=$(( _t / 1000 ))
    if [ "$_t" -le 0 ] || [ "$_t" -ge 120 ]; then continue; fi
    if [ "$_want" = cpu ]; then
        if [ "$_t" -gt "$CPUTEMP" ]; then CPUTEMP=$_t; fi
    else
        if [ "$_t" -gt "$GPUTEMP" ]; then GPUTEMP=$_t; fi
    fi
done
if [ -r /sys/class/kgsl/kgsl-3d0/temp ]; then
    _g=""
    read -r _g < /sys/class/kgsl/kgsl-3d0/temp 2>/dev/null || true
    case "$_g" in
        ''|*[!0-9]*) ;;
        *)
            _g=$(( _g / 1000 ))
            if [ "$_g" -gt 0 ] && [ "$_g" -lt 120 ]; then GPUTEMP=$_g; fi
            ;;
    esac
fi

# ---- 磁盘（/data 用户数据分区）----
_disk=$(df -k /data 2>/dev/null | awk 'NR==2 { printf "%d %d %d", $2, $3, $4 }')
DISKTOTAL=$(echo "$_disk" | cut -d' ' -f1)
DISKUSED=$(echo "$_disk" | cut -d' ' -f2)
DISKAVAIL=$(echo "$_disk" | cut -d' ' -f3)
for v in DISKTOTAL DISKUSED DISKAVAIL; do
    eval "case \"\$$v\" in ''|*[!0-9]*) $v=0 ;; esac"
done

# ---- 磁盘 IO：/proc/diskstats 累计扇区（512B）----
# 只统计物理整盘，避免分区（sda1）与 dm/loop 重复计数
_dio=$(awk '
    {
        name = $3
        if (name ~ /^(sd[a-z]+|mmcblk[0-9]+|nvme[0-9]+n[0-9]+|ublk[0-9]+)$/) {
            r += $6; w += $10
        }
    }
    END { printf "%d %d", r, w }
' /proc/diskstats 2>/dev/null)
DSKREAD=${_dio%% *}
DSKWRITE=${_dio##* }
for v in DSKREAD DSKWRITE; do
    eval "case \"\$$v\" in ''|*[!0-9]*) $v=0 ;; esac"
done

# ---- 网络：/proc/net/dev 累计字节（wlan / eth / rmnet / ccmni）----
_net=$(awk '
    {
        line = $0
        sub(/^[ \t]+/, "", line)
        split(line, f, " ")
        n = f[1]; sub(/:$/, "", n)
        if (n ~ /^(wlan[0-9]+|eth[0-9]+|rmnet[0-9_a-zA-Z]*|ccmni[0-9]+)$/) {
            rx += f[2]; tx += f[10]
        }
    }
    END { printf "%d %d", rx, tx }
' /proc/net/dev 2>/dev/null)
NETRX=${_net%% *}
NETTX=${_net##* }
for v in NETRX NETTX; do
    eval "case \"\$$v\" in ''|*[!0-9]*) $v=0 ;; esac"
done

# ---- 温度：优先取 SoC 相关 zone，取不到就用 zone0 ----
TEMP=-1
for _z in /sys/class/thermal/thermal_zone*/temp; do
    [ -r "$_z" ] || continue
    _t=$(tr -d ' \r\n' < "$_z" 2>/dev/null)
    case "$_t" in ''|*[!0-9]*) continue ;; esac
    # 毫摄氏度 → 摄氏度，取第一个合理值（0~120）
    _t=$(( _t / 1000 ))
    if [ "$_t" -gt 0 ] && [ "$_t" -lt 120 ]; then TEMP=$_t; break; fi
done

# ---- 负载 / 开机时长 / SoC ----
LOAD=$(cut -d' ' -f1-3 /proc/loadavg 2>/dev/null)
LOAD1=$(echo "$LOAD" | cut -d' ' -f1)
LOAD5=$(echo "$LOAD" | cut -d' ' -f2)
LOAD15=$(echo "$LOAD" | cut -d' ' -f3)
[ -z "$LOAD1" ] && LOAD1=0
[ -z "$LOAD5" ] && LOAD5=0
[ -z "$LOAD15" ] && LOAD15=0

UP=$(cut -d' ' -f1 /proc/uptime 2>/dev/null | cut -d. -f1)
case "$UP" in ''|*[!0-9]*) UP=0 ;; esac

SOC=$(getprop ro.soc.model 2>/dev/null)
[ -z "$SOC" ] && SOC=$(getprop ro.hardware 2>/dev/null)
[ -z "$SOC" ] && SOC="未知"

OUT="CPUTOT=$CPUTOT
CPUIDLE=$CPUIDLE
CORES=$CORES
MEMTOTAL=$MEMTOTAL
MEMUSED=$MEMUSED
MEMAVAIL=$MEMAVAIL
SWAPTOTAL=$SWAPTOTAL
SWAPUSED=$SWAPUSED
GPUBUSY=$GPUBUSY
DISKTOTAL=$DISKTOTAL
DISKUSED=$DISKUSED
DISKAVAIL=$DISKAVAIL
DSKREAD=$DSKREAD
DSKWRITE=$DSKWRITE
NETRX=$NETRX
NETTX=$NETTX
TEMP=$TEMP
CPUTEMP=$CPUTEMP
GPUTEMP=$GPUTEMP
LOAD1=$LOAD1
LOAD5=$LOAD5
LOAD15=$LOAD15
UP=$UP
SOC=$SOC"
emit
