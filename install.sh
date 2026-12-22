#!/bin/bash
set -e

# Guardar ruta del instalador para autoborrarse al finalizar o cancelar
SCRIPT_PATH=$(readlink -f "$0" 2>/dev/null || echo "$0")
cleanup_installer() {
    if [ -f "$SCRIPT_PATH" ] && [[ "$(basename "$SCRIPT_PATH")" == install*.sh ]]; then
        rm -f "$SCRIPT_PATH"
    fi
}
trap cleanup_installer EXIT

# Validar que se ejecute en una Raspberry Pi
if ! grep -q "Raspberry Pi" /proc/device-tree/model 2>/dev/null; then
    echo "Error: Este instalador está diseñado únicamente para Raspberry Pi."
    exit 1
fi

# Pin por defecto: GPIO 14 (Pin 8). Permite pasar otro pin por parámetro (ej: sudo bash install.sh 17)
GPIO_PIN=${1:-14}

if ! command -v whiptail >/dev/null 2>&1; then
    echo "Instalando interfaz de terminal..."
    sudo apt-get update -qq && sudo apt-get install -y -qq whiptail
fi

# Detectar o montar config.txt
if ! sudo test -f "/boot/firmware/config.txt" && ! sudo test -f "/boot/config.txt"; then
    sudo mount -a 2>/dev/null || true
    if [ -b "/dev/mmcblk0p1" ] && ! sudo test -f "/boot/firmware/config.txt"; then
        sudo mkdir -p /boot/firmware
        sudo mount /dev/mmcblk0p1 /boot/firmware 2>/dev/null || true
    fi
fi

if sudo test -f "/boot/firmware/config.txt"; then
    CONFIG_FILE="/boot/firmware/config.txt"
elif sudo test -f "/boot/config.txt"; then
    CONFIG_FILE="/boot/config.txt"
else
    echo "Error: No se encontró config.txt en ninguna partición de arranque."
    exit 1
fi

# Menú único de selección de temperatura
TEMP_C=$(whiptail --title "Pi Smart Fan & Power - Configuración" \
--menu "Hardware: Módulo 2-en-1 (GPIO ${GPIO_PIN} + Botón Power)\nSelecciona la temperatura de encendido (se apaga 10°C abajo):" 16 70 4 \
"50" "°C  |  Enciende a 50°C -> Apaga a 40°C (Modo máximo frío)" \
"55" "°C  |  Enciende a 55°C -> Apaga a 45°C (Equilibrado)" \
"60" "°C  |  Enciende a 60°C -> Apaga a 50°C (Recomendado 24/7)" \
"65" "°C  |  Enciende a 65°C -> Apaga a 55°C (Modo silencioso)" 3>&1 1>&2 2>&3) || exit 1

TEMP_MC=$((TEMP_C * 1000))

# Limpiar residuos y estados temporales de instalaciones previas
sudo systemctl stop fan-logger.service 2>/dev/null || true
sudo rm -f /var/tmp/fan_state.dat /run/fan_state.dat

# Actualizar config.txt sin duplicados
sudo sed -i '/dtoverlay=gpio-fan/d' "$CONFIG_FILE"
sudo sed -i '/dtoverlay=gpio-shutdown/d' "$CONFIG_FILE"

echo "dtoverlay=gpio-fan,gpiopin=${GPIO_PIN},temp=${TEMP_MC}" | sudo tee -a "$CONFIG_FILE" > /dev/null
echo "dtoverlay=gpio-shutdown" | sudo tee -a "$CONFIG_FILE" > /dev/null

# Instalar demonio persistente con tiempo monotónico (/proc/uptime)
sudo tee /usr/local/bin/fan-daemon > /dev/null << 'EOF'
#!/bin/bash
FAN_DEV=$(grep -l "gpio-fan" /sys/class/thermal/cooling_device*/type 2>/dev/null | sed "s|/type||")
STATE_FILE="/run/fan_state.dat"
LOG_FILE="/var/log/fan_cycles.log"
[ -z "$FAN_DEV" ] && exit 0

get_uptime() { awk '{print int($1)}' /proc/uptime; }

format_dur() {
    local T=$1
    local D=$((T / 86400))
    local H=$(((T % 86400) / 3600))
    local M=$(((T % 3600) / 60))
    local S=$((T % 60))
    if [ "$D" -gt 0 ]; then
        printf "%dd %02dh %02dm %02ds" $D $H $M $S
    else
        printf "%02dh %02dm %02ds" $H $M $S
    fi
}

LAST_STATE=$(cat "$FAN_DEV/cur_state")
STATE_START=$(get_uptime)
echo "$LAST_STATE|$STATE_START|Sin ciclos previos" > "$STATE_FILE"

while true; do
    STATE=$(cat "$FAN_DEV/cur_state")
    if [ "$STATE" != "$LAST_STATE" ]; then
        NOW=$(get_uptime)
        ELAPSED=$((NOW - STATE_START))
        [ "$ELAPSED" -lt 0 ] && ELAPSED=0
        DUR=$(format_dur $ELAPSED)
        LABEL=$([ "$LAST_STATE" = "1" ] && echo "PRENDIDO" || echo "APAGADO")
        PREV_INFO="Estuvo ${LABEL}: ${DUR}"
        echo "$(date '+%Y-%m-%d %H:%M:%S') - ${PREV_INFO}" >> "$LOG_FILE"
        echo "$STATE|$NOW|$PREV_INFO" > "$STATE_FILE"
        LAST_STATE="$STATE"
        STATE_START=$NOW
    fi
    sleep 2
done
EOF
sudo chmod +x /usr/local/bin/fan-daemon

sudo tee /etc/systemd/system/fan-logger.service > /dev/null << 'EOF'
[Unit]
Description=Monitor persistente de ciclos del ventilador GPIO
After=multi-user.target

[Service]
ExecStart=/usr/local/bin/fan-daemon
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

# Configurar rotación automática de logs (máximo 1 MB)
sudo tee /etc/logrotate.d/pi-smart-fan > /dev/null << 'EOF'
/var/log/fan_cycles.log {
    weekly
    rotate 4
    size 1M
    compress
    missingok
    notifempty
    copytruncate
}
EOF

if command -v systemctl >/dev/null 2>&1; then
    sudo systemctl daemon-reload
    sudo systemctl enable --now fan-logger.service
fi

# Instalar panel de control 'smartfan' y acceso directo 'temp'
sudo tee /usr/local/bin/smartfan > /dev/null << 'EOF'
#!/bin/bash
FAN_DEV=$(grep -l "gpio-fan" /sys/class/thermal/cooling_device*/type 2>/dev/null | sed "s|/type||")
STATE_FILE="/run/fan_state.dat"
LOG_FILE="/var/log/fan_cycles.log"
CONFIG_FILE=$([ -f "/boot/firmware/config.txt" ] && echo "/boot/firmware/config.txt" || echo "/boot/config.txt")

get_uptime() { awk '{print int($1)}' /proc/uptime; }

format_time() {
    local T=$1
    local D=$((T / 86400))
    local H=$(((T % 86400) / 3600))
    local M=$(((T % 3600) / 60))
    local S=$((T % 60))
    if [ "$D" -gt 0 ]; then
        printf "%dd %02dh %02dm %02ds" $D $H $M $S
    else
        printf "%02dh %02dm %02ds" $H $M $S
    fi
}

live_monitor() {
    tput civis
    trap "tput cnorm; return" INT TERM
    while true; do
        NOW=$(get_uptime)
        TEMP=$(awk '{printf "%.1f", $1/1000}' /sys/class/thermal/thermal_zone0/temp)
        STATE=$(cat "$FAN_DEV/cur_state" 2>/dev/null || echo "0")
        if [ -f "$STATE_FILE" ]; then
            IFS='|' read -r SAVED_STATE STATE_START PREV_INFO < "$STATE_FILE"
        else
            STATE_START=$NOW; PREV_INFO="Esperando datos..."
        fi
        CURRENT_ELAPSED=$((NOW - STATE_START))
        [ "$CURRENT_ELAPSED" -lt 0 ] && CURRENT_ELAPSED=0

        if awk "BEGIN{exit !($TEMP >= 60.0)}"; then TC="\033[1;31m"
        elif awk "BEGIN{exit !($TEMP >= 50.0)}"; then TC="\033[1;33m"
        else TC="\033[1;32m"; fi
        FT=$([ "$STATE" = "1" ] && echo "\033[1;32mPRENDIDO\033[0m" || echo "\033[1;31mAPAGADO\033[0m")

        clear
        echo "===================================================="
        echo "   MONITOR TÉRMICO PERSISTENTE - PI SMART FAN"
        echo "===================================================="
        echo -e " Temperatura actual : ${TC}${TEMP} °C\033[0m"
        echo -e " Estado ventilador  : ${FT}"
        echo -e " Tiempo en estado   : \033[1;36m$(format_time $CURRENT_ELAPSED)\033[0m"
        echo "----------------------------------------------------"
        echo -e " Ciclo anterior     : \033[1;37m${PREV_INFO}\033[0m"
        echo "===================================================="
        echo " Presiona Ctrl + C para volver al menú"
        sleep 1
    done
}

test_fan() {
    if [ -z "$FAN_DEV" ]; then
        whiptail --msgbox "Error: No se detectó el dispositivo gpio-fan. Reinicia tras instalar." 9 60
        return
    fi
    ORIG_STATE=$(cat "$FAN_DEV/cur_state")
    echo 1 | sudo tee "$FAN_DEV/cur_state" > /dev/null
    {
        for i in 20 40 60 80 100; do
            echo $i
            sleep 1
        done
    } | whiptail --gauge "Probando ventilador durante 5 segundos...\nVerifica que esté girando." 9 55 0
    echo "$ORIG_STATE" | sudo tee "$FAN_DEV/cur_state" > /dev/null
    whiptail --msgbox "Prueba finalizada. El ventilador volvió al control automático." 8 55
}

if [ "$(basename "$0")" = "temp" ]; then
    live_monitor
    exit 0
fi

while true; do
    TEMP_NOW=$(awk '{printf "%.1f", $1/1000}' /sys/class/thermal/thermal_zone0/temp)
    STATE_NOW=$(cat "$FAN_DEV/cur_state" 2>/dev/null || echo "0")
    ST_TXT=$([ "$STATE_NOW" = "1" ] && echo "PRENDIDO" || echo "APAGADO")

    CHOICE=$(whiptail --title "Pi Smart Fan & Power - Panel de Control" \
    --menu "Temperatura: ${TEMP_NOW} °C  |  Ventilador: ${ST_TXT}" 17 65 6 \
    "1" "Monitor en vivo con cronómetro y colores (temp)" \
    "2" "Probar ventilador (Encender 5 segundos)" \
    "3" "Ver historial de ciclos (.log)" \
    "4" "Cambiar temperatura de encendido" \
    "5" "Desinstalar todo el software" \
    "6" "Salir" 3>&1 1>&2 2>&3) || exit 0

    case $CHOICE in
        1) live_monitor ;;
        2) test_fan ;;
        3)
            if [ -f "$LOG_FILE" ]; then
                whiptail --title "Historial de Ciclos" --textbox "$LOG_FILE" 18 70
            else
                whiptail --msgbox "Aún no hay cambios de ciclo registrados." 8 50
            fi
            ;;
        4)
            NEW_T=$(whiptail --title "Nueva Temperatura" \
            --menu "Selecciona umbral de encendido:" 15 65 4 \
            "50" "°C  |  Enciende a 50°C -> Apaga a 40°C" \
            "55" "°C  |  Enciende a 55°C -> Apaga a 45°C" \
            "60" "°C  |  Enciende a 60°C -> Apaga a 50°C" \
            "65" "°C  |  Enciende a 65°C -> Apaga a 55°C" 3>&1 1>&2 2>&3) || continue
            sudo sed -i "s/temp=[0-9]*/temp=$((NEW_T * 1000))/" "$CONFIG_FILE"
            if whiptail --yesno "Temperatura actualizada a ${NEW_T}°C. ¿Reiniciar ahora para aplicar?" 9 55; then
                sudo reboot
            fi
            ;;
        5)
            if whiptail --yesno "¿Seguro que deseas eliminar Pi Smart Fan y limpiar todo el sistema?" 9 62; then
                sudo systemctl disable --now fan-logger.service 2>/dev/null || true
                sudo rm -f /etc/systemd/system/fan-logger.service \
                           /etc/logrotate.d/pi-smart-fan \
                           /usr/local/bin/fan-daemon \
                           /usr/local/bin/smartfan \
                           /usr/local/bin/temp \
                           /run/fan_state.dat \
                           /var/tmp/fan_state.dat \
                           /var/log/fan_cycles.log*
                sudo systemctl daemon-reload 2>/dev/null || true
                sudo sed -i '/dtoverlay=gpio-fan/d' "$CONFIG_FILE"
                sudo sed -i '/dtoverlay=gpio-shutdown/d' "$CONFIG_FILE"
                whiptail --msgbox "Todo eliminado limpiamente. Reinicia para restaurar los pines." 9 60
                exit 0
            fi
            ;;
        6) exit 0 ;;
    esac
done
EOF

sudo chmod +x /usr/local/bin/smartfan
sudo ln -sf /usr/local/bin/smartfan /usr/local/bin/temp

if whiptail --title "Instalación Completada" --yesno "Todo quedó configurado.\n\n- Escribe 'smartfan' para abrir el menú.\n- Escribe 'temp' para ver el monitor en vivo.\n\n¿Deseas reiniciar la Raspberry Pi ahora?" 13 60; then
    cleanup_installer
    sudo reboot
fi
