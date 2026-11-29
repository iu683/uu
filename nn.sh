#!/bin/bash
# =================================================================
# Navidrome Stat Docker Compose 独立管理面板
# =================================================================

# 颜色
RED="\033[31m"
GREEN="\033[32m"
YELLOW="\033[33m"
CYAN="\033[36m"
RESET="\033[0m"

CONTAINER_NAME="navidrome_stat"
IMAGE_NAME="stepaniah/navidrome-statistic:latest"
BASE_DIR="/opt/docker/navidrome-stat"
COMPOSE_FILE="$BASE_DIR/docker-compose.yml"
ENV_FILE="$BASE_DIR/.env"
DEFAULT_PORT="39421"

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

# 动态获取容器状态、镜像与映射端口
get_status_info() {
    if [ "$(docker ps -q -f name=^/${CONTAINER_NAME}$)" ]; then
        status="${GREEN}运行中${RESET}"
    elif [ "$(docker ps -aq -f name=^/${CONTAINER_NAME}$)" ]; then
        status="${RED}已停止${RESET}"
    else
        status="${RED}未部署${RESET}"
    fi

    if [ "$(docker ps -aq -f name=^/${CONTAINER_NAME}$)" ]; then
        img_version=$(docker inspect -f '{{.Config.Image}}' "$CONTAINER_NAME" 2>/dev/null)
        [[ -z "$img_version" ]] && img_version="$IMAGE_NAME"

        # 动态抓取映射到容器 39421 端口的宿主机实际端口
        stat_port=$(docker inspect -f '{{(index (index .NetworkSettings.Ports "39421/tcp") 0).HostPort}}' "$CONTAINER_NAME" 2>/dev/null)
        [[ -z "$stat_port" ]] && stat_port="$DEFAULT_PORT"
        port_display="${stat_port}"

        navidrome_url=$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$CONTAINER_NAME" 2>/dev/null | grep '^NAVIDROME_URL=' | cut -d'=' -f2-)
        [[ -z "$navidrome_url" ]] && navidrome_url="未设置"
    else
        img_version="${RED}未安装${RESET}"
        port_display="N/A"
        navidrome_url="N/A"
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

# 部署 Navidrome Stat
install_utils() {
    check_dependencies

    mkdir -p "$BASE_DIR"
    DETECT_IP=$(get_public_ip)

    echo -e "${CYAN}====== 1. 目录挂载自定义配置 ======${RESET}"
    echo -e "${YELLOW}提示: 直接回车将默认挂载到 ${BASE_DIR}/data。${RESET}"

    echo -ne "${YELLOW}请输入数据(data)本地挂载路径 [默认: ${BASE_DIR}/data]: ${RESET}"
    read -r input_data
    local path_data_raw="${input_data:-${BASE_DIR}/data}"
    local real_path_data
    real_path_data=$(get_real_path "$path_data_raw" "${BASE_DIR}/data")

    mkdir -p "$real_path_data"
    chown -R 1000:1000 "$real_path_data" 2>/dev/null || true

    echo -e "\n${CYAN}====== 2. 端口与 Navidrome 连接配置 ======${RESET}"

    echo -ne "${YELLOW}请输入宿主机访问端口 [默认: ${DEFAULT_PORT}]: ${RESET}"
    read -r custom_port
    [[ -z "$custom_port" ]] && custom_port="$DEFAULT_PORT"
    if ! [[ "$custom_port" =~ ^[0-9]+$ ]] || [ "$custom_port" -lt 1 ] || [ "$custom_port" -gt 65535 ]; then
        echo -e "${RED}错误: 端口必须是 1-65535 之间的纯数字！${RESET}"
        return
    fi

    echo -ne "${YELLOW}请输入 Navidrome 地址 NAVIDROME_URL (例如 https://navidrome.example.com): ${RESET}"
    read -r navidrome_url_input
    if [[ -z "$navidrome_url_input" ]]; then
        echo -e "${RED}错误: NAVIDROME_URL 不能为空！${RESET}"
        return
    fi

    echo -ne "${YELLOW}请输入 Navidrome 用户名 NAVIDROME_USER: ${RESET}"
    read -r navidrome_user_input
    if [[ -z "$navidrome_user_input" ]]; then
        echo -e "${RED}错误: NAVIDROME_USER 不能为空！${RESET}"
        return
    fi

    echo -ne "${YELLOW}请输入 Navidrome 密码 NAVIDROME_PASS: ${RESET}"
    read -rs navidrome_pass_input
    echo ""
    if [[ -z "$navidrome_pass_input" ]]; then
        echo -e "${RED}错误: NAVIDROME_PASS 不能为空！${RESET}"
        return
    fi

    local default_token
    if command -v openssl &> /dev/null; then
        default_token=$(openssl rand -hex 24)
    else
        default_token=$(date +%s%N | sha256sum | cut -c1-32)
    fi

    echo -ne "${YELLOW}请输入统计接口令牌 STATS_API_TOKEN [留空自动生成]: ${RESET}"
    read -r stats_token_input
    [[ -z "$stats_token_input" ]] && stats_token_input="$default_token"

    echo -ne "${YELLOW}请输入时区 TZ [默认: Asia/Shanghai]: ${RESET}"
    read -r tz_val
    [[ -z "$tz_val" ]] && tz_val="Asia/Shanghai"

    echo -e "${YELLOW}正在生成 .env 与 docker-compose.yml...${RESET}"
    cat <<EOF > "$ENV_FILE"
NAVIDROME_URL=${navidrome_url_input}
NAVIDROME_USER=${navidrome_user_input}
NAVIDROME_PASS=${navidrome_pass_input}
STATS_API_TOKEN=${stats_token_input}
TZ=${tz_val}
EOF
    chmod 600 "$ENV_FILE"

    cat <<EOF > "$COMPOSE_FILE"
services:
  navidrome-stat:
    image: ${IMAGE_NAME}
    container_name: ${CONTAINER_NAME}
    user: "1000:1000"
    restart: unless-stopped
    ports:
      - "${custom_port}:39421"
    volumes:
      - ${path_data_raw}:/data
    environment:
      TZ: \${TZ:-Asia/Shanghai}
      NAVIDROME_URL: \${NAVIDROME_URL:?Set NAVIDROME_URL in .env}
      NAVIDROME_USER: \${NAVIDROME_USER:?Set NAVIDROME_USER in .env}
      NAVIDROME_PASS: \${NAVIDROME_PASS:?Set NAVIDROME_PASS in .env}
      STATS_API_TOKEN: \${STATS_API_TOKEN:?Set STATS_API_TOKEN in .env}
      DATABASE_URL: /data/navidrome_stats.db
EOF

    echo -e "${YELLOW}正在通过 Docker Compose 启动 Navidrome Stat...${RESET}"
    (cd "$BASE_DIR" && docker compose up -d --force-recreate)

    echo -e "${YELLOW}等待容器初始化 (约3秒)...${RESET}"
    sleep 3

    echo -e "${GREEN}================================${RESET}"
    echo -e "${GREEN}   Navidrome Stat 部署成功！     ${RESET}"
    echo -e "${GREEN}================================${RESET}"
    echo -e "${YELLOW}本地访问地址   : http://${DETECT_IP}:${custom_port}${RESET}"
    echo -e "${YELLOW}Navidrome 地址 : ${navidrome_url_input}${RESET}"
    echo -e "${YELLOW}STATS_API_TOKEN: ${stats_token_input}${RESET}"
    echo -e "${YELLOW}数据挂载路径   : ${real_path_data}${RESET}"
    echo -e "${YELLOW}配置文件路径   : ${COMPOSE_FILE}${RESET}"
    echo -e "${GREEN}================================${RESET}"
}

# 更新镜像
update_utils() {
    if [[ ! -f "$COMPOSE_FILE" ]]; then
        echo -e "${RED}错误: 未检测到配置文件，请先执行选项 1 进行部署！${RESET}"
        return
    fi
    echo -e "${YELLOW}正在从远端拉取 Navidrome Stat 最新镜像...${RESET}"
    (cd "$BASE_DIR" && docker compose pull && docker compose up -d --remove-orphans)
    echo -e "${GREEN}更新完成！容器已处于最新状态。${RESET}"
}

# 卸载容器
uninstall_utils() {
    echo -e "${RED}警告: 卸载如果清理数据，将永久丢失您的统计数据库及配置！${RESET}"
    echo -ne "${YELLOW}确定要卸载并删除 ${CONTAINER_NAME} 容器吗？(y/n): ${RESET}"
    read -r confirm
    if [ "$confirm" = "y" ] || [ "$confirm" = "Y" ]; then
        if [ -f "$COMPOSE_FILE" ]; then
            (cd "$BASE_DIR" && docker compose down)
            echo -e "${GREEN}容器已停止并移除。${RESET}"
            echo -ne "${RED}【高风险】是否同时彻底删除本地全量挂载的数据目录 (${BASE_DIR})？(y/n): ${RESET}"
            read -r clean_data
            if [ "$clean_data" = "y" ] || [ "$clean_data" = "Y" ]; then
                rm -rf "$BASE_DIR"
                echo -e "${GREEN}本地所有配置及数据已被彻底销毁。${RESET}"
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
    echo -e "${GREEN}================================${RESET}"
    echo -e "${YELLOW}当前状态       : $status"
    echo -e "${YELLOW}镜像名称       : ${img_version}${RESET}"
    echo -e "${YELLOW}当前映射端口   : ${port_display}${RESET}"
    echo -e "${YELLOW}NAVIDROME_URL  : ${navidrome_url}${RESET}"
    echo -e "${YELLOW}配置目录       : ${BASE_DIR}${RESET}"
    echo -e "${GREEN}================================${RESET}"
}

menu() {
    clear
    get_status_info
    echo -e "${GREEN}================================${RESET}"
    echo -e "${GREEN}  ◈ Navidrome Stat 管理面板 ◈    ${RESET}"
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
