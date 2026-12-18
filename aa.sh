#!/bin/bash
# =================================================================
# ECS Controller Docker Compose 独立管理面板
# =================================================================

# 颜色
RED="\033[31m"
GREEN="\033[32m"
YELLOW="\033[33m"
CYAN="\033[36m"
RESET="\033[0m"

CONTAINER_NAME="ecs-controller"
VOLUME_NAME="ecs_controller_data"
BASE_DIR="/opt/ecs-controller"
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
            webui_port=$(grep -E "^ECS_PORT=" "$ENV_FILE" | cut -d'=' -f2)
        fi
        [[ -z "$webui_port" ]] && webui_port="43211"
    else
        img_version="${RED}未安装${RESET}"
        if [[ -f "$ENV_FILE" ]]; then
            webui_port=$(grep -E "^ECS_PORT=" "$ENV_FILE" | cut -d'=' -f2)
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

# 提取首次初始化口令
print_setup_token_hint() {
    local token_line
    token_line=$(docker logs "$CONTAINER_NAME" 2>&1 | grep -iE "ECS_SETUP_TOKEN|setup.?token|初始化口令" | tail -n 5)
    echo -e "${CYAN}====== 首次初始化口令提示 ======${RESET}"
    if [[ -n "$token_line" ]]; then
        echo "$token_line"
    else
        echo -e "${YELLOW}暂未在最新日志中匹配到 ECS_SETUP_TOKEN，请执行: docker logs ${CONTAINER_NAME}${RESET}"
    fi
}

# 部署 ECS Controller
install_utils() {
    check_dependencies
    mkdir -p "$BASE_DIR"

    echo -e "${CYAN}====== 1. 基础安全与网络配置 ======${RESET}"

    # 1. 服务监听端口
    echo -ne "${YELLOW}请输入宿主机监听端口 [默认: 43211]: ${RESET}"
    read -r custom_port
    [[ -z "$custom_port" ]] && custom_port="43211"
    if ! [[ "$custom_port" =~ ^[0-9]+$ ]] || [ "$custom_port" -lt 1 ] || [ "$custom_port" -gt 65535 ]; then
        echo -e "${RED}错误: 端口必须是 1-65535 之间的数字！${RESET}"
        return
    fi

    # 2. 是否绑定本机回环（配合反代使用）
    echo -ne "${YELLOW}是否仅绑定 127.0.0.1（反代推荐）？(y/N): ${RESET}"
    read -r bind_local
    local bind_ip=""
    if [[ "$bind_local" == "y" || "$bind_local" == "Y" ]]; then
        bind_ip="127.0.0.1:"
    fi

    # 3. Cookie Secure
    echo -ne "${YELLOW}是否通过 HTTPS 反代访问 (ECS_COOKIE_SECURE)？(y/N): ${RESET}"
    read -r cookie_https
    local cookie_secure="0"
    if [[ "$cookie_https" == "y" || "$cookie_https" == "Y" ]]; then
        cookie_secure="1"
    fi

    # 4. 后台巡检周期
    echo -ne "${YELLOW}请输入后台巡检周期（秒） [默认: 60]: ${RESET}"
    read -r monitor_interval
    [[ -z "$monitor_interval" ]] && monitor_interval="60"
    if ! [[ "$monitor_interval" =~ ^[0-9]+$ ]] || [ "$monitor_interval" -lt 5 ]; then
        echo -e "${RED}错误: 巡检周期必须是大于等于 5 的整数！${RESET}"
        return
    fi

    # 5. 生成 .env
    echo -e "${YELLOW}正在生成配置文件 .env...${RESET}"
    cat <<EOF > "$ENV_FILE"
# 宿主机监听端口与绑定地址
ECS_BIND_IP=${bind_ip}
ECS_PORT=${custom_port}

# 镜像地址
ECS_IMAGE=ghcr.io/clawpai/cdt-ecs:latest

# 系统时区与运行参数
TZ=Asia/Shanghai
ECS_DATA_DIR=/var/lib/ecs-controller
ECS_HTTP_ADDR=:8080
ECS_COOKIE_SECURE=${cookie_secure}
ECS_MONITOR_INTERVAL=${monitor_interval}
EOF
    chmod 600 "$ENV_FILE"

    # 6. 生成 docker-compose.yml
    echo -e "${YELLOW}正在生成 docker-compose.yml 配置文件...${RESET}"
    cat <<EOF > "$COMPOSE_FILE"
name: ecs-controller

services:
  ecs-controller:
    image: \${ECS_IMAGE:-ghcr.io/clawpai/cdt-ecs:latest}
    container_name: ${CONTAINER_NAME}
    restart: unless-stopped
    ports:
      - "\${ECS_BIND_IP:-}\${ECS_PORT:-43211}:8080"
    volumes:
      - ${VOLUME_NAME}:/var/lib/ecs-controller
    environment:
      TZ: \${TZ:-Asia/Shanghai}
      ECS_DATA_DIR: \${ECS_DATA_DIR:-/var/lib/ecs-controller}
      ECS_HTTP_ADDR: \${ECS_HTTP_ADDR:-:8080}
      ECS_COOKIE_SECURE: "\${ECS_COOKIE_SECURE:-0}"
      ECS_MONITOR_INTERVAL: "\${ECS_MONITOR_INTERVAL:-60}"
    security_opt:
      - no-new-privileges:true

volumes:
  ${VOLUME_NAME}:
EOF

    echo -e "${YELLOW}正在通过 Docker Compose 启动 ECS Controller...${RESET}"
    (cd "$BASE_DIR" && docker compose pull && docker compose up -d --force-recreate)

    echo -e "${YELLOW}等待容器初始化 (约3秒)...${RESET}"
    sleep 3

    DETECT_IP=$(get_public_ip)
    local host_display="${bind_ip:-${DETECT_IP}:}"

    echo -e "${GREEN}================================${RESET}"
    echo -e "${GREEN}     ECS Controller 部署成功！    ${RESET}"
    echo -e "${GREEN}================================${RESET}"
    echo -e "${YELLOW}服务访问地址      : http://${host_display}${custom_port}${RESET}"
    echo -e "${YELLOW}数据卷名称        : ${VOLUME_NAME} -> /var/lib/ecs-controller${RESET}"
    echo -e "${YELLOW}Cookie Secure     : ${cookie_secure}${RESET}"
    echo -e "${YELLOW}巡检周期 (秒)     : ${monitor_interval}${RESET}"
    echo -e "${YELLOW}环境配置文件路径  : $ENV_FILE${RESET}"
    echo -e "${YELLOW}Docker 配置文件   : $COMPOSE_FILE${RESET}"
    echo -e "${GREEN}================================${RESET}"
    print_setup_token_hint
}

# 更新镜像
update_utils() {
    if [[ ! -f "$COMPOSE_FILE" ]]; then
        echo -e "${RED}错误: 未检测到配置文件，请先执行选项 1 进行部署！${RESET}"
        return
    fi
    echo -e "${YELLOW}正在从远端拉取 ECS Controller 最新镜像...${RESET}"
    (cd "$BASE_DIR" && docker compose pull && docker compose up -d --remove-orphans)
    echo -e "${GREEN}更新完成！容器已处于最新状态。${RESET}"
}

# 卸载服务
uninstall_utils() {
    echo -ne "${YELLOW}确定要卸载并删除 ECS Controller 服务吗？(y/n): ${RESET}"
    read -r confirm
    if [ "$confirm" = "y" ] || [ "$confirm" = "Y" ]; then
        if [ -f "$COMPOSE_FILE" ]; then
            echo -ne "${YELLOW}是否同时彻底删除数据卷 ${VOLUME_NAME} 及本地配置目录？(y/N): ${RESET}"
            read -r clean_data
            if [ "$clean_data" = "y" ] || [ "$clean_data" = "Y" ]; then
                (cd "$BASE_DIR" && docker compose down -v)
                rm -rf "$BASE_DIR"
                echo -e "${GREEN}容器、数据卷与本地配置已彻底清理。${RESET}"
            else
                (cd "$BASE_DIR" && docker compose down)
                echo -e "${GREEN}服务容器已停止并移除，数据卷已保留。${RESET}"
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
        local current_secure current_interval current_bind
        current_bind=$(grep -E "^ECS_BIND_IP=" "$ENV_FILE" | cut -d'=' -f2)
        current_secure=$(grep -E "^ECS_COOKIE_SECURE=" "$ENV_FILE" | cut -d'=' -f2)
        current_interval=$(grep -E "^ECS_MONITOR_INTERVAL=" "$ENV_FILE" | cut -d'=' -f2)
        echo -e "${YELLOW}绑定前缀         : ${current_bind:-0.0.0.0:}${RESET}"
        echo -e "${YELLOW}Cookie Secure    : ${current_secure}${RESET}"
        echo -e "${YELLOW}巡检周期 (秒)    : ${current_interval}${RESET}"
    fi
    echo -e "${GREEN}================================${RESET}"
    if [ "$(docker ps -aq -f name=^/${CONTAINER_NAME}$)" ]; then
        print_setup_token_hint
    fi
}

menu() {
    clear
    get_status_info
    echo -e "${GREEN}================================${RESET}"
    echo -e "${GREEN}  ◈  ECS Controller 管理面板  ◈ ${RESET}"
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
