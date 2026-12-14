#!/bin/bash

# =====================================================================
#                    CASTLE LAB CLIENT ENROLLMENT
# =====================================================================
#
# Fresh Debian 13 CASTLE workstation configuration.
#
# Configures:
#   - Hostname / FQDN
#   - /etc/hosts hostname resolution
#   - FreeIPA
#   - SSSD
#   - FreeIPA automount
#   - RAID/NFS roaming home directories
#   - Central CUPS printing through lux
#   - CASTLE GNOME wallpaper
#
# Installs:
#   - C/C++ tools
#   - Python
#   - Java
#   - Git
#   - Networking/security tools
#   - Wireshark
#   - VS Code
#   - DBeaver
#   - Utilities
#   - Games
#
# Folder:
#
#   CASTLE-Setup/
#   ├── castle-enroll.sh
#   └── castle-wallpaper.jpg
#
# Run:
#
#   chmod +x castle-enroll.sh
#   su
#   ./castle-enroll.sh
#
# =====================================================================


set -euo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"


# =====================================================================
# CONFIGURATION
# =====================================================================

IPA_SERVER="lux.alfred.edu"
IPA_SERVER_IP="149.84.129.206"

IPA_DOMAIN="alfred.edu"
IPA_REALM="ALFRED.EDU"

AUTOMOUNT_LOCATION="default"

CUPS_SERVER="lux.alfred.edu:631"

WALLPAPER_NAME="castle-wallpaper.jpg"
WALLPAPER_DEST="/usr/local/share/backgrounds/castle-wallpaper.jpg"

LOCK_WALLPAPER="false"


# =====================================================================
# OUTPUT FUNCTIONS
# =====================================================================

GREEN="\033[0;32m"
YELLOW="\033[1;33m"
RED="\033[0;31m"
BLUE="\033[0;34m"
NC="\033[0m"

info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

success() {
    echo -e "${GREEN}[OK]${NC} $1"
}

warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

error() {
    echo -e "${RED}[ERROR]${NC} $1"
}


# =====================================================================
# ROOT CHECK
# =====================================================================

if [[ "$EUID" -ne 0 ]]; then
    error "This script must be run as root."
    echo
    echo "Use:"
    echo
    echo "    su"
    echo "    ./castle-enroll.sh"
    echo
    exit 1
fi


# =====================================================================
# OPERATING SYSTEM CHECK
# =====================================================================
source /etc/os-release

if [[ "$ID" != "debian" || "$VERSION_ID" != "13" ]]; then
    error "This script requires Debian 13."
    exit 1
fi

success "Debian 13 detected."


# =====================================================================
# SCRIPT LOCATION
# =====================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WALLPAPER_SOURCE="${SCRIPT_DIR}/${WALLPAPER_NAME}"


# =====================================================================
# INTRO
# =====================================================================

echo
echo "================================================================="
echo "                  CASTLE CLIENT ENROLLMENT"
echo "================================================================="
echo
echo "This workstation will be configured for:"
echo
echo "  - FreeIPA authentication"
echo "  - RAID roaming home directories"
echo "  - CASTLE printing"
echo "  - CASTLE wallpaper"
echo "  - CS development software"
echo "  - Networking/security software"
echo "  - VS Code"
echo "  - DBeaver"
echo
echo "================================================================="
echo


# =====================================================================
# HOSTNAME
# =====================================================================

CURRENT_HOSTNAME="$(hostname -s)"

read -rp "Enter this computer's short hostname [${CURRENT_HOSTNAME}]: " HOSTNAME_SHORT

HOSTNAME_SHORT="${HOSTNAME_SHORT:-$CURRENT_HOSTNAME}"

HOSTNAME_SHORT="$(echo "$HOSTNAME_SHORT" | tr '[:upper:]' '[:lower:]')"

# Remove domain if the user entered the full FQDN.
HOSTNAME_SHORT="${HOSTNAME_SHORT%.alfred.edu}"

if [[ ${#HOSTNAME_SHORT} -gt 63 || ! "$HOSTNAME_SHORT" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]]; then
    error "Use a short hostname containing only letters, digits and internal hyphens."
    exit 1
fi

FQDN="${HOSTNAME_SHORT}.${IPA_DOMAIN}"

# Renaming an enrolled client also requires a separate FreeIPA migration.
if [[ -f /etc/ipa/default.conf ]]; then
    ENROLLED_FQDN=$(awk -F= '/^[[:space:]]*host[[:space:]]*=/ {
        gsub(/[[:space:]]/, "", $2); print tolower($2); exit
    }' /etc/ipa/default.conf)
    if [[ -z "$ENROLLED_FQDN" ]]; then
        error "Cannot determine the enrolled hostname from /etc/ipa/default.conf."
        exit 1
    fi
    if [[ "$ENROLLED_FQDN" != "$FQDN" ]]; then
        error "Already enrolled as ${ENROLLED_FQDN}; refusing to rename it to ${FQDN}."
        exit 1
    fi
fi


echo
echo "This computer will be configured as:"
echo
echo "    ${FQDN}"
echo

read -rp "Continue? [Y/n]: " CONFIRM
CONFIRM="${CONFIRM:-Y}"

if [[ ! "$CONFIRM" =~ ^[Yy]$ ]]; then
    echo "Cancelled."
    exit 0
fi


# =====================================================================
# SET SYSTEM HOSTNAME
# =====================================================================

info "Setting hostname to ${FQDN}..."

hostnamectl set-hostname "$FQDN"

success "Hostname configured."


# =====================================================================
# FIX /etc/hosts
# =====================================================================

echo
echo "================================================================="
echo "                     HOSTNAME RESOLUTION"
echo "================================================================="
echo

info "Configuring /etc/hosts for ${FQDN}..."


# Create backup once.
if [[ ! -f /etc/hosts.castle-backup ]]; then
    cp /etc/hosts /etc/hosts.castle-backup
    success "Created /etc/hosts.castle-backup"
fi


# Remove any existing 127.0.1.1 entry.
# Remove stale entries containing this machine's FQDN.
# Only remove this workstation's name tokens; preserve unrelated aliases.
# Add correct Debian local hostname mapping.
HOSTS_TEMP=$(mktemp /etc/hosts.castle-tmp.XXXXXX)
awk -v fqdn="$FQDN" -v short="$HOSTNAME_SHORT" '
{
    original=$0
    comment=""
    h=index($0,"#")
    if (h) { comment=substr($0,h); $0=substr($0,1,h-1) }
    if (NF<2) { print original; next }
    ip=$1; aliases=""; changed=0
    for (i=2;i<=NF;i++) {
        if (tolower($i)==fqdn || tolower($i)==short) { changed=1; continue }
        aliases=aliases " " $i
    }
    if (!changed) { print original; next }
    if (aliases!="") print ip aliases (comment!="" ? " " comment : "")
    else if (comment!="") print comment
}
END { print "127.0.1.1\t" fqdn " " short }
' /etc/hosts > "$HOSTS_TEMP"
# Preserve the original inode, permissions and unrelated host aliases.
cat "$HOSTS_TEMP" > /etc/hosts
rm -f "$HOSTS_TEMP"

success "/etc/hosts updated."

echo
echo "Current hostname mappings:"
echo
grep -E '^(127\.0\.0\.1|127\.0\.1\.1)' /etc/hosts || true
echo


# =====================================================================
# VERIFY LOCAL FQDN
# =====================================================================

info "Checking hostname -f..."

CURRENT_FQDN="$(hostname -f 2>/dev/null || true)"

if [[ "$CURRENT_FQDN" != "$FQDN" ]]; then

    error "hostname -f returned:"
    error "    ${CURRENT_FQDN:-<nothing>}"
    echo
    error "Expected:"
    error "    ${FQDN}"
    echo
    error "Stopping before FreeIPA enrollment."

    exit 1

fi

success "hostname -f returns ${FQDN}."


info "Checking local hostname resolution..."

if getent hosts "$FQDN" >/dev/null 2>&1; then

    success "${FQDN} resolves locally."

else

    error "${FQDN} still does not resolve."
    error "Stopping setup."

    exit 1

fi


# =====================================================================
# CHECK LUX RESOLUTION
# =====================================================================

info "Checking ${IPA_SERVER}..."

if getent hosts "$IPA_SERVER" >/dev/null 2>&1; then

    success "${IPA_SERVER} resolves."

else

    warning "${IPA_SERVER} does not resolve."
    warning "Adding fallback /etc/hosts entry."

    if ! grep -qE "[[:space:]]${IPA_SERVER}([[:space:]]|$)" /etc/hosts; then
        echo "${IPA_SERVER_IP}	${IPA_SERVER} lux" >> /etc/hosts
    fi

fi


# =====================================================================
# CONNECTIVITY TEST
# =====================================================================

if ping -c 1 -W 3 "$IPA_SERVER" >/dev/null 2>&1; then

    success "lux is reachable."

else

    warning "lux did not respond to ping."
    warning "Continuing because ICMP may be blocked."

fi


# =====================================================================
# FINAL PRE-FREEIPA HOSTNAME CHECK
# =====================================================================

echo
echo "--- PRE-FREEIPA HOSTNAME CHECK ---"
echo

echo "hostname:"
hostname

echo
echo "hostname -f:"
hostname -f

echo
echo "Local FQDN lookup:"
getent hosts "$FQDN"

echo
echo "FreeIPA server lookup:"
getent hosts "$IPA_SERVER"

echo

success "Hostname resolution checks passed."


# =====================================================================
# UPDATE PACKAGE INFORMATION
# =====================================================================

echo
echo "================================================================="
echo "                    INSTALLING SOFTWARE"
echo "================================================================="
echo

info "Updating Debian package information..."

apt-get update


# =====================================================================
# INFRASTRUCTURE PACKAGES
# =====================================================================

info "Installing CASTLE infrastructure packages..."

DEBIAN_FRONTEND=noninteractive apt-get install -y \
    freeipa-client \
    sssd-tools \
    sudo \
    nfs-common \
    autofs \
    cups-client \
    dconf-cli \
    ca-certificates \
    gnupg \
    wget \
    curl \
    expect

success "Infrastructure packages installed."


# =====================================================================
# FINAL HOSTNAME CHECK BEFORE FREEIPA
# =====================================================================

echo
echo "================================================================="
echo "                  PRE-FREEIPA VALIDATION"
echo "================================================================="
echo

if [[ "$(hostname -f)" != "$FQDN" ]]; then

    error "hostname -f is not ${FQDN}."
    error "FreeIPA enrollment will NOT be attempted."

    exit 1

fi


if ! getent hosts "$FQDN" >/dev/null 2>&1; then

    error "${FQDN} cannot be resolved."
    error "FreeIPA enrollment will NOT be attempted."

    exit 1

fi


if ! getent hosts "$IPA_SERVER" >/dev/null 2>&1; then

    error "${IPA_SERVER} cannot be resolved."
    error "FreeIPA enrollment will NOT be attempted."

    exit 1

fi


if ! /usr/bin/python3 -c 'from ipalib import api'; then
    error "FreeIPA could not load; stopping before enrollment."
    exit 1
fi
success "FreeIPA prerequisites passed."


# =====================================================================
# FREEIPA ENROLLMENT
# =====================================================================

echo
echo "================================================================="
echo "                     FREEIPA ENROLLMENT"
echo "================================================================="
echo

if [[ -f /etc/ipa/default.conf ]]; then

    warning "This machine already appears to be enrolled in FreeIPA."

    read -rp "Skip FreeIPA enrollment? [Y/n]: " SKIP_IPA

    SKIP_IPA="${SKIP_IPA:-Y}"

else

    SKIP_IPA="n"

fi


if [[ "$SKIP_IPA" =~ ^[Nn]$ ]]; then

    info "Starting FreeIPA enrollment..."

    echo
    echo "Use the FreeIPA administrator account when prompted."
    echo

    # Answer only the three known FreeIPA confirmations automatically.
    # All other prompts, including credentials, remain interactive.
    FQDN="$FQDN" \
    IPA_SERVER="$IPA_SERVER" \
    IPA_DOMAIN="$IPA_DOMAIN" \
    IPA_REALM="$IPA_REALM" \
    expect -c '
        spawn ipa-client-install \
            --hostname=$env(FQDN) \
            --server=$env(IPA_SERVER) \
            --domain=$env(IPA_DOMAIN) \
            --realm=$env(IPA_REALM)

        interact -o \
            -nobuffer -ex "Proceed with fixed values and no DNS discovery?" {
                send -- "yes\r"
            } \
            -nobuffer -ex "Do you want to configure chrony with NTP server or pool address?" {
                send -- "no\r"
            } \
            -nobuffer -ex "Continue to configure the system with these values?" {
                send -- "yes\r"
            }

        set result [wait]
        if {[lindex $result 2] != 0 || [llength $result] > 4} {
            exit 1
        }
        exit [lindex $result 3]
    '

    success "FreeIPA enrollment complete."

else

    success "Existing FreeIPA enrollment retained."

fi


# =====================================================================
# VERIFY FREEIPA CONFIG
# =====================================================================

if [[ ! -f /etc/ipa/default.conf ]]; then

    error "FreeIPA configuration does not exist."
    error "Cannot safely continue."

    exit 1

fi


# =====================================================================
# FREEIPA AUTOMOUNT / RAID HOMES
# =====================================================================

echo
echo "================================================================="
echo "                    RAID HOME DIRECTORIES"
echo "================================================================="
echo

info "Configuring FreeIPA automount..."

if ipa-client-automount \
    --server="$IPA_SERVER" \
    --location="$AUTOMOUNT_LOCATION" \
    -U
then

    success "FreeIPA automount configured."

else

    result=$?

    if [[ "$result" -eq 3 ]]; then
        success "FreeIPA automount already configured."
    else
        error "FreeIPA automount configuration failed."
        exit 1
    fi

fi


# =====================================================================
# AUTOFS
# =====================================================================

info "Enabling autofs..."

systemctl enable autofs >/dev/null 2>&1 || true
systemctl restart autofs

success "autofs active."


# =====================================================================
# SSSD
# =====================================================================

info "Refreshing SSSD..."

if [[ -x /usr/sbin/sss_cache ]]; then
    /usr/sbin/sss_cache -E || true
fi

systemctl restart sssd

success "SSSD refreshed."


# =====================================================================
# CUPS
# =====================================================================

echo
echo "================================================================="
echo "                    CASTLE PRINTING"
echo "================================================================="
echo

info "Configuring lux as the central CUPS server..."

mkdir -p /etc/cups

cat > /etc/cups/client.conf <<EOF
ServerName ${CUPS_SERVER}
EOF

chmod 644 /etc/cups/client.conf

success "Central CUPS server configured."

if lpstat -p LabPrinter >/dev/null 2>&1; then
    lpoptions -d LabPrinter
    success "LabPrinter configured as default."
else
    warning "LabPrinter could not be found."
fi


# =====================================================================
# DISABLE AUTOMATIC PRINTER DISCOVERY
# =====================================================================

info "Disabling automatic printer discovery..."

systemctl disable --now cups-browsed.service >/dev/null 2>&1 || true

success "cups-browsed disabled or not installed."


# =====================================================================
# DEVELOPMENT SOFTWARE
# =====================================================================

info "Installing development tools..."

DEBIAN_FRONTEND=noninteractive apt-get install -y \
    vim \
    git \
    build-essential \
    gdb \
    clang \
    cmake \
    valgrind \
    shellcheck

success "Development tools installed."


# =====================================================================
# PYTHON
# =====================================================================

info "Installing Python..."

DEBIAN_FRONTEND=noninteractive apt-get install -y \
    python3 \
    python3-pip \
    python3-venv \
    idle

success "Python environment installed."


# =====================================================================
# JAVA
# =====================================================================

info "Installing OpenJDK 21..."

DEBIAN_FRONTEND=noninteractive apt-get install -y \
    openjdk-21-jdk

success "Java installed."


# =====================================================================
# GENERAL UTILITIES
# =====================================================================

info "Installing terminal utilities..."

DEBIAN_FRONTEND=noninteractive apt-get install -y \
    screen \
    tmux \
    htop \
    tree \
    jq \
    ripgrep \
    rsync \
    zip \
    unzip \
    7zip

success "Utilities installed."


# =====================================================================
# WIRESHARK CONFIGURATION
# =====================================================================

echo "wireshark-common wireshark-common/install-setuid boolean false" \
    | debconf-set-selections


# =====================================================================
# NETWORKING / SECURITY
# =====================================================================

info "Installing networking/security software..."

DEBIAN_FRONTEND=noninteractive apt-get install -y \
    openssh-client \
    dnsutils \
    traceroute \
    nmap \
    tcpdump \
    wireshark

success "Networking/security software installed."


# =====================================================================
# VISUAL STUDIO CODE
# =====================================================================

echo
echo "================================================================="
echo "                 VISUAL STUDIO CODE"
echo "================================================================="
echo

if command -v code >/dev/null 2>&1; then

    success "Visual Studio Code is already installed."

else

    info "Installing Microsoft repository key..."

    mkdir -p /usr/share/keyrings

    rm -f /usr/share/keyrings/microsoft.gpg

    wget -qO- https://packages.microsoft.com/keys/microsoft.asc \
        | gpg --dearmor \
        > /usr/share/keyrings/microsoft.gpg

    chmod 644 /usr/share/keyrings/microsoft.gpg


    cat > /etc/apt/sources.list.d/vscode.sources <<'EOF'
Types: deb
URIs: https://packages.microsoft.com/repos/code
Suites: stable
Components: main
Architectures: amd64 arm64 armhf
Signed-By: /usr/share/keyrings/microsoft.gpg
EOF


    apt-get update

    DEBIAN_FRONTEND=noninteractive apt-get install -y code

    success "Visual Studio Code installed."

fi


# =====================================================================
# DBEAVER
# =====================================================================

echo
echo "================================================================="
echo "                    DBEAVER COMMUNITY"
echo "================================================================="
echo

if dpkg -s dbeaver-ce >/dev/null 2>&1; then

    success "DBeaver Community is already installed."

else

    info "Installing DBeaver repository key..."

    mkdir -p /usr/share/keyrings

    rm -f /usr/share/keyrings/dbeaver.gpg.key

    wget -qO- https://dbeaver.io/debs/dbeaver.gpg.key \
        | gpg --dearmor \
        > /usr/share/keyrings/dbeaver.gpg.key

    chmod 644 /usr/share/keyrings/dbeaver.gpg.key


    cat > /etc/apt/sources.list.d/dbeaver.list <<'EOF'
deb [signed-by=/usr/share/keyrings/dbeaver.gpg.key] https://dbeaver.io/debs/dbeaver-ce /
EOF


    apt-get update

    DEBIAN_FRONTEND=noninteractive apt-get install -y dbeaver-ce

    success "DBeaver Community installed."

fi


# =====================================================================
# GAMES
# =====================================================================

info "Installing CASTLE lab games..."

DEBIAN_FRONTEND=noninteractive apt-get install -y \
    supertuxkart \
    armagetronad

success "Games installed."


# =====================================================================
# WALLPAPER
# =====================================================================

echo
echo "================================================================="
echo "                    CASTLE WALLPAPER"
echo "================================================================="
echo

if [[ ! -f "$WALLPAPER_SOURCE" ]]; then

    warning "Wallpaper file not found:"
    warning "${WALLPAPER_SOURCE}"
    warning "Wallpaper setup skipped."

else

    info "Installing CASTLE wallpaper..."

    install -d -m 755 /usr/local/share/backgrounds /usr/local/bin /etc/xdg/autostart

    cp "$WALLPAPER_SOURCE" "$WALLPAPER_DEST"
    chmod 644 "$WALLPAPER_DEST"


    mkdir -p /etc/dconf/profile
    mkdir -p /etc/dconf/db/local.d
    mkdir -p /etc/dconf/db/local.d/locks


    if [[ ! -f /etc/dconf/profile/user ]]; then
        printf 'user-db:user\nsystem-db:local\n' > /etc/dconf/profile/user
    elif ! grep -qx 'system-db:local' /etc/dconf/profile/user; then
        cp -a /etc/dconf/profile/user /etc/dconf/profile/user.castle-backup
        printf '\nsystem-db:local\n' >> /etc/dconf/profile/user
    fi


    cat > /etc/dconf/db/local.d/00-castle-background <<EOF
[org/gnome/desktop/background]
picture-uri='file://${WALLPAPER_DEST}'
picture-uri-dark='file://${WALLPAPER_DEST}'
picture-options='zoom'

[org/cinnamon/desktop/background]
picture-uri='file://${WALLPAPER_DEST}'
picture-options='zoom'
EOF


    if [[ "$LOCK_WALLPAPER" == "true" ]]; then

        cat > /etc/dconf/db/local.d/locks/castle-background <<'EOF'
/org/gnome/desktop/background/picture-uri
/org/gnome/desktop/background/picture-uri-dark
/org/gnome/desktop/background/picture-options
EOF

    else

        rm -f /etc/dconf/db/local.d/locks/castle-background

    fi


    dconf update

    # This runs INSIDE each user's desktop, not as root or against offline NFS homes.
    cat > /usr/local/bin/castle-apply-wallpaper <<'SESSION'
#!/bin/bash
set -euo pipefail
wallpaper=/usr/local/share/backgrounds/castle-wallpaper.jpg
[[ $EUID -ne 0 && -r "$wallpaper" ]] || exit 1
state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/castle"
mkdir -p "$state_dir"
exec 2>>"$state_dir/wallpaper.log"
desktop="${XDG_CURRENT_DESKTOP:-${DESKTOP_SESSION:-}}"
case "${desktop,,}" in
    *cinnamon*) desktop=cinnamon ;;
    *xfce*) desktop=xfce ;;
    *gnome*) desktop=gnome ;;
    *) echo "Unsupported desktop: $desktop"; exit 0 ;;
esac
# Machine-specific marker also works when the home directory roams across PCs.
machine=$(cat /etc/machine-id)
revision=$(sha256sum "$wallpaper" | cut -d ' ' -f 1)
marker="$state_dir/wallpaper-${machine}-${desktop}"
if [[ "${1:-}" != --force && -r "$marker" && "$(cat "$marker")" == "$revision" ]]; then
    exit 0
fi
if [[ "$desktop" == xfce ]]; then
    command -v xfconf-query >/dev/null
    properties=''
    for ((attempt=0; attempt<15; attempt++)); do
        properties=$(xfconf-query -c xfce4-desktop -l 2>/dev/null \
            | grep -E '^/backdrop/.*(/last-image|/image-path)$' || true)
        [[ -n "$properties" ]] && break
        sleep 2
    done
    if [[ -z "$properties" ]]; then
        echo "No Xfce backdrop properties found; open Desktop Settings, then run castle-apply-wallpaper --force."
        exit 1
    fi
    while IFS= read -r property; do
        xfconf-query -c xfce4-desktop -p "$property" -s "$wallpaper"
        base="${property%/*}"
        xfconf-query -c xfce4-desktop -p "$base/image-style" -n -t int -s 5
        xfconf-query -c xfce4-desktop -p "$base/backdrop-cycle-enable" -n -t bool -s false
    done <<< "$properties"
else
    command -v gsettings >/dev/null
    schema=org.gnome.desktop.background
    [[ "$desktop" == cinnamon ]] && schema=org.cinnamon.desktop.background
    keys=$(gsettings list-keys "$schema")
    for key in picture-uri picture-uri-dark picture-options; do
        grep -qx "$key" <<< "$keys" || continue
        [[ "$(gsettings writable "$schema" "$key")" == true ]] || continue
        value="file://$wallpaper"
        [[ "$key" == picture-options ]] && value=zoom
        gsettings set "$schema" "$key" "$value"
    done
fi
printf '%s\n' "$revision" > "$marker"
SESSION
    chmod 755 /usr/local/bin/castle-apply-wallpaper
    cat > /etc/xdg/autostart/castle-wallpaper.desktop <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=CASTLE wallpaper
Exec=/usr/local/bin/castle-apply-wallpaper
TryExec=/usr/local/bin/castle-apply-wallpaper
OnlyShowIn=GNOME;XFCE;X-Cinnamon;Cinnamon;
X-GNOME-Autostart-enabled=true
NoDisplay=true
Terminal=false
DESKTOP
    chmod 644 /etc/xdg/autostart/castle-wallpaper.desktop

    info "Log out and back in to apply the wallpaper on Cinnamon, GNOME or Xfce."
    info "Or run castle-apply-wallpaper --force from your regular desktop terminal (not root)."


    success "CASTLE wallpaper installed."

fi


# =====================================================================
# FINAL SERVICE RESTARTS
# =====================================================================

echo
echo "================================================================="
echo "                    FINALIZING SYSTEM"
echo "================================================================="
echo

systemctl restart sssd
systemctl restart autofs

success "Core services restarted."


# =====================================================================
# VERIFICATION
# =====================================================================

echo
echo "================================================================="
echo "                    CASTLE VERIFICATION"
echo "================================================================="
echo


echo "--- HOSTNAME ---"

echo "hostname:"
hostname

echo
echo "hostname -f:"
hostname -f

echo


echo "--- /etc/hosts ---"

grep -E '^(127\.0\.0\.1|127\.0\.1\.1)' /etc/hosts || true

echo


echo "--- FREEIPA ---"

if [[ -f /etc/ipa/default.conf ]]; then
    echo "[OK] FreeIPA configuration exists."
else
    echo "[FAILED] FreeIPA configuration missing."
fi

echo


echo "--- USER LOOKUP ---"

if getent passwd am56 >/dev/null 2>&1; then

    echo "[OK] am56 resolved through FreeIPA."
    getent passwd am56

else

    echo "[WARNING] Could not resolve am56."

fi

echo


echo "--- FREEIPA GROUPS ---"

id am56 2>/dev/null || true

echo


echo "--- SSSD ---"

if systemctl is-active --quiet sssd; then
    echo "[OK] SSSD active."
else
    echo "[FAILED] SSSD inactive."
fi

echo


echo "--- AUTOFS ---"

if systemctl is-active --quiet autofs; then
    echo "[OK] autofs active."
else
    echo "[FAILED] autofs inactive."
fi

echo


echo "--- RAID / AUTOMOUNT ---"

automount -m 2>/dev/null | grep -A10 -B2 students || \
    echo "[INFO] Student automount map not shown."

echo


echo "--- CUPS SERVER ---"

if [[ -f /etc/cups/client.conf ]]; then
    cat /etc/cups/client.conf
else
    echo "[FAILED] /etc/cups/client.conf missing."
fi

echo


echo "--- PRINTERS ---"

lpstat -p 2>/dev/null || \
    echo "[WARNING] Could not query printers."

echo


echo "--- DEFAULT PRINTER ---"

lpstat -d 2>/dev/null || \
    echo "[WARNING] Could not determine default printer."

echo


echo "--- WALLPAPER ---"

if [[ -f "$WALLPAPER_DEST" ]]; then
    echo "[OK] ${WALLPAPER_DEST}"
else
    echo "[WARNING] Wallpaper not installed."
fi

echo


# =====================================================================
# SOFTWARE VERIFICATION
# =====================================================================

echo "--- SOFTWARE ---"

check_command() {

    LABEL="$1"
    COMMAND="$2"

    if command -v "$COMMAND" >/dev/null 2>&1; then
        echo "[OK] ${LABEL}"
    else
        echo "[MISSING] ${LABEL}"
    fi
}


check_command "Vim" vim
check_command "Git" git

check_command "GCC" gcc
check_command "G++" g++
check_command "GDB" gdb
check_command "Clang" clang
check_command "CMake" cmake
check_command "Valgrind" valgrind
check_command "ShellCheck" shellcheck

check_command "Python 3" python3
check_command "pip" pip3
check_command "IDLE" idle

check_command "Java" java
check_command "Java compiler" javac

check_command "screen" screen
check_command "tmux" tmux
check_command "htop" htop
check_command "tree" tree
check_command "jq" jq
check_command "ripgrep" rg
check_command "rsync" rsync

check_command "curl" curl
check_command "wget" wget

check_command "SSH" ssh
check_command "nslookup" nslookup
check_command "traceroute" traceroute
check_command "nmap" nmap
check_command "tcpdump" tcpdump
check_command "Wireshark" wireshark

check_command "Visual Studio Code" code

if dpkg -s dbeaver-ce >/dev/null 2>&1; then
    echo "[OK] DBeaver Community"
else
    echo "[MISSING] DBeaver Community"
fi

check_command "SuperTuxKart" supertuxkart
check_command "Armagetron Advanced" armagetronad

echo


# =====================================================================
# FINAL SUMMARY
# =====================================================================

echo
echo "================================================================="
echo -e "${GREEN}                CASTLE SETUP COMPLETE${NC}"
echo "================================================================="
echo
echo "Computer:"
echo
echo "    ${FQDN}"
echo
echo "Configuration attempted:"
echo
echo "    - FreeIPA"
echo "    - SSSD"
echo "    - RAID/NFS roaming homes"
echo "    - FreeIPA automount"
echo "    - LabPrinter"
echo "    - CASTLE wallpaper"
echo "    - C/C++"
echo "    - Python"
echo "    - Java"
echo "    - Git"
echo "    - Wireshark"
echo "    - Networking/security tools"
echo "    - VS Code"
echo "    - DBeaver"
echo "    - Terminal utilities"
echo "    - Games"
echo
echo "Review the verification section for:"
echo
echo "    [FAILED]"
echo "    [MISSING]"
echo "    [WARNING]"
echo
echo "Recommended final step:"
echo
echo "    reboot"
echo
echo "================================================================="
echo