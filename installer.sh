#!/bin/bash
# Installer für den Minecraft Server Manager (mc_manager.sh)
# Lädt das Skript von GitHub herunter und konfiguriert Systemd.

# --- Konfiguration ---
MANAGER_URL="https://raw.githubusercontent.com/ezT1mi/Server-Creator/main/mc_manager.sh"
INSTALL_PATH="/usr/local/bin/mc_manager.sh"
LINK_PATH="/usr/local/bin/mc"
SYSTEMD_TEMPLATE="/etc/systemd/system/minecraft@.service"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

echo -e "${BLUE}=====================================================${NC}"
echo -e "${BLUE} Minecraft Server Manager (mc) - Installer${NC}"
echo -e "${BLUE}=====================================================${NC}"

# --- 1. Abhängigkeiten prüfen und installieren ---
echo -e "${CYAN}Prüfe und installiere notwendige Pakete (curl, screen)...${NC}"
if ! command -v curl &> /dev/null || ! command -v screen &> /dev/null; then
    apt update -y
    apt install curl screen -y
    if [ $? -ne 0 ]; then
        echo -e "${RED}FEHLER: Konnte curl oder screen nicht installieren. Installation abgebrochen.${NC}"
        exit 1
    fi
    echo -e "${GREEN}Abhängigkeiten erfolgreich installiert.${NC}"
else
    echo -e "${GREEN}Abhängigkeiten sind bereits installiert.${NC}"
fi

# --- 2. Manager-Skript herunterladen ---
echo -e "${CYAN}Lade mc_manager.sh von GitHub herunter...${NC}"
curl -sL "$MANAGER_URL" -o "$INSTALL_PATH"

if [ $? -ne 0 ] || [ ! -s "$INSTALL_PATH" ]; then
    echo -e "${RED}FEHLER: Herunterladen von $MANAGER_URL fehlgeschlagen. Überprüfen Sie die URL und die Netzwerkverbindung.${NC}"
    exit 1
fi
echo -e "${GREEN}Manager-Skript erfolgreich unter $INSTALL_PATH gespeichert.${NC}"

# --- 3. Berechtigungen setzen und Verknüpfung erstellen ---
echo -e "${CYAN}Setze Berechtigungen und erstelle Link...${NC}"
chmod +x "$INSTALL_PATH"
ln -sf "$INSTALL_PATH" "$LINK_PATH"

if [ $? -eq 0 ]; then
    echo -e "${GREEN}Manager '$LINK_PATH' ist jetzt ausführbar.${NC}"
else
    echo -e "${RED}FEHLER: Konnte Berechtigungen nicht setzen oder Link erstellen.${NC}"
    exit 1
fi

# --- 4. Systemd Service Template erstellen ---
echo -e "${CYAN}Erstelle/aktualisiere Systemd Service Template unter $SYSTEMD_TEMPLATE...${NC}"

cat << EOF > "$SYSTEMD_TEMPLATE"
[Unit]
Description=Minecraft Server: %i
After=network.target

[Service]
User=root
Group=root
Type=forking 

# Der Startbefehl führt das Skript aus, das die Screen-Sitzung startet.
ExecStart=/bin/bash -c "cd /home/mc/%i && /home/mc/%i/start-screen.sh"

# Befehl zum Stoppen des Dienstes. Sendet 'stop\r' (Enter) an die screen-Sitzung.
ExecStop=/usr/bin/screen -S %i -X stuff "stop\r"
ExecStopPost=/usr/bin/screen -S %i -X quit 2>/dev/null

Restart=on-failure
RestartSec=5s

[Install]
WantedBy=multi-user.target
EOF

if [ $? -eq 0 ]; then
    echo -e "${GREEN}Systemd Template erfolgreich erstellt.${NC}"
else
    echo -e "${RED}FEHLER: Konnte Systemd Template nicht erstellen.${NC}"
    exit 1
fi

# --- 5. Systemd neu laden ---
echo -e "${CYAN}Lade Systemd Daemon neu...${NC}"
systemctl daemon-reload
echo -e "${GREEN}Systemd ist bereit.${NC}"

# --- 6. Abschluss ---
echo -e "${BLUE}=====================================================${NC}"
echo -e "${GREEN}✅ INSTALLATION ABGESCHLOSSEN!${NC}"
echo -e "${BLUE}=====================================================${NC}"
echo "Der Minecraft Manager kann nun mit dem Befehl ${CYAN}mc${NC} verwendet werden."
echo "Erster Schritt: ${CYAN}mc create <server_name>${NC}"
echo "Viel Erfolg!"
