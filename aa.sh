#!/bin/bash

GREEN='\033[0;32m'
LIGHT_GREEN='\033[1;32m'
YELLOW="\033[33m"
RED="\033[31m"
NC='\033[0;0m' # 无颜色

# 菜单主循环
while true; do
    clear
    echo -e "${GREEN}=================================${NC}"
    echo -e "${GREEN}   ◈ Nori   DD Debian 13   ◈    ${NC}"
    echo -e "${GREEN}=================================${NC}"
    echo -e "${GREEN} 1. 国外VPS${NC}"
    echo -e "${GREEN} 2. 国内VPS${NC}"
    echo -e "${GREEN} 0. 退出${NC}"
    echo -e "${GREEN}=================================${NC}"
    echo -e -n "${GREEN} 请输入选项: ${NC}"
    read -r opt

    case $opt in
        1)
            echo -e "\n${GREEN}开始DD...${NC}\n"
            curl -LO cdn.jsdelivr.net/gh/tabe-hodai/nori/nori.sh && sh nori.sh
            echo -e -n "${LIGHT_GREEN}按任意键返回菜单...${NC}"
            read -n 1 -s
            ;;
        2)
            echo -e "\n${GREEN}开始DD...${NC}\n"
            curl -LO cdn.jsdelivr.net/gh/tabe-hodai/nori/nori.sh && sh nori.sh --cn
            echo -e -n "${LIGHT_GREEN}按任意键返回菜单...${NC}"
            read -n 1 -s
            ;;
        0)
            exit 0
            ;;
        *)
            echo -e "\n${GREEN}无效选项，请重新输入${NC}"
            sleep 2
            ;;
    esac
done
