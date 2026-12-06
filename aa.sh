#!/bin/bash
# =================================================================
# Meridian Docker Compose 独立管理面板
# =================================================================

# 颜色
RED="\033[31m"
GREEN="\033[32m"
YELLOW="\033[33m"
CYAN="\033[36m"
RESET="\033[0m"

CONTAINER_NAME="meridian"
BASE_DIR="/opt/meridian"
COMPOSE_FILE="$BASE_DIR/docker-compose.yml"
ENV_FILE="$BASE_DIR/.env"

# 检测依赖
check_dependencies() {
    if ! command -v docker &> /dev/null; then
        echo -e "${RED}错误: 未检测到 Docker，请先安装 Docker！${RESET}"
        exit 1
    fi
    if ! docker compose version &> /dev/null; then
        echo -e "${RED}错误: 未检测到 Docker Compose (v2)，请先安装！${RESET}"
        exit 1
    fi
}

# 生成随机十六进制字符串
gen_hex() {
    local bytes=${1:-16}
    if command -v openssl &> /dev/null; then
        openssl rand -hex "$bytes"
    else
        head -c "$bytes" /dev/urandom | od -An -tx1 | tr -d ' \n'
    fi
}

# 动态获取容器状态与映射端口
get_status_info() {
    if [ "$(docker ps -q -f name=^/${CONTAINER_NAME}$)" ]; then
        status="${YELLOW}运行中${RESET}"
    elif [ "$(docker ps -aq -f name=^/${CONTAINER_NAME}$)" ]; then
        status="${RED}已停止${RESET}"
    else
        status="${RED}未部署${RESET}"
    fi

    if [ "$(docker ps -aq -f name=^/${CONTAINER_NAME}$)" ]; then
        img_version=$(docker inspect -f '{{.Config.Image}}' "$CONTAINER_NAME" 2>/dev/null)
        [[ -z "$img_version" ]] && img_version="已安装"

        webui_port=$(docker inspect -f '{{range $p, $conf := .NetworkSettings.Ports}}{{if $conf}}{{(index $conf 0).HostPort}}{{break}}{{end}}{{end}}' "$CONTAINER_NAME" 2>/dev/null)
        if [[ -z "$webui_port" && -f "$ENV_FILE" ]]; then
            webui_port=$(grep -E "^MERIDIAN_PORT=" "$ENV_FILE" | cut -d'=' -f2)
        fi
        [[ -z "$webui_port" ]] && webui_port="8080"
    else
        img_version="${RED}未安装${RESET}"
        if [[ -f "$ENV_FILE" ]]; then
            webui_port=$(grep -E "^MERIDIAN_PORT=" "$ENV_FILE" | cut -d'=' -f2)
        fi
        [[ -z "$webui_port" ]] && webui_port="N/A"
    fi
}

# 获取公网 IP (兼容双栈环境)
get_public_ip() {
    local mode=${1:-"auto"}
    local ip=""

    if [[ "$mode" == "v4" ]]; then
        for url in "https://api.ipify.org" "https://4.ip.sb" "https://checkip.amazonaws.com"; do
            ip=$(wget -qO- --timeout=3 --tries=1 -4 --no-check-certificate "$url" 2>/dev/null) && [[ -n "$ip" && "$ip" != *":"* ]] && echo "$ip" && return 0
        done
    elif [[ "$mode" == "v6" ]]; then
        for url in "https://api64.ipify.org" "https://6.ip.sb"; do
            ip=$(wget -qO- --timeout=3 --tries=1 -6 --no-check-certificate "$url" 2>/dev/null) && [[ -n "$ip" && "$ip" == *":"* ]] && echo "$ip" && return 0
        done
    else
        for url in "https://api.ipify.org" "https://4.ip.sb"; do
            ip=$(wget -qO- --timeout=3 --tries=1 -4 --no-check-certificate "$url" 2>/dev/null) && [[ -n "$ip" ]] && echo "$ip" && return 0
        done
        for url in "https://api64.ipify.org" "https://6.ip.sb"; do
            ip=$(wget -qO- --timeout=3 --tries=1 --no-check-certificate "$url" 2>/dev/null) && [[ -n "$ip" ]] && echo "$ip" && return 0
        done
    fi
    echo "127.0.0.1" && return 0
}

# 处理路径
get_real_path() {
    local input_path="$1"
    local default_path="$2"
    [[ -z "$input_path" ]] && input_path="$default_path"

    if [[ "$input_path" == "./"* ]]; then
        echo "$BASE_DIR/${input_path#./}"
    else
        echo "$input_path"
    fi
}

# 部署 Meridian
install_utils() {
    check_dependencies
    mkdir -p "$BASE_DIR"

    echo -e "${CYAN}====== 1. 基础安全与网络配置 ======${RESET}"

    # 1. 服务监听端口
    echo -ne "${YELLOW}请输入服务监听端口 [默认: 8080]: ${RESET}"
    read -r custom_port
    [[ -z "$custom_port" ]] && custom_port="8080"
    if ! [[ "$custom_port" =~ ^[0-9]+$ ]] || [ "$custom_port" -lt 1 ] || [ "$custom_port" -gt 65535 ]; then
        echo -e "${RED}错误: 端口必须是 1-65535 之间的数字！${RESET}"
        return
    fi

    # 2. PUID / PGID
    echo -ne "${YELLOW}请输入运行用户 UID (PUID) [默认: 1000]: ${RESET}"
    read -r puid
    [[ -z "$puid" ]] && puid="1000"
    if ! [[ "$puid" =~ ^[0-9]+$ ]]; then
        echo -e "${RED}错误: PUID 必须是纯数字！${RESET}"
        return
    fi

    echo -ne "${YELLOW}请输入运行用户组 GID (PGID) [默认: 1000]: ${RESET}"
    read -r pgid
    [[ -z "$pgid" ]] && pgid="1000"
    if ! [[ "$pgid" =~ ^[0-9]+$ ]]; then
        echo -e "${RED}错误: PGID 必须是纯数字！${RESET}"
        return
    fi

    # 3. 数据库密码与更新器 Token（留空自动生成）
    local default_pg_pass
    default_pg_pass=$(gen_hex 16)
    echo -ne "${YELLOW}请输入 PostgreSQL 密码 [留空自动生成]: ${RESET}"
    read -r pg_password
    [[ -z "$pg_password" ]] && pg_password="$default_pg_pass"

    local default_updater_token
    default_updater_token=$(gen_hex 16)
    echo -ne "${YELLOW}请输入控制台一键更新 Token [留空自动生成]: ${RESET}"
    read -r updater_token
    [[ -z "$updater_token" ]] && updater_token="$default_updater_token"

    # 4. 自定义本地挂载路径
    echo -e "${CYAN}====== 2. 存储与数据路径配置 ======${RESET}"
    echo -ne "${YELLOW}请输入配置目录路径 [默认: ./data/config]: ${RESET}"
    read -r input_config
    local path_config_raw="${input_config:-./data/config}"
    local real_path_config
    real_path_config=$(get_real_path "$path_config_raw" "./data/config")

    echo -ne "${YELLOW}请输入缓存目录路径 [默认: ./data/cache]: ${RESET}"
    read -r input_cache
    local path_cache_raw="${input_cache:-./data/cache}"
    local real_path_cache
    real_path_cache=$(get_real_path "$path_cache_raw" "./data/cache")

    echo -ne "${YELLOW}请输入 STRM 目录路径 [默认: ./strm]: ${RESET}"
    read -r input_strm
    local path_strm_raw="${input_strm:-./strm}"
    local real_path_strm
    real_path_strm=$(get_real_path "$path_strm_raw" "./strm")

    echo -ne "${YELLOW}请输入媒体目录路径 [默认: ./media]: ${RESET}"
    read -r input_media
    local path_media_raw="${input_media:-./media}"
    local real_path_media
    real_path_media=$(get_real_path "$path_media_raw" "./media")

    local real_path_pg
    real_path_pg=$(get_real_path "./data/postgres" "./data/postgres")
    local real_path_valkey
    real_path_valkey=$(get_real_path "./data/valkey" "./data/valkey")

    mkdir -p "$real_path_config" "$real_path_cache" "$real_path_strm" "$real_path_media" "$real_path_pg" "$real_path_valkey"

    if [ "$(id -u)" -eq 0 ]; then
        chown -R "${puid}:${pgid}" "$real_path_config" "$real_path_cache" "$real_path_strm" "$real_path_media" 2>/dev/null
    fi

    # 5. 生成独立环境变量文件 .env
    echo -e "${YELLOW}正在生成配置文件 .env...${RESET}"
    cat <<EOF > "$ENV_FILE"
# 监听端口
MERIDIAN_PORT=${custom_port}

# 运行用户 / 组
PUID=${puid}
PGID=${pgid}

# 系统时区
TZ=Asia/Shanghai

# 留空：首次启动自动生成 master.key，保存在配置目录
MERIDIAN_MASTER_KEY=

# 数据库与缓存配置
POSTGRES_USER=meridian
POSTGRES_PASSWORD=${pg_password}
POSTGRES_DB=meridian
DATABASE_URL=postgres://meridian:${pg_password}@postgres:5432/meridian
VALKEY_URL=redis://valkey:6379
MERIDIAN_CACHE_MODE=tiered
MERIDIAN_LOCAL_ROOTS=/app/cache,/strm,/media

# 镜像与控制台一键更新配置
MERIDIAN_IMAGE=alumos0804/meridian:latest
MERIDIAN_UPDATER_URL=http://updater:8080
MERIDIAN_UPDATER_TOKEN=${updater_token}
EOF
    chmod 600 "$ENV_FILE"

    # 6. 生成对应的 docker-compose.yml
    echo -e "${YELLOW}正在生成 docker-compose.yml 配置文件...${RESET}"
    cat <<EOF > "$COMPOSE_FILE"
name: meridian

services:
  postgres:
    image: postgres:18-alpine
    restart: unless-stopped
    environment:
      POSTGRES_USER: \${POSTGRES_USER:-meridian}
      POSTGRES_PASSWORD: \${POSTGRES_PASSWORD}
      POSTGRES_DB: \${POSTGRES_DB:-meridian}
      TZ: \${TZ:-Asia/Shanghai}
    volumes:
      - ${path_config_raw%/*}/postgres:/var/lib/postgresql
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U \${POSTGRES_USER:-meridian} -d \${POSTGRES_DB:-meridian}"]
      interval: 10s
      timeout: 5s
      retries: 6

  valkey:
    image: valkey/valkey:8-alpine
    restart: unless-stopped
    command: ["valkey-server", "--appendonly", "yes"]
    volumes:
      - ${path_config_raw%/*}/valkey:/data
    healthcheck:
      test: ["CMD", "valkey-cli", "ping"]
      interval: 10s
      timeout: 5s
      retries: 6

  meridian:
    image: \${MERIDIAN_IMAGE:-alumos0804/meridian:latest}
    container_name: ${CONTAINER_NAME}
    restart: unless-stopped
    labels:
      com.centurylinklabs.watchtower.enable: "true"
    depends_on:
      postgres:
        condition: service_healthy
      valkey:
        condition: service_healthy
    ports:
      - "\${MERIDIAN_PORT:-8080}:8080"
    environment:
      MERIDIAN_PORT: 8080
      PUID: \${PUID:-1000}
      PGID: \${PGID:-1000}
      TZ: \${TZ:-Asia/Shanghai}
      MERIDIAN_MASTER_KEY: \${MERIDIAN_MASTER_KEY:-}
      DATABASE_URL: \${DATABASE_URL}
      VALKEY_URL: \${VALKEY_URL:-redis://valkey:6379}
      MERIDIAN_CACHE_MODE: \${MERIDIAN_CACHE_MODE:-tiered}
      MERIDIAN_LOCAL_ROOTS: \${MERIDIAN_LOCAL_ROOTS:-/app/cache,/strm,/media}
      MERIDIAN_IMAGE: \${MERIDIAN_IMAGE:-alumos0804/meridian:latest}
      MERIDIAN_UPDATER_URL: \${MERIDIAN_UPDATER_URL:-http://updater:8080}
      MERIDIAN_UPDATER_TOKEN: \${MERIDIAN_UPDATER_TOKEN}
    volumes:
      - ${path_config_raw}:/app/data
      - ${path_cache_raw}:/app/cache
      - ${path_strm_raw}:/strm
      - ${path_media_raw}:/media
    stop_grace_period: 30s

  updater:
    image: nickfedor/watchtower:1.24
    restart: unless-stopped
    environment:
      WATCHTOWER_HTTP_API_ENDPOINTS: update
      WATCHTOWER_HTTP_API_TOKEN: \${MERIDIAN_UPDATER_TOKEN}
      WATCHTOWER_LABEL_ENABLE: "true"
      WATCHTOWER_CLEANUP: "true"
      TZ: \${TZ:-Asia/Shanghai}
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
EOF

    echo -e "${YELLOW}正在通过 Docker Compose 启动 Meridian...${RESET}"
    (cd "$BASE_DIR" && docker compose up -d --force-recreate)

    echo -e "${YELLOW}等待容器初始化 (约3秒)...${RESET}"
    sleep 3

    DETECT_IP=$(get_public_ip)

    echo -e "${GREEN}================================${RESET}"
    echo -e "${GREEN}        Meridian 部署成功！        ${RESET}"
    echo -e "${GREEN}================================${RESET}"
    echo -e "${YELLOW}服务访问地址      : http://${DETECT_IP}:${custom_port}${RESET}"
    echo -e "${YELLOW}PostgreSQL 密码   : ${pg_password}${RESET}"
    echo -e "${YELLOW}一键更新 Token    : ${updater_token}${RESET}"
    echo -e "${YELLOW}配置目录 (含密钥) : ${real_path_config}${RESET}"
    echo -e "${YELLOW}缓存 / STRM / 媒体: ${real_path_cache} / ${real_path_strm} / ${real_path_media}${RESET}"
    echo -e "${YELLOW}环境配置文件路径  : $ENV_FILE${RESET}"
    echo -e "${YELLOW}Docker 配置文件   : $COMPOSE_FILE${RESET}"
    echo -e "${GREEN}================================${RESET}"
}

# 更新 Meridian 镜像
update_utils() {
    if [[ ! -f "$COMPOSE_FILE" ]]; then
        echo -e "${RED}错误: 未检测到配置文件，请先执行选项 1 进行部署！${RESET}"
        return
    fi
    echo -e "${YELLOW}正在从远端拉取 Meridian 最新镜像...${RESET}"
    (cd "$BASE_DIR" && docker compose pull && docker compose up -d --remove-orphans)
    echo -e "${GREEN}更新完成！容器已处于最新状态。${RESET}"
}

# 卸载 Meridian
uninstall_utils() {
    echo -ne "${YELLOW}确定要卸载并删除 Meridian 服务栈吗？(y/n): ${RESET}"
    read -r confirm
    if [ "$confirm" = "y" ] || [ "$confirm" = "Y" ]; then
        if [ -f "$COMPOSE_FILE" ]; then
            (cd "$BASE_DIR" && docker compose down)
            echo -e "${GREEN}服务容器已停止并移除。${RESET}"
            echo -ne "${YELLOW}是否同时彻底删除本地全部配置、数据库与媒体挂载目录？(y/n): ${RESET}"
            read -r clean_data
            if [ "$clean_data" = "y" ] || [ "$clean_data" = "Y" ]; then
                rm -rf "$BASE_DIR"
                echo -e "${GREEN}本地数据已彻底清理。${RESET}"
            fi
        else
            docker rm -f "$CONTAINER_NAME" 2>/dev/null
        fi
        echo -e "${GREEN}卸载完成！${RESET}"
    fi
}

start_utils() { (cd "$BASE_DIR" && docker compose start) && echo -e "${GREEN}容器已启动${RESET}"; }
stop_utils() { (cd "$BASE_DIR" && docker compose stop) && echo -e "${YELLOW}容器已停止${RESET}"; }
restart_utils() { (cd "$BASE_DIR" && docker compose restart) && echo -e "${GREEN}容器已重启${RESET}"; }
logs_utils() { docker logs -f "$CONTAINER_NAME"; }

show_info() {
    get_status_info
    DETECT_IP=$(get_public_ip)
    echo -e "${GREEN}================================${RESET}"
    echo -e "${YELLOW}当前状态         : $status"
    echo -e "${YELLOW}镜像名称         : ${img_version}${RESET}"
    echo -e "${YELLOW}服务访问地址     : http://${DETECT_IP}:${webui_port}${RESET}"
    if [ -f "$ENV_FILE" ]; then
        local current_token
        current_token=$(grep -E "^MERIDIAN_UPDATER_TOKEN=" "$ENV_FILE" | cut -d'=' -f2)
        local current_roots
        current_roots=$(grep -E "^MERIDIAN_LOCAL_ROOTS=" "$ENV_FILE" | cut -d'=' -f2)
        echo -e "${YELLOW}一键更新 Token   : ${current_token}${RESET}"
        echo -e "${YELLOW}本地根目录映射   : ${current_roots}${RESET}"
    fi
    echo -e "${GREEN}================================${RESET}"
}

menu() {
    clear
    get_status_info
    echo -e "${GREEN}================================${RESET}"
    echo -e "${GREEN}    ◈  Meridian 管理面板  ◈     ${RESET}"
    echo -e "${GREEN}================================${RESET}"
    echo -e "${GREEN}状态 :${RESET} $status"
    echo -e "${GREEN}端口 :${RESET} ${YELLOW}${webui_port}${RESET}"
    echo -e "${GREEN}================================${RESET}"
    echo -e "${GREEN}1. 部署启动${RESET}"
    echo -e "${GREEN}2. 更新容器${RESET}"
    echo -e "${GREEN}3. 卸载容器${RESET}"
    echo -e "${GREEN}4. 启动容器${RESET}"
    echo -e "${GREEN}5. 停止容器${RESET}"
    echo -e "${GREEN}6. 重启容器${RESET}"
    echo -e "${GREEN}7. 查看日志${RESET}"
    echo -e "${GREEN}8. 查看配置${RESET}"
    echo -e "${GREEN}0. 退出${RESET}"
    echo -e "${GREEN}================================${RESET}"
    echo -ne "${GREEN}请输入选项: ${RESET}"
    read -r choice
    case "$choice" in
        1) install_utils ;;
        2) update_utils ;;
        3) uninstall_utils ;;
        4) start_utils ;;
        5) stop_utils ;;
        6) restart_utils ;;
        7) logs_utils ;;
        8) show_info ;;
        0) exit 0 ;;
        *) echo -e "${RED}无效选项${RESET}" ;;
    esac
}

while true; do
    menu
    echo -ne "${YELLOW}按回车键继续...${RESET}"
    read -r
done
