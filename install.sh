#!/bin/bash

set -e

SCRIPT_NAME="SOCKS5 / SK5 Dante 一键安装脚本"
CONFIG_FILE="/etc/danted.conf"
SERVICE_NAME="danted"

clear
echo "======================================"
echo " $SCRIPT_NAME"
echo " 支持自定义 / 随机端口账号密码"
echo " 适用于 Ubuntu / Debian"
echo "======================================"
echo ""

if [ "$(id -u)" != "0" ]; then
  echo "错误：请使用 root 用户执行"
  echo "例如：sudo bash install.sh"
  exit 1
fi

check_system() {
  if [ -f /etc/os-release ]; then
    . /etc/os-release
    OS_NAME="$ID"
  else
    echo "无法识别系统"
    exit 1
  fi

  case "$OS_NAME" in
    ubuntu|debian)
      ;;
    *)
      echo "当前系统可能不是 Ubuntu / Debian"
      echo "脚本仍会尝试继续安装"
      ;;
  esac
}

install_base_packages() {
  echo "正在安装基础依赖..."
  apt update -y
  apt install -y dante-server curl ufw net-tools iproute2 procps
}

random_port() {
  while true; do
    PORT=$(shuf -i 20000-60000 -n 1)
    if ! ss -lntup | grep -q ":$PORT "; then
      echo "$PORT"
      return
    fi
  done
}

random_user() {
  echo "sk5_$(tr -dc 'a-z0-9' </dev/urandom | head -c 6)"
}

random_pass() {
  tr -dc 'A-Za-z0-9' </dev/urandom | head -c 18
}

get_public_ip() {
  IP=$(curl -4 -s --max-time 8 https://api.ipify.org || true)

  if [ -z "$IP" ]; then
    IP=$(curl -4 -s --max-time 8 https://ipv4.icanhazip.com || true)
  fi

  if [ -z "$IP" ]; then
    IP=$(curl -4 -s --max-time 8 https://ifconfig.me || true)
  fi

  if [ -z "$IP" ]; then
    IP=$(hostname -I | awk '{print $1}')
  fi

  echo "$IP"
}

get_default_interface() {
  INTERFACE=$(ip route | awk '/default/ {print $5; exit}')

  if [ -z "$INTERFACE" ]; then
    echo "无法识别默认网卡"
    exit 1
  fi

  echo "$INTERFACE"
}

validate_port() {
  if ! [[ "$SOCKS_PORT" =~ ^[0-9]+$ ]]; then
    echo "错误：端口必须是数字"
    exit 1
  fi

  if [ "$SOCKS_PORT" -lt 1 ] || [ "$SOCKS_PORT" -gt 65535 ]; then
    echo "错误：端口范围必须是 1-65535"
    exit 1
  fi

  if ss -lntup | grep -q ":$SOCKS_PORT "; then
    echo "错误：端口 $SOCKS_PORT 已被占用，请换一个端口"
    exit 1
  fi
}

create_socks_user() {
  echo "正在创建 SOCKS5 用户..."

  if id "$SOCKS_USER" >/dev/null 2>&1; then
    echo "用户已存在，正在更新密码"
  else
    useradd -r -s /usr/sbin/nologin "$SOCKS_USER"
  fi

  echo "$SOCKS_USER:$SOCKS_PASS" | chpasswd
}

write_dante_config() {
  INTERFACE=$(get_default_interface)

  echo "检测到默认网卡：$INTERFACE"
  echo "正在写入 Dante 配置..."

  cat > "$CONFIG_FILE" <<CONFIG
logoutput: syslog
user.privileged: root
user.unprivileged: nobody

internal: 0.0.0.0 port = $SOCKS_PORT
external: $INTERFACE

socksmethod: username
clientmethod: none

client pass {
    from: 0.0.0.0/0 to: 0.0.0.0/0
    log: connect disconnect error
}

socks pass {
    from: 0.0.0.0/0 to: 0.0.0.0/0
    protocol: tcp udp
    log: connect disconnect error
}
CONFIG
}

open_firewall() {
  echo "正在放行防火墙端口..."

  if command -v ufw >/dev/null 2>&1; then
    ufw allow "$SOCKS_PORT"/tcp >/dev/null 2>&1 || true
    ufw allow "$SOCKS_PORT"/udp >/dev/null 2>&1 || true
  fi

  if command -v iptables >/dev/null 2>&1; then
    iptables -I INPUT -p tcp --dport "$SOCKS_PORT" -j ACCEPT 2>/dev/null || true
    iptables -I INPUT -p udp --dport "$SOCKS_PORT" -j ACCEPT 2>/dev/null || true
  fi
}

start_service() {
  echo "正在启动 Dante 服务..."

  systemctl restart "$SERVICE_NAME"
  systemctl enable "$SERVICE_NAME" >/dev/null 2>&1 || true

  sleep 1

  if systemctl is-active --quiet "$SERVICE_NAME"; then
    echo "Dante 服务启动成功"
  else
    echo "Dante 服务启动失败，请查看日志："
    echo "journalctl -u danted -n 50 --no-pager"
    exit 1
  fi
}

show_result() {
  IP=$(get_public_ip)

  echo ""
  echo "======================================"
  echo " SOCKS5 / SK5 安装完成"
  echo "======================================"
  echo "服务器 IP：$IP"
  echo "端口：$SOCKS_PORT"
  echo "用户名：$SOCKS_USER"
  echo "密码：$SOCKS_PASS"
  echo ""
  echo "连接格式："
  echo "socks5://$SOCKS_USER:$SOCKS_PASS@$IP:$SOCKS_PORT"
  echo ""
  echo "Shadowrocket / Clash 手动填写："
  echo "类型：SOCKS5"
  echo "服务器：$IP"
  echo "端口：$SOCKS_PORT"
  echo "用户名：$SOCKS_USER"
  echo "密码：$SOCKS_PASS"
  echo ""
  echo "本机测试命令："
  echo "curl -x socks5://$SOCKS_USER:$SOCKS_PASS@127.0.0.1:$SOCKS_PORT https://ipinfo.io"
  echo ""
  echo "远程测试命令："
  echo "curl -x socks5://$SOCKS_USER:$SOCKS_PASS@$IP:$SOCKS_PORT https://ipinfo.io"
  echo ""
  echo "管理命令："
  echo "systemctl status danted"
  echo "systemctl restart danted"
  echo "systemctl stop danted"
  echo ""
  echo "开机自启状态："
  systemctl is-enabled "$SERVICE_NAME" || true
  echo "======================================"
}

install_socks5() {
  check_system
  install_base_packages

  echo ""
  echo "请选择安装模式："
  echo "1) 自定义端口 / 账号 / 密码"
  echo "2) 随机生成端口 / 账号 / 密码"
  echo ""

  read -p "请输入选项 [1/2]，默认 2: " MODE
  MODE=${MODE:-2}

  if [ "$MODE" = "1" ]; then
    read -p "请输入 SOCKS5 端口，例如 1080: " SOCKS_PORT
    read -p "请输入 SOCKS5 用户名: " SOCKS_USER
    read -s -p "请输入 SOCKS5 密码: " SOCKS_PASS
    echo ""
  else
    SOCKS_PORT=$(random_port)
    SOCKS_USER=$(random_user)
    SOCKS_PASS=$(random_pass)
  fi

  if [ -z "$SOCKS_PORT" ] || [ -z "$SOCKS_USER" ] || [ -z "$SOCKS_PASS" ]; then
    echo "错误：端口、用户名、密码不能为空"
    exit 1
  fi

  validate_port
  create_socks_user
  write_dante_config
  open_firewall
  start_service
  show_result
}

show_status() {
  echo "======================================"
  echo " Dante 服务状态"
  echo "======================================"

  systemctl status "$SERVICE_NAME" --no-pager || true

  echo ""
  echo "当前监听端口："
  ss -lntup | grep danted || true

  echo ""
  echo "当前配置文件："
  if [ -f "$CONFIG_FILE" ]; then
    cat "$CONFIG_FILE"
  else
    echo "未找到 $CONFIG_FILE"
  fi
}

restart_socks5() {
  echo "正在重启 Dante..."
  systemctl restart "$SERVICE_NAME"

  if systemctl is-active --quiet "$SERVICE_NAME"; then
    echo "重启成功"
  else
    echo "重启失败"
    journalctl -u "$SERVICE_NAME" -n 50 --no-pager
  fi
}

uninstall_socks5() {
  echo "警告：即将卸载 Dante SOCKS5"
  read -p "确认卸载吗？输入 y 确认: " CONFIRM

  if [ "$CONFIRM" != "y" ]; then
    echo "已取消卸载"
    exit 0
  fi

  systemctl stop "$SERVICE_NAME" 2>/dev/null || true
  systemctl disable "$SERVICE_NAME" 2>/dev/null || true

  apt remove -y dante-server || true
  rm -f "$CONFIG_FILE"

  echo "卸载完成"
}

main_menu() {
  echo "请选择操作："
  echo "1) 安装 / 重装 SOCKS5"
  echo "2) 查看状态"
  echo "3) 重启服务"
  echo "4) 卸载 SOCKS5"
  echo ""

  read -p "请输入选项 [1/2/3/4]，默认 1: " ACTION
  ACTION=${ACTION:-1}

  case "$ACTION" in
    1)
      install_socks5
      ;;
    2)
      show_status
      ;;
    3)
      restart_socks5
      ;;
    4)
      uninstall_socks5
      ;;
    *)
      echo "无效选项"
      exit 1
      ;;
  esac
}

main_menu
