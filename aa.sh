#!/bin/bash
# =================================================================
# RooMusic Server Docker Compose 独立管理面板
# =================================================================

# 颜色
RED="\033[31m"
GREEN="\033[32m"
YELLOW="\033[33m"
CYAN="\033[36m"
RESET="\033[0m"

APP_CONTAINER_NAME="roomusic-app"
PTP_CONTAINER_NAME="roomusic-ptp"
DB_CONTAINER_NAME="roomusic-postgres"
BASE_DIR="/opt/roomusic-server"
COMPOSE_FILE="$BASE_DIR/docker-compose.yml"
ENV_FILE="$BASE_DIR/.env"
DB_PASS_FILE="$BASE_DIR/secrets/postgres_password"
DEFAULT_HTTP_PORT="8090"
DEFAULT_DB_PORT="55439"
DEFAULT_PTP_ADDR="127.0.0.1:55440"

# 检测依赖
check_dependencies() {
    if ! command -v docker &> /dev/null; then
        echo -e "${RED}错误: 未检测到 Docker，请先安装 Docker！${RESET}"
        exit 1
    fi
    if ! docker compose version &> /dev/null; then
        echo -e "${RED}错误: 未检测到 Docker Compose 插件，请先安装！${RESET}"
        exit 1
    fi
}

# 动态获取服务状态、端口与配置信息
get_status_info() {
    local app_running=0
    local db_running=0
    local any_exists=0
    local db_mode="builtin"

    [ -n "$(docker ps -q -f name=^/${APP_CONTAINER_NAME}$)" ] && app_running=1
    [ -n "$(docker ps -q -f name=^/${DB_CONTAINER_NAME}$)" ] && db_running=1
    [ -n "$(docker ps -aq -f name=^/${APP_CONTAINER_NAME}$)" ] || [ -n "$(docker ps -aq -f name=^/${DB_CONTAINER_NAME}$)" ] || [ -n "$(docker ps -aq -f name=^/${PTP_CONTAINER_NAME}$)" ] && any_exists=1

    if [[ -f "$ENV_FILE" ]]; then
        db_mode=$(grep -E '^ROOMUSIC_DB_MODE=' "$ENV_FILE" | cut -d'=' -f2-)
        [[ -z "$db_mode" ]] && db_mode="builtin"
    fi

    if [[ "$db_mode" == "external" ]]; then
        if [[ "$app_running" -eq 1 ]]; then
            status="${GREEN}运行中 (外部库)${RESET}"
        elif [[ "$any_exists" -eq 1 ]]; then
            status="${RED}已停止/异常${RESET}"
        else
            status="${RED}未部署${RESET}"
        fi
    else
        if [[ "$app_running" -eq 1 && "$db_running" -eq 1 ]]; then
            status="${GREEN}运行中${RESET}"
        elif [[ "$any_exists" -eq 1 ]]; then
            status="${RED}已停止/异常${RESET}"
        else
            status="${RED}未部署${RESET}"
        fi
    fi

    if [[ -f "$ENV_FILE" ]]; then
        http_port=$(grep -E '^ROOMUSIC_HTTP_PORT=' "$ENV_FILE" | cut -d'=' -f2-)
        [[ -z "$http_port" ]] && http_port="$DEFAULT_HTTP_PORT"
        port_display="${http_port} (host)"

        img_repo=$(grep -E '^ROOMUSIC_IMAGE=' "$ENV_FILE" | cut -d'=' -f2-)
        [[ -z "$img_repo" ]] && img_repo="qlqqs/roomusic"
        img_ver=$(grep -E '^ROOMUSIC_VERSION=' "$ENV_FILE" | cut -d'=' -f2-)
        [[ -z "$img_ver" ]] && img_ver="latest"
        img_version="${img_repo}:${img_ver}"

        music_dir_display=$(grep -E '^ROOMUSIC_MUSIC_DIR=' "$ENV_FILE" | cut -d'=' -f2-)
        [[ -z "$music_dir_display" ]] && music_dir_display="未设置"

        tz_display=$(grep -E '^ROOMUSIC_TIMEZONE=' "$ENV_FILE" | cut -d'=' -f2-)
        [[ -z "$tz_display" ]] && tz_display="Asia/Shanghai"

        if [[ "$db_mode" == "external" ]]; then
            ext_host=$(grep -E '^ROOMUSIC_EXT_DB_HOST=' "$ENV_FILE" | cut -d'=' -f2-)
            ext_port=$(grep -E '^ROOMUSIC_EXT_DB_PORT=' "$ENV_FILE" | cut -d'=' -f2-)
            ext_name=$(grep -E '^ROOMUSIC_EXT_DB_NAME=' "$ENV_FILE" | cut -d'=' -f2-)
            db_display="外部数据库 (${ext_host}:${ext_port}/${ext_name})"
        else
            local db_p
            db_p=$(grep -E '^ROOMUSIC_DB_PORT=' "$ENV_FILE" | cut -d'=' -f2-)
            [[ -z "$db_p" ]] && db_p="$DEFAULT_DB_PORT"
            db_display="内置 PostgreSQL (127.0.0.1:${db_p})"
        fi
    elif [[ "$any_exists" -eq 1 ]]; then
        img_version=$(docker inspect -f '{{.Config.Image}}' "$APP_CONTAINER_NAME" 2>/dev/null || echo "qlqqs/roomusic:latest")
        port_display="$DEFAULT_HTTP_PORT (host)"
        music_dir_display="未知"
        tz_display="Asia/Shanghai"
        db_display="未知"
    else
        img_version="${RED}未安装${RESET}"
        port_display="N/A"
        music_dir_display="N/A"
        tz_display="N/A"
        db_display="N/A"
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
            ip=$(wget -qO- --timeout=3 --tries=1 -6 --no-check-certificate "$url" 2>/dev/null) && [[ -n "$ip" ]] && echo "$ip" && return 0
        done
    fi
    echo "127.0.0.1" && return 0
}

# 处理绝对路径与相对路径转换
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

# 部署 RooMusic Server
install_utils() {
    check_dependencies

    mkdir -p "$BASE_DIR" "$BASE_DIR/data" "$BASE_DIR/postgres" "$BASE_DIR/secrets"
    DETECT_IP=$(get_public_ip)

    echo -e "${CYAN}====== 1. 音乐目录与存储路径配置 ======${RESET}"
    echo -ne "${YELLOW}请输入音乐目录绝对路径 ROOMUSIC_MUSIC_DIR (必填): ${RESET}"
    read -r music_dir_input
    if [[ -z "$music_dir_input" ]]; then
        echo -e "${RED}错误: ROOMUSIC_MUSIC_DIR 不能为空！${RESET}"
        return
    fi
    if [[ ! -d "$music_dir_input" ]]; then
        echo -e "${RED}错误: 音乐目录不存在: ${music_dir_input}${RESET}"
        return
    fi

    echo -ne "${YELLOW}请输入备份目录路径 [默认: ${BASE_DIR}/backups]: ${RESET}"
    read -r backup_dir_input
    local backup_dir_raw="${backup_dir_input:-${BASE_DIR}/backups}"
    local real_backup_dir
    real_backup_dir=$(get_real_path "$backup_dir_raw" "${BASE_DIR}/backups")
    mkdir -p "$real_backup_dir"

    echo -e "\n${CYAN}====== 2. 数据库模式配置 (内置 / 外部) ======${RESET}"
    echo -e "  1) 内置 PostgreSQL 容器 (自动部署与初始化)"
    echo -e "  2) 连接外部 PostgreSQL 数据库"
    echo -ne "${YELLOW}请选择数据库模式 [默认: 1]: ${RESET}"
    read -r db_choice
    [[ -z "$db_choice" ]] && db_choice="1"

    local db_mode="builtin"
    local custom_db_port="$DEFAULT_DB_PORT"
    local ext_db_host=""
    local ext_db_port="5432"
    local ext_db_name="roomusic"
    local ext_db_user="roomusic"
    local ext_db_pass=""
    local ext_db_sslmode="disable"
    local app_db_url=""

    if [[ "$db_choice" == "2" ]]; then
        db_mode="external"
        echo -ne "${YELLOW}请输入外部数据库地址 (Host/IP, 必填): ${RESET}"
        read -r ext_db_host
        if [[ -z "$ext_db_host" ]]; then
            echo -e "${RED}错误: 外部数据库地址不能为空！${RESET}"
            return
        fi

        echo -ne "${YELLOW}请输入外部数据库端口 [默认: 5432]: ${RESET}"
        read -r ext_db_port
        [[ -z "$ext_db_port" ]] && ext_db_port="5432"
        if ! [[ "$ext_db_port" =~ ^[0-9]+$ ]] || [ "$ext_db_port" -lt 1 ] || [ "$ext_db_port" -gt 65535 ]; then
            echo -e "${RED}错误: 数据库端口必须是 1-65535 之间的纯数字！${RESET}"
            return
        fi

        echo -ne "${YELLOW}请输入数据库名称 [默认: roomusic]: ${RESET}"
        read -r ext_db_name
        [[ -z "$ext_db_name" ]] && ext_db_name="roomusic"

        echo -ne "${YELLOW}请输入数据库用户名 [默认: roomusic]: ${RESET}"
        read -r ext_db_user
        [[ -z "$ext_db_user" ]] && ext_db_user="roomusic"

        echo -ne "${YELLOW}请输入数据库密码 (必填): ${RESET}"
        read -rs ext_db_pass
        echo ""
        if [[ -z "$ext_db_pass" ]]; then
            echo -e "${RED}错误: 外部数据库密码不能为空！${RESET}"
            return
        fi

        echo -ne "${YELLOW}请输入 SSL 模式 (disable/prefer/require) [默认: disable]: ${RESET}"
        read -r ext_db_sslmode
        [[ -z "$ext_db_sslmode" ]] && ext_db_sslmode="disable"

        printf "%s" "$ext_db_pass" > "$DB_PASS_FILE"
        chmod 600 "$DB_PASS_FILE"

        app_db_url="postgres://${ext_db_user}@${ext_db_host}:${ext_db_port}/${ext_db_name}?sslmode=${ext_db_sslmode}"
    elif [[ "$db_choice" == "1" ]]; then
        db_mode="builtin"
        echo -ne "${YELLOW}请输入数据库回环端口 ROOMUSIC_DB_PORT [默认: ${DEFAULT_DB_PORT}]: ${RESET}"
        read -r custom_db_port
        [[ -z "$custom_db_port" ]] && custom_db_port="$DEFAULT_DB_PORT"
        if ! [[ "$custom_db_port" =~ ^[0-9]+$ ]] || [ "$custom_db_port" -lt 1 ] || [ "$custom_db_port" -gt 65535 ]; then
            echo -e "${RED}错误: 数据库端口必须是 1-65535 之间的纯数字！${RESET}"
            return
        fi
        app_db_url="postgres://roomusic@127.0.0.1:${custom_db_port}/roomusic?sslmode=disable"
    else
        echo -e "${RED}错误: 无效的数据库模式选项！${RESET}"
        return
    fi

    echo -e "\n${CYAN}====== 3. 端口、身份与运行参数配置 ======${RESET}"
    echo -ne "${YELLOW}请输入网页访问端口 ROOMUSIC_HTTP_PORT [默认: ${DEFAULT_HTTP_PORT}]: ${RESET}"
    read -r custom_http_port
    [[ -z "$custom_http_port" ]] && custom_http_port="$DEFAULT_HTTP_PORT"
    if ! [[ "$custom_http_port" =~ ^[0-9]+$ ]] || [ "$custom_http_port" -lt 1 ] || [ "$custom_http_port" -gt 65535 ]; then
        echo -e "${RED}错误: 端口必须是 1-65535 之间的纯数字！${RESET}"
        return
    fi

    echo -ne "${YELLOW}请输入运行用户 ID (PUID) [默认: 1000]: ${RESET}"
    read -r puid_val
    [[ -z "$puid_val" ]] && puid_val="1000"

    echo -ne "${YELLOW}请输入运行组 ID (PGID) [默认: 1000]: ${RESET}"
    read -r pgid_val
    [[ -z "$pgid_val" ]] && pgid_val="1000"

    echo -ne "${YELLOW}请输入镜像版本 ROOMUSIC_VERSION [默认: latest]: ${RESET}"
    read -r ver_val
    [[ -z "$ver_val" ]] && ver_val="latest"

    echo -ne "${YELLOW}请输入时区 ROOMUSIC_TIMEZONE [默认: Asia/Shanghai]: ${RESET}"
    read -r tz_val
    [[ -z "$tz_val" ]] && tz_val="Asia/Shanghai"

    echo -ne "${YELLOW}经反代访问时允许的网址 ROOMUSIC_ALLOWED_ORIGINS (可选，留空跳过): ${RESET}"
    read -r allowed_origins_val

    echo -e "${YELLOW}正在生成 .env 与 docker-compose.yml...${RESET}"
    cat <<EOF > "$ENV_FILE"
ROOMUSIC_MUSIC_DIR=${music_dir_input}
PUID=${puid_val}
PGID=${pgid_val}
ROOMUSIC_IMAGE=qlqqs/roomusic
ROOMUSIC_VERSION=${ver_val}
ROOMUSIC_HTTP_PORT=${custom_http_port}
ROOMUSIC_DB_MODE=${db_mode}
ROOMUSIC_DB_PORT=${custom_db_port}
ROOMUSIC_EXT_DB_HOST=${ext_db_host}
ROOMUSIC_EXT_DB_PORT=${ext_db_port}
ROOMUSIC_EXT_DB_NAME=${ext_db_name}
ROOMUSIC_EXT_DB_USER=${ext_db_user}
ROOMUSIC_EXT_DB_SSLMODE=${ext_db_sslmode}
ROOMUSIC_DATABASE_URL=${app_db_url}
ROOMUSIC_PTP_ADDR=${DEFAULT_PTP_ADDR}
ROOMUSIC_BACKUP_DIR=${backup_dir_raw}
ROOMUSIC_TIMEZONE=${tz_val}
ROOMUSIC_ALLOWED_ORIGINS=${allowed_origins_val}
ROOMUSIC_APP_CONTAINER_NAME=${APP_CONTAINER_NAME}
ROOMUSIC_POSTGRES_CONTAINER_NAME=${DB_CONTAINER_NAME}
ROOMUSIC_PTP_CONTAINER_NAME=${PTP_CONTAINER_NAME}
EOF
    chmod 600 "$ENV_FILE"

    if [[ "$db_mode" == "external" ]]; then
        chown -R "${puid_val}:${pgid_val}" "$BASE_DIR/secrets" "$BASE_DIR/data" "$real_backup_dir" 2>/dev/null || true
        chmod 700 "$BASE_DIR/secrets" "$BASE_DIR/data" "$real_backup_dir" 2>/dev/null || true
        chmod 600 "$DB_PASS_FILE" 2>/dev/null || true

        cat <<'EOF' > "$COMPOSE_FILE"
name: roomusic-server

x-logging: &logging
  driver: json-file
  options: { max-size: "10m", max-file: "5" }

services:
  app:
    container_name: "${ROOMUSIC_APP_CONTAINER_NAME:-roomusic-app}"
    user: "${PUID:-1000}:${PGID:-1000}"
    image: "${ROOMUSIC_IMAGE:-qlqqs/roomusic}:${ROOMUSIC_VERSION:-latest}"
    network_mode: host
    environment:
      ROOMUSIC_ENV: production
      ROOMUSIC_HTTP_ADDR: "0.0.0.0:${ROOMUSIC_HTTP_PORT:-8090}"
      ROOMUSIC_PTP_ADDR: "${ROOMUSIC_PTP_ADDR:-127.0.0.1:55440}"
      ROOMUSIC_LAN_URL: "${ROOMUSIC_LAN_URL:-}"
      ROOMUSIC_INSIGHTS_DISABLED: "${ROOMUSIC_INSIGHTS_DISABLED:-false}"
      ROOMUSIC_INSIGHTS_URL: "${ROOMUSIC_INSIGHTS_URL:-}"
      ROOMUSIC_SOURCE_URL: "${ROOMUSIC_SOURCE_URL:-}"
      ROOMUSIC_DATABASE_URL: "${ROOMUSIC_DATABASE_URL}"
      ROOMUSIC_DB_PASSWORD_FILE: /run/secrets/postgres_password
      ROOMUSIC_ALLOWED_ORIGINS: "${ROOMUSIC_ALLOWED_ORIGINS:-}"
      ROOMUSIC_ALLOWED_LIBRARY_ROOTS: /music
      ROOMUSIC_SCAN_WORKERS: "${ROOMUSIC_SCAN_WORKERS:-4}"
      ROOMUSIC_DATA_DIR: /data
      ROOMUSIC_BACKUP_DIR: /backups
      ROOMUSIC_FPCALC_PATH: /usr/local/bin/fpcalc
      ROOMUSIC_FFMPEG_PATH: /usr/local/bin/ffmpeg
      ROOMUSIC_TIMEZONE: "${ROOMUSIC_TIMEZONE:-Asia/Shanghai}"
      ROOMUSIC_BACKUP_HOUR: "${ROOMUSIC_BACKUP_HOUR:-3}"
      ROOMUSIC_BACKUP_KEEP_DAYS: "${ROOMUSIC_BACKUP_KEEP_DAYS:-14}"
      ROOMUSIC_MEDIA_CACHE_MAX_MIB: "${ROOMUSIC_MEDIA_CACHE_MAX_MIB:-10240}"
    healthcheck:
      test: ["CMD-SHELL", 'wget -q -O /dev/null "http://127.0.0.1:$${ROOMUSIC_HTTP_ADDR##*:}/readyz"']
    volumes:
      - type: bind
        source: "${ROOMUSIC_MUSIC_DIR:?请在 .env 里填写 ROOMUSIC_MUSIC_DIR（音乐目录的绝对路径）}"
        target: /music
        read_only: true
        bind: { create_host_path: false }
      - ./data:/data
      - ./secrets:/run/secrets:ro
      - "${ROOMUSIC_BACKUP_DIR:-./backups}:/backups"
    read_only: true
    tmpfs: ["/tmp:size=64m,mode=1777"]
    cap_drop: [ALL]
    security_opt: ["no-new-privileges:true"]
    restart: unless-stopped
    logging: *logging

  ptp:
    container_name: "${ROOMUSIC_PTP_CONTAINER_NAME:-roomusic-ptp}"
    image: "${ROOMUSIC_IMAGE:-qlqqs/roomusic}:${ROOMUSIC_VERSION:-latest}"
    entrypoint: ["/app/roomusic-ptp"]
    user: "0:0"
    network_mode: host
    environment:
      ROOMUSIC_PTP_ADDR: "${ROOMUSIC_PTP_ADDR:-127.0.0.1:55440}"
    read_only: true
    cap_drop: [ALL]
    cap_add: [NET_BIND_SERVICE]
    security_opt: ["no-new-privileges:true"]
    healthcheck:
      disable: true
    restart: unless-stopped
    logging: *logging
EOF
    else
        cat <<'EOF' > "$COMPOSE_FILE"
name: roomusic-server

x-postgres-image: &postgres-image postgres:18.1-alpine3.23@sha256:aa6eb304ddb6dd26df23d05db4e5cb05af8951cda3e0dc57731b771e0ef4ab29
x-logging: &logging
  driver: json-file
  options: { max-size: "10m", max-file: "5" }

services:
  app:
    container_name: "${ROOMUSIC_APP_CONTAINER_NAME:-roomusic-app}"
    user: "${PUID:-1000}:${PGID:-1000}"
    image: "${ROOMUSIC_IMAGE:-qlqqs/roomusic}:${ROOMUSIC_VERSION:-latest}"
    network_mode: host
    environment:
      ROOMUSIC_ENV: production
      ROOMUSIC_HTTP_ADDR: "0.0.0.0:${ROOMUSIC_HTTP_PORT:-8090}"
      ROOMUSIC_PTP_ADDR: "${ROOMUSIC_PTP_ADDR:-127.0.0.1:55440}"
      ROOMUSIC_LAN_URL: "${ROOMUSIC_LAN_URL:-}"
      ROOMUSIC_INSIGHTS_DISABLED: "${ROOMUSIC_INSIGHTS_DISABLED:-false}"
      ROOMUSIC_INSIGHTS_URL: "${ROOMUSIC_INSIGHTS_URL:-}"
      ROOMUSIC_SOURCE_URL: "${ROOMUSIC_SOURCE_URL:-}"
      ROOMUSIC_DATABASE_URL: "${ROOMUSIC_DATABASE_URL:-postgres://roomusic@127.0.0.1:${ROOMUSIC_DB_PORT:-55439}/roomusic?sslmode=disable}"
      ROOMUSIC_DB_PASSWORD_FILE: /run/secrets/postgres_password
      ROOMUSIC_ALLOWED_ORIGINS: "${ROOMUSIC_ALLOWED_ORIGINS:-}"
      ROOMUSIC_ALLOWED_LIBRARY_ROOTS: /music
      ROOMUSIC_SCAN_WORKERS: "${ROOMUSIC_SCAN_WORKERS:-4}"
      ROOMUSIC_DATA_DIR: /data
      ROOMUSIC_BACKUP_DIR: /backups
      ROOMUSIC_FPCALC_PATH: /usr/local/bin/fpcalc
      ROOMUSIC_FFMPEG_PATH: /usr/local/bin/ffmpeg
      ROOMUSIC_TIMEZONE: "${ROOMUSIC_TIMEZONE:-Asia/Shanghai}"
      ROOMUSIC_BACKUP_HOUR: "${ROOMUSIC_BACKUP_HOUR:-3}"
      ROOMUSIC_BACKUP_KEEP_DAYS: "${ROOMUSIC_BACKUP_KEEP_DAYS:-14}"
      ROOMUSIC_MEDIA_CACHE_MAX_MIB: "${ROOMUSIC_MEDIA_CACHE_MAX_MIB:-10240}"
    healthcheck:
      test: ["CMD-SHELL", 'wget -q -O /dev/null "http://127.0.0.1:$${ROOMUSIC_HTTP_ADDR##*:}/readyz"']
    volumes:
      - type: bind
        source: "${ROOMUSIC_MUSIC_DIR:?请在 .env 里填写 ROOMUSIC_MUSIC_DIR（音乐目录的绝对路径）}"
        target: /music
        read_only: true
        bind: { create_host_path: false }
      - ./data:/data
      - ./secrets:/run/secrets:ro
      - "${ROOMUSIC_BACKUP_DIR:-./backups}:/backups"
    read_only: true
    tmpfs: ["/tmp:size=64m,mode=1777"]
    cap_drop: [ALL]
    security_opt: ["no-new-privileges:true"]
    depends_on:
      postgres: { condition: service_healthy, restart: true }
    restart: unless-stopped
    logging: *logging

  ptp:
    container_name: "${ROOMUSIC_PTP_CONTAINER_NAME:-roomusic-ptp}"
    image: "${ROOMUSIC_IMAGE:-qlqqs/roomusic}:${ROOMUSIC_VERSION:-latest}"
    entrypoint: ["/app/roomusic-ptp"]
    user: "0:0"
    network_mode: host
    environment:
      ROOMUSIC_PTP_ADDR: "${ROOMUSIC_PTP_ADDR:-127.0.0.1:55440}"
    read_only: true
    cap_drop: [ALL]
    cap_add: [NET_BIND_SERVICE]
    security_opt: ["no-new-privileges:true"]
    healthcheck:
      disable: true
    restart: unless-stopped
    logging: *logging

  postgres:
    container_name: "${ROOMUSIC_POSTGRES_CONTAINER_NAME:-roomusic-postgres}"
    image: *postgres-image
    entrypoint:
      - /bin/sh
      - -ec
      - |
        password_file=$$POSTGRES_PASSWORD_FILE
        if [ ! -s "$$password_file" ]; then
          if [ -d "$$PGDATA" ]; then
            existing=$$(find "$$PGDATA" -mindepth 1 -maxdepth 1 -print -quit)
            if [ -n "$$existing" ]; then
              echo '数据库已存在但缺少密码文件 secrets/postgres_password，请从备份恢复该文件' >&2
              exit 1
            fi
          fi
          (
            umask 077
            set -o pipefail
            tmp=$$(mktemp "$$password_file.XXXXXX")
            trap 'rm -f "$$tmp"' EXIT
            od -An -v -N32 -tx1 /dev/urandom | tr -d ' \n' > "$$tmp"
            test "$$(wc -c < "$$tmp")" -eq 64
            mv "$$tmp" "$$password_file"
          )
        fi
        for dir in /run/secrets /prep/data /prep/backups; do
          if [ "$$(stat -c %u "$$dir")" = 0 ]; then
            chown "$$PUID:$$PGID" "$$dir" || echo "请在 NAS 上为 $$PUID:$$PGID 授予 $$dir 的读写权限" >&2
          fi
          if [ "$$(stat -c %a "$$dir")" != 700 ]; then
            chmod 0700 "$$dir" || echo "无法收紧 $$dir 的权限（网络存储或 ACL），请在 NAS 上只给 $$PUID:$$PGID 读写" >&2
          fi
        done
        chown "$$PUID:$$PGID" "$$password_file" || echo "请在 NAS 上将密码文件属主设为 $$PUID:$$PGID" >&2
        if [ "$$(stat -c %a "$$password_file")" != 600 ]; then
          chmod 0600 "$$password_file" || echo "无法收紧密码文件的权限，请在 NAS 上只给 $$PUID:$$PGID 读取" >&2
        fi
        exec docker-entrypoint.sh postgres
    environment:
      PUID: "${PUID:-1000}"
      PGID: "${PGID:-1000}"
      POSTGRES_DB: roomusic
      POSTGRES_USER: roomusic
      POSTGRES_PASSWORD_FILE: /run/secrets/postgres_password
    volumes:
      - ./postgres:/var/lib/postgresql
      - ./secrets:/run/secrets
      - ./data:/prep/data
      - "${ROOMUSIC_BACKUP_DIR:-./backups}:/prep/backups"
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U roomusic -d roomusic"]
      interval: 5s
      timeout: 5s
      retries: 12
    stop_grace_period: 60s
    networks: [roomusic]
    restart: unless-stopped
    logging: *logging
    ports:
      - "127.0.0.1:${ROOMUSIC_DB_PORT:-55439}:5432"

networks:
  roomusic:
    driver: bridge
EOF
    fi

    echo -e "${YELLOW}正在通过 Docker Compose 启动 RooMusic Server（等待健康检查）...${RESET}"
    (cd "$BASE_DIR" && docker compose up -d --wait --force-recreate)

    echo -e "${GREEN}================================${RESET}"
    echo -e "${GREEN}  RooMusic Server 部署成功！    ${RESET}"
    echo -e "${GREEN}================================${RESET}"
    echo -e "${YELLOW}访问地址       : http://${DETECT_IP}:${custom_http_port}${RESET}"
    echo -e "${YELLOW}数据库配置     : ${db_display}${RESET}"
    echo -e "${YELLOW}音乐目录       : ${music_dir_input} (只读)${RESET}"
    echo -e "${YELLOW}备份目录       : ${real_backup_dir}${RESET}"
    echo -e "${YELLOW}运行身份       : ${puid_val}:${pgid_val}${RESET}"
    echo -e "${YELLOW}时区配置       : ${tz_val}${RESET}"
    echo -e "${YELLOW}配置文件路径   : ${COMPOSE_FILE}${RESET}"
    echo -e "${GREEN}================================${RESET}"
}

# 更新镜像
update_utils() {
    if [[ ! -f "$COMPOSE_FILE" ]]; then
        echo -e "${RED}错误: 未检测到配置文件，请先执行选项 1 进行部署！${RESET}"
        return
    fi
    echo -e "${YELLOW}正在从远端拉取 RooMusic Server 最新镜像...${RESET}"
    (cd "$BASE_DIR" && docker compose pull && docker compose up -d --wait --remove-orphans)
    echo -e "${GREEN}更新完成！服务已处于最新状态。${RESET}"
}

# 卸载容器
uninstall_utils() {
    echo -e "${RED}警告: 卸载如果清理数据，将永久丢失您的 RooMusic 数据库、密钥及配置！${RESET}"
    echo -ne "${YELLOW}确定要卸载并删除 ${BASE_DIR} 下的服务吗？(y/n): ${RESET}"
    read -r confirm
    if [ "$confirm" = "y" ] || [ "$confirm" = "Y" ]; then
        if [ -f "$COMPOSE_FILE" ]; then
            (cd "$BASE_DIR" && docker compose down)
            echo -e "${GREEN}服务已停止并移除。${RESET}"
            echo -ne "${RED}【高风险】是否同时彻底删除本地全量挂载的配置与数据目录 (${BASE_DIR})？(y/n): ${RESET}"
            read -r clean_data
            if [ "$clean_data" = "y" ] || [ "$clean_data" = "Y" ]; then
                rm -rf "$BASE_DIR"
                echo -e "${GREEN}本地所有配置及数据已被彻底销毁。${RESET}"
            fi
        else
            docker rm -f "$APP_CONTAINER_NAME" "$PTP_CONTAINER_NAME" "$DB_CONTAINER_NAME" 2>/dev/null
        fi
        echo -e "${GREEN}卸载完成！${RESET}"
    fi
}

start_utils() { (cd "$BASE_DIR" && docker compose start) && echo -e "${GREEN}服务已启动${RESET}"; }
stop_utils() { (cd "$BASE_DIR" && docker compose stop) && echo -e "${YELLOW}服务已停止${RESET}"; }
restart_utils() { (cd "$BASE_DIR" && docker compose restart) && echo -e "${GREEN}服务已重启${RESET}"; }
logs_utils() { (cd "$BASE_DIR" && docker compose logs -f); }

show_info() {
    get_status_info
    echo -e "${GREEN}================================${RESET}"
    echo -e "${YELLOW}当前状态       : $status"
    echo -e "${YELLOW}应用镜像       : ${img_version}${RESET}"
    echo -e "${YELLOW}网页端口/模式  : ${port_display}${RESET}"
    echo -e "${YELLOW}数据库配置     : ${db_display}${RESET}"
    echo -e "${YELLOW}音乐目录       : ${music_dir_display}${RESET}"
    echo -e "${YELLOW}时区配置       : ${tz_display}${RESET}"
    echo -e "${YELLOW}配置目录       : ${BASE_DIR}${RESET}"
    echo -e "${GREEN}================================${RESET}"
}

menu() {
    clear
    get_status_info
    echo -e "${GREEN}================================${RESET}"
    echo -e "${GREEN} ◈ RooMusic Server 管理面板 ◈   ${RESET}"
    echo -e "${GREEN}================================${RESET}"
    echo -e "${GREEN}状态 :${RESET} $status"
    echo -e "${GREEN}端口 :${RESET} ${YELLOW}${port_display}${RESET}"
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
