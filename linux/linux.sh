#!/usr/bin/env bash
# =============================================================================
#  linux.sh —— 新装 Linux 开发环境初始化（Debian / Ubuntu / Kali，含 WSL2）
#
#  用法：
#    sudo bash linux.sh                       # 默认步骤
#    sudo bash linux.sh --only source,docker  # 只跑指定步骤（逗号分隔）
#    bash linux.sh --list                     # 列出全部步骤
#    bash linux.sh --help
#
#  常用环境变量：
#    TEMP_PROXY=http://127.0.0.1:7890  访问 GitHub / 安装脚本用的代理，置空 = 直连
#    MIRROR_HOST=mirrors.ustc.edu.cn   apt 镜像站
#    INSECURE=1                        关闭 TLS 校验（仅在代理做中间人时使用）
#    ENABLE_NERDCTL=0                  不装 nerdctl-full（避免与 docker 的 containerd 冲突）
#    KALI_DOCKER_SUITE=trixie          Kali 使用的 docker-ce 仓库 suite
#    LOG_FILE=/tmp/customos.log        日志路径（默认 /var/log/customos-<时间>.log）
#
#  离线包：把下面"离线包版本"中的文件名放到本脚本同目录，存在才会安装；文件名支持
#          shell 通配符（如 go*.linux-amd64.tar.gz），多版本共存时自动选版本号最大的，
#          升级离线包后无需改脚本。curl 类步骤（nvm / rust / uv / poetry）以同名标记
#          文件是否存在决定是否执行。
# =============================================================================
set -uo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# =============================== 基础配置 ====================================

# 临时代理（只用于需要访问 GitHub 等外网的步骤）
TEMP_PROXY="${TEMP_PROXY:-http://127.0.0.1:7890}"
TEMP_NO_PROXY="${TEMP_NO_PROXY:-10.0.0.0/8,192.168.0.0/16,172.16.0.0/12,127.0.0.0/8,169.254.0.0/16}"
DOCKER_NO_PROXY="${DOCKER_NO_PROXY:-.aliyuncs.com,.edu.cn,.1ms.run,10.0.0.0/8,192.168.0.0/16,172.16.0.0/12,127.0.0.0/8,169.254.0.0/16}"

# INSECURE=1 时对 curl / npm 关闭 TLS 校验（等价于老版本的 -k / strict-ssl false）
INSECURE="${INSECURE:-0}"
# --connect-timeout 10：建连阶段（含 TLS 握手）最多等 10s，避免被墙/丢包时卡满默认 300s
# --speed-limit/--speed-time：连上后 30s 内平均速度低于 1KB/s 视为卡死则中断（不动大文件的正常慢速下载）
CURL_OPTS=(-fsSL --retry 3 --retry-delay 2 --connect-timeout 10 --speed-limit 1024 --speed-time 30)
CURL_K=()
[[ ${INSECURE} == 1 ]] && CURL_K=(-k)
# 是否安装 nerdctl-full（含 containerd/buildkit 二进制），与 docker 二选一更稳妥
ENABLE_NERDCTL="${ENABLE_NERDCTL:-1}"

ntp_server1="time1.cloud.tencent.com"
ntp_server2="time2.cloud.tencent.com"
ntp_server3="time3.cloud.tencent.com"
ntp_server4="time4.cloud.tencent.com"
ntp_server5="time5.cloud.tencent.com"

mirror_host="${MIRROR_HOST:-mirrors.ustc.edu.cn}"
inner_source_host="https://${mirror_host}"

kali_source="Types: deb
URIs: ${inner_source_host}/kali/
Suites: kali-last-snapshot
Components: main contrib non-free non-free-firmware
Signed-By: /usr/share/keyrings/kali-archive-keyring.gpg"

debian_13_source="Types: deb
URIs: ${inner_source_host}/debian
Suites: trixie trixie-updates trixie-backports
Components: main contrib non-free non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.pgp

Types: deb
URIs: ${inner_source_host}/debian-security
Suites: trixie-security
Components: main contrib non-free non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.pgp"

ubuntu26_source="Types: deb
URIs: ${inner_source_host}/ubuntu
Suites: resolute resolute-updates resolute-backports
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: ${inner_source_host}/ubuntu
Suites: resolute-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg"

ubuntu24_source="Types: deb
URIs: ${inner_source_host}/ubuntu
Suites: noble noble-updates noble-backports
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: ${inner_source_host}/ubuntu
Suites: noble-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg"

go_source="https://mirrors.aliyun.com/goproxy/"

python_source="https://mirrors.bfsu.edu.cn/pypi/web/simple"
python_host=$(printf '%s' "$python_source" | awk -F/ '{print $3}')

uv_python="https://mirror.nju.edu.cn/github-release/astral-sh/python-build-standalone"

nodejs_source="https://mirrors.tencent.com/nodejs-release/"
npm_source="https://mirrors.cloud.tencent.com/npm/"

maven_source="https://maven.aliyun.com/repository/public"

RUSTUP_DIST_SERVER="https://rsproxy.cn"
RUSTUP_UPDATE_ROOT="${RUSTUP_DIST_SERVER}/rustup"
RUSTUP_INIT_SH="${RUSTUP_DIST_SERVER}/rustup-init.sh"

# 访问流量过多可能会被限流 根据情况换源使用 建议注册阿里云生成自己的仓库地址 https://cr.console.aliyun.com/
# 备用源 http://hub-mirror.c.163.com
# 备用源 https://dockerhub.mirrors.nwafu.edu.cn
docker_source="https://ustc-edu-cn.mirror.aliyuncs.com"

# Docker / nerdctl / k8s
KALI_DOCKER_SUITE="${KALI_DOCKER_SUITE:-trixie}"
K8S_VERSION="${K8S_VERSION:-v1.37.0}"
KICBASE_VERSION="${KICBASE_VERSION:-v0.0.51}"
CONTAINERD_CFG="/etc/containerd/config.toml"
CONTAINERD_CERTS_DIR="/etc/containerd/certs.d"

# ------------------------ 离线包版本（支持通配符匹配） ------------------------
# 这里写文件名即可，支持 shell 通配符（* ? [...]）：运行时在脚本同目录展开，同一类
# 离线包存在多个版本时按版本号（sort -V）取最大的一个，所以升级后不用再改本文件。
# 不写通配符时与原来的精确文件名行为一致。
# https://mirrors.aliyun.com/golang/
golang="go*.linux-amd64.tar.gz"
# https://github.com/containerd/nerdctl/releases
containerd="nerdctl-full-*-linux-amd64.tar.gz"
# https://mirrors.huaweicloud.com/apache/maven/maven-3/
apache_maven="apache-maven-*-bin.tar.gz"
# https://go.microsoft.com/fwlink/?LinkID=760868
vs_code='code_*_amd64.deb'
# https://mirrors.tencent.com/nodejs-release
# 同名标记文件存在即执行（内容非空时优先本地执行）
nvm='nvm-install.sh'
nvm_version='0.41.0'
# https://sh.rustup.rs
rust='rustup-init.sh'
# https://astral.sh/uv/install.sh
uv='uv-installer.sh'
# https://install.python-poetry.org
poetry='poetry-install.sh'
# https://github.com/lxgw/LxgwWenKai
font_lxgw='lxgw-wenkai-v*.zip'
# https://github.com/subframe7536/maple-font
font_maple_font='MapleMonoNL-NF-CN-unhinted*.zip'
# https://github.com/JetBrains/JetBrainsMono/releases
font_jetbrains_mono='JetBrainsMono-*.zip'
# https://adoptium.net/zh-CN/temurin/releases?version=8&os=any&arch=any
jdk8='OpenJDK8U-jdk_x64_linux_hotspot_*.tar.gz'
jdk11='OpenJDK11U-jdk_x64_linux_hotspot_*.tar.gz'
jdk17='OpenJDK17U-jdk_x64_linux_hotspot_*.tar.gz'
jdk21='OpenJDK21U-jdk_x64_linux_hotspot_*.tar.gz'
jdk25='OpenJDK25U-jdk_x64_linux_hotspot_*.tar.gz'
# https://www.nvidia.cn/drivers/details/259050/
nvidia_driver='NVIDIA-Linux-x86_64-*.run'

# ================================ 日志 ======================================

if [[ -z ${LOG_FILE:-} ]]; then
    if [[ ${EUID} -eq 0 && -d /var/log ]]; then
        LOG_FILE="/var/log/customos-$(date +%Y%m%d-%H%M%S).log"
    else
        LOG_FILE="${TMPDIR:-/tmp}/customos-$(date +%Y%m%d-%H%M%S).log"
    fi
fi
if ! { : >> "$LOG_FILE"; } 2>/dev/null; then
    LOG_FILE=""
fi

if [[ -t 1 ]]; then
    C_RESET=$'\033[0m'; C_INFO=$'\033[32m'; C_WARN=$'\033[33m'; C_ERR=$'\033[31m'; C_STEP=$'\033[36m'
else
    C_RESET=''; C_INFO=''; C_WARN=''; C_ERR=''; C_STEP=''
fi

_emit() {  # _emit <color> <level> <message...>
    local color=$1 level=$2
    shift 2
    local line
    line="[$(date '+%F %T')] [${level}] $*"
    printf '%s%s%s\n' "$color" "$line" "$C_RESET"
    [[ -n ${LOG_FILE} ]] && printf '%s\n' "$line" >> "$LOG_FILE"
}

log()  { _emit "$C_INFO" "INFO" "$*"; }
step() { _emit "$C_STEP" "STEP" "$*"; }
warn() { _emit "$C_WARN" "WARN" "$*"; }
err()  { _emit "$C_ERR"  "ERR " "$*"; }
die()  { err "$*"; exit 1; }

# =============================== 通用工具 ===================================

require_root() {
    [[ ${EUID} -eq 0 ]] || die "请以 root 运行：sudo bash $0"
}

apt_update() {
    DEBIAN_FRONTEND=noninteractive apt update -o Acquire::Retries=3
}

apt_install() {
    DEBIAN_FRONTEND=noninteractive apt install -y "$@"
}

# 只备份一次，保留最初的原始文件为 <file>.orig
backup_once() {
    local f=$1
    [[ -e $f ]] || return 0
    [[ -e ${f}.orig ]] && return 0
    cp -a "$f" "${f}.orig" || warn "备份 $f 失败"
}

restore_backup() {
    local f=$1
    [[ -f ${f}.orig ]] || return 1
    cp -a "${f}.orig" "$f" && log "已从 ${f}.orig 还原"
}

# append_once <file> <marker> <line>...
append_once() {
    local file=$1 marker=$2
    shift 2
    [[ -e $file ]] || : > "$file"
    grep -qF -- "$marker" "$file" 2>/dev/null && return 0
    printf '%s\n' "$@" >> "$file"
}

unit_exists() {
    command -v systemctl >/dev/null 2>&1 || return 1
    systemctl list-unit-files --no-pager "$1" 2>/dev/null | grep -q "^${1}"
}

# 离线包路径；不存在时返回非 0。
# 参数可以是精确文件名，也可以是 shell 通配符（如 go*.linux-amd64.tar.gz）：
# 含通配符时在脚本同目录展开，多个版本共存时按版本号（sort -V）取最大的一个。
artifact() {
    local pat="${SCRIPT_DIR}/$1" best p
    if [[ $1 != *'*'* && $1 != *'?'* && $1 != *'['* ]]; then
        [[ -f $pat ]] || return 1
        printf '%s' "$pat"
        return 0
    fi
    local -a hits=()
    mapfile -t hits < <(compgen -G "$pat")
    [[ ${#hits[@]} -gt 0 ]] || return 1
    best=$(for p in "${hits[@]}"; do
               [[ -f $p ]] && printf '%s\n' "$p"
           done | sort -V | tail -n 1)
    [[ -n $best ]] || return 1
    printf '%s' "$best"
}

# 普通用户（uid 1000..65533，且家目录为绝对路径）
list_users() {
    getent passwd | awk -F: '$3 >= 1000 && $3 < 65534 && $6 ~ /^\// { print $1 }'
}

user_home() {
    getent passwd "$1" | cut -d: -f6
}

user_group() {
    id -gn "$1" 2>/dev/null || echo "$1"
}

# 以指定用户执行一段 shell 脚本（脚本内容通过 stdin 传入，避免引号地狱）
as_user() {  # as_user <user> <script-body>
    local user=$1 body=$2
    printf '%s\n' "$body" | su - "$user" -c 'bash -s'
}

# 生成代理相关的 export 行（未启用代理时输出为空）
proxy_exports() {
    [[ ${PROXY_ENABLED:-0} -eq 1 ]] || return 0
    printf 'export http_proxy=%q\n'  "$TEMP_PROXY"
    printf 'export https_proxy=%q\n' "$TEMP_PROXY"
    printf 'export all_proxy=%q\n'   "$TEMP_PROXY"
    printf 'export no_proxy=%q\n'    "$TEMP_NO_PROXY"
    printf 'export NO_PROXY=%q\n'    "$TEMP_NO_PROXY"
}

detect_proxy() {
    PROXY_ENABLED=0
    [[ -n ${TEMP_PROXY} ]] || { log "未配置代理，全程直连"; return 0; }
    command -v curl >/dev/null 2>&1 || { warn "缺少 curl，代理未探测"; return 0; }
    if curl -fsS -m 3 -x "$TEMP_PROXY" -o /dev/null https://github.com 2>/dev/null \
    || curl -fsS -m 3 -x "$TEMP_PROXY" -o /dev/null https://raw.githubusercontent.com 2>/dev/null; then
        PROXY_ENABLED=1
        log "代理可用：${TEMP_PROXY}"
    else
        warn "代理 ${TEMP_PROXY} 不可用，本次直连"
    fi
}

# =============================== 系统识别 ===================================
#
# 只依赖 /etc/os-release，输出 "<ID>:<VERSION_CODENAME>"，例如 debian:trixie
detect_os() {
    [[ -r /etc/os-release ]] || { warn "找不到 /etc/os-release"; return 1; }
    # shellcheck disable=SC1091
    . /etc/os-release
    local id="${ID:-}" codename="${VERSION_CODENAME:-}"
    [[ -n $id && -n $codename ]] || { warn "无法从 /etc/os-release 识别发行版"; return 1; }
    printf '%s:%s' "${id,,}" "$codename"
}

init_os() {
    OS_KEY=$(detect_os) || return 1
    OS_ID=${OS_KEY%%:*}
    OS_CODENAME=${OS_KEY##*:}
    log "识别到系统：${OS_KEY}"
}

# ============================== apt 镜像源 ==================================

apt_source_content() {
    case $1 in
        debian:trixie)   printf '%s\n' "$debian_13_source" ;;
        ubuntu:noble)    printf '%s\n' "$ubuntu24_source" ;;
        ubuntu:resolute) printf '%s\n' "$ubuntu26_source" ;;
        kali:kali-rolling) printf '%s\n' "$kali_source" ;;
        *) return 1 ;;
    esac
}

# Debian 13、Ubuntu 24/26、Kali 均使用 deb822 格式的 *.sources 文件：文件名前缀
# 不固定（如 0000debian.sources），但 *debian.sources 后缀不会变，按后缀通配定位
apt_source_file() {
    local suffix f
    case $1 in
        debian:trixie)                suffix=debian.sources ;;
        ubuntu:noble|ubuntu:resolute) suffix=ubuntu.sources ;;
        kali:kali-rolling)            suffix=kali.sources ;;
        *)                            printf '%s' "/etc/apt/sources.list"; return 0 ;;
    esac
    for f in /etc/apt/sources.list.d/*"$suffix"; do
        [[ -e $f ]] && { printf '%s' "$f"; return 0; }
    done
    printf '%s' "/etc/apt/sources.list.d/${suffix}"
}

do_source() {
    local key=${OS_KEY} content file
    content=$(apt_source_content "$key") || {
        err "未收录 ${key} 的镜像源配置，请手工配置后重试"
        return 1
    }
    # 没有 ca-certificates 时 https 镜像站无法校验，临时退回 http
    if [[ ! -f /etc/ssl/certs/ca-certificates.crt ]]; then
        warn "系统缺少 ca-certificates，镜像源暂时使用 http"
        content=${content//https:\/\//http:\/\/}
    fi
    file=$(apt_source_file "$key")
    install -d -m 755 /etc/apt/sources.list.d
    backup_once "$file"
    printf '%s\n' "$content" > "$file" || { err "写入 $file 失败"; return 1; }
    chmod 644 "$file"
    timedatectl set-timezone Asia/Shanghai 2>/dev/null || warn "设置时区失败（无 systemd？）"

    if ! apt_update; then
        err "新镜像源不可用，回滚 ${file}"
        restore_backup "$file"
        return 1
    fi
    log "apt 镜像源已切换为 ${inner_source_host}（${key}）"
}

# =============================== 基础软件 ===================================

do_packages() {
    local pkgs=(
        ca-certificates curl git vim tmux sudo
        clang llvm cmake
        zip unzip bzip2
        net-tools openssh-server
        lsb-release fontconfig
    )
    apt clean
    apt_update || { err "apt update 失败"; return 1; }
    apt_install "${pkgs[@]}" || { err "基础软件包安装失败"; return 1; }
    log "基础软件包安装完成"
}

# =============================== 离线软件 ===================================

install_fonts() {
    local rc=0 f
    if ! command -v unzip >/dev/null 2>&1; then
        warn "未安装 unzip，跳过字体安装"
        return 1
    fi
    if f=$(artifact "$font_lxgw"); then
        install -d -m 755 /usr/share/fonts/lxgw-wenkai
        unzip -q -o -j "$f" -d /usr/share/fonts/lxgw-wenkai || { warn "霞鹜文楷解压失败"; rc=1; }
        log "已安装 霞鹜文楷（${f##*/}）"
    fi
    if f=$(artifact "$font_maple_font"); then
        install -d -m 755 /usr/share/fonts/maple-font
        unzip -q -o "$f" -d /usr/share/fonts/maple-font || { warn "Maple Font 解压失败"; rc=1; }
        log "已安装 Maple Font（${f##*/}）"
    fi
    if f=$(artifact "$font_jetbrains_mono"); then
        install -d -m 755 /usr/share/fonts/jetbrains-mono-font
        unzip -q -o -j "$f" 'fonts/ttf/*' -d /usr/share/fonts/jetbrains-mono-font \
            || { warn "JetBrainsMono 解压失败"; rc=1; }
        log "已安装 JetBrainsMono（${f##*/}）"
    fi
    command -v fc-cache >/dev/null 2>&1 && fc-cache -f >/dev/null 2>&1
    return $rc
}

install_golang() {
    local f
    f=$(artifact "$golang") || { log "未找到 ${golang}，跳过 Go"; return 0; }
    tar -xzf "$f" -C /usr/local || { warn "Go 解压失败"; return 1; }
    log "Go 已解压到 /usr/local/go（${f##*/}；PATH 由 /etc/profile.d/99-customos.sh 提供）"
}

# nerdctl-full：二进制解压到 /usr/local，registry 镜像走 certs.d（containerd 1.x/2.x 通用）
install_containerd() {
    [[ ${ENABLE_NERDCTL} == 1 ]] || { log "ENABLE_NERDCTL=0，跳过 nerdctl"; return 0; }
    local f rc=0
    f=$(artifact "$containerd") || { log "未找到 ${containerd}，跳过 nerdctl"; return 0; }

    if dpkg -s containerd.io >/dev/null 2>&1; then
        warn "已安装 docker 的 containerd.io，/usr/local/bin/containerd 会覆盖它"
        warn "如不需要 nerdctl，可设 ENABLE_NERDCTL=0 后重跑"
    fi

    tar -xzf "$f" -C /usr/local || { warn "nerdctl-full 解压失败"; return 1; }
    install -d -m 755 /etc/containerd "$CONTAINERD_CERTS_DIR/docker.io"

    cat > "$CONTAINERD_CERTS_DIR/docker.io/hosts.toml" <<EOF
server = "https://docker.io"

[host."${docker_source}"]
  capabilities = ["pull", "resolve"]
[host."https://docker.1ms.run"]
  capabilities = ["pull", "resolve"]
EOF

    if [[ ! -f $CONTAINERD_CFG ]]; then
        /usr/local/bin/containerd config default > "$CONTAINERD_CFG" \
            || { warn "生成 containerd 默认配置失败"; rc=1; }
    fi
    if [[ -f $CONTAINERD_CFG ]]; then
        local n
        n=$(grep -c "config_path = ''" "$CONTAINERD_CFG" 2>/dev/null || true)
        if [[ ${n:-0} -eq 1 ]]; then
            sed -i "s|config_path = ''|config_path = '${CONTAINERD_CERTS_DIR}'|" "$CONTAINERD_CFG"
            log "containerd registry 已切换到 certs.d"
        elif ! grep -q "config_path = '${CONTAINERD_CERTS_DIR}'" "$CONTAINERD_CFG" 2>/dev/null; then
            warn "未能自动改写 ${CONTAINERD_CFG}，请手工设置 registry.config_path = '${CONTAINERD_CERTS_DIR}'"
            rc=1
        fi
    fi

    if unit_exists containerd.service; then
        systemctl daemon-reload
        systemctl enable containerd.service >/dev/null 2>&1 || warn "containerd 自启设置失败"
        systemctl restart containerd.service || { warn "containerd 启动失败"; rc=1; }
    else
        warn "未找到 containerd.service，跳过服务启用"
    fi
    if unit_exists buildkit.service; then
        systemctl enable --now buildkit.service >/dev/null 2>&1 || warn "buildkit 启动失败"
    fi

    log "nerdctl / containerd 安装完成（${f##*/}）"
    return $rc
}

install_maven() {
    local f maven=/usr/local/apache-maven
    f=$(artifact "$apache_maven") || { log "未找到 ${apache_maven}，跳过 Maven"; return 0; }
    install -d -m 755 "$maven"
    tar -xzf "$f" -C "$maven" --strip-components=1 || { warn "Maven 解压失败"; return 1; }
    ln -sf "$maven/bin/mvn" /usr/local/bin/mvn
    ln -sf "$maven/bin/mvnDebug" /usr/local/bin/mvnDebug
    ln -sf "$maven/bin/mvnyjp" /usr/local/bin/mvnyjp
    cat > "$maven/conf/settings.xml" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<settings xmlns="http://maven.apache.org/SETTINGS/1.2.0"
          xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
          xsi:schemaLocation="http://maven.apache.org/SETTINGS/1.2.0 https://maven.apache.org/xsd/settings-1.2.0.xsd">
  <localRepository>\${user.home}/.m2/repository</localRepository>
  <pluginGroups>
  </pluginGroups>
  <proxies>
  </proxies>
  <servers>
  </servers>
  <mirrors>
    <mirror>
        <id>aliyunmaven</id>
        <mirrorOf>*</mirrorOf>
        <url>${maven_source}/maven/</url>
    </mirror>
  </mirrors>
  <profiles>
  </profiles>
</settings>
EOF
    log "Maven 已安装到 ${maven}（${f##*/}）"
}

install_nvm() {
    local rc=0 u marker script
    marker=$(artifact "$nvm") || { log "未找到标记文件 ${nvm}，跳过 nvm/node（touch ${nvm} 可启用）"; return 0; }
    [[ -n $(list_users) ]] || { warn "没有普通用户，跳过 nvm"; return 0; }

    for u in $(list_users); do
        if [[ -s $marker ]]; then
            script=$(cat <<EOF
$(proxy_exports)
sh '${marker}'
EOF
)
        else
            script=$(cat <<EOF
$(proxy_exports)
curl ${CURL_OPTS[*]} ${CURL_K[*]} -o /tmp/nvm-install.sh 'https://raw.githubusercontent.com/nvm-sh/nvm/v${nvm_version}/install.sh' \
  && bash /tmp/nvm-install.sh && rm -f /tmp/nvm-install.sh
EOF
)
        fi
        as_user "$u" "$script" || { warn "${u}: nvm 安装脚本失败"; rc=1; continue; }

        script=$(cat <<EOF
$(proxy_exports)
export NVM_DIR="\$HOME/.nvm"
[ -s "\$NVM_DIR/nvm.sh" ] && . "\$NVM_DIR/nvm.sh"
nvm install --lts && npm config set registry '${npm_source}'
EOF
)
        as_user "$u" "$script" || { warn "${u}: node LTS 安装失败"; rc=1; continue; }

        if [[ ${INSECURE} == 1 ]]; then
            as_user "$u" "export NVM_DIR=\"\$HOME/.nvm\"; . \"\$NVM_DIR/nvm.sh\"; npm config set strict-ssl false" \
                || warn "${u}: 关闭 npm 证书校验失败"
        fi

        script=$(cat <<EOF
$(proxy_exports)
export NVM_DIR="\$HOME/.nvm"
[ -s "\$NVM_DIR/nvm.sh" ] && . "\$NVM_DIR/nvm.sh"
npm install -g pnpm bun && pnpm setup
EOF
)
        as_user "$u" "$script" || { warn "${u}: pnpm/bun 安装失败"; rc=1; }
        log "${u}: nvm + node LTS + pnpm/bun 完成"
    done
    return $rc
}

install_uv() {
    local rc=0 u script
    artifact "$uv" >/dev/null || { log "未找到标记文件 ${uv}，跳过 uv（touch ${uv} 可启用）"; return 0; }
    for u in $(list_users); do
        script=$(cat <<EOF
$(proxy_exports)
curl ${CURL_OPTS[*]} ${CURL_K[*]} -o /tmp/uv-installer.sh \
  https://github.com/astral-sh/uv/releases/latest/download/uv-installer.sh \
  && sh /tmp/uv-installer.sh && rm -f /tmp/uv-installer.sh
EOF
)
        as_user "$u" "$script" || { warn "${u}: uv 安装失败"; rc=1; continue; }
        log "${u}: uv 安装完成"
    done
    return $rc
}

install_poetry() {
    local rc=0 u script
    artifact "$poetry" >/dev/null || { log "未找到标记文件 ${poetry}，跳过 poetry（touch ${poetry} 可启用）"; return 0; }
    command -v python3 >/dev/null 2>&1 || { warn "缺少 python3，跳过 poetry"; return 1; }
    for u in $(list_users); do
        script=$(cat <<EOF
$(proxy_exports)
curl ${CURL_OPTS[*]} ${CURL_K[*]} -o /tmp/poetry-install.py https://install.python-poetry.org \
  && python3 /tmp/poetry-install.py && rm -f /tmp/poetry-install.py
EOF
)
        as_user "$u" "$script" || { warn "${u}: poetry 安装失败"; rc=1; continue; }
        log "${u}: poetry 安装完成（~/.local/bin 已在 PATH 中）"
    done
    return $rc
}

install_rust() {
    local rc=0 u script home group
    artifact "$rust" >/dev/null || { log "未找到标记文件 ${rust}，跳过 rust（touch ${rust} 可启用）"; return 0; }
    for u in $(list_users); do
        script=$(cat <<EOF
$(proxy_exports)
export RUSTUP_DIST_SERVER='${RUSTUP_DIST_SERVER}'
export RUSTUP_UPDATE_ROOT='${RUSTUP_UPDATE_ROOT}'
curl ${CURL_OPTS[*]} ${CURL_K[*]} -o /tmp/rustup-init.sh '${RUSTUP_INIT_SH}' \
  && sh /tmp/rustup-init.sh -y --no-modify-path && rm -f /tmp/rustup-init.sh
EOF
)
        as_user "$u" "$script" || { warn "${u}: rustup 安装失败"; rc=1; continue; }

        home=$(user_home "$u") || { warn "${u}: 取不到家目录"; rc=1; continue; }
        group=$(user_group "$u")
        install -d -m 755 -o "$u" -g "$group" "$home/.cargo"
        cat > "$home/.cargo/config.toml" <<EOF
[source.crates-io]
replace-with = 'rsproxy-sparse'
[source.rsproxy]
registry = "${RUSTUP_DIST_SERVER}/crates.io-index"
[source.rsproxy-sparse]
registry = "sparse+${RUSTUP_DIST_SERVER}/index/"
[registries.rsproxy]
index = "${RUSTUP_DIST_SERVER}/crates.io-index"
[net]
git-fetch-with-cli = true
EOF
        chown "$u:$group" "$home/.cargo/config.toml"
        log "${u}: rust + crates 镜像配置完成"
    done
    return $rc
}

install_jdks() {
    local versions=(8 11 17 21 25)
    local tarballs=([8]="$jdk8" [11]="$jdk11" [17]="$jdk17" [21]="$jdk21" [25]="$jdk25")
    local v f dir b rc=0
    for v in "${versions[@]}"; do
        f=$(artifact "${tarballs[$v]}") || { log "未找到 ${tarballs[$v]}，跳过 JDK ${v}"; continue; }
        dir="/usr/local/jdk${v}"
        install -d -m 755 "$dir"
        tar -xzf "$f" -C "$dir" --strip-components=1 || { warn "JDK ${v} 解压失败"; rc=1; continue; }
        if command -v update-alternatives >/dev/null 2>&1; then
            for b in java javac jar; do
                [[ -x ${dir}/bin/${b} ]] || continue
                update-alternatives --install "/usr/bin/${b}" "$b" "${dir}/bin/${b}" "$((v * 10))" >/dev/null
            done
            log "JDK ${v} -> ${dir}（${f##*/}，已注册 alternatives，优先级 $((v * 10))）"
        else
            log "JDK ${v} -> ${dir}（${f##*/}，无 update-alternatives，请手工选择）"
        fi
    done
    return $rc
}

install_vscode() {
    local f
    f=$(artifact "$vs_code") || { log "未找到 ${vs_code}，跳过 VSCode"; return 0; }
    apt_install "$f" \
        || { warn "VSCode 安装失败（apt 自动补依赖失败时可手工 dpkg -i）"; return 1; }
    log "VSCode 已安装（${f##*/}）"
}

do_software() {
    local rc=0
    install_fonts      || rc=1
    install_golang     || rc=1
    install_containerd || rc=1
    install_maven      || rc=1
    install_nvm        || rc=1
    install_uv         || rc=1
    install_poetry     || rc=1
    install_rust       || rc=1
    install_jdks       || rc=1
    install_vscode     || rc=1
    return $rc
}

# ================================ Docker ====================================

do_install_docker() {
    local repo_uri suite
    case ${OS_ID} in
        ubuntu)
            repo_uri="${inner_source_host}/docker-ce/linux/ubuntu"
            suite=${OS_CODENAME}
            ;;
        debian)
            repo_uri="${inner_source_host}/docker-ce/linux/debian"
            suite=${OS_CODENAME}
            ;;
        kali)
            repo_uri="${inner_source_host}/docker-ce/linux/debian"
            suite=${KALI_DOCKER_SUITE}
            log "Kali 使用 docker-ce 仓库 suite：${suite}"
            ;;
        *)
            err "不支持的系统 ${OS_KEY}，跳过 docker"
            return 1
            ;;
    esac

    apt_install ca-certificates curl || { err "安装 ca-certificates/curl 失败"; return 1; }
    install -d -m 0755 /etc/apt/keyrings
    curl "${CURL_OPTS[@]}" "${CURL_K[@]}" -o /etc/apt/keyrings/docker.asc "${repo_uri}/gpg" \
        || { err "下载 docker GPG 公钥失败"; return 1; }
    chmod a+r /etc/apt/keyrings/docker.asc
    cat > /etc/apt/sources.list.d/docker.list <<EOF
deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] ${repo_uri} ${suite} stable
EOF
    if ! apt_update; then
        err "docker 仓库不可用（${repo_uri} ${suite}），请检查 suite 是否为受支持的版本"
        return 1
    fi
    apt_install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin \
        || { err "docker 软件包安装失败"; return 1; }

    local u
    if getent group docker >/dev/null 2>&1; then
        for u in $(list_users); do
            usermod -aG docker "$u" && log "${u} 已加入 docker 组（重新登录后生效）"
        done
    fi
    log "Docker 安装完成"
}

do_docker_config() {
    command -v docker >/dev/null 2>&1 || { warn "未安装 docker，跳过配置"; return 1; }
    local daemon=/etc/docker/daemon.json drop=/etc/systemd/system/docker.service.d/http-proxy.conf
    install -d -m 755 /etc/docker
    backup_once "$daemon"
    cat > "$daemon" <<EOF
{
  "registry-mirrors": ["${docker_source}", "https://docker.1ms.run"],
  "live-restore": true,
  "ipv6": true,
  "fixed-cidr-v6": "fd00::/112",
  "experimental": true,
  "ip6tables": true,
  "log-driver": "json-file",
  "log-opts": {"max-size": "1g", "max-file": "3"}
}
EOF
    if command -v python3 >/dev/null 2>&1 \
       && ! python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$daemon" 2>/dev/null; then
        err "daemon.json 不是合法 JSON，已还原"
        restore_backup "$daemon"
        return 1
    fi

    if [[ ${PROXY_ENABLED:-0} -eq 1 ]]; then
        install -d -m 755 /etc/systemd/system/docker.service.d
        cat > "$drop" <<EOF
[Service]
Environment="HTTP_PROXY=${TEMP_PROXY}"
Environment="HTTPS_PROXY=${TEMP_PROXY}"
Environment="NO_PROXY=${DOCKER_NO_PROXY}"
EOF
        log "已为 docker 配置代理 ${TEMP_PROXY}"
    elif [[ -f $drop ]]; then
        warn "已存在 ${drop}，当前未启用代理，保留不动"
    fi

    if unit_exists docker.service; then
        systemctl daemon-reload
        systemctl enable docker.service >/dev/null 2>&1 || warn "docker 自启设置失败"
        systemctl restart docker.service || { err "docker 启动失败"; return 1; }
        log "Docker 源配置完成"
    else
        warn "未找到 docker.service，跳过服务重启"
    fi
}

# ============================ Python / Go 源 ================================

do_python() {
    local f=/etc/pip.conf
    backup_once "$f"
    cat > "$f" <<EOF
[global]
index-url = ${python_source}
trusted-host = ${python_host}
EOF
    chmod 644 "$f"
    log "pip 源已配置：${python_source}"
}

do_go_env() {
    local rc=0 u home group
    for u in $(list_users); do
        home=$(user_home "$u") || { warn "${u}: 取不到家目录"; rc=1; continue; }
        group=$(user_group "$u")
        install -d -m 775 -o "$u" -g "$group" "$home/.config/go" \
            || { warn "${u}: 创建 .config/go 失败"; rc=1; continue; }
        cat > "$home/.config/go/env" <<EOF
GO111MODULE=on
GOPROXY=${go_source}
GOSUMDB=off
EOF
        chown "$u:$group" "$home/.config/go" "$home/.config/go/env"
        chmod 664 "$home/.config/go/env"
        log "${u}: GOPROXY -> ${go_source}"
    done
    return $rc
}

# ================================= NTP ======================================

do_ntp() {
    apt_install chrony || { err "chrony 安装失败"; return 1; }
    install -d -m 755 /etc/chrony/sources.d
    local sf=/etc/chrony/sources.d/zz-customos-ntp.sources
    {
        printf '# 由 CustomOS linux.sh 生成，重跑会整体覆盖\n'
        printf 'server %s iburst\n' "$ntp_server1" "$ntp_server2" "$ntp_server3" "$ntp_server4" "$ntp_server5"
    } > "$sf"
    if [[ -f /etc/chrony/chrony.conf ]] \
       && ! grep -qE '^[[:space:]]*sourcedir[[:space:]]+/etc/chrony/sources\.d' /etc/chrony/chrony.conf; then
        printf '\nsourcedir /etc/chrony/sources.d\n' >> /etc/chrony/chrony.conf
        log "已在 chrony.conf 中启用 sources.d"
    fi
    if ! systemctl restart chrony 2>/dev/null && ! systemctl restart chronyd 2>/dev/null; then
        err "chrony 启动失败"
        return 1
    fi
    sleep 1
    chronyc sources 2>/dev/null || warn "chronyc 不可用"
    log "NTP 授时已配置"
}

# ============================== 桌面 / 输入法 ================================

do_remote_desktop() {
    local u home group
    apt_install xrdp || { err "xrdp 安装失败"; return 1; }
    for u in $(list_users); do
        home=$(user_home "$u") || continue
        group=$(user_group "$u")
        printf 'startplasma-x11\n' > "$home/.xsession"
        chown "$u:$group" "$home/.xsession"
        chmod 755 "$home/.xsession"
        log "${u}: ~/.xsession 已写入 startplasma-x11"
    done
    adduser xrdp ssl-cert >/dev/null 2>&1 || true

    local f=/etc/xrdp/startwm.sh
    if [[ -f $f ]] && ! grep -q 'customos-xrdp-fix' "$f"; then
        backup_once "$f"
        sed -i '/^test -x \/etc\/X11\/Xsession/i # customos-xrdp-fix\nunset DBUS_SESSION_BUS_ADDRESS\nunset XDG_RUNTIME_DIR' "$f"
        log "已修补 ${f}"
    fi
    systemctl enable xrdp >/dev/null 2>&1 || warn "xrdp 自启设置失败"
    systemctl restart xrdp || { err "xrdp 启动失败"; return 1; }
    log "RDP 已就绪（3389）"
}

do_input() {
    apt_install fcitx5 fcitx5-chinese-addons fcitx5-frontend-gtk4 fcitx5-frontend-qt5 \
                fcitx5-configtool \
        || { err "fcitx5 安装失败"; return 1; }
    apt_install fcitx5-material-color || warn "fcitx5-material-color 不可用，跳过主题"
    # GUI 会话读取 /etc/environment；登录 shell 由 profile.d 兜底
    append_once /etc/environment '# customos-im' \
        'GTK_IM_MODULE=fcitx' 'QT_IM_MODULE=fcitx' 'XMODIFIERS=@im=fcitx'
    log "fcitx5 已安装，注销重新登录后用 fcitx5-configtool 配置"
}

# ============================== 用户初始化 ==================================

do_user_config() {
    local rc=0 u
    append_once /etc/bash.bashrc "alias ll='ls -lh'" "alias ll='ls -lh'"

    if [[ -n $(list_users) ]] && getent group sudo >/dev/null 2>&1; then
        for u in $(list_users); do
            usermod -aG sudo "$u" || { warn "${u}: 加入 sudo 组失败"; rc=1; }
        done
    fi
    log "用户初始化完成（ll 别名、sudo 组）"
    return $rc
}

# ================================ minikube ==================================

do_minikube() {
    local bin=/usr/local/bin/minikube dst src
    command -v docker >/dev/null 2>&1 || { err "minikube 需要 docker"; return 1; }

    curl "${CURL_OPTS[@]}" "${CURL_K[@]}" -o /tmp/minikube-linux-amd64 \
        https://github.com/kubernetes/minikube/releases/latest/download/minikube-linux-amd64 \
        || { err "下载 minikube 失败"; return 1; }
    install -m 755 /tmp/minikube-linux-amd64 "$bin" && rm -f /tmp/minikube-linux-amd64

    "$bin" config set driver docker >/dev/null || warn "设置 minikube driver 失败"
    "$bin" delete --all --purge >/dev/null 2>&1 || true

    # kicbase 版本需与 minikube 版本匹配；升级 minikube 后同步调整 KICBASE_VERSION
    local images=(
        "gcr.io/k8s-minikube/kicbase:${KICBASE_VERSION}"
        "registry.k8s.io/kube-apiserver:${K8S_VERSION}"
        "registry.k8s.io/coredns/coredns:v1.14.6"
        "registry.k8s.io/pause:3.10.2"
        "registry.k8s.io/etcd:3.7.0-0"
        "registry.k8s.io/kube-controller-manager:${K8S_VERSION}"
        "registry.k8s.io/kube-proxy:${K8S_VERSION}"
        "registry.k8s.io/kube-scheduler:${K8S_VERSION}"
    )
    for dst in "${images[@]}"; do
        src=${dst/registry.k8s.io/k8s.m.daocloud.io}
        src=${src/gcr.io/gcr.m.daocloud.io}
        log "预拉取 ${dst}"
        if docker pull "$src" && docker tag "$src" "$dst"; then
            docker rmi "$src" >/dev/null 2>&1 || true
        else
            warn "预拉取失败：${dst}（minikube start 时会重新尝试）"
        fi
    done

    "$bin" start --kubernetes-version="$K8S_VERSION" || { err "minikube start 失败"; return 1; }
    log "minikube 已启动（k8s ${K8S_VERSION}）"
    return 0
}

# ================================== NVIDIA ==================================

do_nvidia() {
    local f
    f=$(artifact "$nvidia_driver") || { log "未找到 ${nvidia_driver}，跳过 NVIDIA 驱动"; return 0; }

    printf 'blacklist nouveau\noptions nouveau modeset=0\n' > /etc/modprobe.d/blacklist-nvidia-nouveau.conf
    apt_install gcc g++ cmake pkg-config libglvnd-dev \
        "linux-headers-$(uname -r)" || { err "安装编译依赖或内核头文件失败"; return 1; }
    update-initramfs -u || warn "update-initramfs 失败"
    warn "即将切换到多用户模式（会关闭当前图形会话），装完会自动切回"
    systemctl isolate multi-user.target 2>/dev/null || warn "无法切换到多用户模式，请确认已退出图形界面"

    chmod +x "$f"
    if "$f" -s -no-x-check -no-nouveau-check; then
        log "NVIDIA 驱动安装完成"
    else
        err "NVIDIA 驱动安装失败，可查看 /var/log/nvidia-installer.log"
        return 1
    fi
    systemctl isolate graphical.target 2>/dev/null \
        || systemctl start gdm3 2>/dev/null \
        || systemctl start sddm 2>/dev/null \
        || warn "未能恢复图形界面，请手工 start 显示管理器"
    nvidia-smi || warn "nvidia-smi 不可用，可能需要重启"
}

# =================================== Clash ==================================

do_clash() {
    local user="${CLASH_USER:-debian}" bin="${CLASH_BIN:-}"
    if [[ -z $bin ]]; then
        bin="/home/${user}/Softwares/Clash/clash"
    fi
    [[ -x $bin ]] || { err "clash 可执行文件不存在或不可执行：${bin}"; return 1; }
    [[ -f ${bin}.yaml || -f "$(dirname "$bin")/config.yaml" ]] \
        || warn "未在 $(dirname "$bin") 找到 config.yaml"

    cat > /etc/systemd/system/clash.service <<EOF
[Unit]
Description=Clash - A rule-based tunnel in Go
Documentation=https://github.com/Dreamacro/clash/wiki
After=network-online.target
Wants=network-online.target
ConditionPathExists=${bin}

[Service]
User=${user}
Group=$(user_group "$user")
OOMScoreAdjust=-1000
ExecStart=${bin}
Restart=on-failure
RestartSec=5
NoNewPrivileges=true
AmbientCapabilities=CAP_NET_ADMIN
CapabilityBoundingSet=CAP_NET_ADMIN

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable clash.service >/dev/null 2>&1 || warn "clash 自启设置失败"
    systemctl restart clash.service || { err "clash 启动失败"; return 1; }
    log "clash 服务已启动（用户 ${user}）"
}

# ============================== /etc/profile.d ==============================
# 所有环境变量集中在一个文件里整体重写，避免反复追加导致 PATH 重复
write_profile() {
    local f=${PROFILE_FILE:-/etc/profile.d/99-customos.sh}
    install -d -m 755 "$(dirname -- "$f")"
    cat > "$f" <<EOF
# 由 CustomOS linux.sh 生成；每次运行整体重写，请勿手工编辑
_customos_path_prepend() {
    case ":\$PATH:" in
        *":\$1:"*) ;;
        *) PATH="\$1:\$PATH" ;;
    esac
}
EOF
    cat >> "$f" <<'EOF'

for _customos_dir in /usr/local/go/bin "$HOME/go/bin" "$HOME/.cargo/bin" \
                      "$HOME/.local/bin" "$HOME/.bun/bin" /usr/local/apache-maven/bin; do
    [ -d "$_customos_dir" ] && _customos_path_prepend "$_customos_dir"
done
unset _customos_dir

if command -v javac >/dev/null 2>&1; then
    JAVA_HOME=$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")
    export JAVA_HOME
    _customos_path_prepend "$JAVA_HOME/bin"
fi

export PATH
EOF
    {
        printf '\n# rust\n'
        printf 'export RUSTUP_DIST_SERVER=%q\n' "$RUSTUP_DIST_SERVER"
        printf 'export RUSTUP_UPDATE_ROOT=%q\n' "$RUSTUP_UPDATE_ROOT"
        printf '\n# node\n'
        printf 'export NVM_NODEJS_ORG_MIRROR=%q\n' "$nodejs_source"
        printf 'export NODEJS_ORG_MIRROR=%q\n' "$nodejs_source"
        printf '\n# python / uv\n'
        printf 'export UV_DEFAULT_INDEX=%q\n' "$python_source"
        printf 'export UV_PYTHON_INSTALL_MIRROR=%q\n' "$uv_python"
        printf 'export UV_INSECURE_HOST=%q\n' "$python_host"
        printf '\n# go\n'
        printf 'export PATH=/usr/local/go/bin:$PATH\n'
        printf '\n# 文件末尾保持成功状态，避免被 set -e 的调用方误判\n'
        printf 'true\n'
    } >> "$f"
    chmod 644 "$f"
    log "环境变量已写入 ${f}"
}

# ================================ 步骤分发 ==================================

declare -A STEP_FN=(
    [source]=do_source
    [packages]=do_packages
    [software]=do_software
    [docker]=do_install_docker
    [docker-config]=do_docker_config
    [python]=do_python
    [go]=do_go_env
    [ntp]=do_ntp
    [desktop]=do_remote_desktop
    [input]=do_input
    [user-config]=do_user_config
    [minikube]=do_minikube
    [nvidia]=do_nvidia
    [clash]=do_clash
)

declare -A STEP_DESC=(
    [source]="切换 apt 镜像源（失败自动回滚）"
    [packages]="安装基础软件包"
    [software]="安装离线包（字体/Go/Maven/nerdctl/JDK/Node/uv/poetry/rust/VSCode）"
    [docker]="安装 docker-ce"
    [docker-config]="配置 docker 镜像加速与代理"
    [python]="配置 pip 源"
    [go]="配置 GOPROXY"
    [ntp]="配置 chrony 授时"
    [desktop]="安装 xrdp 远程桌面"
    [input]="安装 fcitx5 中文输入法"
    [user-config]="用户初始化（ll 别名、sudo 组）"
    [minikube]="安装并启动 minikube"
    [nvidia]="安装 NVIDIA 驱动"
    [clash]="注册并启动 clash 服务"
)

STEP_ORDER=(source packages software docker docker-config python go ntp
            desktop input user-config minikube nvidia clash)
DEFAULT_STEPS=(source packages software docker docker-config python ntp)

usage() {
    cat <<'EOF'
用法：sudo bash linux.sh [选项]

  --only <步骤>[,<步骤>...]   只执行指定步骤，例如 --only source,docker
  --list                      列出所有步骤
  -h, --help                  显示帮助

默认执行：source packages software docker docker-config python ntp

可用环境变量见脚本头部注释。
EOF
}

list_steps() {
    local s default
    printf '%-14s %s\n' "step" "说明"
    for s in "${STEP_ORDER[@]}"; do
        default=""
        [[ " ${DEFAULT_STEPS[*]} " == *" ${s} "* ]] && default=" (默认)"
        printf '%-14s %s%s\n' "$s" "${STEP_DESC[$s]:-}" "$default"
    done
}

parse_args() {
    STEPS=()

    while [[ $# -gt 0 ]]; do
        case $1 in
            --only)
                [[ $# -ge 2 ]] || die "--only 需要一个逗号分隔的步骤列表"
                IFS=',' read -r -a STEPS <<< "$2"
                shift 2
                ;;
            --only=*)
                IFS=',' read -r -a STEPS <<< "${1#*=}"
                shift
                ;;
            --list)
                list_steps
                exit 0
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                usage
                die "未知参数：$1"
                ;;
        esac
    done

    [[ ${#STEPS[@]} -gt 0 ]] || STEPS=("${DEFAULT_STEPS[@]}")
}

main() {
    parse_args "$@"
    require_root
    detect_proxy
    init_os || die "系统识别失败"

    if [[ ${INSECURE} == 1 ]]; then
        warn "已关闭 TLS 校验（INSECURE=1），仅建议在代理做中间人时使用"
    fi

    write_profile || warn "环境变量文件写入失败，后续 PATH 可能需要手工配置"

    local name fn rc=0
    for name in "${STEPS[@]}"; do
        fn=${STEP_FN[$name]:-}
        if [[ -z $fn ]]; then
            err "未知步骤：${name}（用 --list 查看）"
            rc=1
            continue
        fi
        step "===== ${name}：${STEP_DESC[$name]:-} ====="
        if "$fn"; then
            log "----- ${name} 完成 -----"
        else
            err "----- ${name} 失败 -----"
            rc=1
        fi
    done

    if [[ $rc -eq 0 ]]; then
        log "全部步骤执行完成${LOG_FILE:+，日志：${LOG_FILE}}"
    else
        err "存在失败步骤${LOG_FILE:+，详见日志：${LOG_FILE}}"
    fi
    return $rc
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    main "$@"
    exit $?
fi
