#!/usr/bin/env bash
# Скрипт для настройки статического IP в Альт Линукс (etcnet)

# --- Цвета для вывода ---
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m' # No Color

echo -e "${YELLOW}--- Запуск скрипта настройки сети (etcnet) ---${NC}"

# --- Проверка на root-права ---
if [[ $EUID -ne 0 ]]; then
   echo -e "${RED}Ошибка: Этот скрипт должен быть запущен от имени root!${NC}"
   exit 1
fi

# --- Находим сетевые интерфейсы ---
echo -e "${YELLOW}Поиск активных сетевых интерфейсов...${NC}"
INTERFACES=$(ip -o link show | awk -F': ' '{print $2}' | grep -v 'lo\|veth\|docker\|br-')

if [ -z "$INTERFACES" ]; then
    echo -e "${RED}Не найдено активных сетевых интерфейсов.${NC}"
    exit 1
fi

echo "Доступные интерфейсы:"
select IFACE in $INTERFACES; do
    if [ -n "$IFACE" ]; then
        echo -e "${GREEN}Выбран интерфейс: $IFACE${NC}"
        break
    else
        echo -e "${RED}Неверный выбор. Попробуйте еще раз.${NC}"
    fi
done

# --- Запрос сетевых параметров ---
read -p "Введите IP-адрес с маской (например, 192.168.88.200/24): " IP_CIDR
read -p "Введите основной шлюз (например, 192.168.88.1): " GATEWAY
read -p "Введите основной DNS-сервер (например, 8.8.8.8): " DNS1
read -p "Введите дополнительный DNS-сервер (нажмите Enter для пропуска): " DNS2

# --- Проверка введенных данных ---
if ! echo "$IP_CIDR" | grep -Eq '^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\/[0-9]{1,2}$'; then
    echo -e "${RED}Неверный формат IP-адреса. Пример: 192.168.1.10/24${NC}"
    exit 1
fi
if ! echo "$GATEWAY" | grep -Eq '^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$'; then
    echo -e "${RED}Неверный формат шлюза.${NC}"
    exit 1
fi
if ! echo "$DNS1" | grep -Eq '^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$'; then
    echo -e "${RED}Неверный формат DNS.${NC}"
    exit 1
fi

# --- Подтверждение настроек ---
echo -e "${YELLOW}\nПодтвердите настройки:${NC}"
echo -e "  Интерфейс: ${GREEN}$IFACE${NC}"
echo -e "  IP/Маска:   ${GREEN}$IP_CIDR${NC}"
echo -e "  Шлюз:       ${GREEN}$GATEWAY${NC}"
echo -e "  DNS1:       ${GREEN}$DNS1${NC}"
[ -n "$DNS2" ] && echo -e "  DNS2:       ${GREEN}$DNS2${NC}"
read -p "Применить эти настройки? (y/n): " CONFIRM
if [[ ! "$CONFIRM" =~ ^[Yy]$ ]]; then
    echo -e "${RED}Настройка отменена.${NC}"
    exit 0
fi

# --- Создание бэкапов ---
TIMESTAMP=$(date +%Y%m%d%H%M%S)
echo -e "${YELLOW}Создание бэкапа конфигурации в /etc/net/ifaces/$IFACE.bak_$TIMESTAMP...${NC}"
if [ -d "/etc/net/ifaces/$IFACE" ]; then
    cp -r "/etc/net/ifaces/$IFACE" "/etc/net/ifaces/$IFACE.bak_$TIMESTAMP"
fi
cp /etc/resolv.conf "/etc/resolv.conf.bak_$TIMESTAMP"

# --- ОСТАНОВКА ИНТЕРФЕЙСА (со старыми настройками) ---
echo -e "${YELLOW}Остановка интерфейса $IFACE...${NC}"
ifdown "$IFACE" >/dev/null 2>&1 || ip link set dev "$IFACE" down >/dev/null 2>&1

# --- ЗАПИСЬ НОВЫХ ФАЙЛОВ КОНФИГУРАЦИИ ---
echo -e "${YELLOW}Запись конфигурационных файлов etcnet...${NC}"
mkdir -p "/etc/net/ifaces/$IFACE"

# 1. Запись options (ровно так, как ты просил)
cat << EOF > "/etc/net/ifaces/$IFACE/options"
BOOTPROTO=static
TYPE=eth
CONFIG_WIRELESS=no
SYSTEMD_BOOTPROTO=dhcp4
CONFIG_IPV4=yes
DISABLED=no
NM_CONTROLLED=no
SYSTEMD_CONTROLLED=no
EOF

# 2. Запись ipv4address
echo "$IP_CIDR" > "/etc/net/ifaces/$IFACE/ipv4address"

# 3. Запись ipv4route
echo "default via $GATEWAY" > "/etc/net/ifaces/$IFACE/ipv4route"

# 4. Запись DNS в /etc/resolv.conf
cat << EOF > /etc/resolv.conf
# Настроено скриптом
nameserver $DNS1
EOF
[ -n "$DNS2" ] && echo "nameserver $DNS2" >> /etc/resolv.conf

# --- ЗАПУСК ИНТЕРФЕЙСА И СЕТИ ---
echo -e "${YELLOW}Запуск интерфейса $IFACE с новыми настройками...${NC}"
ifup "$IFACE" >/dev/null 2>&1 || ip link set dev "$IFACE" up >/dev/null 2>&1

echo -e "${YELLOW}Перезапуск сетевой службы (network)...${NC}"
systemctl restart network >/dev/null 2>&1 || systemctl restart network

# Даем сети 3 секунды "прийти в себя"
sleep 3

# --- Проверка параметров ---
echo -e "${GREEN}\nТекущие настройки на интерфейсе $IFACE:${NC}"
ip a show dev "$IFACE" | grep -E "inet "
echo -e "${GREEN}Текущий шлюз:${NC}"
ip r | grep default

# --- Тест доступности ---
echo -e "${YELLOW}\nТестирование связи (пинг 8.8.8.8)...${NC}"
if ping -c 2 8.8.8.8 > /dev/null 2>&1; then
    echo -e "${GREEN}Сеть успешно настроена и работает!${NC}"
else
    echo -e "${RED}Пинг не проходит. Проверьте кабель или настройки шлюза.${NC}"
fi

exit 0
