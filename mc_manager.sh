#!/bin/bash

# --- Konfiguration ---
MC_BASE_DIR="/home/mc"
JAVA_PATH="/usr/bin/java" 
SERVICE_TEMPLATE="/etc/systemd/system/minecraft@.service"

# ANSI Farben
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'
# ---------------------

# --- Allgemeine Hilfsfunktionen ---

function check_server_exists {
    local server_name="$1"
    if [ ! -d "$MC_BASE_DIR/$server_name" ]; then
        echo -e "${RED}FEHLER: Server '$server_name' existiert nicht unter $MC_BASE_DIR${NC}"
        return 1
    fi
    return 0
}

function get_server_status {
    local server_name="$1"
    # Prüft, ob die screen-Sitzung läuft
    if screen -list | grep -q "^\s*[0-9]\+\.${server_name}\s*(\(Detached\|Attached\))"; then
        echo "LÄUFT"
    else
        echo "AUS"
    fi
}

function get_server_port {
    local server_name="$1"
    local config_file="$MC_BASE_DIR/$server_name/server.properties"
    if [ -f "$config_file" ]; then
        grep '^server-port=' "$config_file" | cut -d'=' -f2 | tr -d ' \r'
    else
        echo "N/A"
    fi
}

function get_server_ram {
    local server_name="$1"
    local start_script="$MC_BASE_DIR/$server_name/start.sh"
    if [ -f "$start_script" ]; then
        local min_ram=$(grep -oP '\-Xms\K[^ ]+' "$start_script")
        local max_ram=$(grep -oP '\-Xmx\K[^ ]+' "$start_script")
        echo "Min: $min_ram / Max: $max_ram"
    else
        echo "N/A"
    fi
}

function get_cpu_quota {
    local server_name="$1"
    # Liest die Quota aus dem Systemd-Dienst (oder dem Drop-In-File, wenn gestoppt)
    local quota=$(systemctl show -p CPUQuota "minecraft@$server_name" | cut -d'=' -f2)
    if [ -z "$quota" ]; then
        # Versucht, aus dem Drop-In-File zu lesen, falls der Dienst nie gestartet wurde oder der Wert der Standard ist
        local dropin_file="/etc/systemd/system/minecraft@$server_name.service.d/cpu_quota.conf"
        if [ -f "$dropin_file" ]; then
            quota=$(grep 'CPUQuota=' "$dropin_file" | cut -d'=' -f2)
        fi
    fi

    if [ -z "$quota" ]; then
        echo "N/A"
    else
        echo "$quota"
    fi
}

function wait_for_jar {
    local server_path="$1"
    
    echo -e "${YELLOW}--- JAR-Datei Upload ---${NC}"
    echo -e "Der Server-Ordner wurde erstellt: ${CYAN}$server_path${NC}"
    echo "Bitte laden Sie nun die Minecraft Server JAR-Datei in diesen Ordner hoch."
    
    read -r -p "Haben Sie die Datei hochgeladen? Drücken Sie [ENTER], um fortzufahren: "

    while true; do
        local found_jars=$(find "$server_path" -maxdepth 1 -name "*.jar" -type f)
        local jar_count=$(echo "$found_jars" | grep -v "server.jar$" | grep -c "\.jar")
        
        if [ "$jar_count" -eq 1 ]; then
            jar_filename=$(basename "$found_jars")
            echo -e "${GREEN}Datei gefunden: $jar_filename${NC}"
            
            if [ "$jar_filename" != "server.jar" ]; then
                echo -e "${YELLOW}Datei wird zu 'server.jar' umbenannt...${NC}"
                mv "$server_path/$jar_filename" "$server_path/server.jar"
                if [ $? -eq 0 ]; then
                    echo -e "${GREEN}Umbenennung erfolgreich.${NC}"
                    break
                else
                    echo -e "${RED}FEHLER: Konnte die Datei nicht umbenennen.${NC}"
                    return 1
                fi
            else
                break
            fi
            
        elif [ "$jar_count" -gt 1 ]; then
            echo -e "${RED}FEHLER: Mehrere .jar-Dateien im Ordner gefunden. Nur eine Server-JAR erlauben.${NC}"
            read -r -p "Bitte korrigieren Sie dies und drücken Sie [ENTER]: "
            
        elif [ -f "$server_path/server.jar" ]; then
            break
        else
            echo -e "${RED}FEHLER: Keine .jar-Datei im Ordner gefunden. Pfad: $server_path.${NC}"
            read -r -p "Bitte hochladen und [ENTER] drücken: "
        fi
    done
    
    chmod 644 "$server_path/server.jar"
    return 0
}

# --- Befehl: mc create <name> ---
function mc_create {
    local server_name="$1"
    if [ -z "$server_name" ]; then
        echo -e "${RED}VERWENDUNG: mc create <server_name>${NC}"
        exit 1
    fi

    if [ -d "$MC_BASE_DIR/$server_name" ]; then
        echo -e "${RED}FEHLER: Server '$server_name' existiert bereits.${NC}"
        exit 1
    fi
    
    echo -e "${BLUE}--- Server-Setup für '$server_name' starten ---${NC}"
    
    # 1. Versions-Info, Ordner erstellen, JAR-Upload
    echo -e "${CYAN}--- 1. Minecraft Versions-Info ---${NC}"
    local SELECTED_VERSION
    read -r -p "Geben Sie die Versions-Info ein (z.B. 1.20.4 Paper): " SELECTED_VERSION
    if [ -z "$SELECTED_VERSION" ]; then SELECTED_VERSION="Unbekannt"; fi
    
    mkdir -p "$MC_BASE_DIR/$server_name"
    echo -e "${GREEN}Server-Ordner erstellt: $MC_BASE_DIR/$server_name${NC}"

    if ! wait_for_jar "$MC_BASE_DIR/$server_name"; then
        rm -rf "$MC_BASE_DIR/$server_name" 2>/dev/null
        exit 1
    fi
    
    # 2. RAM-Eingabe
    echo -e "${CYAN}--- 2. RAM-Konfiguration ---${NC}"
    local MIN_RAM_INPUT
    read -r -p "Geben Sie MINDEST-RAM (Standard: 1024M): " MIN_RAM_INPUT
    MIN_RAM=$(echo "${MIN_RAM_INPUT:-1024M}" | sed 's/[^0-9MGmg]//g' | tr 'g' 'G' | tr 'm' 'M')
    if [[ "$MIN_RAM" =~ ^[0-9]+$ ]]; then MIN_RAM="${MIN_RAM}M"; fi

    local MAX_RAM_INPUT
    read -r -p "Geben Sie MAXIMAL-RAM (Standard: 2048M): " MAX_RAM_INPUT
    MAX_RAM=$(echo "${MAX_RAM_INPUT:-2048M}" | sed 's/[^0-9MGmg]//g' | tr 'g' 'G' | tr 'm' 'M')
    if [[ "$MAX_RAM" =~ ^[0-9]+$ ]]; then MAX_RAM="${MAX_RAM}M"; fi
    echo -e "${GREEN}RAM: Min $MIN_RAM / Max $MAX_RAM${NC}"

    # 3. Port-Eingabe
    echo -e "${CYAN}--- 3. Port-Konfiguration ---${NC}"
    read -r -p "Geben Sie den Server-Port ein (Standard: 25565): " PORT_INPUT
    SERVER_PORT=${PORT_INPUT:-25565} 
    echo -e "${GREEN}Server wird auf Port $SERVER_PORT laufen.${NC}"

    # 4. CPU-Quota-Eingabe
    echo -e "${CYAN}--- 4. CPU-Limit (CPUQuota) ---${NC}"
    echo "Geben Sie die maximale CPU-Auslastung in Prozent an (100%% = 1 Kern)."
    read -r -p "Geben Sie CPUQuota (z.B. 100, 200, leer für Standard 100): " CPU_QUOTA
    if [ -z "$CPU_QUOTA" ]; then
        CPU_QUOTA="100"
    fi
    echo -e "${GREEN}CPUQuota gesetzt auf: $CPU_QUOTA%%${NC}"
    
    # 5. Konfiguration und Skripte erstellen
    echo -e "${YELLOW}Erstelle Konfigurationsdateien...${NC}"
    
    echo "eula=true" > "$MC_BASE_DIR/$server_name/eula.txt"
    echo "server-port=$SERVER_PORT" > "$MC_BASE_DIR/$server_name/server.properties"
    
    # start.sh: Das eigentliche Java-Start-Skript
    echo "#!/bin/bash" > "$MC_BASE_DIR/$server_name/start.sh"
    echo "$JAVA_PATH -Xms$MIN_RAM -Xmx$MAX_RAM -jar server.jar --nogui" >> "$MC_BASE_DIR/$server_name/start.sh"
    chmod 755 "$MC_BASE_DIR/$server_name/start.sh"
    
    # start-screen.sh: Startet start.sh in einer screen-Sitzung
    echo "#!/bin/bash" > "$MC_BASE_DIR/$server_name/start-screen.sh"
    echo "cd $MC_BASE_DIR/$server_name" >> "$MC_BASE_DIR/$server_name/start-screen.sh"
    echo "/usr/bin/screen -dmS \"$server_name\" /bin/bash start.sh" >> "$MC_BASE_DIR/$server_name/start-screen.sh"
    chmod 755 "$MC_BASE_DIR/$server_name/start-screen.sh"
    
    # 6. Systemd CPUQuota für die Instanz setzen (Drop-In File)
    echo -e "${YELLOW}Setze Systemd CPUQuota auf $CPU_QUOTA%%...${NC}"
    mkdir -p "/etc/systemd/system/minecraft@$server_name.service.d"
    echo "[Service]" > "/etc/systemd/system/minecraft@$server_name.service.d/cpu_quota.conf"
    echo "CPUQuota=$CPU_QUOTA%" >> "/etc/systemd/system/minecraft@$server_name.service.d/cpu_quota.conf"

    systemctl daemon-reload
    
    echo ""
    echo -e "${GREEN}✨ ERFOLG! Server '$server_name' ($SELECTED_VERSION) ist bereit.${NC}"
    echo -e "Starten Sie den Server mit: ${CYAN}mc start $server_name${NC}"
}


# --- Befehl: mc edit <name> ---
function mc_edit {
    local server_name="$1"
    if [ -z "$server_name" ]; then
        echo -e "${RED}VERWENDUNG: mc edit <server_name>${NC}"
        exit 1
    fi
    
    if ! check_server_exists "$server_name"; then exit 1; fi

    if [ "$(get_server_status "$server_name")" == "LÄUFT" ]; then
        echo -e "${RED}FEHLER: Server '$server_name' läuft. Bitte stoppen Sie ihn zuerst mit: mc stop $server_name${NC}"
        exit 1
    fi

    echo -e "${BLUE}--- Server Spezifikationen für '$server_name' bearbeiten ---${NC}"
    local CURRENT_RAM=$(get_server_ram "$server_name")
    local CURRENT_PORT=$(get_server_port "$server_name")
    local CURRENT_QUOTA=$(get_cpu_quota "$server_name")
    
    local OLD_MIN_RAM=$(echo "$CURRENT_RAM" | awk '{print $2}')
    local OLD_MAX_RAM=$(echo "$CURRENT_RAM" | awk '{print $4}')

    # 1. RAM-Eingabe
    echo -e "${CYAN}--- 1. RAM-Konfiguration (Aktuell: $CURRENT_RAM) ---${NC}"
    local MIN_RAM_INPUT
    read -r -p "Geben Sie MINDEST-RAM (Zahl + M/G, leer lassen für Beibehaltung): " MIN_RAM_INPUT
    if [ -n "$MIN_RAM_INPUT" ]; then
        MIN_RAM=$(echo "$MIN_RAM_INPUT" | sed 's/[^0-9MGmg]//g' | tr 'g' 'G' | tr 'm' 'M')
        if [[ "$MIN_RAM" =~ ^[0-9]+$ ]]; then MIN_RAM="${MIN_RAM}M"; fi
    else
        MIN_RAM=$OLD_MIN_RAM
    fi

    local MAX_RAM_INPUT
    read -r -p "Geben Sie MAXIMAL-RAM (Zahl + M/G, leer lassen für Beibehaltung): " MAX_RAM_INPUT
    if [ -n "$MAX_RAM_INPUT" ]; then
        MAX_RAM=$(echo "$MAX_RAM_INPUT" | sed 's/[^0-9MGmg]//g' | tr 'g' 'G' | tr 'm' 'M')
        if [[ "$MAX_RAM" =~ ^[0-9]+$ ]]; then MAX_RAM="${MAX_RAM}M"; fi
    else
        MAX_RAM=$OLD_MAX_RAM
    fi
    echo -e "${GREEN}RAM aktualisiert: Min $MIN_RAM / Max $MAX_RAM${NC}"

    # 2. Port-Eingabe
    echo -e "${CYAN}--- 2. Port-Konfiguration (Aktuell: $CURRENT_PORT) ---${NC}"
    local PORT_INPUT
    read -r -p "Geben Sie den neuen Server-Port ein (leer lassen für Beibehaltung): " PORT_INPUT
    if [ -n "$PORT_INPUT" ]; then
        SERVER_PORT=$PORT_INPUT
    else
        SERVER_PORT=$CURRENT_PORT
    fi
    echo -e "${GREEN}Port aktualisiert: $SERVER_PORT${NC}"

    # 3. CPU-Quota-Eingabe
    echo -e "${CYAN}--- 3. CPU-Limit (Aktuell: $CURRENT_QUOTA) ---${NC}"
    echo "Geben Sie die maximale CPU-Auslastung in Prozent an (100%% = 1 Kern)."
    local CPU_QUOTA_INPUT
    read -r -p "Geben Sie CPUQuota (z.B. 100, 200, leer lassen für Beibehaltung): " CPU_QUOTA_INPUT
    if [ -n "$CPU_QUOTA_INPUT" ]; then
        CPU_QUOTA=$CPU_QUOTA_INPUT
    else
        CPU_QUOTA=$(echo "$CURRENT_QUOTA" | sed 's/[^0-9]//g')
        if [ -z "$CPU_QUOTA" ]; then CPU_QUOTA="100"; fi
    fi
    echo -e "${GREEN}CPUQuota aktualisiert auf: $CPU_QUOTA%%${NC}"

    # 4. Änderungen in den Dateien speichern
    
    # 4a) start.sh aktualisieren (RAM)
    echo -e "${YELLOW}Aktualisiere start.sh (RAM)...${NC}"
    echo "#!/bin/bash" > "$MC_BASE_DIR/$server_name/start.sh"
    echo "$JAVA_PATH -Xms$MIN_RAM -Xmx$MAX_RAM -jar server.jar --nogui" >> "$MC_BASE_DIR/$server_name/start.sh"
    chmod 755 "$MC_BASE_DIR/$server_name/start.sh"
    
    # 4b) server.properties aktualisieren (Port)
    echo -e "${YELLOW}Aktualisiere server.properties (Port)...${NC}"
    sed -i "/^server-port=/d" "$MC_BASE_DIR/$server_name/server.properties" 
    echo "server-port=$SERVER_PORT" >> "$MC_BASE_DIR/$server_name/server.properties"

    # 4c) Systemd CPUQuota aktualisieren (Drop-In File)
    echo -e "${YELLOW}Aktualisiere Systemd CPUQuota...${NC}"
    mkdir -p "/etc/systemd/system/minecraft@$server_name.service.d"
    echo "[Service]" > "/etc/systemd/system/minecraft@$server_name.service.d/cpu_quota.conf"
    echo "CPUQuota=$CPU_QUOTA%" >> "/etc/systemd/system/minecraft@$server_name.service.d/cpu_quota.conf"

    systemctl daemon-reload
    
    echo -e "${GREEN}✅ Spezifikationen für '$server_name' erfolgreich aktualisiert.${NC}"
    echo -e "Der Dienst muss neu gestartet werden, damit die Änderungen wirksam werden."
}


# --- Befehle Start/Stop/Console ---

function mc_start {
    local server_name="$1"
    if ! check_server_exists "$server_name"; then exit 1; fi
    
    if [ "$(get_server_status "$server_name")" == "LÄUFT" ]; then
        echo -e "${YELLOW}Server '$server_name' läuft bereits.${NC}"
        exit 1
    fi
    
    echo -e "${CYAN}Starte Server '$server_name' via Systemd (Screen-Hybrid)...${NC}"
    systemctl start "minecraft@$server_name"
    
    if [ $? -eq 0 ]; then
        echo -e "${GREEN}Serverstart initiiert. Konsole zugänglich mit: mc console $server_name${NC}"
    else
        echo -e "${RED}FEHLER beim Start des Systemd-Dienstes.${NC}"
    fi
}

function mc_stop {
    local server_name="$1"
    if ! check_server_exists "$server_name"; then exit 1; fi
    
    if [ "$(get_server_status "$server_name")" == "AUS" ]; then
        echo -e "${YELLOW}Server '$server_name' ist bereits gestoppt.${NC}"
        exit 1
    fi
    
    echo -e "${CYAN}Sende 'stop' Befehl an die Screen-Sitzung für Server '$server_name'...${NC}"
    systemctl stop "minecraft@$server_name"
    
    if [ $? -eq 0 ]; then
        echo -e "${GREEN}Stop-Befehl gesendet. Status prüfen mit: mc status $server_name${NC}"
    else
        echo -e "${RED}FEHLER beim Stoppen des Systemd-Dienstes.${NC}"
    fi
}

function mc_console {
    local server_name="$1"
    if ! check_server_exists "$server_name"; then exit 1; fi
    
    if [ "$(get_server_status "$server_name")" == "AUS" ]; then
        echo -e "${RED}FEHLER: Server '$server_name' läuft nicht. Starten Sie ihn zuerst mit: mc start $server_name${NC}"
        exit 1
    fi

    echo -e "${CYAN}Verbinde mit der Konsole von '$server_name'. Drücken Sie ${YELLOW}Strg+A, dann D${CYAN} zum Abtrennen.${NC}"
    screen -r "$server_name"
}

# --- mc list/status/delete ---

function mc_list {
    echo -e "${BLUE}--- Minecraft Server Liste in $MC_BASE_DIR ---${NC}"
    printf "${CYAN}%-20s %-10s %-10s %s\n${NC}" "SERVER-NAME" "STATUS" "PORT" "CPU-LIMIT"
    printf "${CYAN}%-20s %-10s %-10s %s\n${NC}" "--------------------" "----------" "----------" "---------"
    
    find "$MC_BASE_DIR" -maxdepth 1 -mindepth 1 -type d -print 2>/dev/null | while read server_path; do
        server_name=$(basename "$server_path")
        server_status=$(get_server_status "$server_name")
        server_port=$(get_server_port "$server_name")
        server_quota=$(get_cpu_quota "$server_name")
        
        STATUS_COLOR="${RED}"
        if [ "$server_status" == "LÄUFT" ]; then
             STATUS_COLOR="${GREEN}"
        fi
        
        printf "%-20s ${STATUS_COLOR}%-10s${NC} %-10s %s\n" "$server_name" "$server_status" "$server_port" "$server_quota"
    done
}


function mc_status {
    local server_name="$1"
    if [ -z "$server_name" ]; then
        echo -e "${RED}VERWENDUNG: mc status <server_name>${NC}"
        exit 1
    fi
    
    if ! check_server_exists "$server_name"; then
        exit 1
    fi
    
    local status=$(get_server_status "$server_name")
    local port=$(get_server_port "$server_name")
    local ram=$(get_server_ram "$server_name")
    local quota=$(get_cpu_quota "$server_name")

    echo -e "${BLUE}Status von '$server_name':${NC}"
    echo "  Status: $status"
    echo "  Port: $port"
    echo "  RAM: $ram"
    echo "  CPU-Quota: $quota"
    echo -e "  Systemd-Unit: ${CYAN}minecraft@$server_name.service${NC}"
}


function mc_delete {
    local server_name="$1"
    if [ -z "$server_name" ]; then
        echo -e "${RED}VERWENDUNG: mc delete <server_name>${NC}"
        exit 1
    fi
    
    if ! check_server_exists "$server_name"; then
        exit 1
    fi
    
    local status=$(get_server_status "$server_name")
    
    if [ "$status" == "LÄUFT" ]; then
        echo -e "${RED}FEHLER: Server '$server_name' läuft. Bitte stoppen Sie ihn zuerst mit: mc stop $server_name${NC}"
        exit 1
    fi
    
    read -r -p "Soll der Server '$server_name' und alle seine Daten unwiderruflich gelöscht werden? (J/n): " confirm
    if [[ "$confirm" =~ ^[Jj]$ ]]; then
        # Löscht das Verzeichnis und das Systemd Drop-In File
        rm -rf "$MC_BASE_DIR/$server_name"
        rm -rf "/etc/systemd/system/minecraft@$server_name.service.d"
        
        systemctl daemon-reload
        echo -e "${GREEN}Server '$server_name' wurde gelöscht.${NC}"
    else
        echo -e "${YELLOW}Löschvorgang abgebrochen.${NC}"
    fi
}

# --- Hauptlogik ---

case "$1" in
    create)
        mc_create "$2"
        ;;
    edit)
        mc_edit "$2"
        ;;
    list)
        mc_list
        ;;
    status)
        mc_status "$2"
        ;;
    delete)
        mc_delete "$2"
        ;;
    start)
        mc_start "$2"
        ;;
    stop)
        mc_stop "$2"
        ;;
    console)
        mc_console "$2"
        ;;
    *)
        echo -e "${BLUE}VERWENDUNG: mc <Befehl> [Argumente]${NC}"
        echo -e "${CYAN}Befehle für den Manager (läuft als ROOT):${NC}"
        echo "  create <name>   - Erstellt einen neuen Server (interaktives Setup)."
        echo "  edit <name>     - Ändert RAM, Port und CPU-Limit (muss gestoppt sein)."
        echo "  list            - Zeigt alle Server, Status und Ressourcen-Limits an."
        echo "  status <name>   - Zeigt den detaillierten Status an."
        echo "  delete <name>   - Löscht einen Server (wenn er gestoppt ist)."
        echo "  start <name>    - Startet den Server (Systemd + Screen)."
        echo "  stop <name>     - Stoppt den Server (sendet 'stop' via Systemd)."
        echo "  console <name>  - Verbindet zur Live-Konsole (Screen)."
        ;;
esac
