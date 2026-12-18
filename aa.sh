#!/usr/bin/env bash
set -euo pipefail

INSTALL_URL="https://raw.githubusercontent.com/genguzzz/sbpanel/main/install.sh"

# 颜色定义
RED='\033[0;31m'
GREEN='\033[0;32m'
LIGHT_GREEN='\033[1;32m'
YELLOW='\033[1;33m'
PLAIN='\033[0m'

# 检查 root 权限
check_root() {
    if [[ $EUID -ne 0 ]]; then
        echo -e "${RED}错误：请使用 root 用户运行此脚本！${PLAIN}"
        exit 1
    fi
}

# 检查 curl
check_deps() {
    if ! command -v curl >/dev/null 2>&1; then
        echo -e "${YELLOW}未检测到 curl，请先安装 curl 后再运行。${PLAIN}"
        exit 1
    fi
}

# 安装 Master 面板
install_master() {
    echo -e "\n${LIGHT_GREEN}--- 安装 sbpanel 面板 (Master) ---${PLAIN}"
    read -rp "请输入 Web 监听地址 [默认: 127.0.0.1:8080]: " web_addr
    web_addr=${web_addr:-127.0.0.1:8080}

    read -rp "请输入 gRPC 监听端口 [默认: :9443]: " grpc_addr
    grpc_addr=${grpc_addr:-:9443}

    while true; do
        read -rp "请输入公网 gRPC 地址 (例如 panel.example.com:9443): " public_grpc
        if [[ -n "$public_grpc" ]]; then
            break
        fi
        echo -e "${RED}公网 gRPC 地址不能为空！${PLAIN}"
    done

    echo -e "\n${GREEN}即将执行以下命令：${PLAIN}"
    echo "curl -fsSL ${INSTALL_URL} | sh -s -- master --web ${web_addr} --grpc ${grpc_addr} --public-grpc ${public_grpc}"
    read -rp "确认开始安装？(y/N): " confirm
    if [[ "${confirm,,}" != "y" ]]; then
        echo -e "${YELLOW}已取消安装。${PLAIN}"
        return
    fi

    curl -fsSL "${INSTALL_URL}" | sh -s -- master \
        --web "${web_addr}" \
        --grpc "${grpc_addr}" \
        --public-grpc "${public_grpc}"

    echo -e "\n${LIGHT_GREEN}安装流程执行完毕！${PLAIN}"
    echo -e "${GREEN}提示：${PLAIN}"
    echo -e "1. 请记录上方打印的 ${LIGHT_GREEN}初始管理员密码${PLAIN}。"
    echo -e "2. Web 默认只监听本机 (${web_addr})，请使用 Nginx 或 Caddy 配置 HTTPS 反代。"
    echo -e "3. 请确保防火墙已放行 gRPC 端口 (${grpc_addr})。"
}

# 升级
upgrade_sbpanel() {
    echo -e "\n${LIGHT_GREEN}--- 升级 sbpanel ---${PLAIN}"
    curl -fsSL "${INSTALL_URL}" | sh -s -- upgrade
    echo -e "\n${LIGHT_GREEN}升级流程执行完毕！${PLAIN}"
}

# 查看状态
status_sbpanel() {
    echo -e "\n${LIGHT_GREEN}--- sbpanel 运行状态 ---${PLAIN}"
    curl -fsSL "${INSTALL_URL}" | sh -s -- status
}

# 卸载 node (--purge)
uninstall_node() {
    echo -e "\n${RED}--- 卸载 sbpanel 节点 (node --purge) ---${PLAIN}"
    echo -e "${YELLOW}警告：此操作将彻底卸载 node 并清除相关数据！${PLAIN}"
    read -rp "确认继续？请输入 YES 确认: " confirm
    if [[ "$confirm" != "YES" ]]; then
        echo -e "${YELLOW}已取消卸载。${PLAIN}"
        return
    fi
    curl -fsSL "${INSTALL_URL}" | sh -s -- uninstall node --purge
    echo -e "\n${LIGHT_GREEN}卸载流程执行完毕！${PLAIN}"
}

# 反代配置参考
show_proxy_tip() {
    echo -e "\n${LIGHT_GREEN}--- Caddy 反向代理配置参考 ---${PLAIN}"
    cat <<'TIP'
panel.example.com {
    reverse_proxy 127.0.0.1:8080
}
TIP
    echo -e "\n${LIGHT_GREEN}--- Nginx 反向代理配置参考 ---${PLAIN}"
    cat <<'TIP'
server {
    listen 443 ssl http2;
    server_name panel.example.com;

    ssl_certificate     /path/to/fullchain.pem;
    ssl_certificate_key /path/to/privkey.pem;

    location / {
        proxy_pass http://127.0.0.1:8080;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
TIP
}

# 暂停返回菜单
pause() {
    echo ""
    read -rp "按回车键返回主菜单..." _
}

# 主菜单（全绿色风格）
main_menu() {
    while true; do
        clear
        echo -e "${GREEN}==========================================${PLAIN}"
        echo -e "${LIGHT_GREEN}          sbpanel 管理菜单            ${PLAIN}"
        echo -e "${GREEN}==========================================${PLAIN}"
        echo -e "${GREEN}  1. 安装面板 (Master)${PLAIN}"
        echo -e "${GREEN}  2. 升级 sbpanel${PLAIN}"
        echo -e "${GREEN}  3. 查看运行状态${PLAIN}"
        echo -e "${GREEN}  4. 卸载节点 (node --purge)${PLAIN}"
        echo -e "${GREEN}  5. 查看 Caddy / Nginx 反代配置参考${PLAIN}"
        echo -e "${GREEN}  0. 退出${PLAIN}"
        echo -e "${GREEN}==========================================${PLAIN}"
        read -rp "$(echo -e "${LIGHT_GREEN}请输入选项 [0-5]: ${PLAIN}")" choice

        case "$choice" in
            1) install_master; pause ;;
            2) upgrade_sbpanel; pause ;;
            3) status_sbpanel; pause ;;
            4) uninstall_node; pause ;;
            5) show_proxy_tip; pause ;;
            0) echo -e "${LIGHT_GREEN}已退出。${PLAIN}"; exit 0 ;;
            *) echo -e "${RED}无效选项，请输入 0-5。${PLAIN}"; sleep 1 ;;
        esac
    done
}

check_root
check_deps
main_menu
