#!/usr/bin/env bash
# BULUTOS 4.2.0 - Single-file Linux desktop installer
# Local GUI install: Debian, Fedora, Arch (and close derivatives)
# Remote install: deploy a browser-accessible Linux desktop to another server over OpenSSH.
# No Python, Paramiko, sshpass, KVM, or separate shell modules are used.

set -Eeuo pipefail
IFS=$'\n\t'

VERSION="4.2.0"
CONTAINER_NAME="bulutos"
DEFAULT_BASE="/opt/bulutos"
PODMAN_UNIT_DIR="${BULUTOS_SYSTEMD_UNIT_DIR:-/etc/systemd/system}"
REMOTE_REL=".cache/bulutos-installer-$(date +%Y%m%d%H%M%S)-$$-${RANDOM:-0}"
LOCAL_TMP_DIR=""
REMOTE_TMP_CREATED=0
SSH_TARGET=""
SSH_HOST=""
SSH_PORT="22"
SSH_USER=""
SSH_REMOTE_HOME=""
SSH_OPTIONS=()
REMOTE_PRIVILEGE=""
SCRIPT_PATH=""
MENU_RESULT=0
OS_ID=""
OS_ID_LIKE=""
OS_PRETTY=""
OS_FAMILY=""
ENGINE=""
IMAGE=""
DISTRO=""
DESKTOP=""
DESKTOP_PROFILE="classic"
PROFILE_LABEL="Classic Linux"
SHM_SIZE="1gb"
BULUTOS_PORT="3001"
AUTH_USER="bulutos"
TZ_VALUE="Europe/Istanbul"
BULUTOS_PASSWORD=""
BROWSER_HOST="localhost"
BIND_ADDRESS="127.0.0.1"
OPEN_FIREWALL="no"
REPLACE_EXISTING="no"
REMOTE_BASE="${BULUTOS_DATA_DIR:-$DEFAULT_BASE}"
PUID="${SUDO_UID:-$(id -u)}"
PGID="${SUDO_GID:-$(id -g)}"

# Green terminal theme for the BULUT OS brand.
if [[ -t 1 && "${TERM:-dumb}" != dumb ]]; then
  C_BLUE=
else
  C_BLUE='' C_SKY='' C_PALE='' C_WHITE='' C_GREEN='' C_YELLOW='' C_RED='' C_DIM='' C_BOLD='' C_RESET=''
fi
MENU_CURSOR_HIDDEN=0

restore_terminal_ui() {
  if [[ "$MENU_CURSOR_HIDDEN" == 1 ]]; then
    printf '\033[?25h%b' "$C_RESET" >/dev/tty 2>/dev/null || true
    MENU_CURSOR_HIDDEN=0
  fi
}

log_info()  { printf '%b[INFO]%b %s\n' "$C_SKY" "$C_RESET" "$*"; }
log_ok()    { printf '%b[ OK ]%b %s\n' "$C_GREEN" "$C_RESET" "$*"; }
log_warn()  { printf '%b[WARN]%b %s\n' "$C_YELLOW" "$C_RESET" "$*"; }
log_error() { printf '%b[FAIL]%b %s\n' "$C_RED" "$C_RESET" "$*" >&2; }
die()       { log_error "$*"; exit 1; }

cleanup() {
  local status=$?
  restore_terminal_ui
  if [[ "$REMOTE_TMP_CREATED" == "1" && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
  fi
  if [[ -n "$LOCAL_TMP_DIR" && -d "$LOCAL_TMP_DIR" ]]; then
    rm -rf -- "$LOCAL_TMP_DIR"
  fi
  unset BULUTOS_PASSWORD 2>/dev/null || true
  return "$status"
}
trap cleanup EXIT

banner() {
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]] && command -v clear >/dev/null 2>&1; then
    clear 2>/dev/null || printf '\033[2J\033[H'
  fi

  # Large 5x7 BULUTOS lettering, inspired by the original reference image.
  # It is rendered internally so no FIGlet/font package is required.
  local -a glyphs=(
    '10001/10001/10101/10101/10101/10101/01010'  # W
    '11111/10000/10000/11110/10000/10000/11111'  # E
    '11110/10001/10001/11110/10001/10001/11110'  # B
    '11111/00100/00100/00100/00100/00100/00100'  # T
    '01110/10001/10001/10001/10001/10001/01110'  # O
    '11110/10001/10001/11110/10000/10000/10000'  # P
  )
  local -a gradient=("$C_GREEN" "$C_GREEN" "$C_GREEN" "$C_GREEN" "$C_GREEN" "$C_GREEN")
  local -a glyph_rows=()
  local term_cols="${COLUMNS:-80}" scale=2 logo_width pad row g col bit

  if [[ -t 1 ]] && command -v tput >/dev/null 2>&1; then
    term_cols="$(tput cols 2>/dev/null || printf '80')"
  fi
  [[ "$term_cols" =~ ^[0-9]+$ ]] || term_cols=80
  # Keep the logo on one line even in narrow terminal windows.
  (( term_cols >= 76 )) || scale=1
  logo_width=$(( (5 * scale + 2) * 6 - 2 ))
  pad=$(( (term_cols - logo_width) / 2 ))
  (( pad >= 0 )) || pad=0

  for ((row=0; row<7; row++)); do
    printf '%*s' "$pad" ''
    for ((g=0; g<${#glyphs[@]}; g++)); do
      IFS='/' read -r -a glyph_rows <<< "${glyphs[$g]}"
      printf '%b' "${gradient[$g]}$C_BOLD"
      for ((col=0; col<5; col++)); do
        bit="${glyph_rows[$row]:$col:1}"
        if [[ "$bit" == 1 ]]; then
          if (( scale == 2 )); then printf '██'; else printf '█'; fi
        elif (( scale == 2 )); then
          printf '  '
        else
          printf ' '
        fi
      done
      printf '%b' "$C_RESET"
      (( g < ${#glyphs[@]} - 1 )) && printf '  '
    done
    printf '\n'
  done

  printf '\n'
  printf '%b%*sREMOTE LINUX DESKTOP DEPLOYMENT%b\n' "$C_WHITE$C_BOLD" "$(( (term_cols - 31) / 2 > 0 ? (term_cols - 31) / 2 : 0 ))" '' "$C_RESET"
  printf '%b%*sLOCAL GUI  •  REMOTE SSH  •  DOCKER / PODMAN%b\n' "$C_SKY" "$(( (term_cols - 42) / 2 > 0 ? (term_cols - 42) / 2 : 0 ))" '' "$C_RESET"
  printf '\n%bBULUTOS %s%b  Stable desktop installer\n' "$C_BOLD" "$VERSION" "$C_RESET"
  printf '%bLocal GUI  |  Remote deployment  |  Backups  |  Diagnostics%b\n\n' "$C_DIM" "$C_RESET"
}

# Arrow-key menu with numeric fallback for pipes/non-interactive terminals.
menu_select() {
  local prompt="$1"; shift
  local -a options=("$@")
  local selected=0 key rest i total=${#options[@]} answer tty_fd
  (( total > 0 )) || return 1

  # Open the controlling terminal first. Testing only -r /dev/tty is not
  # sufficient in containers, IDE terminals, or detached sessions where the
  # device node exists but there is no controlling terminal.
  tty_fd=''
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]]; then
    if ! { exec {tty_fd}<>/dev/tty; } 2>/dev/null; then
      tty_fd=''
    fi
  fi

  # Non-interactive fallback: keep the installer usable from basic terminals,
  # redirected sessions, and automated smoke tests.
  if [[ -z "$tty_fd" ]]; then
    printf '\n%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET"
    for i in "${!options[@]}"; do
      printf '  %b%2d)%b %s\n' "$C_DIM" "$((i+1))" "$C_RESET" "${options[$i]}"
    done
    printf 'Choose an option [1-%d] (or Q to cancel): ' "$total"
    IFS= read -r answer || return 1
    [[ "$answer" =~ ^[0-9]+$ ]] || return 1
    (( answer >= 1 && answer <= total )) || return 1
    MENU_RESULT=$((answer-1))
    return 0
  fi

  # Keep a stable screen anchor rather than moving the cursor up by a guessed
  # number of lines. The old line-count redraw broke when options wrapped in a
  # narrow terminal or when font/terminal dimensions changed.
  MENU_CURSOR_HIDDEN=1
  printf '\033[?25l' >&"$tty_fd"
  while true; do
    printf '\033[s' >&"$tty_fd"
    printf '%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET" >&"$tty_fd"
    for i in "${!options[@]}"; do
      if (( i == selected )); then
        printf '  %b❯ %s%b\n' "$C_GREEN$C_BOLD" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      else
        printf '    %b%s%b\n' "$C_DIM" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      fi
    done
    printf '%b  Use ↑/↓ or W/S, Enter to select, Q to go back%b' "$C_DIM" "$C_RESET" >&"$tty_fd"

    key=''
    if ! IFS= read -r -s -n1 -u "$tty_fd" key; then
      printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
      MENU_CURSOR_HIDDEN=0
      exec {tty_fd}>&-
      return 1
    fi
    case "$key" in
      ''|$'\n'|$'\r')
        MENU_RESULT=$selected
        printf '\033[u\033[J\033[?25h' >&"$tty_fd"
        printf '  %bSelected:%b %s\n\n' "$C_GREEN" "$C_RESET" "${options[$selected]}" >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 0
        ;;
      $'\x1b')
        rest=''
        IFS= read -r -s -n2 -t 0.25 -u "$tty_fd" rest || true
        case "$rest" in
          '[A'|OA) (( selected > 0 )) && ((selected--)) || true ;;
          '[B'|OB) (( selected < total-1 )) && ((selected++)) || true ;;
          '[H'|'[1~') selected=0 ;;
          '[F'|'[4~') selected=$((total-1)) ;;
        esac
        ;;
      w|W|k|K) (( selected > 0 )) && ((selected--)) || true ;;
      s|S|j|J) (( selected < total-1 )) && ((selected++)) || true ;;
      q|Q)
        printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 1
        ;;
    esac
    # Restore the exact anchor and clear everything below it before drawing
    # again. This works even if a long menu row wrapped onto extra lines.
    printf '\033[u\033[J' >&"$tty_fd"
  done
}

ask_default() {
  local prompt="$1" default="$2" value
  printf '%s [%s]: ' "$prompt" "$default" >&2
  read -r value || return 1
  printf '%s' "${value:-$default}"
}

ask_yes_no() {
  local prompt="$1" default_yes="${2:-yes}"
  if [[ "$default_yes" == yes ]]; then
    menu_select "$prompt" 'Yes' 'No' || return 1
    [[ "$MENU_RESULT" -eq 0 ]]
  else
    menu_select "$prompt" 'No' 'Yes' || return 1
    [[ "$MENU_RESULT" -eq 1 ]]
  fi
}

valid_port() {
  [[ "$1" =~ ^[0-9]{1,5}$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

valid_login_user() {
  [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9._-]*\$?$ ]]
}

valid_host() {
  [[ -n "$1" && "$1" =~ ^[A-Za-z0-9.-]+$ && "$1" != .* && "$1" != *..* ]]
}

root_run() {
  if (( EUID == 0 )); then
    "$@"
  else
    sudo "$@"
  fi
}

load_os_info() {
  [[ -r /etc/os-release ]] || die 'Cannot read /etc/os-release; this script requires a supported Linux distribution.'
  # shellcheck disable=SC1091
  . /etc/os-release
  OS_ID="${ID:-unknown}"
  OS_ID_LIKE="${ID_LIKE:-}"
  OS_PRETTY="${PRETTY_NAME:-$OS_ID}"
  case " $OS_ID $OS_ID_LIKE " in
    *' fedora '*) OS_FAMILY='fedora' ;;
    *' arch '*) OS_FAMILY='arch' ;;
    *' debian '*) OS_FAMILY='debian' ;;
    *) OS_FAMILY='' ;;
  esac
}

check_local_platform() {
  load_os_info
  case "$OS_FAMILY" in
    fedora|arch|debian) ;;
    *)
      log_error "Local GUI installation is supported on Fedora, Arch Linux, and Debian (including their close derivatives)."
      log_error "Detected: ${OS_PRETTY} (ID=${OS_ID}, ID_LIKE=${OS_ID_LIKE:-none})"
      return 1
      ;;
  esac
  log_ok "Supported local system detected: $OS_PRETTY"
}

choose_engine() {
  menu_select 'Choose the container engine:' \
    'Docker Engine (recommended)' \
    'Podman' || return 1
  if (( MENU_RESULT == 0 )); then ENGINE='docker'; else ENGINE='podman'; fi
}

choose_bulutos_image() {
  menu_select 'Choose the Linux base distribution for the desktop:' \
    'Debian (stable, recommended)' 'Ubuntu' 'Fedora' 'Arch Linux' 'Alpine (lightweight)' || return 1
  case "$MENU_RESULT" in
    0) DISTRO='debian' ;;
    1) DISTRO='ubuntu' ;;
    2) DISTRO='fedora' ;;
    3) DISTRO='arch' ;;
    4) DISTRO='alpine' ;;
  esac

  menu_select 'Choose a desktop look and workflow:' \
    'Windows-inspired (KDE Plasma, familiar taskbar)' \
    'macOS-inspired (KDE Plasma, light palette)' \
    'Modern Linux (XFCE, recommended)' \
    'Classic Linux (MATE)' \
    'Keyboard-driven (i3)' \
    'Choose desktop environment manually' || return 1
  case "$MENU_RESULT" in
    0) DESKTOP='kde'; DESKTOP_PROFILE='windows'; PROFILE_LABEL='Windows-inspired KDE' ;;
    1) DESKTOP='kde'; DESKTOP_PROFILE='macos'; PROFILE_LABEL='macOS-inspired KDE' ;;
    2) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Modern XFCE' ;;
    3) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Classic MATE' ;;
    4) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='Minimal i3' ;;
    5)
      local -a desktop_options=('KDE Plasma' 'XFCE' 'MATE' 'i3')
      [[ "$DISTRO" == ubuntu ]] && desktop_options+=('LXQt (Ubuntu only)')
      menu_select 'Choose a desktop environment:' "${desktop_options[@]}" || return 1
      case "$MENU_RESULT" in
        0) DESKTOP='kde'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='KDE Plasma' ;;
        1) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='XFCE' ;;
        2) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='MATE' ;;
        3) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='i3' ;;
        4) DESKTOP='lxqt'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='LXQt' ;;
      esac
      ;;
  esac
  IMAGE="___UPSTREAM_bulutos_IMAGE___:${DISTRO}-${DESKTOP}"

  menu_select 'Choose shared memory size (desktop browser stability):' \
    'Balanced - 1 GB (recommended)' 'Performance - 2 GB' 'Low memory - 768 MB' || return 1
  case "$MENU_RESULT" in
    0) SHM_SIZE='1gb' ;;
    1) SHM_SIZE='2gb' ;;
    2) SHM_SIZE='768m' ;;
  esac
  log_ok "Selected image: $IMAGE"
  log_info "Appearance: $PROFILE_LABEL | Shared memory: $SHM_SIZE"
}

collect_bulutos_settings() {
  local confirm_password
  AUTH_USER="$(ask_default 'Bulut OS login username' 'bulutos')" || return 1
  valid_login_user "$AUTH_USER" || { log_error 'Username may contain letters, numbers, dot, underscore, and hyphen.'; return 1; }
  BULUTOS_PORT="$(ask_default 'Bulut OS HTTPS port' '3001')" || return 1
  valid_port "$BULUTOS_PORT" || { log_error 'Invalid TCP port.'; return 1; }
  TZ_VALUE="$(ask_default 'Timezone (e.g. Europe/Istanbul)' 'Europe/Istanbul')" || return 1
  [[ "$TZ_VALUE" =~ ^[A-Za-z0-9_+./-]+$ ]] || { log_error 'Invalid timezone format.'; return 1; }

  while true; do
    printf 'Bulut OS password (minimum 8 characters): '
    IFS= read -rs BULUTOS_PASSWORD || return 1
    printf '\nConfirm Bulut OS password: '
    IFS= read -rs confirm_password || return 1
    printf '\n'
    (( ${#BULUTOS_PASSWORD} >= 8 )) || { log_warn 'Use a password with at least 8 characters.'; continue; }
    [[ "$BULUTOS_PASSWORD" == "$confirm_password" ]] || { log_warn 'Passwords do not match. Try again.'; continue; }
    break
  done
  unset confirm_password
}

write_config_file() {
  local file="$1" base="$2" bind="$3" port="$4" browser_host="$5" puid="$6" pgid="$7"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$port"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$base"
    printf 'BIND_ADDRESS=%q\n' "$bind"
    printf 'BROWSER_HOST=%q\n' "$browser_host"
    printf 'PUID=%q\n' "$puid"
    printf 'PGID=%q\n' "$pgid"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
    printf 'REPLACE_EXISTING=%q\n' "${REPLACE_EXISTING:-no}"
  } > "$file"
  chmod 600 "$file"
}

# ------------------------ Package installation -----------------------------
install_engine_packages() {
  local engine="$1" family="${2:-}" manager=''
  if command -v apt-get >/dev/null 2>&1; then manager='apt'
  elif command -v dnf >/dev/null 2>&1; then manager='dnf'
  elif command -v yum >/dev/null 2>&1; then manager='yum'
  elif command -v pacman >/dev/null 2>&1; then manager='pacman'
  elif command -v zypper >/dev/null 2>&1; then manager='zypper'
  elif command -v apk >/dev/null 2>&1; then manager='apk'
  fi
  [[ -n "$manager" ]] || { log_error 'No supported package manager found (apt, dnf, yum, pacman, zypper, apk).'; return 1; }

  if [[ "$engine" == docker ]] && command -v docker >/dev/null 2>&1; then
    log_ok 'Docker is already installed.'
    return 0
  fi
  if [[ "$engine" == podman ]] && command -v podman >/dev/null 2>&1; then
    log_ok 'Podman is already installed.'
    return 0
  fi

  log_info "Installing $engine using $manager..."
  case "$engine:$manager" in
    docker:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y docker.io
      ;;
    docker:dnf)
      root_run dnf install -y moby-engine docker-cli || {
        log_warn 'Fedora repository package installation failed; trying the official Docker repository.'
        root_run dnf install -y dnf-plugins-core
        root_run dnf config-manager addrepo --from-repofile=https://download.docker.com/linux/fedora/docker-ce.repo
        root_run dnf install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
      }
      ;;
    docker:yum)
      root_run yum install -y docker || return 1
      ;;
    docker:pacman)
      root_run pacman -Sy --needed --noconfirm docker
      ;;
    docker:zypper)
      root_run zypper --non-interactive install docker
      ;;
    docker:apk)
      root_run apk add docker
      ;;
    podman:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y podman
      ;;
    podman:dnf)
      root_run dnf install -y podman
      ;;
    podman:yum)
      root_run yum install -y podman
      ;;
    podman:pacman)
      root_run pacman -Sy --needed --noconfirm podman
      ;;
    podman:zypper)
      root_run zypper --non-interactive install podman
      ;;
    podman:apk)
      root_run apk add podman
      ;;
    *) log_error "Unsupported engine/package manager pair: $engine/$manager"; return 1 ;;
  esac

  command -v "$engine" >/dev/null 2>&1 || { log_error "$engine was not found after package installation."; return 1; }
  log_ok "$engine package installation completed."
}

ensure_docker_running() {
  # Avoid calling systemctl in containers/chroots where the binary exists but
  # systemd is not PID 1. If the daemon is already reachable, use it as-is.
  if root_run docker info >/dev/null 2>&1; then
    if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
      root_run systemctl enable docker >/dev/null 2>&1 || log_warn 'Could not enable docker.service for startup at boot.'
    fi
    return 0
  fi

  if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
    root_run systemctl enable --now docker || root_run systemctl start docker || return 1
  elif command -v service >/dev/null 2>&1; then
    root_run service docker start || return 1
  else
    log_error 'Docker is installed, but no working systemd/service manager is available to start it.'
    return 1
  fi
  root_run docker info >/dev/null 2>&1 || { log_error 'Docker daemon is not responding. Check the docker service and its logs.'; return 1; }
}

start_engine() {
  local engine="$1"
  if [[ "$engine" == docker ]]; then
    ensure_docker_running || return 1
  else
    root_run podman info >/dev/null 2>&1 || { log_error 'Podman is installed but podman info failed.'; return 1; }
  fi
  log_ok "$engine is ready."
}

# -------------------------- Container runtime -------------------------------
container_exists() {
  local engine="$1" name="$2"
  root_run "$engine" container inspect "$name" >/dev/null 2>&1
}

port_is_busy() {
  local bind="$1" port="$2"
  if command -v ss >/dev/null 2>&1; then
    root_run ss -H -ltn 2>/dev/null | awk -v p=":${port}" -v b="$bind" '
      $4 ~ (p "$") { found=1 }
      END { exit !found }
    '
  else
    return 1
  fi
}

remove_podman_service() {
  local service_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  if command -v systemctl >/dev/null 2>&1; then
    root_run systemctl disable --now bulutos-container.service >/dev/null 2>&1 || true
    root_run rm -f "$service_file"
    root_run systemctl daemon-reload >/dev/null 2>&1 || true
  fi
}

create_podman_service() {
  local unit_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  local podman_bin
  root_run install -d -m 755 "$PODMAN_UNIT_DIR"
  podman_bin="$(command -v podman)"
  if command -v systemctl >/dev/null 2>&1; then
    cat <<UNIT | root_run tee "$unit_file" >/dev/null
[Unit]
Description=BULUTOS desktop container (Podman)
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
ExecStart=${podman_bin} start --attach ${CONTAINER_NAME}
ExecStop=${podman_bin} stop --time 10 ${CONTAINER_NAME}
Restart=always
RestartSec=5
TimeoutStopSec=30

[Install]
WantedBy=multi-user.target
UNIT
    root_run chmod 644 "$unit_file"
    root_run systemctl daemon-reload
    root_run systemctl enable --now bulutos-container.service
  else
    root_run podman start "$CONTAINER_NAME"
    log_warn 'systemd is unavailable; Podman container is running, but automatic startup after reboot is not configured.'
  fi
}

check_host_resources() {
  local arch available_kb disk_kb check_path
  arch="$(uname -m)"
  case "$arch" in
    x86_64|aarch64|arm64) ;;
    *) log_error "Unsupported host architecture for official LinuxServer desktop images: $arch"; return 1 ;;
  esac
  if command -v free >/dev/null 2>&1; then
    available_kb="$(free -k | awk '/^Mem:/ {print $7}')"
    if [[ "$available_kb" =~ ^[0-9]+$ ]] && (( available_kb < 1024*1024 )); then
      log_warn 'Less than 1 GiB of currently available RAM detected. The desktop may be slow.'
    fi
  fi
  check_path="${REMOTE_BASE%/*}"
  [[ -d "$check_path" ]] || check_path="/"
  disk_kb="$(df -Pk "$check_path" 2>/dev/null | awk 'END {print $4}')"
  if [[ "$disk_kb" =~ ^[0-9]+$ ]] && (( disk_kb < 5*1024*1024 )); then
    log_error 'At least 5 GiB of free disk space is recommended before pulling a desktop image.'
    return 1
  fi
  log_ok "Host resource preflight passed ($arch)."
}

apply_desktop_profile() {
  local base="$1" profile="$2" puid="$3" pgid="$4"
  local cfg="$base/config/.config/kdeglobals"
  [[ "$profile" == windows || "$profile" == macos ]] || return 0
  root_run install -d -m 755 "$base/config/.config"
  # Seed only new configurations; never overwrite a user's customized KDE settings.
  if root_run test -e "$cfg"; then
    log_info 'Existing KDE appearance settings found; preserving them.'
    return 0
  fi
  if [[ "$profile" == windows ]]; then
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=BreezeDark
Name=Breeze Dark
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=37,41,49
ForegroundNormal=238,240,244
[Colors:View]
BackgroundNormal=28,31,38
ForegroundNormal=238,240,244
[Colors:Button]
BackgroundNormal=48,53,63
ForegroundNormal=238,240,244
[Colors:Selection]
BackgroundNormal=54,116,210
ForegroundNormal=255,255,255
KDECFG
  else
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=Breeze
Name=Breeze
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=246,247,250
ForegroundNormal=34,37,43
[Colors:View]
BackgroundNormal=255,255,255
ForegroundNormal=34,37,43
[Colors:Button]
BackgroundNormal=239,241,245
ForegroundNormal=34,37,43
[Colors:Selection]
BackgroundNormal=0,122,255
ForegroundNormal=255,255,255
KDECFG
  fi
  root_run chown "${puid}:${pgid}" "$base/config/.config" "$cfg"
  root_run chmod 644 "$cfg"
  log_ok "Applied the $PROFILE_LABEL starting appearance preset."
}

create_bulutos_container() {
  local engine="$1" image="$2" port="$3" bind="$4" auth_user="$5" tz="$6" base="$7" puid="$8" pgid="$9"
  local secret_file="$base/secrets/bulutos-password" selinux_suffix='' config_mount secret_mount
  if command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled; then
    selinux_suffix='Z'
  elif command -v getenforce >/dev/null 2>&1 && [[ "$(getenforce 2>/dev/null || true)" == Enforcing ]]; then
    selinux_suffix='Z'
  fi
  config_mount="$base/config:/config${selinux_suffix:+:$selinux_suffix}"
  secret_mount="$secret_file:/run/secrets/bulutos_password:ro${selinux_suffix:+,$selinux_suffix}"

  root_run install -d -m 755 "$base" "$base/config"
  root_run install -d -m 700 "$base/secrets"
  apply_desktop_profile "$base" "$DESKTOP_PROFILE" "$puid" "$pgid"
  # The secret directory is deliberately root-only (0700), and the secret is
  # root-readable only (0600). When this script is launched by a normal user,
  # a plain `[[ -s ... ]]` check runs without sudo and incorrectly reports the
  # valid secret as missing. Perform the existence/size check with root_run.
  if ! root_run test -s "$secret_file"; then
    log_error "Bulut OS password secret is missing or empty: $secret_file"
    return 1
  fi
  root_run chown -R "${puid}:${pgid}" "$base/config"
  root_run chmod 600 "$secret_file"

  if [[ "$engine" == docker ]]; then
    root_run docker run -d \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      --restart unless-stopped \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
  else
    remove_podman_service
    root_run podman create \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
    create_podman_service
  fi
}

wait_for_bulutos() {
  local engine="$1" port="$2" attempt
  log_info 'Waiting for the Bulut OS desktop service to become available...'
  for attempt in $(seq 1 45); do
    if root_run "$engine" container inspect "$CONTAINER_NAME" >/dev/null 2>&1; then
      local state
      state="$(root_run "$engine" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || true)"
      if [[ "$state" == running ]] && (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then
        log_ok 'Bulut OS desktop is running and accepting HTTPS connections.'
        return 0
      fi
    fi
    sleep 2
  done
  log_warn 'The container exists, but its HTTPS port did not respond within 90 seconds.'
  log_warn "Check logs with: sudo $engine logs --tail 100 $CONTAINER_NAME"
  return 1
}

write_installed_config() {
  local config_path="$1"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$BULUTOS_PORT"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$REMOTE_BASE"
    printf 'BIND_ADDRESS=%q\n' "$BIND_ADDRESS"
    printf 'BROWSER_HOST=%q\n' "$BROWSER_HOST"
    printf 'PUID=%q\n' "$PUID"
    printf 'PGID=%q\n' "$PGID"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
  } | root_run tee "$config_path" >/dev/null
  root_run chmod 600 "$config_path"
}

install_firewall_rule() {
  local port="$1"
  if command -v ufw >/dev/null 2>&1 && root_run ufw status 2>/dev/null | grep -qi active; then
    root_run ufw allow "${port}/tcp" || log_warn 'Could not add the UFW rule automatically.'
  elif command -v firewall-cmd >/dev/null 2>&1 && root_run firewall-cmd --state >/dev/null 2>&1; then
    root_run firewall-cmd --permanent --add-port="${port}/tcp" || log_warn 'Could not add the firewalld rule automatically.'
    root_run firewall-cmd --reload || true
  else
    log_info 'No active UFW/firewalld service detected. Check your provider firewall/security group manually.'
  fi
}

open_browser() {
  local url="$1"
  printf '\n%bOpen BULUTOS in your browser:%b\n  %s\n' "$C_WHITE" "$C_RESET" "$url"
  if command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$url" >/dev/null 2>&1 & disown || true
  elif command -v gio >/dev/null 2>&1; then
    gio open "$url" >/dev/null 2>&1 & disown || true
  else
    log_warn 'No desktop browser launcher (xdg-open/gio) was found. Open the URL manually.'
  fi
}

# --------------------------- Local installation ----------------------------
install_local_flow() {
  local config_path="$REMOTE_BASE/bulutos.conf" secret_path="$REMOTE_BASE/secrets/bulutos-password"
  check_local_platform || return 1
  command -v systemctl >/dev/null 2>&1 || log_warn 'systemd not detected. Docker may still work, but automatic startup may be limited.'
  if (( EUID != 0 )); then
    command -v sudo >/dev/null 2>&1 || { log_error 'sudo is required for local installation. Run as a normal user with sudo privileges.'; return 1; }
    log_info 'Checking sudo permission. Enter your computer password if requested.'
    sudo -v || return 1
  fi

  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  BIND_ADDRESS='127.0.0.1'
  BROWSER_HOST='localhost'
  PUID="${SUDO_UID:-$(id -u)}"
  PGID="${SUDO_GID:-$(id -g)}"
  if [[ "$PUID" == 0 ]]; then PUID=1000; fi
  if [[ "$PGID" == 0 ]]; then PGID=1000; fi
  OPEN_FIREWALL='no'
  REMOTE_BASE="${BULUTOS_DATA_DIR:-$DEFAULT_BASE}"

  printf '\n%bLOCAL INSTALLATION SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Computer:       %s\n  Container:      %s\n  Image:          %s\n  Appearance:     %s\n  Shared memory:  %s\n  Engine:         %s\n  HTTPS URL:      https://localhost:%s\n  Data directory: %s\n  Bind address:   127.0.0.1 (local computer only)\n' \
    "$OS_PRETTY" "$CONTAINER_NAME" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$ENGINE" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The Bulut OS desktop includes a terminal with elevated privileges inside its container. The local install binds only to 127.0.0.1.'
  ask_yes_no 'Install Bulut OS on this computer now?' 'yes' || { log_info 'Installation cancelled.'; return 0; }

  check_host_resources || return 1
  install_engine_packages "$ENGINE" "$OS_FAMILY" || return 1
  start_engine "$ENGINE" || return 1

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    ask_yes_no 'A Bulut OS container already exists. Replace it and keep the existing config directory?' 'no' || return 0
    REPLACE_EXISTING='yes'
    if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
    root_run "$ENGINE" rm -f "$CONTAINER_NAME"
  fi
  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    log_error "Local port $BULUTOS_PORT is already in use. Choose another HTTPS port."
    return 1
  fi

  root_run install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  root_run install -d -m 700 "$REMOTE_BASE/secrets"
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  root_run install -m 600 "$LOCAL_TMP_DIR/bulutos-password" "$secret_path"
  if ! root_run test -s "$secret_path"; then
    log_error "Could not securely create the Bulut OS password secret at $secret_path"
    return 1
  fi
  unset BULUTOS_PASSWORD
  write_installed_config "$config_path"

  log_info "Pulling $IMAGE..."
  root_run "$ENGINE" pull "$IMAGE" || return 1
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" || return 1
  if ! wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    log_warn "The container may still be starting. Inspect: sudo $ENGINE logs --tail 100 $CONTAINER_NAME"
  fi
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD

  log_ok 'Local Bulut OS deployment completed.'
  open_browser "https://localhost:${BULUTOS_PORT}/"
  printf 'Bulut OS username: %s\n' "$AUTH_USER"
  printf 'Bulut OS password: the one you entered during setup.\n'
  log_warn 'The first browser visit may show a self-signed certificate warning. Accept it for localhost.'
}

# ----------------------------- SSH functions -------------------------------
ssh_remote() {
  ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

ssh_remote_tty() {
  ssh -tt "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

collect_ssh_connection() {
  local privilege
  command -v ssh >/dev/null 2>&1 || { log_error 'OpenSSH client is required locally.'; return 1; }
  command -v scp >/dev/null 2>&1 || { log_error 'OpenSSH scp is required locally.'; return 1; }
  printf '\n%b[REMOTE SERVER CONNECTION]%b\n' "$C_BOLD" "$C_RESET"
  read -r -p 'Server IP address or DNS name: ' SSH_HOST || return 1
  valid_host "$SSH_HOST" || { log_error 'Enter a valid IPv4 address or DNS hostname (no URL/path).'; return 1; }
  SSH_PORT="$(ask_default 'SSH port' '22')" || return 1
  valid_port "$SSH_PORT" || { log_error 'Invalid SSH port.'; return 1; }
  read -r -p 'SSH username: ' SSH_USER || return 1
  valid_login_user "$SSH_USER" || { log_error 'Invalid SSH username.'; return 1; }
  SSH_TARGET="${SSH_USER}@${SSH_HOST}"
  SSH_OPTIONS=(
    -p "$SSH_PORT"
    -o ConnectTimeout=15
    -o ServerAliveInterval=15
    -o ServerAliveCountMax=3
    -o StrictHostKeyChecking=accept-new
    -o PreferredAuthentications=publickey,keyboard-interactive,password
    -o BatchMode=no
  )

  log_info 'Testing SSH connection. OpenSSH will prompt for the SSH password/key if needed.'
  ssh_remote 'printf "SSH connection successful.\n"' </dev/null || { log_error 'SSH connection failed.'; return 1; }
  privilege="$(ssh_remote 'if [ "$(id -u)" -eq 0 ]; then echo root; elif command -v sudo >/dev/null 2>&1; then echo sudo; else echo no-sudo; fi' </dev/null)" || return 1
  case "$privilege" in
    root) REMOTE_PRIVILEGE='root'; log_ok 'Remote account is root.' ;;
    sudo) REMOTE_PRIVILEGE='sudo'; log_info 'Remote sudo is available; sudo may prompt during installation.' ;;
    *) log_error 'Remote account must be root or have sudo installed.'; return 1 ;;
  esac
}

upload_remote_payloads() {
  local scp_options=(-P "$SSH_PORT" -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new)
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"; chmod 700 \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp "${scp_options[@]}" "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/install.conf" "$SSH_TARGET:${REMOTE_REL}/install.conf" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/bulutos-password" "$SSH_TARGET:${REMOTE_REL}/bulutos-password" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"; chmod 600 \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\"" </dev/null
}

run_remote_root_command() {
  local remote_command="$1"
  if [[ "$REMOTE_PRIVILEGE" == root ]]; then
    ssh_remote "$remote_command"
  else
    ssh_remote_tty "sudo $remote_command"
  fi
}

remove_remote_temp() {
  if [[ "$REMOTE_TMP_CREATED" == 1 && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
    REMOTE_TMP_CREATED=0
  fi
}

# ------------------------ Remote server deployment -------------------------
install_remote_flow() {
  local public_host config_file password_file remote_command
  collect_ssh_connection || return 1
  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  public_host="$(ask_default 'Public server IP/DNS for the browser URL' "$SSH_HOST")" || return 1
  valid_host "$public_host" || { log_error 'Enter a valid public IP address or DNS hostname.'; return 1; }
  BROWSER_HOST="$public_host"
  BIND_ADDRESS='0.0.0.0'
  PUID='1000'
  PGID='1000'
  REMOTE_BASE="${BULUTOS_REMOTE_BASE:-/opt/bulutos}"
  OPEN_FIREWALL='no'
  REPLACE_EXISTING='no'
  if ask_yes_no 'Replace an existing Bulut OS container named bulutos if present? Persistent /config data will be kept.' 'no'; then REPLACE_EXISTING='yes'; fi
  if ask_yes_no 'Add an allow rule to UFW/firewalld on the remote server?' 'no'; then OPEN_FIREWALL='yes'; fi

  printf '\n%bREMOTE DEPLOYMENT SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Server:       %s\n  SSH user:     %s\n  Engine:       %s\n  Container image: %s\n  Appearance:   %s\n  Shared memory: %s\n  HTTPS URL:    https://%s:%s\n  Data:         %s/config\n' \
    "$SSH_HOST" "$SSH_USER" "$ENGINE" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$BROWSER_HOST" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The desktop environment includes a terminal with passwordless sudo inside the container. Do not expose it publicly without stronger protection such as a VPN or authenticated reverse proxy.'
  ask_yes_no 'Deploy Bulut OS to the remote server now?' 'no' || { log_info 'Deployment cancelled.'; return 0; }

  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  write_config_file "$LOCAL_TMP_DIR/install.conf" "$REMOTE_BASE" "$BIND_ADDRESS" "$BULUTOS_PORT" "$BROWSER_HOST" "$PUID" "$PGID"
  upload_remote_payloads || { remove_remote_temp; log_error 'Could not upload installer files to the server.'; return 1; }

  config_file="\$HOME/${REMOTE_REL}/install.conf"
  password_file="\$HOME/${REMOTE_REL}/bulutos-password"
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --remote-install \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\""
  log_info 'Running package installation and Bulut OS deployment on the remote server...'
  if ! run_remote_root_command "$remote_command"; then
    remove_remote_temp
    rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
    unset BULUTOS_PASSWORD
    log_error 'Remote deployment failed. Check the server output above; existing data was not intentionally removed.'
    return 1
  fi
  remove_remote_temp
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD
  log_ok 'Remote Bulut OS deployment completed.'
  printf '\n%bOpen this address in your browser:%b\n  https://%s:%s/\n' "$C_WHITE" "$C_RESET" "$BROWSER_HOST" "$BULUTOS_PORT"
  printf 'Bulut OS username: %s\nBulut OS password: the one you entered during setup.\n' "$AUTH_USER"
  log_warn 'Allow TCP port 3001 (or your selected port) in the provider firewall/security group. The container uses its own self-signed HTTPS certificate.'
}

# ----------------------------- Root operations -----------------------------
root_log() { printf '[%s] %s\n' "$1" "$2"; }
root_fail() { root_log FAIL "$*" >&2; exit 1; }

root_load_config() {
  local config_path="$1"
  [[ "$(id -u)" -eq 0 ]] || root_fail 'Internal root mode must run as root.'
  [[ -r "$config_path" ]] || root_fail "Configuration file not found: $config_path"
  # shellcheck disable=SC1090
  . "$config_path"
  : "${ENGINE:?Missing ENGINE}" "${IMAGE:?Missing IMAGE}" "${BULUTOS_PORT:?Missing BULUTOS_PORT}" \
    "${AUTH_USER:?Missing AUTH_USER}" "${TZ_VALUE:?Missing TZ_VALUE}" "${REMOTE_BASE:?Missing REMOTE_BASE}"
  CONTAINER_NAME="${CONTAINER_NAME:-bulutos}"
  BIND_ADDRESS="${BIND_ADDRESS:-0.0.0.0}"
  PUID="${PUID:-1000}"
  PGID="${PGID:-1000}"
  DESKTOP_PROFILE="${DESKTOP_PROFILE:-classic}"
  SHM_SIZE="${SHM_SIZE:-1gb}"
  [[ "$SHM_SIZE" =~ ^[0-9]+(m|g)b?$ ]] || root_fail 'Invalid shared memory size.'
  [[ "$DESKTOP_PROFILE" =~ ^(windows|macos|classic|minimal)$ ]] || root_fail 'Invalid desktop profile.'
  case "$DESKTOP_PROFILE" in
    windows) PROFILE_LABEL='Windows-inspired KDE' ;;
    macos) PROFILE_LABEL='macOS-inspired KDE' ;;
    minimal) PROFILE_LABEL='Minimal desktop' ;;
    *) PROFILE_LABEL='Classic Linux desktop' ;;
  esac
  [[ "$ENGINE" == docker || "$ENGINE" == podman ]] || root_fail 'Invalid engine in configuration.'
  [[ "$IMAGE" =~ ^lscr\.io/linuxserver/bulutos:[a-z0-9-]+$ ]] || root_fail 'Invalid official LinuxServer desktop image tag.'
  valid_port "$BULUTOS_PORT" || root_fail 'Invalid Bulut OS port.'
  [[ "$BIND_ADDRESS" == 127.0.0.1 || "$BIND_ADDRESS" == 0.0.0.0 ]] || root_fail 'Invalid bind address.'
}

root_install_firewall() {
  [[ "${OPEN_FIREWALL:-no}" == yes ]] || return 0
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi active; then
    ufw allow "${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add UFW allow rule.'
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port="${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add firewalld allow rule.'
    firewall-cmd --reload || true
  else
    root_log INFO 'No active UFW/firewalld detected; configure the network firewall manually.'
  fi
}

root_deploy_from_config() {
  local config_path="$1" password_path="$2" config_owner
  root_load_config "$config_path"
  [[ -s "$password_path" ]] || root_fail 'Bulut OS password file is empty or missing.'
  check_host_resources || root_fail 'Host resource preflight failed.'
  command -v "$ENGINE" >/dev/null 2>&1 || install_engine_packages "$ENGINE" "${OS_FAMILY:-}"
  if [[ "$ENGINE" == docker ]]; then
    ensure_docker_running || root_fail 'Docker daemon is not responding or could not be started.'
  else
    podman info >/dev/null 2>&1 || root_fail 'Podman is not responding.'
  fi

  install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  install -d -m 700 "$REMOTE_BASE/secrets"
  install -m 600 "$password_path" "$REMOTE_BASE/secrets/bulutos-password"
  chown -R "${PUID}:${PGID}" "$REMOTE_BASE/config"

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    if [[ "${REPLACE_EXISTING:-no}" == yes ]]; then
      root_log INFO 'Replacing existing container while preserving /config...'
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
    else
      root_fail "Container $CONTAINER_NAME already exists. Stop it or choose a different name before installing."
    fi
  fi

  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    root_fail "TCP port $BULUTOS_PORT on $BIND_ADDRESS is already in use."
  fi
  root_log INFO "Pulling $IMAGE..."
  "$ENGINE" pull "$IMAGE"
  root_log INFO 'Creating Bulut OS container...'
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID"
  install -m 600 "$config_path" "$REMOTE_BASE/bulutos.conf"
  root_install_firewall
  wait_for_bulutos "$ENGINE" "$BULUTOS_PORT" || root_fail 'Bulut OS was created but its HTTPS port did not become ready. Inspect container logs.'
  root_log OK 'Bulut OS container has been created and is responding.'
  printf 'BULUTOS_URL=https://%s:%s/\n' "${BROWSER_HOST:-localhost}" "$BULUTOS_PORT"
}

create_config_backup() {
  local backup_dir="$REMOTE_BASE/backups" archive
  [[ -d "$REMOTE_BASE/config" ]] || { log_error "Config directory not found: $REMOTE_BASE/config"; return 1; }
  root_run install -d -m 700 "$backup_dir"
  archive="$backup_dir/bulutos-config-$(date +%Y%m%d-%H%M%S)-$$-${RANDOM:-0}.tar.gz"
  log_info 'Creating a backup of persistent Bulutos configuration...'
  if ! root_run tar --numeric-owner -czf "$archive" -C "$REMOTE_BASE" config; then
    root_run rm -f "$archive"
    log_error 'Backup failed; the original configuration was not changed.'
    return 1
  fi
  root_run chmod 600 "$archive"
  log_ok "Backup created: $archive"
  log_warn 'The backup contains desktop files and personal data. Keep it private.'
}

run_bulutos_diagnostics() {
  local state='missing' secret_path="$REMOTE_BASE/secrets/bulutos-password" config_path="$REMOTE_BASE/bulutos.conf"
  printf '\n%bBULUTOS DIAGNOSTICS%b\n' "$C_BOLD" "$C_RESET"
  printf 'Host: %s | Architecture: %s\n' "$(hostname)" "$(uname -m)"
  printf 'Data path: %s\n' "$REMOTE_BASE"
  df -h "$REMOTE_BASE" 2>/dev/null || true
  if command -v "$ENGINE" >/dev/null 2>&1; then
    log_ok "$ENGINE command is installed."
    if root_run "$ENGINE" info >/dev/null 2>&1; then log_ok "$ENGINE daemon responds."; else log_error "$ENGINE daemon is not responding."; fi
    if container_exists "$ENGINE" "$CONTAINER_NAME"; then
      state="$(root_run "$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
      printf 'Container state: %s\n' "$state"
      root_run "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$" || true
      if [[ "$state" == running ]]; then
        if (exec 3<>"/dev/tcp/127.0.0.1/$BULUTOS_PORT") 2>/dev/null; then log_ok "Local TCP port $BULUTOS_PORT accepts connections."; else log_warn "Port $BULUTOS_PORT did not respond locally."; fi
      fi
    else
      log_warn 'Bulut OS container was not found.'
    fi
  else
    log_error "$ENGINE is not installed."
  fi
  root_run test -s "$secret_path" && log_ok 'Password secret exists.' || log_error 'Password secret is missing or empty.'
  root_run test -s "$config_path" && log_ok 'Installer configuration exists.' || log_warn 'Installer configuration is missing.'
  printf '\nRecent container logs:\n'
  if command -v "$ENGINE" >/dev/null 2>&1; then root_run "$ENGINE" logs --tail 60 "$CONTAINER_NAME" 2>&1 || true; fi
}

safe_update_container() {
  local rollback_name="${CONTAINER_NAME}.rollback.$(date +%s).$$" old_exists=0 old_state
  "$ENGINE" pull "$IMAGE" || root_fail 'Could not download the new desktop image; the current container was left unchanged.'
  create_config_backup || root_fail 'Automatic config backup failed; update was cancelled.'

  if [[ "$ENGINE" == podman ]]; then
    remove_podman_service
  fi
  old_state="$("$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
  if [[ "$old_state" == running ]]; then
    "$ENGINE" stop "$CONTAINER_NAME" >/dev/null || root_fail 'Could not stop the current desktop; update cancelled.'
  fi
  if ! "$ENGINE" rename "$CONTAINER_NAME" "$rollback_name"; then
    [[ "$old_state" != running ]] || "$ENGINE" start "$CONTAINER_NAME" >/dev/null 2>&1 || true
    root_fail 'Could not stage the current container for rollback; the current desktop was restarted if it had been running.'
  fi
  old_exists=1

  if create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" \
      && wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    "$ENGINE" rm -f "$rollback_name" || log_warn "Old rollback container remains as $rollback_name."
    log_ok 'Bulut OS update completed successfully.'
    return 0
  fi

  log_error 'The updated container did not start correctly. Restoring the previous container...'
  if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
  "$ENGINE" rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
  if (( old_exists )); then
    if ! "$ENGINE" rename "$rollback_name" "$CONTAINER_NAME"; then
      "$ENGINE" start "$rollback_name" >/dev/null 2>&1 || true
      root_fail "Automatic rename rollback failed. Previous container remains named $rollback_name; it was started when possible."
    fi
    if [[ "$ENGINE" == podman ]]; then
      create_podman_service || root_fail 'Previous container was restored but its Podman service could not be enabled.'
    else
      "$ENGINE" start "$CONTAINER_NAME" || root_fail 'Previous container was restored but could not be started.'
    fi
  fi
  root_fail 'Update failed. Previous container restored; config backup retained.'
}

root_manage() {
  local action="$1" config_path="$2"
  root_load_config "$config_path"
  if ! container_exists "$ENGINE" "$CONTAINER_NAME"; then
    case "$action" in
      diagnose|backup) ;;
      *) root_fail "Container $CONTAINER_NAME does not exist on this system." ;;
    esac
  fi
  case "$action" in
    status)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl --no-pager --full status bulutos-container.service || true; fi
      "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$"
      ;;
    logs)
      "$ENGINE" logs --tail 120 "$CONTAINER_NAME"
      ;;
    restart)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl restart bulutos-container.service
      else "$ENGINE" restart "$CONTAINER_NAME"; fi
      ;;
    stop)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl stop bulutos-container.service
      else "$ENGINE" stop "$CONTAINER_NAME"; fi
      ;;
    start)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl start bulutos-container.service
      else "$ENGINE" start "$CONTAINER_NAME"; fi
      ;;
    backup)
      create_config_backup
      ;;
    diagnose)
      run_bulutos_diagnostics
      ;;
    update)
      safe_update_container
      ;;
    remove)
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
      root_log OK 'Container removed. Persistent configuration and password files were kept.'
      ;;
    *) root_fail "Unknown management action: $action" ;;
  esac
}

# ----------------------------- Management UI -------------------------------
MANAGE_ACTION=''
choose_manage_action() {
  menu_select 'BULUTOS CONTROL CENTER - choose an action:' \
    'Overview / status' \
    'View recent logs' \
    'Restart desktop' \
    'Stop desktop' \
    'Start desktop' \
    'Create a config backup' \
    'Run diagnostics and view logs' \
    'Update image (automatic backup first)' \
    'Remove container (keep personal data)' \
    'Return to main menu' || return 1
  case "$MENU_RESULT" in
    0) MANAGE_ACTION='status' ;;
    1) MANAGE_ACTION='logs' ;;
    2) MANAGE_ACTION='restart' ;;
    3) MANAGE_ACTION='stop' ;;
    4) MANAGE_ACTION='start' ;;
    5) MANAGE_ACTION='backup' ;;
    6) MANAGE_ACTION='diagnose' ;;
    7) MANAGE_ACTION='update' ;;
    8) MANAGE_ACTION='remove' ;;
    *) MANAGE_ACTION='back' ;;
  esac
}

local_manage_flow() {
  local action
  [[ -f "$REMOTE_BASE/bulutos.conf" ]] || { log_error "Local BULUTOS config was not found at $REMOTE_BASE/bulutos.conf"; return 1; }
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  root_run bash "$SCRIPT_PATH" --root-manage "$action" "$REMOTE_BASE/bulutos.conf"
}

remote_manage_flow() {
  local action remote_command remote_config
  collect_ssh_connection || return 1
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the remote Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  remote_config="$(ask_default 'Remote Bulut OS config file' '/opt/bulutos/bulutos.conf')" || return 1
  [[ "$remote_config" =~ ^/[A-Za-z0-9._/-]+$ && ! "$remote_config" =~ (^|/)\.\.(/|$) ]] || { log_error 'Use an absolute remote config path with only letters, numbers, dots, underscores, slashes, and hyphens; .. components are not allowed.'; return 1; }
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp -P "$SSH_PORT" -o StrictHostKeyChecking=accept-new "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"" </dev/null || return 1
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --root-manage $action \"$remote_config\""
  run_remote_root_command "$remote_command"
  remove_remote_temp
}

# ------------------------------ Entry point ---------------------------------
show_help() {
  cat <<HELP
BULUTOS ${VERSION}

Usage:
  ./bulutos.sh                 Open the interactive installer
  ./bulutos.sh --help          Show this help
  ./bulutos.sh --version       Show version

Main features:
  - Install Bulut OS locally on Debian, Fedora, Arch Linux, and close derivatives.
  - Open the Bulut OS desktop GUI automatically in the local browser.
  - Deploy Bulut OS to another Linux server over SSH.
  - Official Alpine, Ubuntu, Debian, Fedora, and Arch Linux desktop images.
  - KDE, XFCE, MATE, i3, and Ubuntu LXQt desktop choices.
  - Windows-inspired and macOS-inspired KDE appearance presets.
  - Config backups, host resource preflight, and diagnostics.
  - Local installation binds to 127.0.0.1 only.

Note:
  Windows/macOS presets are Linux desktop appearance profiles, not Windows/macOS OS installs.
  Actual Windows/macOS machines must be provided separately and accessed with a remote desktop client.
HELP
}

main() {
  case "${1:-}" in
    --remote-install)
      [[ $# -eq 3 ]] || die 'Usage: --remote-install CONFIG_FILE PASSWORD_FILE'
      root_deploy_from_config "$2" "$3"
      return
      ;;
    --root-manage)
      [[ $# -eq 3 ]] || die 'Usage: --root-manage ACTION CONFIG_FILE'
      root_manage "$2" "$3"
      return
      ;;
    --help|-h) show_help; return ;;
    --version) printf '%s\n' "$VERSION"; return ;;
    --) shift ;;
    '') ;;
    *) die "Unknown argument: $1 (try --help)" ;;
  esac

  banner
  printf 'Choose local installation to open the desktop GUI on this computer,\n'
  printf 'or SSH deployment to install Bulut OS on a different Linux server.\n'
  printf 'The installer is one Bash file; Python and separate remote scripts are not required.\n\n'
  command -v bash >/dev/null 2>&1 || die 'Bash is required.'
  [[ -r "$SCRIPT_PATH" ]] || die 'Could not locate the running bulutos.sh file.'

  while true; do
    menu_select 'BULUTOS - DEPLOYMENT CENTER' \
      'Install on this computer  |  Open a local desktop GUI' \
      'Deploy to another server  |  SSH connection' \
      'Manage local desktop  |  Backups and diagnostics' \
      'Manage remote desktop  |  SSH connection' \
      'Exit BULUTOS' || return 1
    case "$MENU_RESULT" in
      0) install_local_flow || log_error 'Local installation did not complete.' ;;
      1) install_remote_flow || log_error 'Remote installation did not complete.' ;;
      2) local_manage_flow || log_error 'Local management action did not complete.' ;;
      3) remote_manage_flow || log_error 'Remote management action did not complete.' ;;
      4) printf 'Goodbye.\n'; return 0 ;;
    esac
    printf '\nPress Enter to return to the main menu... '
    read -r _ || true
    banner
  done
}

SCRIPT_PATH="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/$(basename -- "${BASH_SOURCE[0]}")"
main "$@"\\033[38;5;82m'
  C_SKY=
else
  C_BLUE='' C_SKY='' C_PALE='' C_WHITE='' C_GREEN='' C_YELLOW='' C_RED='' C_DIM='' C_BOLD='' C_RESET=''
fi
MENU_CURSOR_HIDDEN=0

restore_terminal_ui() {
  if [[ "$MENU_CURSOR_HIDDEN" == 1 ]]; then
    printf '\033[?25h%b' "$C_RESET" >/dev/tty 2>/dev/null || true
    MENU_CURSOR_HIDDEN=0
  fi
}

log_info()  { printf '%b[INFO]%b %s\n' "$C_SKY" "$C_RESET" "$*"; }
log_ok()    { printf '%b[ OK ]%b %s\n' "$C_GREEN" "$C_RESET" "$*"; }
log_warn()  { printf '%b[WARN]%b %s\n' "$C_YELLOW" "$C_RESET" "$*"; }
log_error() { printf '%b[FAIL]%b %s\n' "$C_RED" "$C_RESET" "$*" >&2; }
die()       { log_error "$*"; exit 1; }

cleanup() {
  local status=$?
  restore_terminal_ui
  if [[ "$REMOTE_TMP_CREATED" == "1" && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
  fi
  if [[ -n "$LOCAL_TMP_DIR" && -d "$LOCAL_TMP_DIR" ]]; then
    rm -rf -- "$LOCAL_TMP_DIR"
  fi
  unset BULUTOS_PASSWORD 2>/dev/null || true
  return "$status"
}
trap cleanup EXIT

banner() {
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]] && command -v clear >/dev/null 2>&1; then
    clear 2>/dev/null || printf '\033[2J\033[H'
  fi

  # Large 5x7 BULUTOS lettering, inspired by the original reference image.
  # It is rendered internally so no FIGlet/font package is required.
  local -a glyphs=(
    '10001/10001/10101/10101/10101/10101/01010'  # W
    '11111/10000/10000/11110/10000/10000/11111'  # E
    '11110/10001/10001/11110/10001/10001/11110'  # B
    '11111/00100/00100/00100/00100/00100/00100'  # T
    '01110/10001/10001/10001/10001/10001/01110'  # O
    '11110/10001/10001/11110/10000/10000/10000'  # P
  )
  local -a gradient=("$C_BLUE" "$C_BLUE" "$C_SKY" "$C_PALE" "$C_WHITE" "$C_WHITE")
  local -a glyph_rows=()
  local term_cols="${COLUMNS:-80}" scale=2 logo_width pad row g col bit

  if [[ -t 1 ]] && command -v tput >/dev/null 2>&1; then
    term_cols="$(tput cols 2>/dev/null || printf '80')"
  fi
  [[ "$term_cols" =~ ^[0-9]+$ ]] || term_cols=80
  # Keep the logo on one line even in narrow terminal windows.
  (( term_cols >= 76 )) || scale=1
  logo_width=$(( (5 * scale + 2) * 6 - 2 ))
  pad=$(( (term_cols - logo_width) / 2 ))
  (( pad >= 0 )) || pad=0

  for ((row=0; row<7; row++)); do
    printf '%*s' "$pad" ''
    for ((g=0; g<${#glyphs[@]}; g++)); do
      IFS='/' read -r -a glyph_rows <<< "${glyphs[$g]}"
      printf '%b' "${gradient[$g]}$C_BOLD"
      for ((col=0; col<5; col++)); do
        bit="${glyph_rows[$row]:$col:1}"
        if [[ "$bit" == 1 ]]; then
          if (( scale == 2 )); then printf '██'; else printf '█'; fi
        elif (( scale == 2 )); then
          printf '  '
        else
          printf ' '
        fi
      done
      printf '%b' "$C_RESET"
      (( g < ${#glyphs[@]} - 1 )) && printf '  '
    done
    printf '\n'
  done

  printf '\n'
  printf '%b%*sREMOTE LINUX DESKTOP DEPLOYMENT%b\n' "$C_WHITE$C_BOLD" "$(( (term_cols - 31) / 2 > 0 ? (term_cols - 31) / 2 : 0 ))" '' "$C_RESET"
  printf '%b%*sLOCAL GUI  •  REMOTE SSH  •  DOCKER / PODMAN%b\n' "$C_SKY" "$(( (term_cols - 42) / 2 > 0 ? (term_cols - 42) / 2 : 0 ))" '' "$C_RESET"
  printf '\n%bBULUTOS %s%b  Stable desktop installer\n' "$C_BOLD" "$VERSION" "$C_RESET"
  printf '%bLocal GUI  |  Remote deployment  |  Backups  |  Diagnostics%b\n\n' "$C_DIM" "$C_RESET"
}

# Arrow-key menu with numeric fallback for pipes/non-interactive terminals.
menu_select() {
  local prompt="$1"; shift
  local -a options=("$@")
  local selected=0 key rest i total=${#options[@]} answer tty_fd
  (( total > 0 )) || return 1

  # Open the controlling terminal first. Testing only -r /dev/tty is not
  # sufficient in containers, IDE terminals, or detached sessions where the
  # device node exists but there is no controlling terminal.
  tty_fd=''
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]]; then
    if ! { exec {tty_fd}<>/dev/tty; } 2>/dev/null; then
      tty_fd=''
    fi
  fi

  # Non-interactive fallback: keep the installer usable from basic terminals,
  # redirected sessions, and automated smoke tests.
  if [[ -z "$tty_fd" ]]; then
    printf '\n%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET"
    for i in "${!options[@]}"; do
      printf '  %b%2d)%b %s\n' "$C_DIM" "$((i+1))" "$C_RESET" "${options[$i]}"
    done
    printf 'Choose an option [1-%d] (or Q to cancel): ' "$total"
    IFS= read -r answer || return 1
    [[ "$answer" =~ ^[0-9]+$ ]] || return 1
    (( answer >= 1 && answer <= total )) || return 1
    MENU_RESULT=$((answer-1))
    return 0
  fi

  # Keep a stable screen anchor rather than moving the cursor up by a guessed
  # number of lines. The old line-count redraw broke when options wrapped in a
  # narrow terminal or when font/terminal dimensions changed.
  MENU_CURSOR_HIDDEN=1
  printf '\033[?25l' >&"$tty_fd"
  while true; do
    printf '\033[s' >&"$tty_fd"
    printf '%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET" >&"$tty_fd"
    for i in "${!options[@]}"; do
      if (( i == selected )); then
        printf '  %b❯ %s%b\n' "$C_BLUE$C_BOLD" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      else
        printf '    %b%s%b\n' "$C_DIM" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      fi
    done
    printf '%b  Use ↑/↓ or W/S, Enter to select, Q to go back%b' "$C_DIM" "$C_RESET" >&"$tty_fd"

    key=''
    if ! IFS= read -r -s -n1 -u "$tty_fd" key; then
      printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
      MENU_CURSOR_HIDDEN=0
      exec {tty_fd}>&-
      return 1
    fi
    case "$key" in
      ''|$'\n'|$'\r')
        MENU_RESULT=$selected
        printf '\033[u\033[J\033[?25h' >&"$tty_fd"
        printf '  %bSelected:%b %s\n\n' "$C_GREEN" "$C_RESET" "${options[$selected]}" >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 0
        ;;
      $'\x1b')
        rest=''
        IFS= read -r -s -n2 -t 0.25 -u "$tty_fd" rest || true
        case "$rest" in
          '[A'|OA) (( selected > 0 )) && ((selected--)) || true ;;
          '[B'|OB) (( selected < total-1 )) && ((selected++)) || true ;;
          '[H'|'[1~') selected=0 ;;
          '[F'|'[4~') selected=$((total-1)) ;;
        esac
        ;;
      w|W|k|K) (( selected > 0 )) && ((selected--)) || true ;;
      s|S|j|J) (( selected < total-1 )) && ((selected++)) || true ;;
      q|Q)
        printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 1
        ;;
    esac
    # Restore the exact anchor and clear everything below it before drawing
    # again. This works even if a long menu row wrapped onto extra lines.
    printf '\033[u\033[J' >&"$tty_fd"
  done
}

ask_default() {
  local prompt="$1" default="$2" value
  printf '%s [%s]: ' "$prompt" "$default" >&2
  read -r value || return 1
  printf '%s' "${value:-$default}"
}

ask_yes_no() {
  local prompt="$1" default_yes="${2:-yes}"
  if [[ "$default_yes" == yes ]]; then
    menu_select "$prompt" 'Yes' 'No' || return 1
    [[ "$MENU_RESULT" -eq 0 ]]
  else
    menu_select "$prompt" 'No' 'Yes' || return 1
    [[ "$MENU_RESULT" -eq 1 ]]
  fi
}

valid_port() {
  [[ "$1" =~ ^[0-9]{1,5}$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

valid_login_user() {
  [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9._-]*\$?$ ]]
}

valid_host() {
  [[ -n "$1" && "$1" =~ ^[A-Za-z0-9.-]+$ && "$1" != .* && "$1" != *..* ]]
}

root_run() {
  if (( EUID == 0 )); then
    "$@"
  else
    sudo "$@"
  fi
}

load_os_info() {
  [[ -r /etc/os-release ]] || die 'Cannot read /etc/os-release; this script requires a supported Linux distribution.'
  # shellcheck disable=SC1091
  . /etc/os-release
  OS_ID="${ID:-unknown}"
  OS_ID_LIKE="${ID_LIKE:-}"
  OS_PRETTY="${PRETTY_NAME:-$OS_ID}"
  case " $OS_ID $OS_ID_LIKE " in
    *' fedora '*) OS_FAMILY='fedora' ;;
    *' arch '*) OS_FAMILY='arch' ;;
    *' debian '*) OS_FAMILY='debian' ;;
    *) OS_FAMILY='' ;;
  esac
}

check_local_platform() {
  load_os_info
  case "$OS_FAMILY" in
    fedora|arch|debian) ;;
    *)
      log_error "Local GUI installation is supported on Fedora, Arch Linux, and Debian (including their close derivatives)."
      log_error "Detected: ${OS_PRETTY} (ID=${OS_ID}, ID_LIKE=${OS_ID_LIKE:-none})"
      return 1
      ;;
  esac
  log_ok "Supported local system detected: $OS_PRETTY"
}

choose_engine() {
  menu_select 'Choose the container engine:' \
    'Docker Engine (recommended)' \
    'Podman' || return 1
  if (( MENU_RESULT == 0 )); then ENGINE='docker'; else ENGINE='podman'; fi
}

choose_bulutos_image() {
  menu_select 'Choose the Linux base distribution for the desktop:' \
    'Debian (stable, recommended)' 'Ubuntu' 'Fedora' 'Arch Linux' 'Alpine (lightweight)' || return 1
  case "$MENU_RESULT" in
    0) DISTRO='debian' ;;
    1) DISTRO='ubuntu' ;;
    2) DISTRO='fedora' ;;
    3) DISTRO='arch' ;;
    4) DISTRO='alpine' ;;
  esac

  menu_select 'Choose a desktop look and workflow:' \
    'Windows-inspired (KDE Plasma, familiar taskbar)' \
    'macOS-inspired (KDE Plasma, light palette)' \
    'Modern Linux (XFCE, recommended)' \
    'Classic Linux (MATE)' \
    'Keyboard-driven (i3)' \
    'Choose desktop environment manually' || return 1
  case "$MENU_RESULT" in
    0) DESKTOP='kde'; DESKTOP_PROFILE='windows'; PROFILE_LABEL='Windows-inspired KDE' ;;
    1) DESKTOP='kde'; DESKTOP_PROFILE='macos'; PROFILE_LABEL='macOS-inspired KDE' ;;
    2) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Modern XFCE' ;;
    3) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Classic MATE' ;;
    4) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='Minimal i3' ;;
    5)
      local -a desktop_options=('KDE Plasma' 'XFCE' 'MATE' 'i3')
      [[ "$DISTRO" == ubuntu ]] && desktop_options+=('LXQt (Ubuntu only)')
      menu_select 'Choose a desktop environment:' "${desktop_options[@]}" || return 1
      case "$MENU_RESULT" in
        0) DESKTOP='kde'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='KDE Plasma' ;;
        1) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='XFCE' ;;
        2) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='MATE' ;;
        3) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='i3' ;;
        4) DESKTOP='lxqt'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='LXQt' ;;
      esac
      ;;
  esac
  IMAGE="___UPSTREAM_bulutos_IMAGE___:${DISTRO}-${DESKTOP}"

  menu_select 'Choose shared memory size (desktop browser stability):' \
    'Balanced - 1 GB (recommended)' 'Performance - 2 GB' 'Low memory - 768 MB' || return 1
  case "$MENU_RESULT" in
    0) SHM_SIZE='1gb' ;;
    1) SHM_SIZE='2gb' ;;
    2) SHM_SIZE='768m' ;;
  esac
  log_ok "Selected image: $IMAGE"
  log_info "Appearance: $PROFILE_LABEL | Shared memory: $SHM_SIZE"
}

collect_bulutos_settings() {
  local confirm_password
  AUTH_USER="$(ask_default 'Bulut OS login username' 'bulutos')" || return 1
  valid_login_user "$AUTH_USER" || { log_error 'Username may contain letters, numbers, dot, underscore, and hyphen.'; return 1; }
  BULUTOS_PORT="$(ask_default 'Bulut OS HTTPS port' '3001')" || return 1
  valid_port "$BULUTOS_PORT" || { log_error 'Invalid TCP port.'; return 1; }
  TZ_VALUE="$(ask_default 'Timezone (e.g. Europe/Istanbul)' 'Europe/Istanbul')" || return 1
  [[ "$TZ_VALUE" =~ ^[A-Za-z0-9_+./-]+$ ]] || { log_error 'Invalid timezone format.'; return 1; }

  while true; do
    printf 'Bulut OS password (minimum 8 characters): '
    IFS= read -rs BULUTOS_PASSWORD || return 1
    printf '\nConfirm Bulut OS password: '
    IFS= read -rs confirm_password || return 1
    printf '\n'
    (( ${#BULUTOS_PASSWORD} >= 8 )) || { log_warn 'Use a password with at least 8 characters.'; continue; }
    [[ "$BULUTOS_PASSWORD" == "$confirm_password" ]] || { log_warn 'Passwords do not match. Try again.'; continue; }
    break
  done
  unset confirm_password
}

write_config_file() {
  local file="$1" base="$2" bind="$3" port="$4" browser_host="$5" puid="$6" pgid="$7"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$port"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$base"
    printf 'BIND_ADDRESS=%q\n' "$bind"
    printf 'BROWSER_HOST=%q\n' "$browser_host"
    printf 'PUID=%q\n' "$puid"
    printf 'PGID=%q\n' "$pgid"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
    printf 'REPLACE_EXISTING=%q\n' "${REPLACE_EXISTING:-no}"
  } > "$file"
  chmod 600 "$file"
}

# ------------------------ Package installation -----------------------------
install_engine_packages() {
  local engine="$1" family="${2:-}" manager=''
  if command -v apt-get >/dev/null 2>&1; then manager='apt'
  elif command -v dnf >/dev/null 2>&1; then manager='dnf'
  elif command -v yum >/dev/null 2>&1; then manager='yum'
  elif command -v pacman >/dev/null 2>&1; then manager='pacman'
  elif command -v zypper >/dev/null 2>&1; then manager='zypper'
  elif command -v apk >/dev/null 2>&1; then manager='apk'
  fi
  [[ -n "$manager" ]] || { log_error 'No supported package manager found (apt, dnf, yum, pacman, zypper, apk).'; return 1; }

  if [[ "$engine" == docker ]] && command -v docker >/dev/null 2>&1; then
    log_ok 'Docker is already installed.'
    return 0
  fi
  if [[ "$engine" == podman ]] && command -v podman >/dev/null 2>&1; then
    log_ok 'Podman is already installed.'
    return 0
  fi

  log_info "Installing $engine using $manager..."
  case "$engine:$manager" in
    docker:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y docker.io
      ;;
    docker:dnf)
      root_run dnf install -y moby-engine docker-cli || {
        log_warn 'Fedora repository package installation failed; trying the official Docker repository.'
        root_run dnf install -y dnf-plugins-core
        root_run dnf config-manager addrepo --from-repofile=https://download.docker.com/linux/fedora/docker-ce.repo
        root_run dnf install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
      }
      ;;
    docker:yum)
      root_run yum install -y docker || return 1
      ;;
    docker:pacman)
      root_run pacman -Sy --needed --noconfirm docker
      ;;
    docker:zypper)
      root_run zypper --non-interactive install docker
      ;;
    docker:apk)
      root_run apk add docker
      ;;
    podman:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y podman
      ;;
    podman:dnf)
      root_run dnf install -y podman
      ;;
    podman:yum)
      root_run yum install -y podman
      ;;
    podman:pacman)
      root_run pacman -Sy --needed --noconfirm podman
      ;;
    podman:zypper)
      root_run zypper --non-interactive install podman
      ;;
    podman:apk)
      root_run apk add podman
      ;;
    *) log_error "Unsupported engine/package manager pair: $engine/$manager"; return 1 ;;
  esac

  command -v "$engine" >/dev/null 2>&1 || { log_error "$engine was not found after package installation."; return 1; }
  log_ok "$engine package installation completed."
}

ensure_docker_running() {
  # Avoid calling systemctl in containers/chroots where the binary exists but
  # systemd is not PID 1. If the daemon is already reachable, use it as-is.
  if root_run docker info >/dev/null 2>&1; then
    if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
      root_run systemctl enable docker >/dev/null 2>&1 || log_warn 'Could not enable docker.service for startup at boot.'
    fi
    return 0
  fi

  if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
    root_run systemctl enable --now docker || root_run systemctl start docker || return 1
  elif command -v service >/dev/null 2>&1; then
    root_run service docker start || return 1
  else
    log_error 'Docker is installed, but no working systemd/service manager is available to start it.'
    return 1
  fi
  root_run docker info >/dev/null 2>&1 || { log_error 'Docker daemon is not responding. Check the docker service and its logs.'; return 1; }
}

start_engine() {
  local engine="$1"
  if [[ "$engine" == docker ]]; then
    ensure_docker_running || return 1
  else
    root_run podman info >/dev/null 2>&1 || { log_error 'Podman is installed but podman info failed.'; return 1; }
  fi
  log_ok "$engine is ready."
}

# -------------------------- Container runtime -------------------------------
container_exists() {
  local engine="$1" name="$2"
  root_run "$engine" container inspect "$name" >/dev/null 2>&1
}

port_is_busy() {
  local bind="$1" port="$2"
  if command -v ss >/dev/null 2>&1; then
    root_run ss -H -ltn 2>/dev/null | awk -v p=":${port}" -v b="$bind" '
      $4 ~ (p "$") { found=1 }
      END { exit !found }
    '
  else
    return 1
  fi
}

remove_podman_service() {
  local service_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  if command -v systemctl >/dev/null 2>&1; then
    root_run systemctl disable --now bulutos-container.service >/dev/null 2>&1 || true
    root_run rm -f "$service_file"
    root_run systemctl daemon-reload >/dev/null 2>&1 || true
  fi
}

create_podman_service() {
  local unit_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  local podman_bin
  root_run install -d -m 755 "$PODMAN_UNIT_DIR"
  podman_bin="$(command -v podman)"
  if command -v systemctl >/dev/null 2>&1; then
    cat <<UNIT | root_run tee "$unit_file" >/dev/null
[Unit]
Description=BULUTOS desktop container (Podman)
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
ExecStart=${podman_bin} start --attach ${CONTAINER_NAME}
ExecStop=${podman_bin} stop --time 10 ${CONTAINER_NAME}
Restart=always
RestartSec=5
TimeoutStopSec=30

[Install]
WantedBy=multi-user.target
UNIT
    root_run chmod 644 "$unit_file"
    root_run systemctl daemon-reload
    root_run systemctl enable --now bulutos-container.service
  else
    root_run podman start "$CONTAINER_NAME"
    log_warn 'systemd is unavailable; Podman container is running, but automatic startup after reboot is not configured.'
  fi
}

check_host_resources() {
  local arch available_kb disk_kb check_path
  arch="$(uname -m)"
  case "$arch" in
    x86_64|aarch64|arm64) ;;
    *) log_error "Unsupported host architecture for official LinuxServer desktop images: $arch"; return 1 ;;
  esac
  if command -v free >/dev/null 2>&1; then
    available_kb="$(free -k | awk '/^Mem:/ {print $7}')"
    if [[ "$available_kb" =~ ^[0-9]+$ ]] && (( available_kb < 1024*1024 )); then
      log_warn 'Less than 1 GiB of currently available RAM detected. The desktop may be slow.'
    fi
  fi
  check_path="${REMOTE_BASE%/*}"
  [[ -d "$check_path" ]] || check_path="/"
  disk_kb="$(df -Pk "$check_path" 2>/dev/null | awk 'END {print $4}')"
  if [[ "$disk_kb" =~ ^[0-9]+$ ]] && (( disk_kb < 5*1024*1024 )); then
    log_error 'At least 5 GiB of free disk space is recommended before pulling a desktop image.'
    return 1
  fi
  log_ok "Host resource preflight passed ($arch)."
}

apply_desktop_profile() {
  local base="$1" profile="$2" puid="$3" pgid="$4"
  local cfg="$base/config/.config/kdeglobals"
  [[ "$profile" == windows || "$profile" == macos ]] || return 0
  root_run install -d -m 755 "$base/config/.config"
  # Seed only new configurations; never overwrite a user's customized KDE settings.
  if root_run test -e "$cfg"; then
    log_info 'Existing KDE appearance settings found; preserving them.'
    return 0
  fi
  if [[ "$profile" == windows ]]; then
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=BreezeDark
Name=Breeze Dark
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=37,41,49
ForegroundNormal=238,240,244
[Colors:View]
BackgroundNormal=28,31,38
ForegroundNormal=238,240,244
[Colors:Button]
BackgroundNormal=48,53,63
ForegroundNormal=238,240,244
[Colors:Selection]
BackgroundNormal=54,116,210
ForegroundNormal=255,255,255
KDECFG
  else
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=Breeze
Name=Breeze
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=246,247,250
ForegroundNormal=34,37,43
[Colors:View]
BackgroundNormal=255,255,255
ForegroundNormal=34,37,43
[Colors:Button]
BackgroundNormal=239,241,245
ForegroundNormal=34,37,43
[Colors:Selection]
BackgroundNormal=0,122,255
ForegroundNormal=255,255,255
KDECFG
  fi
  root_run chown "${puid}:${pgid}" "$base/config/.config" "$cfg"
  root_run chmod 644 "$cfg"
  log_ok "Applied the $PROFILE_LABEL starting appearance preset."
}

create_bulutos_container() {
  local engine="$1" image="$2" port="$3" bind="$4" auth_user="$5" tz="$6" base="$7" puid="$8" pgid="$9"
  local secret_file="$base/secrets/bulutos-password" selinux_suffix='' config_mount secret_mount
  if command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled; then
    selinux_suffix='Z'
  elif command -v getenforce >/dev/null 2>&1 && [[ "$(getenforce 2>/dev/null || true)" == Enforcing ]]; then
    selinux_suffix='Z'
  fi
  config_mount="$base/config:/config${selinux_suffix:+:$selinux_suffix}"
  secret_mount="$secret_file:/run/secrets/bulutos_password:ro${selinux_suffix:+,$selinux_suffix}"

  root_run install -d -m 755 "$base" "$base/config"
  root_run install -d -m 700 "$base/secrets"
  apply_desktop_profile "$base" "$DESKTOP_PROFILE" "$puid" "$pgid"
  # The secret directory is deliberately root-only (0700), and the secret is
  # root-readable only (0600). When this script is launched by a normal user,
  # a plain `[[ -s ... ]]` check runs without sudo and incorrectly reports the
  # valid secret as missing. Perform the existence/size check with root_run.
  if ! root_run test -s "$secret_file"; then
    log_error "Bulut OS password secret is missing or empty: $secret_file"
    return 1
  fi
  root_run chown -R "${puid}:${pgid}" "$base/config"
  root_run chmod 600 "$secret_file"

  if [[ "$engine" == docker ]]; then
    root_run docker run -d \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      --restart unless-stopped \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
  else
    remove_podman_service
    root_run podman create \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
    create_podman_service
  fi
}

wait_for_bulutos() {
  local engine="$1" port="$2" attempt
  log_info 'Waiting for the Bulut OS desktop service to become available...'
  for attempt in $(seq 1 45); do
    if root_run "$engine" container inspect "$CONTAINER_NAME" >/dev/null 2>&1; then
      local state
      state="$(root_run "$engine" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || true)"
      if [[ "$state" == running ]] && (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then
        log_ok 'Bulut OS desktop is running and accepting HTTPS connections.'
        return 0
      fi
    fi
    sleep 2
  done
  log_warn 'The container exists, but its HTTPS port did not respond within 90 seconds.'
  log_warn "Check logs with: sudo $engine logs --tail 100 $CONTAINER_NAME"
  return 1
}

write_installed_config() {
  local config_path="$1"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$BULUTOS_PORT"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$REMOTE_BASE"
    printf 'BIND_ADDRESS=%q\n' "$BIND_ADDRESS"
    printf 'BROWSER_HOST=%q\n' "$BROWSER_HOST"
    printf 'PUID=%q\n' "$PUID"
    printf 'PGID=%q\n' "$PGID"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
  } | root_run tee "$config_path" >/dev/null
  root_run chmod 600 "$config_path"
}

install_firewall_rule() {
  local port="$1"
  if command -v ufw >/dev/null 2>&1 && root_run ufw status 2>/dev/null | grep -qi active; then
    root_run ufw allow "${port}/tcp" || log_warn 'Could not add the UFW rule automatically.'
  elif command -v firewall-cmd >/dev/null 2>&1 && root_run firewall-cmd --state >/dev/null 2>&1; then
    root_run firewall-cmd --permanent --add-port="${port}/tcp" || log_warn 'Could not add the firewalld rule automatically.'
    root_run firewall-cmd --reload || true
  else
    log_info 'No active UFW/firewalld service detected. Check your provider firewall/security group manually.'
  fi
}

open_browser() {
  local url="$1"
  printf '\n%bOpen BULUTOS in your browser:%b\n  %s\n' "$C_WHITE" "$C_RESET" "$url"
  if command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$url" >/dev/null 2>&1 & disown || true
  elif command -v gio >/dev/null 2>&1; then
    gio open "$url" >/dev/null 2>&1 & disown || true
  else
    log_warn 'No desktop browser launcher (xdg-open/gio) was found. Open the URL manually.'
  fi
}

# --------------------------- Local installation ----------------------------
install_local_flow() {
  local config_path="$REMOTE_BASE/bulutos.conf" secret_path="$REMOTE_BASE/secrets/bulutos-password"
  check_local_platform || return 1
  command -v systemctl >/dev/null 2>&1 || log_warn 'systemd not detected. Docker may still work, but automatic startup may be limited.'
  if (( EUID != 0 )); then
    command -v sudo >/dev/null 2>&1 || { log_error 'sudo is required for local installation. Run as a normal user with sudo privileges.'; return 1; }
    log_info 'Checking sudo permission. Enter your computer password if requested.'
    sudo -v || return 1
  fi

  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  BIND_ADDRESS='127.0.0.1'
  BROWSER_HOST='localhost'
  PUID="${SUDO_UID:-$(id -u)}"
  PGID="${SUDO_GID:-$(id -g)}"
  if [[ "$PUID" == 0 ]]; then PUID=1000; fi
  if [[ "$PGID" == 0 ]]; then PGID=1000; fi
  OPEN_FIREWALL='no'
  REMOTE_BASE="${BULUTOS_DATA_DIR:-$DEFAULT_BASE}"

  printf '\n%bLOCAL INSTALLATION SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Computer:       %s\n  Container:      %s\n  Image:          %s\n  Appearance:     %s\n  Shared memory:  %s\n  Engine:         %s\n  HTTPS URL:      https://localhost:%s\n  Data directory: %s\n  Bind address:   127.0.0.1 (local computer only)\n' \
    "$OS_PRETTY" "$CONTAINER_NAME" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$ENGINE" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The Bulut OS desktop includes a terminal with elevated privileges inside its container. The local install binds only to 127.0.0.1.'
  ask_yes_no 'Install Bulut OS on this computer now?' 'yes' || { log_info 'Installation cancelled.'; return 0; }

  check_host_resources || return 1
  install_engine_packages "$ENGINE" "$OS_FAMILY" || return 1
  start_engine "$ENGINE" || return 1

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    ask_yes_no 'A Bulut OS container already exists. Replace it and keep the existing config directory?' 'no' || return 0
    REPLACE_EXISTING='yes'
    if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
    root_run "$ENGINE" rm -f "$CONTAINER_NAME"
  fi
  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    log_error "Local port $BULUTOS_PORT is already in use. Choose another HTTPS port."
    return 1
  fi

  root_run install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  root_run install -d -m 700 "$REMOTE_BASE/secrets"
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  root_run install -m 600 "$LOCAL_TMP_DIR/bulutos-password" "$secret_path"
  if ! root_run test -s "$secret_path"; then
    log_error "Could not securely create the Bulut OS password secret at $secret_path"
    return 1
  fi
  unset BULUTOS_PASSWORD
  write_installed_config "$config_path"

  log_info "Pulling $IMAGE..."
  root_run "$ENGINE" pull "$IMAGE" || return 1
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" || return 1
  if ! wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    log_warn "The container may still be starting. Inspect: sudo $ENGINE logs --tail 100 $CONTAINER_NAME"
  fi
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD

  log_ok 'Local Bulut OS deployment completed.'
  open_browser "https://localhost:${BULUTOS_PORT}/"
  printf 'Bulut OS username: %s\n' "$AUTH_USER"
  printf 'Bulut OS password: the one you entered during setup.\n'
  log_warn 'The first browser visit may show a self-signed certificate warning. Accept it for localhost.'
}

# ----------------------------- SSH functions -------------------------------
ssh_remote() {
  ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

ssh_remote_tty() {
  ssh -tt "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

collect_ssh_connection() {
  local privilege
  command -v ssh >/dev/null 2>&1 || { log_error 'OpenSSH client is required locally.'; return 1; }
  command -v scp >/dev/null 2>&1 || { log_error 'OpenSSH scp is required locally.'; return 1; }
  printf '\n%b[REMOTE SERVER CONNECTION]%b\n' "$C_BOLD" "$C_RESET"
  read -r -p 'Server IP address or DNS name: ' SSH_HOST || return 1
  valid_host "$SSH_HOST" || { log_error 'Enter a valid IPv4 address or DNS hostname (no URL/path).'; return 1; }
  SSH_PORT="$(ask_default 'SSH port' '22')" || return 1
  valid_port "$SSH_PORT" || { log_error 'Invalid SSH port.'; return 1; }
  read -r -p 'SSH username: ' SSH_USER || return 1
  valid_login_user "$SSH_USER" || { log_error 'Invalid SSH username.'; return 1; }
  SSH_TARGET="${SSH_USER}@${SSH_HOST}"
  SSH_OPTIONS=(
    -p "$SSH_PORT"
    -o ConnectTimeout=15
    -o ServerAliveInterval=15
    -o ServerAliveCountMax=3
    -o StrictHostKeyChecking=accept-new
    -o PreferredAuthentications=publickey,keyboard-interactive,password
    -o BatchMode=no
  )

  log_info 'Testing SSH connection. OpenSSH will prompt for the SSH password/key if needed.'
  ssh_remote 'printf "SSH connection successful.\n"' </dev/null || { log_error 'SSH connection failed.'; return 1; }
  privilege="$(ssh_remote 'if [ "$(id -u)" -eq 0 ]; then echo root; elif command -v sudo >/dev/null 2>&1; then echo sudo; else echo no-sudo; fi' </dev/null)" || return 1
  case "$privilege" in
    root) REMOTE_PRIVILEGE='root'; log_ok 'Remote account is root.' ;;
    sudo) REMOTE_PRIVILEGE='sudo'; log_info 'Remote sudo is available; sudo may prompt during installation.' ;;
    *) log_error 'Remote account must be root or have sudo installed.'; return 1 ;;
  esac
}

upload_remote_payloads() {
  local scp_options=(-P "$SSH_PORT" -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new)
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"; chmod 700 \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp "${scp_options[@]}" "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/install.conf" "$SSH_TARGET:${REMOTE_REL}/install.conf" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/bulutos-password" "$SSH_TARGET:${REMOTE_REL}/bulutos-password" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"; chmod 600 \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\"" </dev/null
}

run_remote_root_command() {
  local remote_command="$1"
  if [[ "$REMOTE_PRIVILEGE" == root ]]; then
    ssh_remote "$remote_command"
  else
    ssh_remote_tty "sudo $remote_command"
  fi
}

remove_remote_temp() {
  if [[ "$REMOTE_TMP_CREATED" == 1 && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
    REMOTE_TMP_CREATED=0
  fi
}

# ------------------------ Remote server deployment -------------------------
install_remote_flow() {
  local public_host config_file password_file remote_command
  collect_ssh_connection || return 1
  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  public_host="$(ask_default 'Public server IP/DNS for the browser URL' "$SSH_HOST")" || return 1
  valid_host "$public_host" || { log_error 'Enter a valid public IP address or DNS hostname.'; return 1; }
  BROWSER_HOST="$public_host"
  BIND_ADDRESS='0.0.0.0'
  PUID='1000'
  PGID='1000'
  REMOTE_BASE="${BULUTOS_REMOTE_BASE:-/opt/bulutos}"
  OPEN_FIREWALL='no'
  REPLACE_EXISTING='no'
  if ask_yes_no 'Replace an existing Bulut OS container named bulutos if present? Persistent /config data will be kept.' 'no'; then REPLACE_EXISTING='yes'; fi
  if ask_yes_no 'Add an allow rule to UFW/firewalld on the remote server?' 'no'; then OPEN_FIREWALL='yes'; fi

  printf '\n%bREMOTE DEPLOYMENT SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Server:       %s\n  SSH user:     %s\n  Engine:       %s\n  Container image: %s\n  Appearance:   %s\n  Shared memory: %s\n  HTTPS URL:    https://%s:%s\n  Data:         %s/config\n' \
    "$SSH_HOST" "$SSH_USER" "$ENGINE" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$BROWSER_HOST" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The desktop environment includes a terminal with passwordless sudo inside the container. Do not expose it publicly without stronger protection such as a VPN or authenticated reverse proxy.'
  ask_yes_no 'Deploy Bulut OS to the remote server now?' 'no' || { log_info 'Deployment cancelled.'; return 0; }

  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  write_config_file "$LOCAL_TMP_DIR/install.conf" "$REMOTE_BASE" "$BIND_ADDRESS" "$BULUTOS_PORT" "$BROWSER_HOST" "$PUID" "$PGID"
  upload_remote_payloads || { remove_remote_temp; log_error 'Could not upload installer files to the server.'; return 1; }

  config_file="\$HOME/${REMOTE_REL}/install.conf"
  password_file="\$HOME/${REMOTE_REL}/bulutos-password"
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --remote-install \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\""
  log_info 'Running package installation and Bulut OS deployment on the remote server...'
  if ! run_remote_root_command "$remote_command"; then
    remove_remote_temp
    rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
    unset BULUTOS_PASSWORD
    log_error 'Remote deployment failed. Check the server output above; existing data was not intentionally removed.'
    return 1
  fi
  remove_remote_temp
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD
  log_ok 'Remote Bulut OS deployment completed.'
  printf '\n%bOpen this address in your browser:%b\n  https://%s:%s/\n' "$C_WHITE" "$C_RESET" "$BROWSER_HOST" "$BULUTOS_PORT"
  printf 'Bulut OS username: %s\nBulut OS password: the one you entered during setup.\n' "$AUTH_USER"
  log_warn 'Allow TCP port 3001 (or your selected port) in the provider firewall/security group. The container uses its own self-signed HTTPS certificate.'
}

# ----------------------------- Root operations -----------------------------
root_log() { printf '[%s] %s\n' "$1" "$2"; }
root_fail() { root_log FAIL "$*" >&2; exit 1; }

root_load_config() {
  local config_path="$1"
  [[ "$(id -u)" -eq 0 ]] || root_fail 'Internal root mode must run as root.'
  [[ -r "$config_path" ]] || root_fail "Configuration file not found: $config_path"
  # shellcheck disable=SC1090
  . "$config_path"
  : "${ENGINE:?Missing ENGINE}" "${IMAGE:?Missing IMAGE}" "${BULUTOS_PORT:?Missing BULUTOS_PORT}" \
    "${AUTH_USER:?Missing AUTH_USER}" "${TZ_VALUE:?Missing TZ_VALUE}" "${REMOTE_BASE:?Missing REMOTE_BASE}"
  CONTAINER_NAME="${CONTAINER_NAME:-bulutos}"
  BIND_ADDRESS="${BIND_ADDRESS:-0.0.0.0}"
  PUID="${PUID:-1000}"
  PGID="${PGID:-1000}"
  DESKTOP_PROFILE="${DESKTOP_PROFILE:-classic}"
  SHM_SIZE="${SHM_SIZE:-1gb}"
  [[ "$SHM_SIZE" =~ ^[0-9]+(m|g)b?$ ]] || root_fail 'Invalid shared memory size.'
  [[ "$DESKTOP_PROFILE" =~ ^(windows|macos|classic|minimal)$ ]] || root_fail 'Invalid desktop profile.'
  case "$DESKTOP_PROFILE" in
    windows) PROFILE_LABEL='Windows-inspired KDE' ;;
    macos) PROFILE_LABEL='macOS-inspired KDE' ;;
    minimal) PROFILE_LABEL='Minimal desktop' ;;
    *) PROFILE_LABEL='Classic Linux desktop' ;;
  esac
  [[ "$ENGINE" == docker || "$ENGINE" == podman ]] || root_fail 'Invalid engine in configuration.'
  [[ "$IMAGE" =~ ^lscr\.io/linuxserver/bulutos:[a-z0-9-]+$ ]] || root_fail 'Invalid official LinuxServer desktop image tag.'
  valid_port "$BULUTOS_PORT" || root_fail 'Invalid Bulut OS port.'
  [[ "$BIND_ADDRESS" == 127.0.0.1 || "$BIND_ADDRESS" == 0.0.0.0 ]] || root_fail 'Invalid bind address.'
}

root_install_firewall() {
  [[ "${OPEN_FIREWALL:-no}" == yes ]] || return 0
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi active; then
    ufw allow "${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add UFW allow rule.'
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port="${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add firewalld allow rule.'
    firewall-cmd --reload || true
  else
    root_log INFO 'No active UFW/firewalld detected; configure the network firewall manually.'
  fi
}

root_deploy_from_config() {
  local config_path="$1" password_path="$2" config_owner
  root_load_config "$config_path"
  [[ -s "$password_path" ]] || root_fail 'Bulut OS password file is empty or missing.'
  check_host_resources || root_fail 'Host resource preflight failed.'
  command -v "$ENGINE" >/dev/null 2>&1 || install_engine_packages "$ENGINE" "${OS_FAMILY:-}"
  if [[ "$ENGINE" == docker ]]; then
    ensure_docker_running || root_fail 'Docker daemon is not responding or could not be started.'
  else
    podman info >/dev/null 2>&1 || root_fail 'Podman is not responding.'
  fi

  install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  install -d -m 700 "$REMOTE_BASE/secrets"
  install -m 600 "$password_path" "$REMOTE_BASE/secrets/bulutos-password"
  chown -R "${PUID}:${PGID}" "$REMOTE_BASE/config"

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    if [[ "${REPLACE_EXISTING:-no}" == yes ]]; then
      root_log INFO 'Replacing existing container while preserving /config...'
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
    else
      root_fail "Container $CONTAINER_NAME already exists. Stop it or choose a different name before installing."
    fi
  fi

  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    root_fail "TCP port $BULUTOS_PORT on $BIND_ADDRESS is already in use."
  fi
  root_log INFO "Pulling $IMAGE..."
  "$ENGINE" pull "$IMAGE"
  root_log INFO 'Creating Bulut OS container...'
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID"
  install -m 600 "$config_path" "$REMOTE_BASE/bulutos.conf"
  root_install_firewall
  wait_for_bulutos "$ENGINE" "$BULUTOS_PORT" || root_fail 'Bulut OS was created but its HTTPS port did not become ready. Inspect container logs.'
  root_log OK 'Bulut OS container has been created and is responding.'
  printf 'BULUTOS_URL=https://%s:%s/\n' "${BROWSER_HOST:-localhost}" "$BULUTOS_PORT"
}

create_config_backup() {
  local backup_dir="$REMOTE_BASE/backups" archive
  [[ -d "$REMOTE_BASE/config" ]] || { log_error "Config directory not found: $REMOTE_BASE/config"; return 1; }
  root_run install -d -m 700 "$backup_dir"
  archive="$backup_dir/bulutos-config-$(date +%Y%m%d-%H%M%S)-$$-${RANDOM:-0}.tar.gz"
  log_info 'Creating a backup of persistent Bulutos configuration...'
  if ! root_run tar --numeric-owner -czf "$archive" -C "$REMOTE_BASE" config; then
    root_run rm -f "$archive"
    log_error 'Backup failed; the original configuration was not changed.'
    return 1
  fi
  root_run chmod 600 "$archive"
  log_ok "Backup created: $archive"
  log_warn 'The backup contains desktop files and personal data. Keep it private.'
}

run_bulutos_diagnostics() {
  local state='missing' secret_path="$REMOTE_BASE/secrets/bulutos-password" config_path="$REMOTE_BASE/bulutos.conf"
  printf '\n%bBULUTOS DIAGNOSTICS%b\n' "$C_BOLD" "$C_RESET"
  printf 'Host: %s | Architecture: %s\n' "$(hostname)" "$(uname -m)"
  printf 'Data path: %s\n' "$REMOTE_BASE"
  df -h "$REMOTE_BASE" 2>/dev/null || true
  if command -v "$ENGINE" >/dev/null 2>&1; then
    log_ok "$ENGINE command is installed."
    if root_run "$ENGINE" info >/dev/null 2>&1; then log_ok "$ENGINE daemon responds."; else log_error "$ENGINE daemon is not responding."; fi
    if container_exists "$ENGINE" "$CONTAINER_NAME"; then
      state="$(root_run "$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
      printf 'Container state: %s\n' "$state"
      root_run "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$" || true
      if [[ "$state" == running ]]; then
        if (exec 3<>"/dev/tcp/127.0.0.1/$BULUTOS_PORT") 2>/dev/null; then log_ok "Local TCP port $BULUTOS_PORT accepts connections."; else log_warn "Port $BULUTOS_PORT did not respond locally."; fi
      fi
    else
      log_warn 'Bulut OS container was not found.'
    fi
  else
    log_error "$ENGINE is not installed."
  fi
  root_run test -s "$secret_path" && log_ok 'Password secret exists.' || log_error 'Password secret is missing or empty.'
  root_run test -s "$config_path" && log_ok 'Installer configuration exists.' || log_warn 'Installer configuration is missing.'
  printf '\nRecent container logs:\n'
  if command -v "$ENGINE" >/dev/null 2>&1; then root_run "$ENGINE" logs --tail 60 "$CONTAINER_NAME" 2>&1 || true; fi
}

safe_update_container() {
  local rollback_name="${CONTAINER_NAME}.rollback.$(date +%s).$$" old_exists=0 old_state
  "$ENGINE" pull "$IMAGE" || root_fail 'Could not download the new desktop image; the current container was left unchanged.'
  create_config_backup || root_fail 'Automatic config backup failed; update was cancelled.'

  if [[ "$ENGINE" == podman ]]; then
    remove_podman_service
  fi
  old_state="$("$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
  if [[ "$old_state" == running ]]; then
    "$ENGINE" stop "$CONTAINER_NAME" >/dev/null || root_fail 'Could not stop the current desktop; update cancelled.'
  fi
  if ! "$ENGINE" rename "$CONTAINER_NAME" "$rollback_name"; then
    [[ "$old_state" != running ]] || "$ENGINE" start "$CONTAINER_NAME" >/dev/null 2>&1 || true
    root_fail 'Could not stage the current container for rollback; the current desktop was restarted if it had been running.'
  fi
  old_exists=1

  if create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" \
      && wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    "$ENGINE" rm -f "$rollback_name" || log_warn "Old rollback container remains as $rollback_name."
    log_ok 'Bulut OS update completed successfully.'
    return 0
  fi

  log_error 'The updated container did not start correctly. Restoring the previous container...'
  if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
  "$ENGINE" rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
  if (( old_exists )); then
    if ! "$ENGINE" rename "$rollback_name" "$CONTAINER_NAME"; then
      "$ENGINE" start "$rollback_name" >/dev/null 2>&1 || true
      root_fail "Automatic rename rollback failed. Previous container remains named $rollback_name; it was started when possible."
    fi
    if [[ "$ENGINE" == podman ]]; then
      create_podman_service || root_fail 'Previous container was restored but its Podman service could not be enabled.'
    else
      "$ENGINE" start "$CONTAINER_NAME" || root_fail 'Previous container was restored but could not be started.'
    fi
  fi
  root_fail 'Update failed. Previous container restored; config backup retained.'
}

root_manage() {
  local action="$1" config_path="$2"
  root_load_config "$config_path"
  if ! container_exists "$ENGINE" "$CONTAINER_NAME"; then
    case "$action" in
      diagnose|backup) ;;
      *) root_fail "Container $CONTAINER_NAME does not exist on this system." ;;
    esac
  fi
  case "$action" in
    status)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl --no-pager --full status bulutos-container.service || true; fi
      "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$"
      ;;
    logs)
      "$ENGINE" logs --tail 120 "$CONTAINER_NAME"
      ;;
    restart)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl restart bulutos-container.service
      else "$ENGINE" restart "$CONTAINER_NAME"; fi
      ;;
    stop)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl stop bulutos-container.service
      else "$ENGINE" stop "$CONTAINER_NAME"; fi
      ;;
    start)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl start bulutos-container.service
      else "$ENGINE" start "$CONTAINER_NAME"; fi
      ;;
    backup)
      create_config_backup
      ;;
    diagnose)
      run_bulutos_diagnostics
      ;;
    update)
      safe_update_container
      ;;
    remove)
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
      root_log OK 'Container removed. Persistent configuration and password files were kept.'
      ;;
    *) root_fail "Unknown management action: $action" ;;
  esac
}

# ----------------------------- Management UI -------------------------------
MANAGE_ACTION=''
choose_manage_action() {
  menu_select 'BULUTOS CONTROL CENTER - choose an action:' \
    'Overview / status' \
    'View recent logs' \
    'Restart desktop' \
    'Stop desktop' \
    'Start desktop' \
    'Create a config backup' \
    'Run diagnostics and view logs' \
    'Update image (automatic backup first)' \
    'Remove container (keep personal data)' \
    'Return to main menu' || return 1
  case "$MENU_RESULT" in
    0) MANAGE_ACTION='status' ;;
    1) MANAGE_ACTION='logs' ;;
    2) MANAGE_ACTION='restart' ;;
    3) MANAGE_ACTION='stop' ;;
    4) MANAGE_ACTION='start' ;;
    5) MANAGE_ACTION='backup' ;;
    6) MANAGE_ACTION='diagnose' ;;
    7) MANAGE_ACTION='update' ;;
    8) MANAGE_ACTION='remove' ;;
    *) MANAGE_ACTION='back' ;;
  esac
}

local_manage_flow() {
  local action
  [[ -f "$REMOTE_BASE/bulutos.conf" ]] || { log_error "Local BULUTOS config was not found at $REMOTE_BASE/bulutos.conf"; return 1; }
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  root_run bash "$SCRIPT_PATH" --root-manage "$action" "$REMOTE_BASE/bulutos.conf"
}

remote_manage_flow() {
  local action remote_command remote_config
  collect_ssh_connection || return 1
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the remote Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  remote_config="$(ask_default 'Remote Bulut OS config file' '/opt/bulutos/bulutos.conf')" || return 1
  [[ "$remote_config" =~ ^/[A-Za-z0-9._/-]+$ && ! "$remote_config" =~ (^|/)\.\.(/|$) ]] || { log_error 'Use an absolute remote config path with only letters, numbers, dots, underscores, slashes, and hyphens; .. components are not allowed.'; return 1; }
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp -P "$SSH_PORT" -o StrictHostKeyChecking=accept-new "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"" </dev/null || return 1
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --root-manage $action \"$remote_config\""
  run_remote_root_command "$remote_command"
  remove_remote_temp
}

# ------------------------------ Entry point ---------------------------------
show_help() {
  cat <<HELP
BULUTOS ${VERSION}

Usage:
  ./bulutos.sh                 Open the interactive installer
  ./bulutos.sh --help          Show this help
  ./bulutos.sh --version       Show version

Main features:
  - Install Bulut OS locally on Debian, Fedora, Arch Linux, and close derivatives.
  - Open the Bulut OS desktop GUI automatically in the local browser.
  - Deploy Bulut OS to another Linux server over SSH.
  - Official Alpine, Ubuntu, Debian, Fedora, and Arch Linux desktop images.
  - KDE, XFCE, MATE, i3, and Ubuntu LXQt desktop choices.
  - Windows-inspired and macOS-inspired KDE appearance presets.
  - Config backups, host resource preflight, and diagnostics.
  - Local installation binds to 127.0.0.1 only.

Note:
  Windows/macOS presets are Linux desktop appearance profiles, not Windows/macOS OS installs.
  Actual Windows/macOS machines must be provided separately and accessed with a remote desktop client.
HELP
}

main() {
  case "${1:-}" in
    --remote-install)
      [[ $# -eq 3 ]] || die 'Usage: --remote-install CONFIG_FILE PASSWORD_FILE'
      root_deploy_from_config "$2" "$3"
      return
      ;;
    --root-manage)
      [[ $# -eq 3 ]] || die 'Usage: --root-manage ACTION CONFIG_FILE'
      root_manage "$2" "$3"
      return
      ;;
    --help|-h) show_help; return ;;
    --version) printf '%s\n' "$VERSION"; return ;;
    --) shift ;;
    '') ;;
    *) die "Unknown argument: $1 (try --help)" ;;
  esac

  banner
  printf 'Choose local installation to open the desktop GUI on this computer,\n'
  printf 'or SSH deployment to install Bulut OS on a different Linux server.\n'
  printf 'The installer is one Bash file; Python and separate remote scripts are not required.\n\n'
  command -v bash >/dev/null 2>&1 || die 'Bash is required.'
  [[ -r "$SCRIPT_PATH" ]] || die 'Could not locate the running bulutos.sh file.'

  while true; do
    menu_select 'BULUTOS - DEPLOYMENT CENTER' \
      'Install on this computer  |  Open a local desktop GUI' \
      'Deploy to another server  |  SSH connection' \
      'Manage local desktop  |  Backups and diagnostics' \
      'Manage remote desktop  |  SSH connection' \
      'Exit BULUTOS' || return 1
    case "$MENU_RESULT" in
      0) install_local_flow || log_error 'Local installation did not complete.' ;;
      1) install_remote_flow || log_error 'Remote installation did not complete.' ;;
      2) local_manage_flow || log_error 'Local management action did not complete.' ;;
      3) remote_manage_flow || log_error 'Remote management action did not complete.' ;;
      4) printf 'Goodbye.\n'; return 0 ;;
    esac
    printf '\nPress Enter to return to the main menu... '
    read -r _ || true
    banner
  done
}

SCRIPT_PATH="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/$(basename -- "${BASH_SOURCE[0]}")"
main "$@"\\033[38;5;82m'
  C_PALE=
else
  C_BLUE='' C_SKY='' C_PALE='' C_WHITE='' C_GREEN='' C_YELLOW='' C_RED='' C_DIM='' C_BOLD='' C_RESET=''
fi
MENU_CURSOR_HIDDEN=0

restore_terminal_ui() {
  if [[ "$MENU_CURSOR_HIDDEN" == 1 ]]; then
    printf '\033[?25h%b' "$C_RESET" >/dev/tty 2>/dev/null || true
    MENU_CURSOR_HIDDEN=0
  fi
}

log_info()  { printf '%b[INFO]%b %s\n' "$C_SKY" "$C_RESET" "$*"; }
log_ok()    { printf '%b[ OK ]%b %s\n' "$C_GREEN" "$C_RESET" "$*"; }
log_warn()  { printf '%b[WARN]%b %s\n' "$C_YELLOW" "$C_RESET" "$*"; }
log_error() { printf '%b[FAIL]%b %s\n' "$C_RED" "$C_RESET" "$*" >&2; }
die()       { log_error "$*"; exit 1; }

cleanup() {
  local status=$?
  restore_terminal_ui
  if [[ "$REMOTE_TMP_CREATED" == "1" && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
  fi
  if [[ -n "$LOCAL_TMP_DIR" && -d "$LOCAL_TMP_DIR" ]]; then
    rm -rf -- "$LOCAL_TMP_DIR"
  fi
  unset BULUTOS_PASSWORD 2>/dev/null || true
  return "$status"
}
trap cleanup EXIT

banner() {
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]] && command -v clear >/dev/null 2>&1; then
    clear 2>/dev/null || printf '\033[2J\033[H'
  fi

  # Large 5x7 BULUTOS lettering, inspired by the original reference image.
  # It is rendered internally so no FIGlet/font package is required.
  local -a glyphs=(
    '10001/10001/10101/10101/10101/10101/01010'  # W
    '11111/10000/10000/11110/10000/10000/11111'  # E
    '11110/10001/10001/11110/10001/10001/11110'  # B
    '11111/00100/00100/00100/00100/00100/00100'  # T
    '01110/10001/10001/10001/10001/10001/01110'  # O
    '11110/10001/10001/11110/10000/10000/10000'  # P
  )
  local -a gradient=("$C_BLUE" "$C_BLUE" "$C_SKY" "$C_PALE" "$C_WHITE" "$C_WHITE")
  local -a glyph_rows=()
  local term_cols="${COLUMNS:-80}" scale=2 logo_width pad row g col bit

  if [[ -t 1 ]] && command -v tput >/dev/null 2>&1; then
    term_cols="$(tput cols 2>/dev/null || printf '80')"
  fi
  [[ "$term_cols" =~ ^[0-9]+$ ]] || term_cols=80
  # Keep the logo on one line even in narrow terminal windows.
  (( term_cols >= 76 )) || scale=1
  logo_width=$(( (5 * scale + 2) * 6 - 2 ))
  pad=$(( (term_cols - logo_width) / 2 ))
  (( pad >= 0 )) || pad=0

  for ((row=0; row<7; row++)); do
    printf '%*s' "$pad" ''
    for ((g=0; g<${#glyphs[@]}; g++)); do
      IFS='/' read -r -a glyph_rows <<< "${glyphs[$g]}"
      printf '%b' "${gradient[$g]}$C_BOLD"
      for ((col=0; col<5; col++)); do
        bit="${glyph_rows[$row]:$col:1}"
        if [[ "$bit" == 1 ]]; then
          if (( scale == 2 )); then printf '██'; else printf '█'; fi
        elif (( scale == 2 )); then
          printf '  '
        else
          printf ' '
        fi
      done
      printf '%b' "$C_RESET"
      (( g < ${#glyphs[@]} - 1 )) && printf '  '
    done
    printf '\n'
  done

  printf '\n'
  printf '%b%*sREMOTE LINUX DESKTOP DEPLOYMENT%b\n' "$C_WHITE$C_BOLD" "$(( (term_cols - 31) / 2 > 0 ? (term_cols - 31) / 2 : 0 ))" '' "$C_RESET"
  printf '%b%*sLOCAL GUI  •  REMOTE SSH  •  DOCKER / PODMAN%b\n' "$C_SKY" "$(( (term_cols - 42) / 2 > 0 ? (term_cols - 42) / 2 : 0 ))" '' "$C_RESET"
  printf '\n%bBULUTOS %s%b  Stable desktop installer\n' "$C_BOLD" "$VERSION" "$C_RESET"
  printf '%bLocal GUI  |  Remote deployment  |  Backups  |  Diagnostics%b\n\n' "$C_DIM" "$C_RESET"
}

# Arrow-key menu with numeric fallback for pipes/non-interactive terminals.
menu_select() {
  local prompt="$1"; shift
  local -a options=("$@")
  local selected=0 key rest i total=${#options[@]} answer tty_fd
  (( total > 0 )) || return 1

  # Open the controlling terminal first. Testing only -r /dev/tty is not
  # sufficient in containers, IDE terminals, or detached sessions where the
  # device node exists but there is no controlling terminal.
  tty_fd=''
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]]; then
    if ! { exec {tty_fd}<>/dev/tty; } 2>/dev/null; then
      tty_fd=''
    fi
  fi

  # Non-interactive fallback: keep the installer usable from basic terminals,
  # redirected sessions, and automated smoke tests.
  if [[ -z "$tty_fd" ]]; then
    printf '\n%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET"
    for i in "${!options[@]}"; do
      printf '  %b%2d)%b %s\n' "$C_DIM" "$((i+1))" "$C_RESET" "${options[$i]}"
    done
    printf 'Choose an option [1-%d] (or Q to cancel): ' "$total"
    IFS= read -r answer || return 1
    [[ "$answer" =~ ^[0-9]+$ ]] || return 1
    (( answer >= 1 && answer <= total )) || return 1
    MENU_RESULT=$((answer-1))
    return 0
  fi

  # Keep a stable screen anchor rather than moving the cursor up by a guessed
  # number of lines. The old line-count redraw broke when options wrapped in a
  # narrow terminal or when font/terminal dimensions changed.
  MENU_CURSOR_HIDDEN=1
  printf '\033[?25l' >&"$tty_fd"
  while true; do
    printf '\033[s' >&"$tty_fd"
    printf '%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET" >&"$tty_fd"
    for i in "${!options[@]}"; do
      if (( i == selected )); then
        printf '  %b❯ %s%b\n' "$C_BLUE$C_BOLD" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      else
        printf '    %b%s%b\n' "$C_DIM" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      fi
    done
    printf '%b  Use ↑/↓ or W/S, Enter to select, Q to go back%b' "$C_DIM" "$C_RESET" >&"$tty_fd"

    key=''
    if ! IFS= read -r -s -n1 -u "$tty_fd" key; then
      printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
      MENU_CURSOR_HIDDEN=0
      exec {tty_fd}>&-
      return 1
    fi
    case "$key" in
      ''|$'\n'|$'\r')
        MENU_RESULT=$selected
        printf '\033[u\033[J\033[?25h' >&"$tty_fd"
        printf '  %bSelected:%b %s\n\n' "$C_GREEN" "$C_RESET" "${options[$selected]}" >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 0
        ;;
      $'\x1b')
        rest=''
        IFS= read -r -s -n2 -t 0.25 -u "$tty_fd" rest || true
        case "$rest" in
          '[A'|OA) (( selected > 0 )) && ((selected--)) || true ;;
          '[B'|OB) (( selected < total-1 )) && ((selected++)) || true ;;
          '[H'|'[1~') selected=0 ;;
          '[F'|'[4~') selected=$((total-1)) ;;
        esac
        ;;
      w|W|k|K) (( selected > 0 )) && ((selected--)) || true ;;
      s|S|j|J) (( selected < total-1 )) && ((selected++)) || true ;;
      q|Q)
        printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 1
        ;;
    esac
    # Restore the exact anchor and clear everything below it before drawing
    # again. This works even if a long menu row wrapped onto extra lines.
    printf '\033[u\033[J' >&"$tty_fd"
  done
}

ask_default() {
  local prompt="$1" default="$2" value
  printf '%s [%s]: ' "$prompt" "$default" >&2
  read -r value || return 1
  printf '%s' "${value:-$default}"
}

ask_yes_no() {
  local prompt="$1" default_yes="${2:-yes}"
  if [[ "$default_yes" == yes ]]; then
    menu_select "$prompt" 'Yes' 'No' || return 1
    [[ "$MENU_RESULT" -eq 0 ]]
  else
    menu_select "$prompt" 'No' 'Yes' || return 1
    [[ "$MENU_RESULT" -eq 1 ]]
  fi
}

valid_port() {
  [[ "$1" =~ ^[0-9]{1,5}$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

valid_login_user() {
  [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9._-]*\$?$ ]]
}

valid_host() {
  [[ -n "$1" && "$1" =~ ^[A-Za-z0-9.-]+$ && "$1" != .* && "$1" != *..* ]]
}

root_run() {
  if (( EUID == 0 )); then
    "$@"
  else
    sudo "$@"
  fi
}

load_os_info() {
  [[ -r /etc/os-release ]] || die 'Cannot read /etc/os-release; this script requires a supported Linux distribution.'
  # shellcheck disable=SC1091
  . /etc/os-release
  OS_ID="${ID:-unknown}"
  OS_ID_LIKE="${ID_LIKE:-}"
  OS_PRETTY="${PRETTY_NAME:-$OS_ID}"
  case " $OS_ID $OS_ID_LIKE " in
    *' fedora '*) OS_FAMILY='fedora' ;;
    *' arch '*) OS_FAMILY='arch' ;;
    *' debian '*) OS_FAMILY='debian' ;;
    *) OS_FAMILY='' ;;
  esac
}

check_local_platform() {
  load_os_info
  case "$OS_FAMILY" in
    fedora|arch|debian) ;;
    *)
      log_error "Local GUI installation is supported on Fedora, Arch Linux, and Debian (including their close derivatives)."
      log_error "Detected: ${OS_PRETTY} (ID=${OS_ID}, ID_LIKE=${OS_ID_LIKE:-none})"
      return 1
      ;;
  esac
  log_ok "Supported local system detected: $OS_PRETTY"
}

choose_engine() {
  menu_select 'Choose the container engine:' \
    'Docker Engine (recommended)' \
    'Podman' || return 1
  if (( MENU_RESULT == 0 )); then ENGINE='docker'; else ENGINE='podman'; fi
}

choose_bulutos_image() {
  menu_select 'Choose the Linux base distribution for the desktop:' \
    'Debian (stable, recommended)' 'Ubuntu' 'Fedora' 'Arch Linux' 'Alpine (lightweight)' || return 1
  case "$MENU_RESULT" in
    0) DISTRO='debian' ;;
    1) DISTRO='ubuntu' ;;
    2) DISTRO='fedora' ;;
    3) DISTRO='arch' ;;
    4) DISTRO='alpine' ;;
  esac

  menu_select 'Choose a desktop look and workflow:' \
    'Windows-inspired (KDE Plasma, familiar taskbar)' \
    'macOS-inspired (KDE Plasma, light palette)' \
    'Modern Linux (XFCE, recommended)' \
    'Classic Linux (MATE)' \
    'Keyboard-driven (i3)' \
    'Choose desktop environment manually' || return 1
  case "$MENU_RESULT" in
    0) DESKTOP='kde'; DESKTOP_PROFILE='windows'; PROFILE_LABEL='Windows-inspired KDE' ;;
    1) DESKTOP='kde'; DESKTOP_PROFILE='macos'; PROFILE_LABEL='macOS-inspired KDE' ;;
    2) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Modern XFCE' ;;
    3) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Classic MATE' ;;
    4) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='Minimal i3' ;;
    5)
      local -a desktop_options=('KDE Plasma' 'XFCE' 'MATE' 'i3')
      [[ "$DISTRO" == ubuntu ]] && desktop_options+=('LXQt (Ubuntu only)')
      menu_select 'Choose a desktop environment:' "${desktop_options[@]}" || return 1
      case "$MENU_RESULT" in
        0) DESKTOP='kde'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='KDE Plasma' ;;
        1) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='XFCE' ;;
        2) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='MATE' ;;
        3) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='i3' ;;
        4) DESKTOP='lxqt'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='LXQt' ;;
      esac
      ;;
  esac
  IMAGE="___UPSTREAM_bulutos_IMAGE___:${DISTRO}-${DESKTOP}"

  menu_select 'Choose shared memory size (desktop browser stability):' \
    'Balanced - 1 GB (recommended)' 'Performance - 2 GB' 'Low memory - 768 MB' || return 1
  case "$MENU_RESULT" in
    0) SHM_SIZE='1gb' ;;
    1) SHM_SIZE='2gb' ;;
    2) SHM_SIZE='768m' ;;
  esac
  log_ok "Selected image: $IMAGE"
  log_info "Appearance: $PROFILE_LABEL | Shared memory: $SHM_SIZE"
}

collect_bulutos_settings() {
  local confirm_password
  AUTH_USER="$(ask_default 'Bulut OS login username' 'bulutos')" || return 1
  valid_login_user "$AUTH_USER" || { log_error 'Username may contain letters, numbers, dot, underscore, and hyphen.'; return 1; }
  BULUTOS_PORT="$(ask_default 'Bulut OS HTTPS port' '3001')" || return 1
  valid_port "$BULUTOS_PORT" || { log_error 'Invalid TCP port.'; return 1; }
  TZ_VALUE="$(ask_default 'Timezone (e.g. Europe/Istanbul)' 'Europe/Istanbul')" || return 1
  [[ "$TZ_VALUE" =~ ^[A-Za-z0-9_+./-]+$ ]] || { log_error 'Invalid timezone format.'; return 1; }

  while true; do
    printf 'Bulut OS password (minimum 8 characters): '
    IFS= read -rs BULUTOS_PASSWORD || return 1
    printf '\nConfirm Bulut OS password: '
    IFS= read -rs confirm_password || return 1
    printf '\n'
    (( ${#BULUTOS_PASSWORD} >= 8 )) || { log_warn 'Use a password with at least 8 characters.'; continue; }
    [[ "$BULUTOS_PASSWORD" == "$confirm_password" ]] || { log_warn 'Passwords do not match. Try again.'; continue; }
    break
  done
  unset confirm_password
}

write_config_file() {
  local file="$1" base="$2" bind="$3" port="$4" browser_host="$5" puid="$6" pgid="$7"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$port"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$base"
    printf 'BIND_ADDRESS=%q\n' "$bind"
    printf 'BROWSER_HOST=%q\n' "$browser_host"
    printf 'PUID=%q\n' "$puid"
    printf 'PGID=%q\n' "$pgid"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
    printf 'REPLACE_EXISTING=%q\n' "${REPLACE_EXISTING:-no}"
  } > "$file"
  chmod 600 "$file"
}

# ------------------------ Package installation -----------------------------
install_engine_packages() {
  local engine="$1" family="${2:-}" manager=''
  if command -v apt-get >/dev/null 2>&1; then manager='apt'
  elif command -v dnf >/dev/null 2>&1; then manager='dnf'
  elif command -v yum >/dev/null 2>&1; then manager='yum'
  elif command -v pacman >/dev/null 2>&1; then manager='pacman'
  elif command -v zypper >/dev/null 2>&1; then manager='zypper'
  elif command -v apk >/dev/null 2>&1; then manager='apk'
  fi
  [[ -n "$manager" ]] || { log_error 'No supported package manager found (apt, dnf, yum, pacman, zypper, apk).'; return 1; }

  if [[ "$engine" == docker ]] && command -v docker >/dev/null 2>&1; then
    log_ok 'Docker is already installed.'
    return 0
  fi
  if [[ "$engine" == podman ]] && command -v podman >/dev/null 2>&1; then
    log_ok 'Podman is already installed.'
    return 0
  fi

  log_info "Installing $engine using $manager..."
  case "$engine:$manager" in
    docker:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y docker.io
      ;;
    docker:dnf)
      root_run dnf install -y moby-engine docker-cli || {
        log_warn 'Fedora repository package installation failed; trying the official Docker repository.'
        root_run dnf install -y dnf-plugins-core
        root_run dnf config-manager addrepo --from-repofile=https://download.docker.com/linux/fedora/docker-ce.repo
        root_run dnf install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
      }
      ;;
    docker:yum)
      root_run yum install -y docker || return 1
      ;;
    docker:pacman)
      root_run pacman -Sy --needed --noconfirm docker
      ;;
    docker:zypper)
      root_run zypper --non-interactive install docker
      ;;
    docker:apk)
      root_run apk add docker
      ;;
    podman:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y podman
      ;;
    podman:dnf)
      root_run dnf install -y podman
      ;;
    podman:yum)
      root_run yum install -y podman
      ;;
    podman:pacman)
      root_run pacman -Sy --needed --noconfirm podman
      ;;
    podman:zypper)
      root_run zypper --non-interactive install podman
      ;;
    podman:apk)
      root_run apk add podman
      ;;
    *) log_error "Unsupported engine/package manager pair: $engine/$manager"; return 1 ;;
  esac

  command -v "$engine" >/dev/null 2>&1 || { log_error "$engine was not found after package installation."; return 1; }
  log_ok "$engine package installation completed."
}

ensure_docker_running() {
  # Avoid calling systemctl in containers/chroots where the binary exists but
  # systemd is not PID 1. If the daemon is already reachable, use it as-is.
  if root_run docker info >/dev/null 2>&1; then
    if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
      root_run systemctl enable docker >/dev/null 2>&1 || log_warn 'Could not enable docker.service for startup at boot.'
    fi
    return 0
  fi

  if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
    root_run systemctl enable --now docker || root_run systemctl start docker || return 1
  elif command -v service >/dev/null 2>&1; then
    root_run service docker start || return 1
  else
    log_error 'Docker is installed, but no working systemd/service manager is available to start it.'
    return 1
  fi
  root_run docker info >/dev/null 2>&1 || { log_error 'Docker daemon is not responding. Check the docker service and its logs.'; return 1; }
}

start_engine() {
  local engine="$1"
  if [[ "$engine" == docker ]]; then
    ensure_docker_running || return 1
  else
    root_run podman info >/dev/null 2>&1 || { log_error 'Podman is installed but podman info failed.'; return 1; }
  fi
  log_ok "$engine is ready."
}

# -------------------------- Container runtime -------------------------------
container_exists() {
  local engine="$1" name="$2"
  root_run "$engine" container inspect "$name" >/dev/null 2>&1
}

port_is_busy() {
  local bind="$1" port="$2"
  if command -v ss >/dev/null 2>&1; then
    root_run ss -H -ltn 2>/dev/null | awk -v p=":${port}" -v b="$bind" '
      $4 ~ (p "$") { found=1 }
      END { exit !found }
    '
  else
    return 1
  fi
}

remove_podman_service() {
  local service_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  if command -v systemctl >/dev/null 2>&1; then
    root_run systemctl disable --now bulutos-container.service >/dev/null 2>&1 || true
    root_run rm -f "$service_file"
    root_run systemctl daemon-reload >/dev/null 2>&1 || true
  fi
}

create_podman_service() {
  local unit_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  local podman_bin
  root_run install -d -m 755 "$PODMAN_UNIT_DIR"
  podman_bin="$(command -v podman)"
  if command -v systemctl >/dev/null 2>&1; then
    cat <<UNIT | root_run tee "$unit_file" >/dev/null
[Unit]
Description=BULUTOS desktop container (Podman)
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
ExecStart=${podman_bin} start --attach ${CONTAINER_NAME}
ExecStop=${podman_bin} stop --time 10 ${CONTAINER_NAME}
Restart=always
RestartSec=5
TimeoutStopSec=30

[Install]
WantedBy=multi-user.target
UNIT
    root_run chmod 644 "$unit_file"
    root_run systemctl daemon-reload
    root_run systemctl enable --now bulutos-container.service
  else
    root_run podman start "$CONTAINER_NAME"
    log_warn 'systemd is unavailable; Podman container is running, but automatic startup after reboot is not configured.'
  fi
}

check_host_resources() {
  local arch available_kb disk_kb check_path
  arch="$(uname -m)"
  case "$arch" in
    x86_64|aarch64|arm64) ;;
    *) log_error "Unsupported host architecture for official LinuxServer desktop images: $arch"; return 1 ;;
  esac
  if command -v free >/dev/null 2>&1; then
    available_kb="$(free -k | awk '/^Mem:/ {print $7}')"
    if [[ "$available_kb" =~ ^[0-9]+$ ]] && (( available_kb < 1024*1024 )); then
      log_warn 'Less than 1 GiB of currently available RAM detected. The desktop may be slow.'
    fi
  fi
  check_path="${REMOTE_BASE%/*}"
  [[ -d "$check_path" ]] || check_path="/"
  disk_kb="$(df -Pk "$check_path" 2>/dev/null | awk 'END {print $4}')"
  if [[ "$disk_kb" =~ ^[0-9]+$ ]] && (( disk_kb < 5*1024*1024 )); then
    log_error 'At least 5 GiB of free disk space is recommended before pulling a desktop image.'
    return 1
  fi
  log_ok "Host resource preflight passed ($arch)."
}

apply_desktop_profile() {
  local base="$1" profile="$2" puid="$3" pgid="$4"
  local cfg="$base/config/.config/kdeglobals"
  [[ "$profile" == windows || "$profile" == macos ]] || return 0
  root_run install -d -m 755 "$base/config/.config"
  # Seed only new configurations; never overwrite a user's customized KDE settings.
  if root_run test -e "$cfg"; then
    log_info 'Existing KDE appearance settings found; preserving them.'
    return 0
  fi
  if [[ "$profile" == windows ]]; then
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=BreezeDark
Name=Breeze Dark
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=37,41,49
ForegroundNormal=238,240,244
[Colors:View]
BackgroundNormal=28,31,38
ForegroundNormal=238,240,244
[Colors:Button]
BackgroundNormal=48,53,63
ForegroundNormal=238,240,244
[Colors:Selection]
BackgroundNormal=54,116,210
ForegroundNormal=255,255,255
KDECFG
  else
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=Breeze
Name=Breeze
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=246,247,250
ForegroundNormal=34,37,43
[Colors:View]
BackgroundNormal=255,255,255
ForegroundNormal=34,37,43
[Colors:Button]
BackgroundNormal=239,241,245
ForegroundNormal=34,37,43
[Colors:Selection]
BackgroundNormal=0,122,255
ForegroundNormal=255,255,255
KDECFG
  fi
  root_run chown "${puid}:${pgid}" "$base/config/.config" "$cfg"
  root_run chmod 644 "$cfg"
  log_ok "Applied the $PROFILE_LABEL starting appearance preset."
}

create_bulutos_container() {
  local engine="$1" image="$2" port="$3" bind="$4" auth_user="$5" tz="$6" base="$7" puid="$8" pgid="$9"
  local secret_file="$base/secrets/bulutos-password" selinux_suffix='' config_mount secret_mount
  if command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled; then
    selinux_suffix='Z'
  elif command -v getenforce >/dev/null 2>&1 && [[ "$(getenforce 2>/dev/null || true)" == Enforcing ]]; then
    selinux_suffix='Z'
  fi
  config_mount="$base/config:/config${selinux_suffix:+:$selinux_suffix}"
  secret_mount="$secret_file:/run/secrets/bulutos_password:ro${selinux_suffix:+,$selinux_suffix}"

  root_run install -d -m 755 "$base" "$base/config"
  root_run install -d -m 700 "$base/secrets"
  apply_desktop_profile "$base" "$DESKTOP_PROFILE" "$puid" "$pgid"
  # The secret directory is deliberately root-only (0700), and the secret is
  # root-readable only (0600). When this script is launched by a normal user,
  # a plain `[[ -s ... ]]` check runs without sudo and incorrectly reports the
  # valid secret as missing. Perform the existence/size check with root_run.
  if ! root_run test -s "$secret_file"; then
    log_error "Bulut OS password secret is missing or empty: $secret_file"
    return 1
  fi
  root_run chown -R "${puid}:${pgid}" "$base/config"
  root_run chmod 600 "$secret_file"

  if [[ "$engine" == docker ]]; then
    root_run docker run -d \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      --restart unless-stopped \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
  else
    remove_podman_service
    root_run podman create \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
    create_podman_service
  fi
}

wait_for_bulutos() {
  local engine="$1" port="$2" attempt
  log_info 'Waiting for the Bulut OS desktop service to become available...'
  for attempt in $(seq 1 45); do
    if root_run "$engine" container inspect "$CONTAINER_NAME" >/dev/null 2>&1; then
      local state
      state="$(root_run "$engine" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || true)"
      if [[ "$state" == running ]] && (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then
        log_ok 'Bulut OS desktop is running and accepting HTTPS connections.'
        return 0
      fi
    fi
    sleep 2
  done
  log_warn 'The container exists, but its HTTPS port did not respond within 90 seconds.'
  log_warn "Check logs with: sudo $engine logs --tail 100 $CONTAINER_NAME"
  return 1
}

write_installed_config() {
  local config_path="$1"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$BULUTOS_PORT"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$REMOTE_BASE"
    printf 'BIND_ADDRESS=%q\n' "$BIND_ADDRESS"
    printf 'BROWSER_HOST=%q\n' "$BROWSER_HOST"
    printf 'PUID=%q\n' "$PUID"
    printf 'PGID=%q\n' "$PGID"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
  } | root_run tee "$config_path" >/dev/null
  root_run chmod 600 "$config_path"
}

install_firewall_rule() {
  local port="$1"
  if command -v ufw >/dev/null 2>&1 && root_run ufw status 2>/dev/null | grep -qi active; then
    root_run ufw allow "${port}/tcp" || log_warn 'Could not add the UFW rule automatically.'
  elif command -v firewall-cmd >/dev/null 2>&1 && root_run firewall-cmd --state >/dev/null 2>&1; then
    root_run firewall-cmd --permanent --add-port="${port}/tcp" || log_warn 'Could not add the firewalld rule automatically.'
    root_run firewall-cmd --reload || true
  else
    log_info 'No active UFW/firewalld service detected. Check your provider firewall/security group manually.'
  fi
}

open_browser() {
  local url="$1"
  printf '\n%bOpen BULUTOS in your browser:%b\n  %s\n' "$C_WHITE" "$C_RESET" "$url"
  if command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$url" >/dev/null 2>&1 & disown || true
  elif command -v gio >/dev/null 2>&1; then
    gio open "$url" >/dev/null 2>&1 & disown || true
  else
    log_warn 'No desktop browser launcher (xdg-open/gio) was found. Open the URL manually.'
  fi
}

# --------------------------- Local installation ----------------------------
install_local_flow() {
  local config_path="$REMOTE_BASE/bulutos.conf" secret_path="$REMOTE_BASE/secrets/bulutos-password"
  check_local_platform || return 1
  command -v systemctl >/dev/null 2>&1 || log_warn 'systemd not detected. Docker may still work, but automatic startup may be limited.'
  if (( EUID != 0 )); then
    command -v sudo >/dev/null 2>&1 || { log_error 'sudo is required for local installation. Run as a normal user with sudo privileges.'; return 1; }
    log_info 'Checking sudo permission. Enter your computer password if requested.'
    sudo -v || return 1
  fi

  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  BIND_ADDRESS='127.0.0.1'
  BROWSER_HOST='localhost'
  PUID="${SUDO_UID:-$(id -u)}"
  PGID="${SUDO_GID:-$(id -g)}"
  if [[ "$PUID" == 0 ]]; then PUID=1000; fi
  if [[ "$PGID" == 0 ]]; then PGID=1000; fi
  OPEN_FIREWALL='no'
  REMOTE_BASE="${BULUTOS_DATA_DIR:-$DEFAULT_BASE}"

  printf '\n%bLOCAL INSTALLATION SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Computer:       %s\n  Container:      %s\n  Image:          %s\n  Appearance:     %s\n  Shared memory:  %s\n  Engine:         %s\n  HTTPS URL:      https://localhost:%s\n  Data directory: %s\n  Bind address:   127.0.0.1 (local computer only)\n' \
    "$OS_PRETTY" "$CONTAINER_NAME" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$ENGINE" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The Bulut OS desktop includes a terminal with elevated privileges inside its container. The local install binds only to 127.0.0.1.'
  ask_yes_no 'Install Bulut OS on this computer now?' 'yes' || { log_info 'Installation cancelled.'; return 0; }

  check_host_resources || return 1
  install_engine_packages "$ENGINE" "$OS_FAMILY" || return 1
  start_engine "$ENGINE" || return 1

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    ask_yes_no 'A Bulut OS container already exists. Replace it and keep the existing config directory?' 'no' || return 0
    REPLACE_EXISTING='yes'
    if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
    root_run "$ENGINE" rm -f "$CONTAINER_NAME"
  fi
  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    log_error "Local port $BULUTOS_PORT is already in use. Choose another HTTPS port."
    return 1
  fi

  root_run install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  root_run install -d -m 700 "$REMOTE_BASE/secrets"
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  root_run install -m 600 "$LOCAL_TMP_DIR/bulutos-password" "$secret_path"
  if ! root_run test -s "$secret_path"; then
    log_error "Could not securely create the Bulut OS password secret at $secret_path"
    return 1
  fi
  unset BULUTOS_PASSWORD
  write_installed_config "$config_path"

  log_info "Pulling $IMAGE..."
  root_run "$ENGINE" pull "$IMAGE" || return 1
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" || return 1
  if ! wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    log_warn "The container may still be starting. Inspect: sudo $ENGINE logs --tail 100 $CONTAINER_NAME"
  fi
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD

  log_ok 'Local Bulut OS deployment completed.'
  open_browser "https://localhost:${BULUTOS_PORT}/"
  printf 'Bulut OS username: %s\n' "$AUTH_USER"
  printf 'Bulut OS password: the one you entered during setup.\n'
  log_warn 'The first browser visit may show a self-signed certificate warning. Accept it for localhost.'
}

# ----------------------------- SSH functions -------------------------------
ssh_remote() {
  ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

ssh_remote_tty() {
  ssh -tt "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

collect_ssh_connection() {
  local privilege
  command -v ssh >/dev/null 2>&1 || { log_error 'OpenSSH client is required locally.'; return 1; }
  command -v scp >/dev/null 2>&1 || { log_error 'OpenSSH scp is required locally.'; return 1; }
  printf '\n%b[REMOTE SERVER CONNECTION]%b\n' "$C_BOLD" "$C_RESET"
  read -r -p 'Server IP address or DNS name: ' SSH_HOST || return 1
  valid_host "$SSH_HOST" || { log_error 'Enter a valid IPv4 address or DNS hostname (no URL/path).'; return 1; }
  SSH_PORT="$(ask_default 'SSH port' '22')" || return 1
  valid_port "$SSH_PORT" || { log_error 'Invalid SSH port.'; return 1; }
  read -r -p 'SSH username: ' SSH_USER || return 1
  valid_login_user "$SSH_USER" || { log_error 'Invalid SSH username.'; return 1; }
  SSH_TARGET="${SSH_USER}@${SSH_HOST}"
  SSH_OPTIONS=(
    -p "$SSH_PORT"
    -o ConnectTimeout=15
    -o ServerAliveInterval=15
    -o ServerAliveCountMax=3
    -o StrictHostKeyChecking=accept-new
    -o PreferredAuthentications=publickey,keyboard-interactive,password
    -o BatchMode=no
  )

  log_info 'Testing SSH connection. OpenSSH will prompt for the SSH password/key if needed.'
  ssh_remote 'printf "SSH connection successful.\n"' </dev/null || { log_error 'SSH connection failed.'; return 1; }
  privilege="$(ssh_remote 'if [ "$(id -u)" -eq 0 ]; then echo root; elif command -v sudo >/dev/null 2>&1; then echo sudo; else echo no-sudo; fi' </dev/null)" || return 1
  case "$privilege" in
    root) REMOTE_PRIVILEGE='root'; log_ok 'Remote account is root.' ;;
    sudo) REMOTE_PRIVILEGE='sudo'; log_info 'Remote sudo is available; sudo may prompt during installation.' ;;
    *) log_error 'Remote account must be root or have sudo installed.'; return 1 ;;
  esac
}

upload_remote_payloads() {
  local scp_options=(-P "$SSH_PORT" -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new)
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"; chmod 700 \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp "${scp_options[@]}" "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/install.conf" "$SSH_TARGET:${REMOTE_REL}/install.conf" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/bulutos-password" "$SSH_TARGET:${REMOTE_REL}/bulutos-password" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"; chmod 600 \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\"" </dev/null
}

run_remote_root_command() {
  local remote_command="$1"
  if [[ "$REMOTE_PRIVILEGE" == root ]]; then
    ssh_remote "$remote_command"
  else
    ssh_remote_tty "sudo $remote_command"
  fi
}

remove_remote_temp() {
  if [[ "$REMOTE_TMP_CREATED" == 1 && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
    REMOTE_TMP_CREATED=0
  fi
}

# ------------------------ Remote server deployment -------------------------
install_remote_flow() {
  local public_host config_file password_file remote_command
  collect_ssh_connection || return 1
  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  public_host="$(ask_default 'Public server IP/DNS for the browser URL' "$SSH_HOST")" || return 1
  valid_host "$public_host" || { log_error 'Enter a valid public IP address or DNS hostname.'; return 1; }
  BROWSER_HOST="$public_host"
  BIND_ADDRESS='0.0.0.0'
  PUID='1000'
  PGID='1000'
  REMOTE_BASE="${BULUTOS_REMOTE_BASE:-/opt/bulutos}"
  OPEN_FIREWALL='no'
  REPLACE_EXISTING='no'
  if ask_yes_no 'Replace an existing Bulut OS container named bulutos if present? Persistent /config data will be kept.' 'no'; then REPLACE_EXISTING='yes'; fi
  if ask_yes_no 'Add an allow rule to UFW/firewalld on the remote server?' 'no'; then OPEN_FIREWALL='yes'; fi

  printf '\n%bREMOTE DEPLOYMENT SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Server:       %s\n  SSH user:     %s\n  Engine:       %s\n  Container image: %s\n  Appearance:   %s\n  Shared memory: %s\n  HTTPS URL:    https://%s:%s\n  Data:         %s/config\n' \
    "$SSH_HOST" "$SSH_USER" "$ENGINE" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$BROWSER_HOST" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The desktop environment includes a terminal with passwordless sudo inside the container. Do not expose it publicly without stronger protection such as a VPN or authenticated reverse proxy.'
  ask_yes_no 'Deploy Bulut OS to the remote server now?' 'no' || { log_info 'Deployment cancelled.'; return 0; }

  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  write_config_file "$LOCAL_TMP_DIR/install.conf" "$REMOTE_BASE" "$BIND_ADDRESS" "$BULUTOS_PORT" "$BROWSER_HOST" "$PUID" "$PGID"
  upload_remote_payloads || { remove_remote_temp; log_error 'Could not upload installer files to the server.'; return 1; }

  config_file="\$HOME/${REMOTE_REL}/install.conf"
  password_file="\$HOME/${REMOTE_REL}/bulutos-password"
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --remote-install \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\""
  log_info 'Running package installation and Bulut OS deployment on the remote server...'
  if ! run_remote_root_command "$remote_command"; then
    remove_remote_temp
    rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
    unset BULUTOS_PASSWORD
    log_error 'Remote deployment failed. Check the server output above; existing data was not intentionally removed.'
    return 1
  fi
  remove_remote_temp
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD
  log_ok 'Remote Bulut OS deployment completed.'
  printf '\n%bOpen this address in your browser:%b\n  https://%s:%s/\n' "$C_WHITE" "$C_RESET" "$BROWSER_HOST" "$BULUTOS_PORT"
  printf 'Bulut OS username: %s\nBulut OS password: the one you entered during setup.\n' "$AUTH_USER"
  log_warn 'Allow TCP port 3001 (or your selected port) in the provider firewall/security group. The container uses its own self-signed HTTPS certificate.'
}

# ----------------------------- Root operations -----------------------------
root_log() { printf '[%s] %s\n' "$1" "$2"; }
root_fail() { root_log FAIL "$*" >&2; exit 1; }

root_load_config() {
  local config_path="$1"
  [[ "$(id -u)" -eq 0 ]] || root_fail 'Internal root mode must run as root.'
  [[ -r "$config_path" ]] || root_fail "Configuration file not found: $config_path"
  # shellcheck disable=SC1090
  . "$config_path"
  : "${ENGINE:?Missing ENGINE}" "${IMAGE:?Missing IMAGE}" "${BULUTOS_PORT:?Missing BULUTOS_PORT}" \
    "${AUTH_USER:?Missing AUTH_USER}" "${TZ_VALUE:?Missing TZ_VALUE}" "${REMOTE_BASE:?Missing REMOTE_BASE}"
  CONTAINER_NAME="${CONTAINER_NAME:-bulutos}"
  BIND_ADDRESS="${BIND_ADDRESS:-0.0.0.0}"
  PUID="${PUID:-1000}"
  PGID="${PGID:-1000}"
  DESKTOP_PROFILE="${DESKTOP_PROFILE:-classic}"
  SHM_SIZE="${SHM_SIZE:-1gb}"
  [[ "$SHM_SIZE" =~ ^[0-9]+(m|g)b?$ ]] || root_fail 'Invalid shared memory size.'
  [[ "$DESKTOP_PROFILE" =~ ^(windows|macos|classic|minimal)$ ]] || root_fail 'Invalid desktop profile.'
  case "$DESKTOP_PROFILE" in
    windows) PROFILE_LABEL='Windows-inspired KDE' ;;
    macos) PROFILE_LABEL='macOS-inspired KDE' ;;
    minimal) PROFILE_LABEL='Minimal desktop' ;;
    *) PROFILE_LABEL='Classic Linux desktop' ;;
  esac
  [[ "$ENGINE" == docker || "$ENGINE" == podman ]] || root_fail 'Invalid engine in configuration.'
  [[ "$IMAGE" =~ ^lscr\.io/linuxserver/bulutos:[a-z0-9-]+$ ]] || root_fail 'Invalid official LinuxServer desktop image tag.'
  valid_port "$BULUTOS_PORT" || root_fail 'Invalid Bulut OS port.'
  [[ "$BIND_ADDRESS" == 127.0.0.1 || "$BIND_ADDRESS" == 0.0.0.0 ]] || root_fail 'Invalid bind address.'
}

root_install_firewall() {
  [[ "${OPEN_FIREWALL:-no}" == yes ]] || return 0
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi active; then
    ufw allow "${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add UFW allow rule.'
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port="${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add firewalld allow rule.'
    firewall-cmd --reload || true
  else
    root_log INFO 'No active UFW/firewalld detected; configure the network firewall manually.'
  fi
}

root_deploy_from_config() {
  local config_path="$1" password_path="$2" config_owner
  root_load_config "$config_path"
  [[ -s "$password_path" ]] || root_fail 'Bulut OS password file is empty or missing.'
  check_host_resources || root_fail 'Host resource preflight failed.'
  command -v "$ENGINE" >/dev/null 2>&1 || install_engine_packages "$ENGINE" "${OS_FAMILY:-}"
  if [[ "$ENGINE" == docker ]]; then
    ensure_docker_running || root_fail 'Docker daemon is not responding or could not be started.'
  else
    podman info >/dev/null 2>&1 || root_fail 'Podman is not responding.'
  fi

  install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  install -d -m 700 "$REMOTE_BASE/secrets"
  install -m 600 "$password_path" "$REMOTE_BASE/secrets/bulutos-password"
  chown -R "${PUID}:${PGID}" "$REMOTE_BASE/config"

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    if [[ "${REPLACE_EXISTING:-no}" == yes ]]; then
      root_log INFO 'Replacing existing container while preserving /config...'
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
    else
      root_fail "Container $CONTAINER_NAME already exists. Stop it or choose a different name before installing."
    fi
  fi

  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    root_fail "TCP port $BULUTOS_PORT on $BIND_ADDRESS is already in use."
  fi
  root_log INFO "Pulling $IMAGE..."
  "$ENGINE" pull "$IMAGE"
  root_log INFO 'Creating Bulut OS container...'
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID"
  install -m 600 "$config_path" "$REMOTE_BASE/bulutos.conf"
  root_install_firewall
  wait_for_bulutos "$ENGINE" "$BULUTOS_PORT" || root_fail 'Bulut OS was created but its HTTPS port did not become ready. Inspect container logs.'
  root_log OK 'Bulut OS container has been created and is responding.'
  printf 'BULUTOS_URL=https://%s:%s/\n' "${BROWSER_HOST:-localhost}" "$BULUTOS_PORT"
}

create_config_backup() {
  local backup_dir="$REMOTE_BASE/backups" archive
  [[ -d "$REMOTE_BASE/config" ]] || { log_error "Config directory not found: $REMOTE_BASE/config"; return 1; }
  root_run install -d -m 700 "$backup_dir"
  archive="$backup_dir/bulutos-config-$(date +%Y%m%d-%H%M%S)-$$-${RANDOM:-0}.tar.gz"
  log_info 'Creating a backup of persistent Bulutos configuration...'
  if ! root_run tar --numeric-owner -czf "$archive" -C "$REMOTE_BASE" config; then
    root_run rm -f "$archive"
    log_error 'Backup failed; the original configuration was not changed.'
    return 1
  fi
  root_run chmod 600 "$archive"
  log_ok "Backup created: $archive"
  log_warn 'The backup contains desktop files and personal data. Keep it private.'
}

run_bulutos_diagnostics() {
  local state='missing' secret_path="$REMOTE_BASE/secrets/bulutos-password" config_path="$REMOTE_BASE/bulutos.conf"
  printf '\n%bBULUTOS DIAGNOSTICS%b\n' "$C_BOLD" "$C_RESET"
  printf 'Host: %s | Architecture: %s\n' "$(hostname)" "$(uname -m)"
  printf 'Data path: %s\n' "$REMOTE_BASE"
  df -h "$REMOTE_BASE" 2>/dev/null || true
  if command -v "$ENGINE" >/dev/null 2>&1; then
    log_ok "$ENGINE command is installed."
    if root_run "$ENGINE" info >/dev/null 2>&1; then log_ok "$ENGINE daemon responds."; else log_error "$ENGINE daemon is not responding."; fi
    if container_exists "$ENGINE" "$CONTAINER_NAME"; then
      state="$(root_run "$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
      printf 'Container state: %s\n' "$state"
      root_run "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$" || true
      if [[ "$state" == running ]]; then
        if (exec 3<>"/dev/tcp/127.0.0.1/$BULUTOS_PORT") 2>/dev/null; then log_ok "Local TCP port $BULUTOS_PORT accepts connections."; else log_warn "Port $BULUTOS_PORT did not respond locally."; fi
      fi
    else
      log_warn 'Bulut OS container was not found.'
    fi
  else
    log_error "$ENGINE is not installed."
  fi
  root_run test -s "$secret_path" && log_ok 'Password secret exists.' || log_error 'Password secret is missing or empty.'
  root_run test -s "$config_path" && log_ok 'Installer configuration exists.' || log_warn 'Installer configuration is missing.'
  printf '\nRecent container logs:\n'
  if command -v "$ENGINE" >/dev/null 2>&1; then root_run "$ENGINE" logs --tail 60 "$CONTAINER_NAME" 2>&1 || true; fi
}

safe_update_container() {
  local rollback_name="${CONTAINER_NAME}.rollback.$(date +%s).$$" old_exists=0 old_state
  "$ENGINE" pull "$IMAGE" || root_fail 'Could not download the new desktop image; the current container was left unchanged.'
  create_config_backup || root_fail 'Automatic config backup failed; update was cancelled.'

  if [[ "$ENGINE" == podman ]]; then
    remove_podman_service
  fi
  old_state="$("$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
  if [[ "$old_state" == running ]]; then
    "$ENGINE" stop "$CONTAINER_NAME" >/dev/null || root_fail 'Could not stop the current desktop; update cancelled.'
  fi
  if ! "$ENGINE" rename "$CONTAINER_NAME" "$rollback_name"; then
    [[ "$old_state" != running ]] || "$ENGINE" start "$CONTAINER_NAME" >/dev/null 2>&1 || true
    root_fail 'Could not stage the current container for rollback; the current desktop was restarted if it had been running.'
  fi
  old_exists=1

  if create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" \
      && wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    "$ENGINE" rm -f "$rollback_name" || log_warn "Old rollback container remains as $rollback_name."
    log_ok 'Bulut OS update completed successfully.'
    return 0
  fi

  log_error 'The updated container did not start correctly. Restoring the previous container...'
  if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
  "$ENGINE" rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
  if (( old_exists )); then
    if ! "$ENGINE" rename "$rollback_name" "$CONTAINER_NAME"; then
      "$ENGINE" start "$rollback_name" >/dev/null 2>&1 || true
      root_fail "Automatic rename rollback failed. Previous container remains named $rollback_name; it was started when possible."
    fi
    if [[ "$ENGINE" == podman ]]; then
      create_podman_service || root_fail 'Previous container was restored but its Podman service could not be enabled.'
    else
      "$ENGINE" start "$CONTAINER_NAME" || root_fail 'Previous container was restored but could not be started.'
    fi
  fi
  root_fail 'Update failed. Previous container restored; config backup retained.'
}

root_manage() {
  local action="$1" config_path="$2"
  root_load_config "$config_path"
  if ! container_exists "$ENGINE" "$CONTAINER_NAME"; then
    case "$action" in
      diagnose|backup) ;;
      *) root_fail "Container $CONTAINER_NAME does not exist on this system." ;;
    esac
  fi
  case "$action" in
    status)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl --no-pager --full status bulutos-container.service || true; fi
      "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$"
      ;;
    logs)
      "$ENGINE" logs --tail 120 "$CONTAINER_NAME"
      ;;
    restart)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl restart bulutos-container.service
      else "$ENGINE" restart "$CONTAINER_NAME"; fi
      ;;
    stop)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl stop bulutos-container.service
      else "$ENGINE" stop "$CONTAINER_NAME"; fi
      ;;
    start)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl start bulutos-container.service
      else "$ENGINE" start "$CONTAINER_NAME"; fi
      ;;
    backup)
      create_config_backup
      ;;
    diagnose)
      run_bulutos_diagnostics
      ;;
    update)
      safe_update_container
      ;;
    remove)
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
      root_log OK 'Container removed. Persistent configuration and password files were kept.'
      ;;
    *) root_fail "Unknown management action: $action" ;;
  esac
}

# ----------------------------- Management UI -------------------------------
MANAGE_ACTION=''
choose_manage_action() {
  menu_select 'BULUTOS CONTROL CENTER - choose an action:' \
    'Overview / status' \
    'View recent logs' \
    'Restart desktop' \
    'Stop desktop' \
    'Start desktop' \
    'Create a config backup' \
    'Run diagnostics and view logs' \
    'Update image (automatic backup first)' \
    'Remove container (keep personal data)' \
    'Return to main menu' || return 1
  case "$MENU_RESULT" in
    0) MANAGE_ACTION='status' ;;
    1) MANAGE_ACTION='logs' ;;
    2) MANAGE_ACTION='restart' ;;
    3) MANAGE_ACTION='stop' ;;
    4) MANAGE_ACTION='start' ;;
    5) MANAGE_ACTION='backup' ;;
    6) MANAGE_ACTION='diagnose' ;;
    7) MANAGE_ACTION='update' ;;
    8) MANAGE_ACTION='remove' ;;
    *) MANAGE_ACTION='back' ;;
  esac
}

local_manage_flow() {
  local action
  [[ -f "$REMOTE_BASE/bulutos.conf" ]] || { log_error "Local BULUTOS config was not found at $REMOTE_BASE/bulutos.conf"; return 1; }
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  root_run bash "$SCRIPT_PATH" --root-manage "$action" "$REMOTE_BASE/bulutos.conf"
}

remote_manage_flow() {
  local action remote_command remote_config
  collect_ssh_connection || return 1
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the remote Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  remote_config="$(ask_default 'Remote Bulut OS config file' '/opt/bulutos/bulutos.conf')" || return 1
  [[ "$remote_config" =~ ^/[A-Za-z0-9._/-]+$ && ! "$remote_config" =~ (^|/)\.\.(/|$) ]] || { log_error 'Use an absolute remote config path with only letters, numbers, dots, underscores, slashes, and hyphens; .. components are not allowed.'; return 1; }
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp -P "$SSH_PORT" -o StrictHostKeyChecking=accept-new "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"" </dev/null || return 1
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --root-manage $action \"$remote_config\""
  run_remote_root_command "$remote_command"
  remove_remote_temp
}

# ------------------------------ Entry point ---------------------------------
show_help() {
  cat <<HELP
BULUTOS ${VERSION}

Usage:
  ./bulutos.sh                 Open the interactive installer
  ./bulutos.sh --help          Show this help
  ./bulutos.sh --version       Show version

Main features:
  - Install Bulut OS locally on Debian, Fedora, Arch Linux, and close derivatives.
  - Open the Bulut OS desktop GUI automatically in the local browser.
  - Deploy Bulut OS to another Linux server over SSH.
  - Official Alpine, Ubuntu, Debian, Fedora, and Arch Linux desktop images.
  - KDE, XFCE, MATE, i3, and Ubuntu LXQt desktop choices.
  - Windows-inspired and macOS-inspired KDE appearance presets.
  - Config backups, host resource preflight, and diagnostics.
  - Local installation binds to 127.0.0.1 only.

Note:
  Windows/macOS presets are Linux desktop appearance profiles, not Windows/macOS OS installs.
  Actual Windows/macOS machines must be provided separately and accessed with a remote desktop client.
HELP
}

main() {
  case "${1:-}" in
    --remote-install)
      [[ $# -eq 3 ]] || die 'Usage: --remote-install CONFIG_FILE PASSWORD_FILE'
      root_deploy_from_config "$2" "$3"
      return
      ;;
    --root-manage)
      [[ $# -eq 3 ]] || die 'Usage: --root-manage ACTION CONFIG_FILE'
      root_manage "$2" "$3"
      return
      ;;
    --help|-h) show_help; return ;;
    --version) printf '%s\n' "$VERSION"; return ;;
    --) shift ;;
    '') ;;
    *) die "Unknown argument: $1 (try --help)" ;;
  esac

  banner
  printf 'Choose local installation to open the desktop GUI on this computer,\n'
  printf 'or SSH deployment to install Bulut OS on a different Linux server.\n'
  printf 'The installer is one Bash file; Python and separate remote scripts are not required.\n\n'
  command -v bash >/dev/null 2>&1 || die 'Bash is required.'
  [[ -r "$SCRIPT_PATH" ]] || die 'Could not locate the running bulutos.sh file.'

  while true; do
    menu_select 'BULUTOS - DEPLOYMENT CENTER' \
      'Install on this computer  |  Open a local desktop GUI' \
      'Deploy to another server  |  SSH connection' \
      'Manage local desktop  |  Backups and diagnostics' \
      'Manage remote desktop  |  SSH connection' \
      'Exit BULUTOS' || return 1
    case "$MENU_RESULT" in
      0) install_local_flow || log_error 'Local installation did not complete.' ;;
      1) install_remote_flow || log_error 'Remote installation did not complete.' ;;
      2) local_manage_flow || log_error 'Local management action did not complete.' ;;
      3) remote_manage_flow || log_error 'Remote management action did not complete.' ;;
      4) printf 'Goodbye.\n'; return 0 ;;
    esac
    printf '\nPress Enter to return to the main menu... '
    read -r _ || true
    banner
  done
}

SCRIPT_PATH="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/$(basename -- "${BASH_SOURCE[0]}")"
main "$@"\\033[38;5;82m'
  C_WHITE=
else
  C_BLUE='' C_SKY='' C_PALE='' C_WHITE='' C_GREEN='' C_YELLOW='' C_RED='' C_DIM='' C_BOLD='' C_RESET=''
fi
MENU_CURSOR_HIDDEN=0

restore_terminal_ui() {
  if [[ "$MENU_CURSOR_HIDDEN" == 1 ]]; then
    printf '\033[?25h%b' "$C_RESET" >/dev/tty 2>/dev/null || true
    MENU_CURSOR_HIDDEN=0
  fi
}

log_info()  { printf '%b[INFO]%b %s\n' "$C_SKY" "$C_RESET" "$*"; }
log_ok()    { printf '%b[ OK ]%b %s\n' "$C_GREEN" "$C_RESET" "$*"; }
log_warn()  { printf '%b[WARN]%b %s\n' "$C_YELLOW" "$C_RESET" "$*"; }
log_error() { printf '%b[FAIL]%b %s\n' "$C_RED" "$C_RESET" "$*" >&2; }
die()       { log_error "$*"; exit 1; }

cleanup() {
  local status=$?
  restore_terminal_ui
  if [[ "$REMOTE_TMP_CREATED" == "1" && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
  fi
  if [[ -n "$LOCAL_TMP_DIR" && -d "$LOCAL_TMP_DIR" ]]; then
    rm -rf -- "$LOCAL_TMP_DIR"
  fi
  unset BULUTOS_PASSWORD 2>/dev/null || true
  return "$status"
}
trap cleanup EXIT

banner() {
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]] && command -v clear >/dev/null 2>&1; then
    clear 2>/dev/null || printf '\033[2J\033[H'
  fi

  # Large 5x7 BULUTOS lettering, inspired by the original reference image.
  # It is rendered internally so no FIGlet/font package is required.
  local -a glyphs=(
    '10001/10001/10101/10101/10101/10101/01010'  # W
    '11111/10000/10000/11110/10000/10000/11111'  # E
    '11110/10001/10001/11110/10001/10001/11110'  # B
    '11111/00100/00100/00100/00100/00100/00100'  # T
    '01110/10001/10001/10001/10001/10001/01110'  # O
    '11110/10001/10001/11110/10000/10000/10000'  # P
  )
  local -a gradient=("$C_BLUE" "$C_BLUE" "$C_SKY" "$C_PALE" "$C_WHITE" "$C_WHITE")
  local -a glyph_rows=()
  local term_cols="${COLUMNS:-80}" scale=2 logo_width pad row g col bit

  if [[ -t 1 ]] && command -v tput >/dev/null 2>&1; then
    term_cols="$(tput cols 2>/dev/null || printf '80')"
  fi
  [[ "$term_cols" =~ ^[0-9]+$ ]] || term_cols=80
  # Keep the logo on one line even in narrow terminal windows.
  (( term_cols >= 76 )) || scale=1
  logo_width=$(( (5 * scale + 2) * 6 - 2 ))
  pad=$(( (term_cols - logo_width) / 2 ))
  (( pad >= 0 )) || pad=0

  for ((row=0; row<7; row++)); do
    printf '%*s' "$pad" ''
    for ((g=0; g<${#glyphs[@]}; g++)); do
      IFS='/' read -r -a glyph_rows <<< "${glyphs[$g]}"
      printf '%b' "${gradient[$g]}$C_BOLD"
      for ((col=0; col<5; col++)); do
        bit="${glyph_rows[$row]:$col:1}"
        if [[ "$bit" == 1 ]]; then
          if (( scale == 2 )); then printf '██'; else printf '█'; fi
        elif (( scale == 2 )); then
          printf '  '
        else
          printf ' '
        fi
      done
      printf '%b' "$C_RESET"
      (( g < ${#glyphs[@]} - 1 )) && printf '  '
    done
    printf '\n'
  done

  printf '\n'
  printf '%b%*sREMOTE LINUX DESKTOP DEPLOYMENT%b\n' "$C_WHITE$C_BOLD" "$(( (term_cols - 31) / 2 > 0 ? (term_cols - 31) / 2 : 0 ))" '' "$C_RESET"
  printf '%b%*sLOCAL GUI  •  REMOTE SSH  •  DOCKER / PODMAN%b\n' "$C_SKY" "$(( (term_cols - 42) / 2 > 0 ? (term_cols - 42) / 2 : 0 ))" '' "$C_RESET"
  printf '\n%bBULUTOS %s%b  Stable desktop installer\n' "$C_BOLD" "$VERSION" "$C_RESET"
  printf '%bLocal GUI  |  Remote deployment  |  Backups  |  Diagnostics%b\n\n' "$C_DIM" "$C_RESET"
}

# Arrow-key menu with numeric fallback for pipes/non-interactive terminals.
menu_select() {
  local prompt="$1"; shift
  local -a options=("$@")
  local selected=0 key rest i total=${#options[@]} answer tty_fd
  (( total > 0 )) || return 1

  # Open the controlling terminal first. Testing only -r /dev/tty is not
  # sufficient in containers, IDE terminals, or detached sessions where the
  # device node exists but there is no controlling terminal.
  tty_fd=''
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]]; then
    if ! { exec {tty_fd}<>/dev/tty; } 2>/dev/null; then
      tty_fd=''
    fi
  fi

  # Non-interactive fallback: keep the installer usable from basic terminals,
  # redirected sessions, and automated smoke tests.
  if [[ -z "$tty_fd" ]]; then
    printf '\n%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET"
    for i in "${!options[@]}"; do
      printf '  %b%2d)%b %s\n' "$C_DIM" "$((i+1))" "$C_RESET" "${options[$i]}"
    done
    printf 'Choose an option [1-%d] (or Q to cancel): ' "$total"
    IFS= read -r answer || return 1
    [[ "$answer" =~ ^[0-9]+$ ]] || return 1
    (( answer >= 1 && answer <= total )) || return 1
    MENU_RESULT=$((answer-1))
    return 0
  fi

  # Keep a stable screen anchor rather than moving the cursor up by a guessed
  # number of lines. The old line-count redraw broke when options wrapped in a
  # narrow terminal or when font/terminal dimensions changed.
  MENU_CURSOR_HIDDEN=1
  printf '\033[?25l' >&"$tty_fd"
  while true; do
    printf '\033[s' >&"$tty_fd"
    printf '%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET" >&"$tty_fd"
    for i in "${!options[@]}"; do
      if (( i == selected )); then
        printf '  %b❯ %s%b\n' "$C_BLUE$C_BOLD" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      else
        printf '    %b%s%b\n' "$C_DIM" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      fi
    done
    printf '%b  Use ↑/↓ or W/S, Enter to select, Q to go back%b' "$C_DIM" "$C_RESET" >&"$tty_fd"

    key=''
    if ! IFS= read -r -s -n1 -u "$tty_fd" key; then
      printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
      MENU_CURSOR_HIDDEN=0
      exec {tty_fd}>&-
      return 1
    fi
    case "$key" in
      ''|$'\n'|$'\r')
        MENU_RESULT=$selected
        printf '\033[u\033[J\033[?25h' >&"$tty_fd"
        printf '  %bSelected:%b %s\n\n' "$C_GREEN" "$C_RESET" "${options[$selected]}" >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 0
        ;;
      $'\x1b')
        rest=''
        IFS= read -r -s -n2 -t 0.25 -u "$tty_fd" rest || true
        case "$rest" in
          '[A'|OA) (( selected > 0 )) && ((selected--)) || true ;;
          '[B'|OB) (( selected < total-1 )) && ((selected++)) || true ;;
          '[H'|'[1~') selected=0 ;;
          '[F'|'[4~') selected=$((total-1)) ;;
        esac
        ;;
      w|W|k|K) (( selected > 0 )) && ((selected--)) || true ;;
      s|S|j|J) (( selected < total-1 )) && ((selected++)) || true ;;
      q|Q)
        printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 1
        ;;
    esac
    # Restore the exact anchor and clear everything below it before drawing
    # again. This works even if a long menu row wrapped onto extra lines.
    printf '\033[u\033[J' >&"$tty_fd"
  done
}

ask_default() {
  local prompt="$1" default="$2" value
  printf '%s [%s]: ' "$prompt" "$default" >&2
  read -r value || return 1
  printf '%s' "${value:-$default}"
}

ask_yes_no() {
  local prompt="$1" default_yes="${2:-yes}"
  if [[ "$default_yes" == yes ]]; then
    menu_select "$prompt" 'Yes' 'No' || return 1
    [[ "$MENU_RESULT" -eq 0 ]]
  else
    menu_select "$prompt" 'No' 'Yes' || return 1
    [[ "$MENU_RESULT" -eq 1 ]]
  fi
}

valid_port() {
  [[ "$1" =~ ^[0-9]{1,5}$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

valid_login_user() {
  [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9._-]*\$?$ ]]
}

valid_host() {
  [[ -n "$1" && "$1" =~ ^[A-Za-z0-9.-]+$ && "$1" != .* && "$1" != *..* ]]
}

root_run() {
  if (( EUID == 0 )); then
    "$@"
  else
    sudo "$@"
  fi
}

load_os_info() {
  [[ -r /etc/os-release ]] || die 'Cannot read /etc/os-release; this script requires a supported Linux distribution.'
  # shellcheck disable=SC1091
  . /etc/os-release
  OS_ID="${ID:-unknown}"
  OS_ID_LIKE="${ID_LIKE:-}"
  OS_PRETTY="${PRETTY_NAME:-$OS_ID}"
  case " $OS_ID $OS_ID_LIKE " in
    *' fedora '*) OS_FAMILY='fedora' ;;
    *' arch '*) OS_FAMILY='arch' ;;
    *' debian '*) OS_FAMILY='debian' ;;
    *) OS_FAMILY='' ;;
  esac
}

check_local_platform() {
  load_os_info
  case "$OS_FAMILY" in
    fedora|arch|debian) ;;
    *)
      log_error "Local GUI installation is supported on Fedora, Arch Linux, and Debian (including their close derivatives)."
      log_error "Detected: ${OS_PRETTY} (ID=${OS_ID}, ID_LIKE=${OS_ID_LIKE:-none})"
      return 1
      ;;
  esac
  log_ok "Supported local system detected: $OS_PRETTY"
}

choose_engine() {
  menu_select 'Choose the container engine:' \
    'Docker Engine (recommended)' \
    'Podman' || return 1
  if (( MENU_RESULT == 0 )); then ENGINE='docker'; else ENGINE='podman'; fi
}

choose_bulutos_image() {
  menu_select 'Choose the Linux base distribution for the desktop:' \
    'Debian (stable, recommended)' 'Ubuntu' 'Fedora' 'Arch Linux' 'Alpine (lightweight)' || return 1
  case "$MENU_RESULT" in
    0) DISTRO='debian' ;;
    1) DISTRO='ubuntu' ;;
    2) DISTRO='fedora' ;;
    3) DISTRO='arch' ;;
    4) DISTRO='alpine' ;;
  esac

  menu_select 'Choose a desktop look and workflow:' \
    'Windows-inspired (KDE Plasma, familiar taskbar)' \
    'macOS-inspired (KDE Plasma, light palette)' \
    'Modern Linux (XFCE, recommended)' \
    'Classic Linux (MATE)' \
    'Keyboard-driven (i3)' \
    'Choose desktop environment manually' || return 1
  case "$MENU_RESULT" in
    0) DESKTOP='kde'; DESKTOP_PROFILE='windows'; PROFILE_LABEL='Windows-inspired KDE' ;;
    1) DESKTOP='kde'; DESKTOP_PROFILE='macos'; PROFILE_LABEL='macOS-inspired KDE' ;;
    2) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Modern XFCE' ;;
    3) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Classic MATE' ;;
    4) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='Minimal i3' ;;
    5)
      local -a desktop_options=('KDE Plasma' 'XFCE' 'MATE' 'i3')
      [[ "$DISTRO" == ubuntu ]] && desktop_options+=('LXQt (Ubuntu only)')
      menu_select 'Choose a desktop environment:' "${desktop_options[@]}" || return 1
      case "$MENU_RESULT" in
        0) DESKTOP='kde'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='KDE Plasma' ;;
        1) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='XFCE' ;;
        2) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='MATE' ;;
        3) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='i3' ;;
        4) DESKTOP='lxqt'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='LXQt' ;;
      esac
      ;;
  esac
  IMAGE="___UPSTREAM_bulutos_IMAGE___:${DISTRO}-${DESKTOP}"

  menu_select 'Choose shared memory size (desktop browser stability):' \
    'Balanced - 1 GB (recommended)' 'Performance - 2 GB' 'Low memory - 768 MB' || return 1
  case "$MENU_RESULT" in
    0) SHM_SIZE='1gb' ;;
    1) SHM_SIZE='2gb' ;;
    2) SHM_SIZE='768m' ;;
  esac
  log_ok "Selected image: $IMAGE"
  log_info "Appearance: $PROFILE_LABEL | Shared memory: $SHM_SIZE"
}

collect_bulutos_settings() {
  local confirm_password
  AUTH_USER="$(ask_default 'Bulut OS login username' 'bulutos')" || return 1
  valid_login_user "$AUTH_USER" || { log_error 'Username may contain letters, numbers, dot, underscore, and hyphen.'; return 1; }
  BULUTOS_PORT="$(ask_default 'Bulut OS HTTPS port' '3001')" || return 1
  valid_port "$BULUTOS_PORT" || { log_error 'Invalid TCP port.'; return 1; }
  TZ_VALUE="$(ask_default 'Timezone (e.g. Europe/Istanbul)' 'Europe/Istanbul')" || return 1
  [[ "$TZ_VALUE" =~ ^[A-Za-z0-9_+./-]+$ ]] || { log_error 'Invalid timezone format.'; return 1; }

  while true; do
    printf 'Bulut OS password (minimum 8 characters): '
    IFS= read -rs BULUTOS_PASSWORD || return 1
    printf '\nConfirm Bulut OS password: '
    IFS= read -rs confirm_password || return 1
    printf '\n'
    (( ${#BULUTOS_PASSWORD} >= 8 )) || { log_warn 'Use a password with at least 8 characters.'; continue; }
    [[ "$BULUTOS_PASSWORD" == "$confirm_password" ]] || { log_warn 'Passwords do not match. Try again.'; continue; }
    break
  done
  unset confirm_password
}

write_config_file() {
  local file="$1" base="$2" bind="$3" port="$4" browser_host="$5" puid="$6" pgid="$7"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$port"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$base"
    printf 'BIND_ADDRESS=%q\n' "$bind"
    printf 'BROWSER_HOST=%q\n' "$browser_host"
    printf 'PUID=%q\n' "$puid"
    printf 'PGID=%q\n' "$pgid"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
    printf 'REPLACE_EXISTING=%q\n' "${REPLACE_EXISTING:-no}"
  } > "$file"
  chmod 600 "$file"
}

# ------------------------ Package installation -----------------------------
install_engine_packages() {
  local engine="$1" family="${2:-}" manager=''
  if command -v apt-get >/dev/null 2>&1; then manager='apt'
  elif command -v dnf >/dev/null 2>&1; then manager='dnf'
  elif command -v yum >/dev/null 2>&1; then manager='yum'
  elif command -v pacman >/dev/null 2>&1; then manager='pacman'
  elif command -v zypper >/dev/null 2>&1; then manager='zypper'
  elif command -v apk >/dev/null 2>&1; then manager='apk'
  fi
  [[ -n "$manager" ]] || { log_error 'No supported package manager found (apt, dnf, yum, pacman, zypper, apk).'; return 1; }

  if [[ "$engine" == docker ]] && command -v docker >/dev/null 2>&1; then
    log_ok 'Docker is already installed.'
    return 0
  fi
  if [[ "$engine" == podman ]] && command -v podman >/dev/null 2>&1; then
    log_ok 'Podman is already installed.'
    return 0
  fi

  log_info "Installing $engine using $manager..."
  case "$engine:$manager" in
    docker:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y docker.io
      ;;
    docker:dnf)
      root_run dnf install -y moby-engine docker-cli || {
        log_warn 'Fedora repository package installation failed; trying the official Docker repository.'
        root_run dnf install -y dnf-plugins-core
        root_run dnf config-manager addrepo --from-repofile=https://download.docker.com/linux/fedora/docker-ce.repo
        root_run dnf install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
      }
      ;;
    docker:yum)
      root_run yum install -y docker || return 1
      ;;
    docker:pacman)
      root_run pacman -Sy --needed --noconfirm docker
      ;;
    docker:zypper)
      root_run zypper --non-interactive install docker
      ;;
    docker:apk)
      root_run apk add docker
      ;;
    podman:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y podman
      ;;
    podman:dnf)
      root_run dnf install -y podman
      ;;
    podman:yum)
      root_run yum install -y podman
      ;;
    podman:pacman)
      root_run pacman -Sy --needed --noconfirm podman
      ;;
    podman:zypper)
      root_run zypper --non-interactive install podman
      ;;
    podman:apk)
      root_run apk add podman
      ;;
    *) log_error "Unsupported engine/package manager pair: $engine/$manager"; return 1 ;;
  esac

  command -v "$engine" >/dev/null 2>&1 || { log_error "$engine was not found after package installation."; return 1; }
  log_ok "$engine package installation completed."
}

ensure_docker_running() {
  # Avoid calling systemctl in containers/chroots where the binary exists but
  # systemd is not PID 1. If the daemon is already reachable, use it as-is.
  if root_run docker info >/dev/null 2>&1; then
    if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
      root_run systemctl enable docker >/dev/null 2>&1 || log_warn 'Could not enable docker.service for startup at boot.'
    fi
    return 0
  fi

  if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
    root_run systemctl enable --now docker || root_run systemctl start docker || return 1
  elif command -v service >/dev/null 2>&1; then
    root_run service docker start || return 1
  else
    log_error 'Docker is installed, but no working systemd/service manager is available to start it.'
    return 1
  fi
  root_run docker info >/dev/null 2>&1 || { log_error 'Docker daemon is not responding. Check the docker service and its logs.'; return 1; }
}

start_engine() {
  local engine="$1"
  if [[ "$engine" == docker ]]; then
    ensure_docker_running || return 1
  else
    root_run podman info >/dev/null 2>&1 || { log_error 'Podman is installed but podman info failed.'; return 1; }
  fi
  log_ok "$engine is ready."
}

# -------------------------- Container runtime -------------------------------
container_exists() {
  local engine="$1" name="$2"
  root_run "$engine" container inspect "$name" >/dev/null 2>&1
}

port_is_busy() {
  local bind="$1" port="$2"
  if command -v ss >/dev/null 2>&1; then
    root_run ss -H -ltn 2>/dev/null | awk -v p=":${port}" -v b="$bind" '
      $4 ~ (p "$") { found=1 }
      END { exit !found }
    '
  else
    return 1
  fi
}

remove_podman_service() {
  local service_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  if command -v systemctl >/dev/null 2>&1; then
    root_run systemctl disable --now bulutos-container.service >/dev/null 2>&1 || true
    root_run rm -f "$service_file"
    root_run systemctl daemon-reload >/dev/null 2>&1 || true
  fi
}

create_podman_service() {
  local unit_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  local podman_bin
  root_run install -d -m 755 "$PODMAN_UNIT_DIR"
  podman_bin="$(command -v podman)"
  if command -v systemctl >/dev/null 2>&1; then
    cat <<UNIT | root_run tee "$unit_file" >/dev/null
[Unit]
Description=BULUTOS desktop container (Podman)
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
ExecStart=${podman_bin} start --attach ${CONTAINER_NAME}
ExecStop=${podman_bin} stop --time 10 ${CONTAINER_NAME}
Restart=always
RestartSec=5
TimeoutStopSec=30

[Install]
WantedBy=multi-user.target
UNIT
    root_run chmod 644 "$unit_file"
    root_run systemctl daemon-reload
    root_run systemctl enable --now bulutos-container.service
  else
    root_run podman start "$CONTAINER_NAME"
    log_warn 'systemd is unavailable; Podman container is running, but automatic startup after reboot is not configured.'
  fi
}

check_host_resources() {
  local arch available_kb disk_kb check_path
  arch="$(uname -m)"
  case "$arch" in
    x86_64|aarch64|arm64) ;;
    *) log_error "Unsupported host architecture for official LinuxServer desktop images: $arch"; return 1 ;;
  esac
  if command -v free >/dev/null 2>&1; then
    available_kb="$(free -k | awk '/^Mem:/ {print $7}')"
    if [[ "$available_kb" =~ ^[0-9]+$ ]] && (( available_kb < 1024*1024 )); then
      log_warn 'Less than 1 GiB of currently available RAM detected. The desktop may be slow.'
    fi
  fi
  check_path="${REMOTE_BASE%/*}"
  [[ -d "$check_path" ]] || check_path="/"
  disk_kb="$(df -Pk "$check_path" 2>/dev/null | awk 'END {print $4}')"
  if [[ "$disk_kb" =~ ^[0-9]+$ ]] && (( disk_kb < 5*1024*1024 )); then
    log_error 'At least 5 GiB of free disk space is recommended before pulling a desktop image.'
    return 1
  fi
  log_ok "Host resource preflight passed ($arch)."
}

apply_desktop_profile() {
  local base="$1" profile="$2" puid="$3" pgid="$4"
  local cfg="$base/config/.config/kdeglobals"
  [[ "$profile" == windows || "$profile" == macos ]] || return 0
  root_run install -d -m 755 "$base/config/.config"
  # Seed only new configurations; never overwrite a user's customized KDE settings.
  if root_run test -e "$cfg"; then
    log_info 'Existing KDE appearance settings found; preserving them.'
    return 0
  fi
  if [[ "$profile" == windows ]]; then
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=BreezeDark
Name=Breeze Dark
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=37,41,49
ForegroundNormal=238,240,244
[Colors:View]
BackgroundNormal=28,31,38
ForegroundNormal=238,240,244
[Colors:Button]
BackgroundNormal=48,53,63
ForegroundNormal=238,240,244
[Colors:Selection]
BackgroundNormal=54,116,210
ForegroundNormal=255,255,255
KDECFG
  else
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=Breeze
Name=Breeze
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=246,247,250
ForegroundNormal=34,37,43
[Colors:View]
BackgroundNormal=255,255,255
ForegroundNormal=34,37,43
[Colors:Button]
BackgroundNormal=239,241,245
ForegroundNormal=34,37,43
[Colors:Selection]
BackgroundNormal=0,122,255
ForegroundNormal=255,255,255
KDECFG
  fi
  root_run chown "${puid}:${pgid}" "$base/config/.config" "$cfg"
  root_run chmod 644 "$cfg"
  log_ok "Applied the $PROFILE_LABEL starting appearance preset."
}

create_bulutos_container() {
  local engine="$1" image="$2" port="$3" bind="$4" auth_user="$5" tz="$6" base="$7" puid="$8" pgid="$9"
  local secret_file="$base/secrets/bulutos-password" selinux_suffix='' config_mount secret_mount
  if command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled; then
    selinux_suffix='Z'
  elif command -v getenforce >/dev/null 2>&1 && [[ "$(getenforce 2>/dev/null || true)" == Enforcing ]]; then
    selinux_suffix='Z'
  fi
  config_mount="$base/config:/config${selinux_suffix:+:$selinux_suffix}"
  secret_mount="$secret_file:/run/secrets/bulutos_password:ro${selinux_suffix:+,$selinux_suffix}"

  root_run install -d -m 755 "$base" "$base/config"
  root_run install -d -m 700 "$base/secrets"
  apply_desktop_profile "$base" "$DESKTOP_PROFILE" "$puid" "$pgid"
  # The secret directory is deliberately root-only (0700), and the secret is
  # root-readable only (0600). When this script is launched by a normal user,
  # a plain `[[ -s ... ]]` check runs without sudo and incorrectly reports the
  # valid secret as missing. Perform the existence/size check with root_run.
  if ! root_run test -s "$secret_file"; then
    log_error "Bulut OS password secret is missing or empty: $secret_file"
    return 1
  fi
  root_run chown -R "${puid}:${pgid}" "$base/config"
  root_run chmod 600 "$secret_file"

  if [[ "$engine" == docker ]]; then
    root_run docker run -d \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      --restart unless-stopped \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
  else
    remove_podman_service
    root_run podman create \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
    create_podman_service
  fi
}

wait_for_bulutos() {
  local engine="$1" port="$2" attempt
  log_info 'Waiting for the Bulut OS desktop service to become available...'
  for attempt in $(seq 1 45); do
    if root_run "$engine" container inspect "$CONTAINER_NAME" >/dev/null 2>&1; then
      local state
      state="$(root_run "$engine" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || true)"
      if [[ "$state" == running ]] && (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then
        log_ok 'Bulut OS desktop is running and accepting HTTPS connections.'
        return 0
      fi
    fi
    sleep 2
  done
  log_warn 'The container exists, but its HTTPS port did not respond within 90 seconds.'
  log_warn "Check logs with: sudo $engine logs --tail 100 $CONTAINER_NAME"
  return 1
}

write_installed_config() {
  local config_path="$1"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$BULUTOS_PORT"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$REMOTE_BASE"
    printf 'BIND_ADDRESS=%q\n' "$BIND_ADDRESS"
    printf 'BROWSER_HOST=%q\n' "$BROWSER_HOST"
    printf 'PUID=%q\n' "$PUID"
    printf 'PGID=%q\n' "$PGID"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
  } | root_run tee "$config_path" >/dev/null
  root_run chmod 600 "$config_path"
}

install_firewall_rule() {
  local port="$1"
  if command -v ufw >/dev/null 2>&1 && root_run ufw status 2>/dev/null | grep -qi active; then
    root_run ufw allow "${port}/tcp" || log_warn 'Could not add the UFW rule automatically.'
  elif command -v firewall-cmd >/dev/null 2>&1 && root_run firewall-cmd --state >/dev/null 2>&1; then
    root_run firewall-cmd --permanent --add-port="${port}/tcp" || log_warn 'Could not add the firewalld rule automatically.'
    root_run firewall-cmd --reload || true
  else
    log_info 'No active UFW/firewalld service detected. Check your provider firewall/security group manually.'
  fi
}

open_browser() {
  local url="$1"
  printf '\n%bOpen BULUTOS in your browser:%b\n  %s\n' "$C_WHITE" "$C_RESET" "$url"
  if command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$url" >/dev/null 2>&1 & disown || true
  elif command -v gio >/dev/null 2>&1; then
    gio open "$url" >/dev/null 2>&1 & disown || true
  else
    log_warn 'No desktop browser launcher (xdg-open/gio) was found. Open the URL manually.'
  fi
}

# --------------------------- Local installation ----------------------------
install_local_flow() {
  local config_path="$REMOTE_BASE/bulutos.conf" secret_path="$REMOTE_BASE/secrets/bulutos-password"
  check_local_platform || return 1
  command -v systemctl >/dev/null 2>&1 || log_warn 'systemd not detected. Docker may still work, but automatic startup may be limited.'
  if (( EUID != 0 )); then
    command -v sudo >/dev/null 2>&1 || { log_error 'sudo is required for local installation. Run as a normal user with sudo privileges.'; return 1; }
    log_info 'Checking sudo permission. Enter your computer password if requested.'
    sudo -v || return 1
  fi

  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  BIND_ADDRESS='127.0.0.1'
  BROWSER_HOST='localhost'
  PUID="${SUDO_UID:-$(id -u)}"
  PGID="${SUDO_GID:-$(id -g)}"
  if [[ "$PUID" == 0 ]]; then PUID=1000; fi
  if [[ "$PGID" == 0 ]]; then PGID=1000; fi
  OPEN_FIREWALL='no'
  REMOTE_BASE="${BULUTOS_DATA_DIR:-$DEFAULT_BASE}"

  printf '\n%bLOCAL INSTALLATION SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Computer:       %s\n  Container:      %s\n  Image:          %s\n  Appearance:     %s\n  Shared memory:  %s\n  Engine:         %s\n  HTTPS URL:      https://localhost:%s\n  Data directory: %s\n  Bind address:   127.0.0.1 (local computer only)\n' \
    "$OS_PRETTY" "$CONTAINER_NAME" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$ENGINE" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The Bulut OS desktop includes a terminal with elevated privileges inside its container. The local install binds only to 127.0.0.1.'
  ask_yes_no 'Install Bulut OS on this computer now?' 'yes' || { log_info 'Installation cancelled.'; return 0; }

  check_host_resources || return 1
  install_engine_packages "$ENGINE" "$OS_FAMILY" || return 1
  start_engine "$ENGINE" || return 1

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    ask_yes_no 'A Bulut OS container already exists. Replace it and keep the existing config directory?' 'no' || return 0
    REPLACE_EXISTING='yes'
    if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
    root_run "$ENGINE" rm -f "$CONTAINER_NAME"
  fi
  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    log_error "Local port $BULUTOS_PORT is already in use. Choose another HTTPS port."
    return 1
  fi

  root_run install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  root_run install -d -m 700 "$REMOTE_BASE/secrets"
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  root_run install -m 600 "$LOCAL_TMP_DIR/bulutos-password" "$secret_path"
  if ! root_run test -s "$secret_path"; then
    log_error "Could not securely create the Bulut OS password secret at $secret_path"
    return 1
  fi
  unset BULUTOS_PASSWORD
  write_installed_config "$config_path"

  log_info "Pulling $IMAGE..."
  root_run "$ENGINE" pull "$IMAGE" || return 1
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" || return 1
  if ! wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    log_warn "The container may still be starting. Inspect: sudo $ENGINE logs --tail 100 $CONTAINER_NAME"
  fi
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD

  log_ok 'Local Bulut OS deployment completed.'
  open_browser "https://localhost:${BULUTOS_PORT}/"
  printf 'Bulut OS username: %s\n' "$AUTH_USER"
  printf 'Bulut OS password: the one you entered during setup.\n'
  log_warn 'The first browser visit may show a self-signed certificate warning. Accept it for localhost.'
}

# ----------------------------- SSH functions -------------------------------
ssh_remote() {
  ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

ssh_remote_tty() {
  ssh -tt "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

collect_ssh_connection() {
  local privilege
  command -v ssh >/dev/null 2>&1 || { log_error 'OpenSSH client is required locally.'; return 1; }
  command -v scp >/dev/null 2>&1 || { log_error 'OpenSSH scp is required locally.'; return 1; }
  printf '\n%b[REMOTE SERVER CONNECTION]%b\n' "$C_BOLD" "$C_RESET"
  read -r -p 'Server IP address or DNS name: ' SSH_HOST || return 1
  valid_host "$SSH_HOST" || { log_error 'Enter a valid IPv4 address or DNS hostname (no URL/path).'; return 1; }
  SSH_PORT="$(ask_default 'SSH port' '22')" || return 1
  valid_port "$SSH_PORT" || { log_error 'Invalid SSH port.'; return 1; }
  read -r -p 'SSH username: ' SSH_USER || return 1
  valid_login_user "$SSH_USER" || { log_error 'Invalid SSH username.'; return 1; }
  SSH_TARGET="${SSH_USER}@${SSH_HOST}"
  SSH_OPTIONS=(
    -p "$SSH_PORT"
    -o ConnectTimeout=15
    -o ServerAliveInterval=15
    -o ServerAliveCountMax=3
    -o StrictHostKeyChecking=accept-new
    -o PreferredAuthentications=publickey,keyboard-interactive,password
    -o BatchMode=no
  )

  log_info 'Testing SSH connection. OpenSSH will prompt for the SSH password/key if needed.'
  ssh_remote 'printf "SSH connection successful.\n"' </dev/null || { log_error 'SSH connection failed.'; return 1; }
  privilege="$(ssh_remote 'if [ "$(id -u)" -eq 0 ]; then echo root; elif command -v sudo >/dev/null 2>&1; then echo sudo; else echo no-sudo; fi' </dev/null)" || return 1
  case "$privilege" in
    root) REMOTE_PRIVILEGE='root'; log_ok 'Remote account is root.' ;;
    sudo) REMOTE_PRIVILEGE='sudo'; log_info 'Remote sudo is available; sudo may prompt during installation.' ;;
    *) log_error 'Remote account must be root or have sudo installed.'; return 1 ;;
  esac
}

upload_remote_payloads() {
  local scp_options=(-P "$SSH_PORT" -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new)
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"; chmod 700 \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp "${scp_options[@]}" "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/install.conf" "$SSH_TARGET:${REMOTE_REL}/install.conf" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/bulutos-password" "$SSH_TARGET:${REMOTE_REL}/bulutos-password" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"; chmod 600 \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\"" </dev/null
}

run_remote_root_command() {
  local remote_command="$1"
  if [[ "$REMOTE_PRIVILEGE" == root ]]; then
    ssh_remote "$remote_command"
  else
    ssh_remote_tty "sudo $remote_command"
  fi
}

remove_remote_temp() {
  if [[ "$REMOTE_TMP_CREATED" == 1 && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
    REMOTE_TMP_CREATED=0
  fi
}

# ------------------------ Remote server deployment -------------------------
install_remote_flow() {
  local public_host config_file password_file remote_command
  collect_ssh_connection || return 1
  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  public_host="$(ask_default 'Public server IP/DNS for the browser URL' "$SSH_HOST")" || return 1
  valid_host "$public_host" || { log_error 'Enter a valid public IP address or DNS hostname.'; return 1; }
  BROWSER_HOST="$public_host"
  BIND_ADDRESS='0.0.0.0'
  PUID='1000'
  PGID='1000'
  REMOTE_BASE="${BULUTOS_REMOTE_BASE:-/opt/bulutos}"
  OPEN_FIREWALL='no'
  REPLACE_EXISTING='no'
  if ask_yes_no 'Replace an existing Bulut OS container named bulutos if present? Persistent /config data will be kept.' 'no'; then REPLACE_EXISTING='yes'; fi
  if ask_yes_no 'Add an allow rule to UFW/firewalld on the remote server?' 'no'; then OPEN_FIREWALL='yes'; fi

  printf '\n%bREMOTE DEPLOYMENT SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Server:       %s\n  SSH user:     %s\n  Engine:       %s\n  Container image: %s\n  Appearance:   %s\n  Shared memory: %s\n  HTTPS URL:    https://%s:%s\n  Data:         %s/config\n' \
    "$SSH_HOST" "$SSH_USER" "$ENGINE" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$BROWSER_HOST" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The desktop environment includes a terminal with passwordless sudo inside the container. Do not expose it publicly without stronger protection such as a VPN or authenticated reverse proxy.'
  ask_yes_no 'Deploy Bulut OS to the remote server now?' 'no' || { log_info 'Deployment cancelled.'; return 0; }

  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  write_config_file "$LOCAL_TMP_DIR/install.conf" "$REMOTE_BASE" "$BIND_ADDRESS" "$BULUTOS_PORT" "$BROWSER_HOST" "$PUID" "$PGID"
  upload_remote_payloads || { remove_remote_temp; log_error 'Could not upload installer files to the server.'; return 1; }

  config_file="\$HOME/${REMOTE_REL}/install.conf"
  password_file="\$HOME/${REMOTE_REL}/bulutos-password"
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --remote-install \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\""
  log_info 'Running package installation and Bulut OS deployment on the remote server...'
  if ! run_remote_root_command "$remote_command"; then
    remove_remote_temp
    rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
    unset BULUTOS_PASSWORD
    log_error 'Remote deployment failed. Check the server output above; existing data was not intentionally removed.'
    return 1
  fi
  remove_remote_temp
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD
  log_ok 'Remote Bulut OS deployment completed.'
  printf '\n%bOpen this address in your browser:%b\n  https://%s:%s/\n' "$C_WHITE" "$C_RESET" "$BROWSER_HOST" "$BULUTOS_PORT"
  printf 'Bulut OS username: %s\nBulut OS password: the one you entered during setup.\n' "$AUTH_USER"
  log_warn 'Allow TCP port 3001 (or your selected port) in the provider firewall/security group. The container uses its own self-signed HTTPS certificate.'
}

# ----------------------------- Root operations -----------------------------
root_log() { printf '[%s] %s\n' "$1" "$2"; }
root_fail() { root_log FAIL "$*" >&2; exit 1; }

root_load_config() {
  local config_path="$1"
  [[ "$(id -u)" -eq 0 ]] || root_fail 'Internal root mode must run as root.'
  [[ -r "$config_path" ]] || root_fail "Configuration file not found: $config_path"
  # shellcheck disable=SC1090
  . "$config_path"
  : "${ENGINE:?Missing ENGINE}" "${IMAGE:?Missing IMAGE}" "${BULUTOS_PORT:?Missing BULUTOS_PORT}" \
    "${AUTH_USER:?Missing AUTH_USER}" "${TZ_VALUE:?Missing TZ_VALUE}" "${REMOTE_BASE:?Missing REMOTE_BASE}"
  CONTAINER_NAME="${CONTAINER_NAME:-bulutos}"
  BIND_ADDRESS="${BIND_ADDRESS:-0.0.0.0}"
  PUID="${PUID:-1000}"
  PGID="${PGID:-1000}"
  DESKTOP_PROFILE="${DESKTOP_PROFILE:-classic}"
  SHM_SIZE="${SHM_SIZE:-1gb}"
  [[ "$SHM_SIZE" =~ ^[0-9]+(m|g)b?$ ]] || root_fail 'Invalid shared memory size.'
  [[ "$DESKTOP_PROFILE" =~ ^(windows|macos|classic|minimal)$ ]] || root_fail 'Invalid desktop profile.'
  case "$DESKTOP_PROFILE" in
    windows) PROFILE_LABEL='Windows-inspired KDE' ;;
    macos) PROFILE_LABEL='macOS-inspired KDE' ;;
    minimal) PROFILE_LABEL='Minimal desktop' ;;
    *) PROFILE_LABEL='Classic Linux desktop' ;;
  esac
  [[ "$ENGINE" == docker || "$ENGINE" == podman ]] || root_fail 'Invalid engine in configuration.'
  [[ "$IMAGE" =~ ^lscr\.io/linuxserver/bulutos:[a-z0-9-]+$ ]] || root_fail 'Invalid official LinuxServer desktop image tag.'
  valid_port "$BULUTOS_PORT" || root_fail 'Invalid Bulut OS port.'
  [[ "$BIND_ADDRESS" == 127.0.0.1 || "$BIND_ADDRESS" == 0.0.0.0 ]] || root_fail 'Invalid bind address.'
}

root_install_firewall() {
  [[ "${OPEN_FIREWALL:-no}" == yes ]] || return 0
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi active; then
    ufw allow "${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add UFW allow rule.'
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port="${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add firewalld allow rule.'
    firewall-cmd --reload || true
  else
    root_log INFO 'No active UFW/firewalld detected; configure the network firewall manually.'
  fi
}

root_deploy_from_config() {
  local config_path="$1" password_path="$2" config_owner
  root_load_config "$config_path"
  [[ -s "$password_path" ]] || root_fail 'Bulut OS password file is empty or missing.'
  check_host_resources || root_fail 'Host resource preflight failed.'
  command -v "$ENGINE" >/dev/null 2>&1 || install_engine_packages "$ENGINE" "${OS_FAMILY:-}"
  if [[ "$ENGINE" == docker ]]; then
    ensure_docker_running || root_fail 'Docker daemon is not responding or could not be started.'
  else
    podman info >/dev/null 2>&1 || root_fail 'Podman is not responding.'
  fi

  install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  install -d -m 700 "$REMOTE_BASE/secrets"
  install -m 600 "$password_path" "$REMOTE_BASE/secrets/bulutos-password"
  chown -R "${PUID}:${PGID}" "$REMOTE_BASE/config"

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    if [[ "${REPLACE_EXISTING:-no}" == yes ]]; then
      root_log INFO 'Replacing existing container while preserving /config...'
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
    else
      root_fail "Container $CONTAINER_NAME already exists. Stop it or choose a different name before installing."
    fi
  fi

  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    root_fail "TCP port $BULUTOS_PORT on $BIND_ADDRESS is already in use."
  fi
  root_log INFO "Pulling $IMAGE..."
  "$ENGINE" pull "$IMAGE"
  root_log INFO 'Creating Bulut OS container...'
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID"
  install -m 600 "$config_path" "$REMOTE_BASE/bulutos.conf"
  root_install_firewall
  wait_for_bulutos "$ENGINE" "$BULUTOS_PORT" || root_fail 'Bulut OS was created but its HTTPS port did not become ready. Inspect container logs.'
  root_log OK 'Bulut OS container has been created and is responding.'
  printf 'BULUTOS_URL=https://%s:%s/\n' "${BROWSER_HOST:-localhost}" "$BULUTOS_PORT"
}

create_config_backup() {
  local backup_dir="$REMOTE_BASE/backups" archive
  [[ -d "$REMOTE_BASE/config" ]] || { log_error "Config directory not found: $REMOTE_BASE/config"; return 1; }
  root_run install -d -m 700 "$backup_dir"
  archive="$backup_dir/bulutos-config-$(date +%Y%m%d-%H%M%S)-$$-${RANDOM:-0}.tar.gz"
  log_info 'Creating a backup of persistent Bulutos configuration...'
  if ! root_run tar --numeric-owner -czf "$archive" -C "$REMOTE_BASE" config; then
    root_run rm -f "$archive"
    log_error 'Backup failed; the original configuration was not changed.'
    return 1
  fi
  root_run chmod 600 "$archive"
  log_ok "Backup created: $archive"
  log_warn 'The backup contains desktop files and personal data. Keep it private.'
}

run_bulutos_diagnostics() {
  local state='missing' secret_path="$REMOTE_BASE/secrets/bulutos-password" config_path="$REMOTE_BASE/bulutos.conf"
  printf '\n%bBULUTOS DIAGNOSTICS%b\n' "$C_BOLD" "$C_RESET"
  printf 'Host: %s | Architecture: %s\n' "$(hostname)" "$(uname -m)"
  printf 'Data path: %s\n' "$REMOTE_BASE"
  df -h "$REMOTE_BASE" 2>/dev/null || true
  if command -v "$ENGINE" >/dev/null 2>&1; then
    log_ok "$ENGINE command is installed."
    if root_run "$ENGINE" info >/dev/null 2>&1; then log_ok "$ENGINE daemon responds."; else log_error "$ENGINE daemon is not responding."; fi
    if container_exists "$ENGINE" "$CONTAINER_NAME"; then
      state="$(root_run "$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
      printf 'Container state: %s\n' "$state"
      root_run "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$" || true
      if [[ "$state" == running ]]; then
        if (exec 3<>"/dev/tcp/127.0.0.1/$BULUTOS_PORT") 2>/dev/null; then log_ok "Local TCP port $BULUTOS_PORT accepts connections."; else log_warn "Port $BULUTOS_PORT did not respond locally."; fi
      fi
    else
      log_warn 'Bulut OS container was not found.'
    fi
  else
    log_error "$ENGINE is not installed."
  fi
  root_run test -s "$secret_path" && log_ok 'Password secret exists.' || log_error 'Password secret is missing or empty.'
  root_run test -s "$config_path" && log_ok 'Installer configuration exists.' || log_warn 'Installer configuration is missing.'
  printf '\nRecent container logs:\n'
  if command -v "$ENGINE" >/dev/null 2>&1; then root_run "$ENGINE" logs --tail 60 "$CONTAINER_NAME" 2>&1 || true; fi
}

safe_update_container() {
  local rollback_name="${CONTAINER_NAME}.rollback.$(date +%s).$$" old_exists=0 old_state
  "$ENGINE" pull "$IMAGE" || root_fail 'Could not download the new desktop image; the current container was left unchanged.'
  create_config_backup || root_fail 'Automatic config backup failed; update was cancelled.'

  if [[ "$ENGINE" == podman ]]; then
    remove_podman_service
  fi
  old_state="$("$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
  if [[ "$old_state" == running ]]; then
    "$ENGINE" stop "$CONTAINER_NAME" >/dev/null || root_fail 'Could not stop the current desktop; update cancelled.'
  fi
  if ! "$ENGINE" rename "$CONTAINER_NAME" "$rollback_name"; then
    [[ "$old_state" != running ]] || "$ENGINE" start "$CONTAINER_NAME" >/dev/null 2>&1 || true
    root_fail 'Could not stage the current container for rollback; the current desktop was restarted if it had been running.'
  fi
  old_exists=1

  if create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" \
      && wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    "$ENGINE" rm -f "$rollback_name" || log_warn "Old rollback container remains as $rollback_name."
    log_ok 'Bulut OS update completed successfully.'
    return 0
  fi

  log_error 'The updated container did not start correctly. Restoring the previous container...'
  if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
  "$ENGINE" rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
  if (( old_exists )); then
    if ! "$ENGINE" rename "$rollback_name" "$CONTAINER_NAME"; then
      "$ENGINE" start "$rollback_name" >/dev/null 2>&1 || true
      root_fail "Automatic rename rollback failed. Previous container remains named $rollback_name; it was started when possible."
    fi
    if [[ "$ENGINE" == podman ]]; then
      create_podman_service || root_fail 'Previous container was restored but its Podman service could not be enabled.'
    else
      "$ENGINE" start "$CONTAINER_NAME" || root_fail 'Previous container was restored but could not be started.'
    fi
  fi
  root_fail 'Update failed. Previous container restored; config backup retained.'
}

root_manage() {
  local action="$1" config_path="$2"
  root_load_config "$config_path"
  if ! container_exists "$ENGINE" "$CONTAINER_NAME"; then
    case "$action" in
      diagnose|backup) ;;
      *) root_fail "Container $CONTAINER_NAME does not exist on this system." ;;
    esac
  fi
  case "$action" in
    status)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl --no-pager --full status bulutos-container.service || true; fi
      "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$"
      ;;
    logs)
      "$ENGINE" logs --tail 120 "$CONTAINER_NAME"
      ;;
    restart)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl restart bulutos-container.service
      else "$ENGINE" restart "$CONTAINER_NAME"; fi
      ;;
    stop)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl stop bulutos-container.service
      else "$ENGINE" stop "$CONTAINER_NAME"; fi
      ;;
    start)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl start bulutos-container.service
      else "$ENGINE" start "$CONTAINER_NAME"; fi
      ;;
    backup)
      create_config_backup
      ;;
    diagnose)
      run_bulutos_diagnostics
      ;;
    update)
      safe_update_container
      ;;
    remove)
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
      root_log OK 'Container removed. Persistent configuration and password files were kept.'
      ;;
    *) root_fail "Unknown management action: $action" ;;
  esac
}

# ----------------------------- Management UI -------------------------------
MANAGE_ACTION=''
choose_manage_action() {
  menu_select 'BULUTOS CONTROL CENTER - choose an action:' \
    'Overview / status' \
    'View recent logs' \
    'Restart desktop' \
    'Stop desktop' \
    'Start desktop' \
    'Create a config backup' \
    'Run diagnostics and view logs' \
    'Update image (automatic backup first)' \
    'Remove container (keep personal data)' \
    'Return to main menu' || return 1
  case "$MENU_RESULT" in
    0) MANAGE_ACTION='status' ;;
    1) MANAGE_ACTION='logs' ;;
    2) MANAGE_ACTION='restart' ;;
    3) MANAGE_ACTION='stop' ;;
    4) MANAGE_ACTION='start' ;;
    5) MANAGE_ACTION='backup' ;;
    6) MANAGE_ACTION='diagnose' ;;
    7) MANAGE_ACTION='update' ;;
    8) MANAGE_ACTION='remove' ;;
    *) MANAGE_ACTION='back' ;;
  esac
}

local_manage_flow() {
  local action
  [[ -f "$REMOTE_BASE/bulutos.conf" ]] || { log_error "Local BULUTOS config was not found at $REMOTE_BASE/bulutos.conf"; return 1; }
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  root_run bash "$SCRIPT_PATH" --root-manage "$action" "$REMOTE_BASE/bulutos.conf"
}

remote_manage_flow() {
  local action remote_command remote_config
  collect_ssh_connection || return 1
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the remote Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  remote_config="$(ask_default 'Remote Bulut OS config file' '/opt/bulutos/bulutos.conf')" || return 1
  [[ "$remote_config" =~ ^/[A-Za-z0-9._/-]+$ && ! "$remote_config" =~ (^|/)\.\.(/|$) ]] || { log_error 'Use an absolute remote config path with only letters, numbers, dots, underscores, slashes, and hyphens; .. components are not allowed.'; return 1; }
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp -P "$SSH_PORT" -o StrictHostKeyChecking=accept-new "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"" </dev/null || return 1
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --root-manage $action \"$remote_config\""
  run_remote_root_command "$remote_command"
  remove_remote_temp
}

# ------------------------------ Entry point ---------------------------------
show_help() {
  cat <<HELP
BULUTOS ${VERSION}

Usage:
  ./bulutos.sh                 Open the interactive installer
  ./bulutos.sh --help          Show this help
  ./bulutos.sh --version       Show version

Main features:
  - Install Bulut OS locally on Debian, Fedora, Arch Linux, and close derivatives.
  - Open the Bulut OS desktop GUI automatically in the local browser.
  - Deploy Bulut OS to another Linux server over SSH.
  - Official Alpine, Ubuntu, Debian, Fedora, and Arch Linux desktop images.
  - KDE, XFCE, MATE, i3, and Ubuntu LXQt desktop choices.
  - Windows-inspired and macOS-inspired KDE appearance presets.
  - Config backups, host resource preflight, and diagnostics.
  - Local installation binds to 127.0.0.1 only.

Note:
  Windows/macOS presets are Linux desktop appearance profiles, not Windows/macOS OS installs.
  Actual Windows/macOS machines must be provided separately and accessed with a remote desktop client.
HELP
}

main() {
  case "${1:-}" in
    --remote-install)
      [[ $# -eq 3 ]] || die 'Usage: --remote-install CONFIG_FILE PASSWORD_FILE'
      root_deploy_from_config "$2" "$3"
      return
      ;;
    --root-manage)
      [[ $# -eq 3 ]] || die 'Usage: --root-manage ACTION CONFIG_FILE'
      root_manage "$2" "$3"
      return
      ;;
    --help|-h) show_help; return ;;
    --version) printf '%s\n' "$VERSION"; return ;;
    --) shift ;;
    '') ;;
    *) die "Unknown argument: $1 (try --help)" ;;
  esac

  banner
  printf 'Choose local installation to open the desktop GUI on this computer,\n'
  printf 'or SSH deployment to install Bulut OS on a different Linux server.\n'
  printf 'The installer is one Bash file; Python and separate remote scripts are not required.\n\n'
  command -v bash >/dev/null 2>&1 || die 'Bash is required.'
  [[ -r "$SCRIPT_PATH" ]] || die 'Could not locate the running bulutos.sh file.'

  while true; do
    menu_select 'BULUTOS - DEPLOYMENT CENTER' \
      'Install on this computer  |  Open a local desktop GUI' \
      'Deploy to another server  |  SSH connection' \
      'Manage local desktop  |  Backups and diagnostics' \
      'Manage remote desktop  |  SSH connection' \
      'Exit BULUTOS' || return 1
    case "$MENU_RESULT" in
      0) install_local_flow || log_error 'Local installation did not complete.' ;;
      1) install_remote_flow || log_error 'Remote installation did not complete.' ;;
      2) local_manage_flow || log_error 'Local management action did not complete.' ;;
      3) remote_manage_flow || log_error 'Remote management action did not complete.' ;;
      4) printf 'Goodbye.\n'; return 0 ;;
    esac
    printf '\nPress Enter to return to the main menu... '
    read -r _ || true
    banner
  done
}

SCRIPT_PATH="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/$(basename -- "${BASH_SOURCE[0]}")"
main "$@"\\033[38;5;82m'
  C_GREEN=
else
  C_BLUE='' C_SKY='' C_PALE='' C_WHITE='' C_GREEN='' C_YELLOW='' C_RED='' C_DIM='' C_BOLD='' C_RESET=''
fi
MENU_CURSOR_HIDDEN=0

restore_terminal_ui() {
  if [[ "$MENU_CURSOR_HIDDEN" == 1 ]]; then
    printf '\033[?25h%b' "$C_RESET" >/dev/tty 2>/dev/null || true
    MENU_CURSOR_HIDDEN=0
  fi
}

log_info()  { printf '%b[INFO]%b %s\n' "$C_SKY" "$C_RESET" "$*"; }
log_ok()    { printf '%b[ OK ]%b %s\n' "$C_GREEN" "$C_RESET" "$*"; }
log_warn()  { printf '%b[WARN]%b %s\n' "$C_YELLOW" "$C_RESET" "$*"; }
log_error() { printf '%b[FAIL]%b %s\n' "$C_RED" "$C_RESET" "$*" >&2; }
die()       { log_error "$*"; exit 1; }

cleanup() {
  local status=$?
  restore_terminal_ui
  if [[ "$REMOTE_TMP_CREATED" == "1" && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
  fi
  if [[ -n "$LOCAL_TMP_DIR" && -d "$LOCAL_TMP_DIR" ]]; then
    rm -rf -- "$LOCAL_TMP_DIR"
  fi
  unset BULUTOS_PASSWORD 2>/dev/null || true
  return "$status"
}
trap cleanup EXIT

banner() {
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]] && command -v clear >/dev/null 2>&1; then
    clear 2>/dev/null || printf '\033[2J\033[H'
  fi

  # Large 5x7 BULUTOS lettering, inspired by the original reference image.
  # It is rendered internally so no FIGlet/font package is required.
  local -a glyphs=(
    '10001/10001/10101/10101/10101/10101/01010'  # W
    '11111/10000/10000/11110/10000/10000/11111'  # E
    '11110/10001/10001/11110/10001/10001/11110'  # B
    '11111/00100/00100/00100/00100/00100/00100'  # T
    '01110/10001/10001/10001/10001/10001/01110'  # O
    '11110/10001/10001/11110/10000/10000/10000'  # P
  )
  local -a gradient=("$C_BLUE" "$C_BLUE" "$C_SKY" "$C_PALE" "$C_WHITE" "$C_WHITE")
  local -a glyph_rows=()
  local term_cols="${COLUMNS:-80}" scale=2 logo_width pad row g col bit

  if [[ -t 1 ]] && command -v tput >/dev/null 2>&1; then
    term_cols="$(tput cols 2>/dev/null || printf '80')"
  fi
  [[ "$term_cols" =~ ^[0-9]+$ ]] || term_cols=80
  # Keep the logo on one line even in narrow terminal windows.
  (( term_cols >= 76 )) || scale=1
  logo_width=$(( (5 * scale + 2) * 6 - 2 ))
  pad=$(( (term_cols - logo_width) / 2 ))
  (( pad >= 0 )) || pad=0

  for ((row=0; row<7; row++)); do
    printf '%*s' "$pad" ''
    for ((g=0; g<${#glyphs[@]}; g++)); do
      IFS='/' read -r -a glyph_rows <<< "${glyphs[$g]}"
      printf '%b' "${gradient[$g]}$C_BOLD"
      for ((col=0; col<5; col++)); do
        bit="${glyph_rows[$row]:$col:1}"
        if [[ "$bit" == 1 ]]; then
          if (( scale == 2 )); then printf '██'; else printf '█'; fi
        elif (( scale == 2 )); then
          printf '  '
        else
          printf ' '
        fi
      done
      printf '%b' "$C_RESET"
      (( g < ${#glyphs[@]} - 1 )) && printf '  '
    done
    printf '\n'
  done

  printf '\n'
  printf '%b%*sREMOTE LINUX DESKTOP DEPLOYMENT%b\n' "$C_WHITE$C_BOLD" "$(( (term_cols - 31) / 2 > 0 ? (term_cols - 31) / 2 : 0 ))" '' "$C_RESET"
  printf '%b%*sLOCAL GUI  •  REMOTE SSH  •  DOCKER / PODMAN%b\n' "$C_SKY" "$(( (term_cols - 42) / 2 > 0 ? (term_cols - 42) / 2 : 0 ))" '' "$C_RESET"
  printf '\n%bBULUTOS %s%b  Stable desktop installer\n' "$C_BOLD" "$VERSION" "$C_RESET"
  printf '%bLocal GUI  |  Remote deployment  |  Backups  |  Diagnostics%b\n\n' "$C_DIM" "$C_RESET"
}

# Arrow-key menu with numeric fallback for pipes/non-interactive terminals.
menu_select() {
  local prompt="$1"; shift
  local -a options=("$@")
  local selected=0 key rest i total=${#options[@]} answer tty_fd
  (( total > 0 )) || return 1

  # Open the controlling terminal first. Testing only -r /dev/tty is not
  # sufficient in containers, IDE terminals, or detached sessions where the
  # device node exists but there is no controlling terminal.
  tty_fd=''
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]]; then
    if ! { exec {tty_fd}<>/dev/tty; } 2>/dev/null; then
      tty_fd=''
    fi
  fi

  # Non-interactive fallback: keep the installer usable from basic terminals,
  # redirected sessions, and automated smoke tests.
  if [[ -z "$tty_fd" ]]; then
    printf '\n%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET"
    for i in "${!options[@]}"; do
      printf '  %b%2d)%b %s\n' "$C_DIM" "$((i+1))" "$C_RESET" "${options[$i]}"
    done
    printf 'Choose an option [1-%d] (or Q to cancel): ' "$total"
    IFS= read -r answer || return 1
    [[ "$answer" =~ ^[0-9]+$ ]] || return 1
    (( answer >= 1 && answer <= total )) || return 1
    MENU_RESULT=$((answer-1))
    return 0
  fi

  # Keep a stable screen anchor rather than moving the cursor up by a guessed
  # number of lines. The old line-count redraw broke when options wrapped in a
  # narrow terminal or when font/terminal dimensions changed.
  MENU_CURSOR_HIDDEN=1
  printf '\033[?25l' >&"$tty_fd"
  while true; do
    printf '\033[s' >&"$tty_fd"
    printf '%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET" >&"$tty_fd"
    for i in "${!options[@]}"; do
      if (( i == selected )); then
        printf '  %b❯ %s%b\n' "$C_BLUE$C_BOLD" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      else
        printf '    %b%s%b\n' "$C_DIM" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      fi
    done
    printf '%b  Use ↑/↓ or W/S, Enter to select, Q to go back%b' "$C_DIM" "$C_RESET" >&"$tty_fd"

    key=''
    if ! IFS= read -r -s -n1 -u "$tty_fd" key; then
      printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
      MENU_CURSOR_HIDDEN=0
      exec {tty_fd}>&-
      return 1
    fi
    case "$key" in
      ''|$'\n'|$'\r')
        MENU_RESULT=$selected
        printf '\033[u\033[J\033[?25h' >&"$tty_fd"
        printf '  %bSelected:%b %s\n\n' "$C_GREEN" "$C_RESET" "${options[$selected]}" >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 0
        ;;
      $'\x1b')
        rest=''
        IFS= read -r -s -n2 -t 0.25 -u "$tty_fd" rest || true
        case "$rest" in
          '[A'|OA) (( selected > 0 )) && ((selected--)) || true ;;
          '[B'|OB) (( selected < total-1 )) && ((selected++)) || true ;;
          '[H'|'[1~') selected=0 ;;
          '[F'|'[4~') selected=$((total-1)) ;;
        esac
        ;;
      w|W|k|K) (( selected > 0 )) && ((selected--)) || true ;;
      s|S|j|J) (( selected < total-1 )) && ((selected++)) || true ;;
      q|Q)
        printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 1
        ;;
    esac
    # Restore the exact anchor and clear everything below it before drawing
    # again. This works even if a long menu row wrapped onto extra lines.
    printf '\033[u\033[J' >&"$tty_fd"
  done
}

ask_default() {
  local prompt="$1" default="$2" value
  printf '%s [%s]: ' "$prompt" "$default" >&2
  read -r value || return 1
  printf '%s' "${value:-$default}"
}

ask_yes_no() {
  local prompt="$1" default_yes="${2:-yes}"
  if [[ "$default_yes" == yes ]]; then
    menu_select "$prompt" 'Yes' 'No' || return 1
    [[ "$MENU_RESULT" -eq 0 ]]
  else
    menu_select "$prompt" 'No' 'Yes' || return 1
    [[ "$MENU_RESULT" -eq 1 ]]
  fi
}

valid_port() {
  [[ "$1" =~ ^[0-9]{1,5}$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

valid_login_user() {
  [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9._-]*\$?$ ]]
}

valid_host() {
  [[ -n "$1" && "$1" =~ ^[A-Za-z0-9.-]+$ && "$1" != .* && "$1" != *..* ]]
}

root_run() {
  if (( EUID == 0 )); then
    "$@"
  else
    sudo "$@"
  fi
}

load_os_info() {
  [[ -r /etc/os-release ]] || die 'Cannot read /etc/os-release; this script requires a supported Linux distribution.'
  # shellcheck disable=SC1091
  . /etc/os-release
  OS_ID="${ID:-unknown}"
  OS_ID_LIKE="${ID_LIKE:-}"
  OS_PRETTY="${PRETTY_NAME:-$OS_ID}"
  case " $OS_ID $OS_ID_LIKE " in
    *' fedora '*) OS_FAMILY='fedora' ;;
    *' arch '*) OS_FAMILY='arch' ;;
    *' debian '*) OS_FAMILY='debian' ;;
    *) OS_FAMILY='' ;;
  esac
}

check_local_platform() {
  load_os_info
  case "$OS_FAMILY" in
    fedora|arch|debian) ;;
    *)
      log_error "Local GUI installation is supported on Fedora, Arch Linux, and Debian (including their close derivatives)."
      log_error "Detected: ${OS_PRETTY} (ID=${OS_ID}, ID_LIKE=${OS_ID_LIKE:-none})"
      return 1
      ;;
  esac
  log_ok "Supported local system detected: $OS_PRETTY"
}

choose_engine() {
  menu_select 'Choose the container engine:' \
    'Docker Engine (recommended)' \
    'Podman' || return 1
  if (( MENU_RESULT == 0 )); then ENGINE='docker'; else ENGINE='podman'; fi
}

choose_bulutos_image() {
  menu_select 'Choose the Linux base distribution for the desktop:' \
    'Debian (stable, recommended)' 'Ubuntu' 'Fedora' 'Arch Linux' 'Alpine (lightweight)' || return 1
  case "$MENU_RESULT" in
    0) DISTRO='debian' ;;
    1) DISTRO='ubuntu' ;;
    2) DISTRO='fedora' ;;
    3) DISTRO='arch' ;;
    4) DISTRO='alpine' ;;
  esac

  menu_select 'Choose a desktop look and workflow:' \
    'Windows-inspired (KDE Plasma, familiar taskbar)' \
    'macOS-inspired (KDE Plasma, light palette)' \
    'Modern Linux (XFCE, recommended)' \
    'Classic Linux (MATE)' \
    'Keyboard-driven (i3)' \
    'Choose desktop environment manually' || return 1
  case "$MENU_RESULT" in
    0) DESKTOP='kde'; DESKTOP_PROFILE='windows'; PROFILE_LABEL='Windows-inspired KDE' ;;
    1) DESKTOP='kde'; DESKTOP_PROFILE='macos'; PROFILE_LABEL='macOS-inspired KDE' ;;
    2) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Modern XFCE' ;;
    3) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Classic MATE' ;;
    4) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='Minimal i3' ;;
    5)
      local -a desktop_options=('KDE Plasma' 'XFCE' 'MATE' 'i3')
      [[ "$DISTRO" == ubuntu ]] && desktop_options+=('LXQt (Ubuntu only)')
      menu_select 'Choose a desktop environment:' "${desktop_options[@]}" || return 1
      case "$MENU_RESULT" in
        0) DESKTOP='kde'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='KDE Plasma' ;;
        1) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='XFCE' ;;
        2) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='MATE' ;;
        3) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='i3' ;;
        4) DESKTOP='lxqt'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='LXQt' ;;
      esac
      ;;
  esac
  IMAGE="___UPSTREAM_bulutos_IMAGE___:${DISTRO}-${DESKTOP}"

  menu_select 'Choose shared memory size (desktop browser stability):' \
    'Balanced - 1 GB (recommended)' 'Performance - 2 GB' 'Low memory - 768 MB' || return 1
  case "$MENU_RESULT" in
    0) SHM_SIZE='1gb' ;;
    1) SHM_SIZE='2gb' ;;
    2) SHM_SIZE='768m' ;;
  esac
  log_ok "Selected image: $IMAGE"
  log_info "Appearance: $PROFILE_LABEL | Shared memory: $SHM_SIZE"
}

collect_bulutos_settings() {
  local confirm_password
  AUTH_USER="$(ask_default 'Bulut OS login username' 'bulutos')" || return 1
  valid_login_user "$AUTH_USER" || { log_error 'Username may contain letters, numbers, dot, underscore, and hyphen.'; return 1; }
  BULUTOS_PORT="$(ask_default 'Bulut OS HTTPS port' '3001')" || return 1
  valid_port "$BULUTOS_PORT" || { log_error 'Invalid TCP port.'; return 1; }
  TZ_VALUE="$(ask_default 'Timezone (e.g. Europe/Istanbul)' 'Europe/Istanbul')" || return 1
  [[ "$TZ_VALUE" =~ ^[A-Za-z0-9_+./-]+$ ]] || { log_error 'Invalid timezone format.'; return 1; }

  while true; do
    printf 'Bulut OS password (minimum 8 characters): '
    IFS= read -rs BULUTOS_PASSWORD || return 1
    printf '\nConfirm Bulut OS password: '
    IFS= read -rs confirm_password || return 1
    printf '\n'
    (( ${#BULUTOS_PASSWORD} >= 8 )) || { log_warn 'Use a password with at least 8 characters.'; continue; }
    [[ "$BULUTOS_PASSWORD" == "$confirm_password" ]] || { log_warn 'Passwords do not match. Try again.'; continue; }
    break
  done
  unset confirm_password
}

write_config_file() {
  local file="$1" base="$2" bind="$3" port="$4" browser_host="$5" puid="$6" pgid="$7"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$port"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$base"
    printf 'BIND_ADDRESS=%q\n' "$bind"
    printf 'BROWSER_HOST=%q\n' "$browser_host"
    printf 'PUID=%q\n' "$puid"
    printf 'PGID=%q\n' "$pgid"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
    printf 'REPLACE_EXISTING=%q\n' "${REPLACE_EXISTING:-no}"
  } > "$file"
  chmod 600 "$file"
}

# ------------------------ Package installation -----------------------------
install_engine_packages() {
  local engine="$1" family="${2:-}" manager=''
  if command -v apt-get >/dev/null 2>&1; then manager='apt'
  elif command -v dnf >/dev/null 2>&1; then manager='dnf'
  elif command -v yum >/dev/null 2>&1; then manager='yum'
  elif command -v pacman >/dev/null 2>&1; then manager='pacman'
  elif command -v zypper >/dev/null 2>&1; then manager='zypper'
  elif command -v apk >/dev/null 2>&1; then manager='apk'
  fi
  [[ -n "$manager" ]] || { log_error 'No supported package manager found (apt, dnf, yum, pacman, zypper, apk).'; return 1; }

  if [[ "$engine" == docker ]] && command -v docker >/dev/null 2>&1; then
    log_ok 'Docker is already installed.'
    return 0
  fi
  if [[ "$engine" == podman ]] && command -v podman >/dev/null 2>&1; then
    log_ok 'Podman is already installed.'
    return 0
  fi

  log_info "Installing $engine using $manager..."
  case "$engine:$manager" in
    docker:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y docker.io
      ;;
    docker:dnf)
      root_run dnf install -y moby-engine docker-cli || {
        log_warn 'Fedora repository package installation failed; trying the official Docker repository.'
        root_run dnf install -y dnf-plugins-core
        root_run dnf config-manager addrepo --from-repofile=https://download.docker.com/linux/fedora/docker-ce.repo
        root_run dnf install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
      }
      ;;
    docker:yum)
      root_run yum install -y docker || return 1
      ;;
    docker:pacman)
      root_run pacman -Sy --needed --noconfirm docker
      ;;
    docker:zypper)
      root_run zypper --non-interactive install docker
      ;;
    docker:apk)
      root_run apk add docker
      ;;
    podman:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y podman
      ;;
    podman:dnf)
      root_run dnf install -y podman
      ;;
    podman:yum)
      root_run yum install -y podman
      ;;
    podman:pacman)
      root_run pacman -Sy --needed --noconfirm podman
      ;;
    podman:zypper)
      root_run zypper --non-interactive install podman
      ;;
    podman:apk)
      root_run apk add podman
      ;;
    *) log_error "Unsupported engine/package manager pair: $engine/$manager"; return 1 ;;
  esac

  command -v "$engine" >/dev/null 2>&1 || { log_error "$engine was not found after package installation."; return 1; }
  log_ok "$engine package installation completed."
}

ensure_docker_running() {
  # Avoid calling systemctl in containers/chroots where the binary exists but
  # systemd is not PID 1. If the daemon is already reachable, use it as-is.
  if root_run docker info >/dev/null 2>&1; then
    if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
      root_run systemctl enable docker >/dev/null 2>&1 || log_warn 'Could not enable docker.service for startup at boot.'
    fi
    return 0
  fi

  if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
    root_run systemctl enable --now docker || root_run systemctl start docker || return 1
  elif command -v service >/dev/null 2>&1; then
    root_run service docker start || return 1
  else
    log_error 'Docker is installed, but no working systemd/service manager is available to start it.'
    return 1
  fi
  root_run docker info >/dev/null 2>&1 || { log_error 'Docker daemon is not responding. Check the docker service and its logs.'; return 1; }
}

start_engine() {
  local engine="$1"
  if [[ "$engine" == docker ]]; then
    ensure_docker_running || return 1
  else
    root_run podman info >/dev/null 2>&1 || { log_error 'Podman is installed but podman info failed.'; return 1; }
  fi
  log_ok "$engine is ready."
}

# -------------------------- Container runtime -------------------------------
container_exists() {
  local engine="$1" name="$2"
  root_run "$engine" container inspect "$name" >/dev/null 2>&1
}

port_is_busy() {
  local bind="$1" port="$2"
  if command -v ss >/dev/null 2>&1; then
    root_run ss -H -ltn 2>/dev/null | awk -v p=":${port}" -v b="$bind" '
      $4 ~ (p "$") { found=1 }
      END { exit !found }
    '
  else
    return 1
  fi
}

remove_podman_service() {
  local service_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  if command -v systemctl >/dev/null 2>&1; then
    root_run systemctl disable --now bulutos-container.service >/dev/null 2>&1 || true
    root_run rm -f "$service_file"
    root_run systemctl daemon-reload >/dev/null 2>&1 || true
  fi
}

create_podman_service() {
  local unit_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  local podman_bin
  root_run install -d -m 755 "$PODMAN_UNIT_DIR"
  podman_bin="$(command -v podman)"
  if command -v systemctl >/dev/null 2>&1; then
    cat <<UNIT | root_run tee "$unit_file" >/dev/null
[Unit]
Description=BULUTOS desktop container (Podman)
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
ExecStart=${podman_bin} start --attach ${CONTAINER_NAME}
ExecStop=${podman_bin} stop --time 10 ${CONTAINER_NAME}
Restart=always
RestartSec=5
TimeoutStopSec=30

[Install]
WantedBy=multi-user.target
UNIT
    root_run chmod 644 "$unit_file"
    root_run systemctl daemon-reload
    root_run systemctl enable --now bulutos-container.service
  else
    root_run podman start "$CONTAINER_NAME"
    log_warn 'systemd is unavailable; Podman container is running, but automatic startup after reboot is not configured.'
  fi
}

check_host_resources() {
  local arch available_kb disk_kb check_path
  arch="$(uname -m)"
  case "$arch" in
    x86_64|aarch64|arm64) ;;
    *) log_error "Unsupported host architecture for official LinuxServer desktop images: $arch"; return 1 ;;
  esac
  if command -v free >/dev/null 2>&1; then
    available_kb="$(free -k | awk '/^Mem:/ {print $7}')"
    if [[ "$available_kb" =~ ^[0-9]+$ ]] && (( available_kb < 1024*1024 )); then
      log_warn 'Less than 1 GiB of currently available RAM detected. The desktop may be slow.'
    fi
  fi
  check_path="${REMOTE_BASE%/*}"
  [[ -d "$check_path" ]] || check_path="/"
  disk_kb="$(df -Pk "$check_path" 2>/dev/null | awk 'END {print $4}')"
  if [[ "$disk_kb" =~ ^[0-9]+$ ]] && (( disk_kb < 5*1024*1024 )); then
    log_error 'At least 5 GiB of free disk space is recommended before pulling a desktop image.'
    return 1
  fi
  log_ok "Host resource preflight passed ($arch)."
}

apply_desktop_profile() {
  local base="$1" profile="$2" puid="$3" pgid="$4"
  local cfg="$base/config/.config/kdeglobals"
  [[ "$profile" == windows || "$profile" == macos ]] || return 0
  root_run install -d -m 755 "$base/config/.config"
  # Seed only new configurations; never overwrite a user's customized KDE settings.
  if root_run test -e "$cfg"; then
    log_info 'Existing KDE appearance settings found; preserving them.'
    return 0
  fi
  if [[ "$profile" == windows ]]; then
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=BreezeDark
Name=Breeze Dark
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=37,41,49
ForegroundNormal=238,240,244
[Colors:View]
BackgroundNormal=28,31,38
ForegroundNormal=238,240,244
[Colors:Button]
BackgroundNormal=48,53,63
ForegroundNormal=238,240,244
[Colors:Selection]
BackgroundNormal=54,116,210
ForegroundNormal=255,255,255
KDECFG
  else
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=Breeze
Name=Breeze
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=246,247,250
ForegroundNormal=34,37,43
[Colors:View]
BackgroundNormal=255,255,255
ForegroundNormal=34,37,43
[Colors:Button]
BackgroundNormal=239,241,245
ForegroundNormal=34,37,43
[Colors:Selection]
BackgroundNormal=0,122,255
ForegroundNormal=255,255,255
KDECFG
  fi
  root_run chown "${puid}:${pgid}" "$base/config/.config" "$cfg"
  root_run chmod 644 "$cfg"
  log_ok "Applied the $PROFILE_LABEL starting appearance preset."
}

create_bulutos_container() {
  local engine="$1" image="$2" port="$3" bind="$4" auth_user="$5" tz="$6" base="$7" puid="$8" pgid="$9"
  local secret_file="$base/secrets/bulutos-password" selinux_suffix='' config_mount secret_mount
  if command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled; then
    selinux_suffix='Z'
  elif command -v getenforce >/dev/null 2>&1 && [[ "$(getenforce 2>/dev/null || true)" == Enforcing ]]; then
    selinux_suffix='Z'
  fi
  config_mount="$base/config:/config${selinux_suffix:+:$selinux_suffix}"
  secret_mount="$secret_file:/run/secrets/bulutos_password:ro${selinux_suffix:+,$selinux_suffix}"

  root_run install -d -m 755 "$base" "$base/config"
  root_run install -d -m 700 "$base/secrets"
  apply_desktop_profile "$base" "$DESKTOP_PROFILE" "$puid" "$pgid"
  # The secret directory is deliberately root-only (0700), and the secret is
  # root-readable only (0600). When this script is launched by a normal user,
  # a plain `[[ -s ... ]]` check runs without sudo and incorrectly reports the
  # valid secret as missing. Perform the existence/size check with root_run.
  if ! root_run test -s "$secret_file"; then
    log_error "Bulut OS password secret is missing or empty: $secret_file"
    return 1
  fi
  root_run chown -R "${puid}:${pgid}" "$base/config"
  root_run chmod 600 "$secret_file"

  if [[ "$engine" == docker ]]; then
    root_run docker run -d \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      --restart unless-stopped \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
  else
    remove_podman_service
    root_run podman create \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
    create_podman_service
  fi
}

wait_for_bulutos() {
  local engine="$1" port="$2" attempt
  log_info 'Waiting for the Bulut OS desktop service to become available...'
  for attempt in $(seq 1 45); do
    if root_run "$engine" container inspect "$CONTAINER_NAME" >/dev/null 2>&1; then
      local state
      state="$(root_run "$engine" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || true)"
      if [[ "$state" == running ]] && (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then
        log_ok 'Bulut OS desktop is running and accepting HTTPS connections.'
        return 0
      fi
    fi
    sleep 2
  done
  log_warn 'The container exists, but its HTTPS port did not respond within 90 seconds.'
  log_warn "Check logs with: sudo $engine logs --tail 100 $CONTAINER_NAME"
  return 1
}

write_installed_config() {
  local config_path="$1"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$BULUTOS_PORT"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$REMOTE_BASE"
    printf 'BIND_ADDRESS=%q\n' "$BIND_ADDRESS"
    printf 'BROWSER_HOST=%q\n' "$BROWSER_HOST"
    printf 'PUID=%q\n' "$PUID"
    printf 'PGID=%q\n' "$PGID"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
  } | root_run tee "$config_path" >/dev/null
  root_run chmod 600 "$config_path"
}

install_firewall_rule() {
  local port="$1"
  if command -v ufw >/dev/null 2>&1 && root_run ufw status 2>/dev/null | grep -qi active; then
    root_run ufw allow "${port}/tcp" || log_warn 'Could not add the UFW rule automatically.'
  elif command -v firewall-cmd >/dev/null 2>&1 && root_run firewall-cmd --state >/dev/null 2>&1; then
    root_run firewall-cmd --permanent --add-port="${port}/tcp" || log_warn 'Could not add the firewalld rule automatically.'
    root_run firewall-cmd --reload || true
  else
    log_info 'No active UFW/firewalld service detected. Check your provider firewall/security group manually.'
  fi
}

open_browser() {
  local url="$1"
  printf '\n%bOpen BULUTOS in your browser:%b\n  %s\n' "$C_WHITE" "$C_RESET" "$url"
  if command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$url" >/dev/null 2>&1 & disown || true
  elif command -v gio >/dev/null 2>&1; then
    gio open "$url" >/dev/null 2>&1 & disown || true
  else
    log_warn 'No desktop browser launcher (xdg-open/gio) was found. Open the URL manually.'
  fi
}

# --------------------------- Local installation ----------------------------
install_local_flow() {
  local config_path="$REMOTE_BASE/bulutos.conf" secret_path="$REMOTE_BASE/secrets/bulutos-password"
  check_local_platform || return 1
  command -v systemctl >/dev/null 2>&1 || log_warn 'systemd not detected. Docker may still work, but automatic startup may be limited.'
  if (( EUID != 0 )); then
    command -v sudo >/dev/null 2>&1 || { log_error 'sudo is required for local installation. Run as a normal user with sudo privileges.'; return 1; }
    log_info 'Checking sudo permission. Enter your computer password if requested.'
    sudo -v || return 1
  fi

  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  BIND_ADDRESS='127.0.0.1'
  BROWSER_HOST='localhost'
  PUID="${SUDO_UID:-$(id -u)}"
  PGID="${SUDO_GID:-$(id -g)}"
  if [[ "$PUID" == 0 ]]; then PUID=1000; fi
  if [[ "$PGID" == 0 ]]; then PGID=1000; fi
  OPEN_FIREWALL='no'
  REMOTE_BASE="${BULUTOS_DATA_DIR:-$DEFAULT_BASE}"

  printf '\n%bLOCAL INSTALLATION SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Computer:       %s\n  Container:      %s\n  Image:          %s\n  Appearance:     %s\n  Shared memory:  %s\n  Engine:         %s\n  HTTPS URL:      https://localhost:%s\n  Data directory: %s\n  Bind address:   127.0.0.1 (local computer only)\n' \
    "$OS_PRETTY" "$CONTAINER_NAME" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$ENGINE" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The Bulut OS desktop includes a terminal with elevated privileges inside its container. The local install binds only to 127.0.0.1.'
  ask_yes_no 'Install Bulut OS on this computer now?' 'yes' || { log_info 'Installation cancelled.'; return 0; }

  check_host_resources || return 1
  install_engine_packages "$ENGINE" "$OS_FAMILY" || return 1
  start_engine "$ENGINE" || return 1

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    ask_yes_no 'A Bulut OS container already exists. Replace it and keep the existing config directory?' 'no' || return 0
    REPLACE_EXISTING='yes'
    if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
    root_run "$ENGINE" rm -f "$CONTAINER_NAME"
  fi
  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    log_error "Local port $BULUTOS_PORT is already in use. Choose another HTTPS port."
    return 1
  fi

  root_run install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  root_run install -d -m 700 "$REMOTE_BASE/secrets"
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  root_run install -m 600 "$LOCAL_TMP_DIR/bulutos-password" "$secret_path"
  if ! root_run test -s "$secret_path"; then
    log_error "Could not securely create the Bulut OS password secret at $secret_path"
    return 1
  fi
  unset BULUTOS_PASSWORD
  write_installed_config "$config_path"

  log_info "Pulling $IMAGE..."
  root_run "$ENGINE" pull "$IMAGE" || return 1
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" || return 1
  if ! wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    log_warn "The container may still be starting. Inspect: sudo $ENGINE logs --tail 100 $CONTAINER_NAME"
  fi
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD

  log_ok 'Local Bulut OS deployment completed.'
  open_browser "https://localhost:${BULUTOS_PORT}/"
  printf 'Bulut OS username: %s\n' "$AUTH_USER"
  printf 'Bulut OS password: the one you entered during setup.\n'
  log_warn 'The first browser visit may show a self-signed certificate warning. Accept it for localhost.'
}

# ----------------------------- SSH functions -------------------------------
ssh_remote() {
  ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

ssh_remote_tty() {
  ssh -tt "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

collect_ssh_connection() {
  local privilege
  command -v ssh >/dev/null 2>&1 || { log_error 'OpenSSH client is required locally.'; return 1; }
  command -v scp >/dev/null 2>&1 || { log_error 'OpenSSH scp is required locally.'; return 1; }
  printf '\n%b[REMOTE SERVER CONNECTION]%b\n' "$C_BOLD" "$C_RESET"
  read -r -p 'Server IP address or DNS name: ' SSH_HOST || return 1
  valid_host "$SSH_HOST" || { log_error 'Enter a valid IPv4 address or DNS hostname (no URL/path).'; return 1; }
  SSH_PORT="$(ask_default 'SSH port' '22')" || return 1
  valid_port "$SSH_PORT" || { log_error 'Invalid SSH port.'; return 1; }
  read -r -p 'SSH username: ' SSH_USER || return 1
  valid_login_user "$SSH_USER" || { log_error 'Invalid SSH username.'; return 1; }
  SSH_TARGET="${SSH_USER}@${SSH_HOST}"
  SSH_OPTIONS=(
    -p "$SSH_PORT"
    -o ConnectTimeout=15
    -o ServerAliveInterval=15
    -o ServerAliveCountMax=3
    -o StrictHostKeyChecking=accept-new
    -o PreferredAuthentications=publickey,keyboard-interactive,password
    -o BatchMode=no
  )

  log_info 'Testing SSH connection. OpenSSH will prompt for the SSH password/key if needed.'
  ssh_remote 'printf "SSH connection successful.\n"' </dev/null || { log_error 'SSH connection failed.'; return 1; }
  privilege="$(ssh_remote 'if [ "$(id -u)" -eq 0 ]; then echo root; elif command -v sudo >/dev/null 2>&1; then echo sudo; else echo no-sudo; fi' </dev/null)" || return 1
  case "$privilege" in
    root) REMOTE_PRIVILEGE='root'; log_ok 'Remote account is root.' ;;
    sudo) REMOTE_PRIVILEGE='sudo'; log_info 'Remote sudo is available; sudo may prompt during installation.' ;;
    *) log_error 'Remote account must be root or have sudo installed.'; return 1 ;;
  esac
}

upload_remote_payloads() {
  local scp_options=(-P "$SSH_PORT" -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new)
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"; chmod 700 \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp "${scp_options[@]}" "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/install.conf" "$SSH_TARGET:${REMOTE_REL}/install.conf" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/bulutos-password" "$SSH_TARGET:${REMOTE_REL}/bulutos-password" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"; chmod 600 \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\"" </dev/null
}

run_remote_root_command() {
  local remote_command="$1"
  if [[ "$REMOTE_PRIVILEGE" == root ]]; then
    ssh_remote "$remote_command"
  else
    ssh_remote_tty "sudo $remote_command"
  fi
}

remove_remote_temp() {
  if [[ "$REMOTE_TMP_CREATED" == 1 && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
    REMOTE_TMP_CREATED=0
  fi
}

# ------------------------ Remote server deployment -------------------------
install_remote_flow() {
  local public_host config_file password_file remote_command
  collect_ssh_connection || return 1
  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  public_host="$(ask_default 'Public server IP/DNS for the browser URL' "$SSH_HOST")" || return 1
  valid_host "$public_host" || { log_error 'Enter a valid public IP address or DNS hostname.'; return 1; }
  BROWSER_HOST="$public_host"
  BIND_ADDRESS='0.0.0.0'
  PUID='1000'
  PGID='1000'
  REMOTE_BASE="${BULUTOS_REMOTE_BASE:-/opt/bulutos}"
  OPEN_FIREWALL='no'
  REPLACE_EXISTING='no'
  if ask_yes_no 'Replace an existing Bulut OS container named bulutos if present? Persistent /config data will be kept.' 'no'; then REPLACE_EXISTING='yes'; fi
  if ask_yes_no 'Add an allow rule to UFW/firewalld on the remote server?' 'no'; then OPEN_FIREWALL='yes'; fi

  printf '\n%bREMOTE DEPLOYMENT SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Server:       %s\n  SSH user:     %s\n  Engine:       %s\n  Container image: %s\n  Appearance:   %s\n  Shared memory: %s\n  HTTPS URL:    https://%s:%s\n  Data:         %s/config\n' \
    "$SSH_HOST" "$SSH_USER" "$ENGINE" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$BROWSER_HOST" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The desktop environment includes a terminal with passwordless sudo inside the container. Do not expose it publicly without stronger protection such as a VPN or authenticated reverse proxy.'
  ask_yes_no 'Deploy Bulut OS to the remote server now?' 'no' || { log_info 'Deployment cancelled.'; return 0; }

  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  write_config_file "$LOCAL_TMP_DIR/install.conf" "$REMOTE_BASE" "$BIND_ADDRESS" "$BULUTOS_PORT" "$BROWSER_HOST" "$PUID" "$PGID"
  upload_remote_payloads || { remove_remote_temp; log_error 'Could not upload installer files to the server.'; return 1; }

  config_file="\$HOME/${REMOTE_REL}/install.conf"
  password_file="\$HOME/${REMOTE_REL}/bulutos-password"
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --remote-install \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\""
  log_info 'Running package installation and Bulut OS deployment on the remote server...'
  if ! run_remote_root_command "$remote_command"; then
    remove_remote_temp
    rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
    unset BULUTOS_PASSWORD
    log_error 'Remote deployment failed. Check the server output above; existing data was not intentionally removed.'
    return 1
  fi
  remove_remote_temp
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD
  log_ok 'Remote Bulut OS deployment completed.'
  printf '\n%bOpen this address in your browser:%b\n  https://%s:%s/\n' "$C_WHITE" "$C_RESET" "$BROWSER_HOST" "$BULUTOS_PORT"
  printf 'Bulut OS username: %s\nBulut OS password: the one you entered during setup.\n' "$AUTH_USER"
  log_warn 'Allow TCP port 3001 (or your selected port) in the provider firewall/security group. The container uses its own self-signed HTTPS certificate.'
}

# ----------------------------- Root operations -----------------------------
root_log() { printf '[%s] %s\n' "$1" "$2"; }
root_fail() { root_log FAIL "$*" >&2; exit 1; }

root_load_config() {
  local config_path="$1"
  [[ "$(id -u)" -eq 0 ]] || root_fail 'Internal root mode must run as root.'
  [[ -r "$config_path" ]] || root_fail "Configuration file not found: $config_path"
  # shellcheck disable=SC1090
  . "$config_path"
  : "${ENGINE:?Missing ENGINE}" "${IMAGE:?Missing IMAGE}" "${BULUTOS_PORT:?Missing BULUTOS_PORT}" \
    "${AUTH_USER:?Missing AUTH_USER}" "${TZ_VALUE:?Missing TZ_VALUE}" "${REMOTE_BASE:?Missing REMOTE_BASE}"
  CONTAINER_NAME="${CONTAINER_NAME:-bulutos}"
  BIND_ADDRESS="${BIND_ADDRESS:-0.0.0.0}"
  PUID="${PUID:-1000}"
  PGID="${PGID:-1000}"
  DESKTOP_PROFILE="${DESKTOP_PROFILE:-classic}"
  SHM_SIZE="${SHM_SIZE:-1gb}"
  [[ "$SHM_SIZE" =~ ^[0-9]+(m|g)b?$ ]] || root_fail 'Invalid shared memory size.'
  [[ "$DESKTOP_PROFILE" =~ ^(windows|macos|classic|minimal)$ ]] || root_fail 'Invalid desktop profile.'
  case "$DESKTOP_PROFILE" in
    windows) PROFILE_LABEL='Windows-inspired KDE' ;;
    macos) PROFILE_LABEL='macOS-inspired KDE' ;;
    minimal) PROFILE_LABEL='Minimal desktop' ;;
    *) PROFILE_LABEL='Classic Linux desktop' ;;
  esac
  [[ "$ENGINE" == docker || "$ENGINE" == podman ]] || root_fail 'Invalid engine in configuration.'
  [[ "$IMAGE" =~ ^lscr\.io/linuxserver/bulutos:[a-z0-9-]+$ ]] || root_fail 'Invalid official LinuxServer desktop image tag.'
  valid_port "$BULUTOS_PORT" || root_fail 'Invalid Bulut OS port.'
  [[ "$BIND_ADDRESS" == 127.0.0.1 || "$BIND_ADDRESS" == 0.0.0.0 ]] || root_fail 'Invalid bind address.'
}

root_install_firewall() {
  [[ "${OPEN_FIREWALL:-no}" == yes ]] || return 0
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi active; then
    ufw allow "${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add UFW allow rule.'
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port="${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add firewalld allow rule.'
    firewall-cmd --reload || true
  else
    root_log INFO 'No active UFW/firewalld detected; configure the network firewall manually.'
  fi
}

root_deploy_from_config() {
  local config_path="$1" password_path="$2" config_owner
  root_load_config "$config_path"
  [[ -s "$password_path" ]] || root_fail 'Bulut OS password file is empty or missing.'
  check_host_resources || root_fail 'Host resource preflight failed.'
  command -v "$ENGINE" >/dev/null 2>&1 || install_engine_packages "$ENGINE" "${OS_FAMILY:-}"
  if [[ "$ENGINE" == docker ]]; then
    ensure_docker_running || root_fail 'Docker daemon is not responding or could not be started.'
  else
    podman info >/dev/null 2>&1 || root_fail 'Podman is not responding.'
  fi

  install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  install -d -m 700 "$REMOTE_BASE/secrets"
  install -m 600 "$password_path" "$REMOTE_BASE/secrets/bulutos-password"
  chown -R "${PUID}:${PGID}" "$REMOTE_BASE/config"

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    if [[ "${REPLACE_EXISTING:-no}" == yes ]]; then
      root_log INFO 'Replacing existing container while preserving /config...'
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
    else
      root_fail "Container $CONTAINER_NAME already exists. Stop it or choose a different name before installing."
    fi
  fi

  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    root_fail "TCP port $BULUTOS_PORT on $BIND_ADDRESS is already in use."
  fi
  root_log INFO "Pulling $IMAGE..."
  "$ENGINE" pull "$IMAGE"
  root_log INFO 'Creating Bulut OS container...'
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID"
  install -m 600 "$config_path" "$REMOTE_BASE/bulutos.conf"
  root_install_firewall
  wait_for_bulutos "$ENGINE" "$BULUTOS_PORT" || root_fail 'Bulut OS was created but its HTTPS port did not become ready. Inspect container logs.'
  root_log OK 'Bulut OS container has been created and is responding.'
  printf 'BULUTOS_URL=https://%s:%s/\n' "${BROWSER_HOST:-localhost}" "$BULUTOS_PORT"
}

create_config_backup() {
  local backup_dir="$REMOTE_BASE/backups" archive
  [[ -d "$REMOTE_BASE/config" ]] || { log_error "Config directory not found: $REMOTE_BASE/config"; return 1; }
  root_run install -d -m 700 "$backup_dir"
  archive="$backup_dir/bulutos-config-$(date +%Y%m%d-%H%M%S)-$$-${RANDOM:-0}.tar.gz"
  log_info 'Creating a backup of persistent Bulutos configuration...'
  if ! root_run tar --numeric-owner -czf "$archive" -C "$REMOTE_BASE" config; then
    root_run rm -f "$archive"
    log_error 'Backup failed; the original configuration was not changed.'
    return 1
  fi
  root_run chmod 600 "$archive"
  log_ok "Backup created: $archive"
  log_warn 'The backup contains desktop files and personal data. Keep it private.'
}

run_bulutos_diagnostics() {
  local state='missing' secret_path="$REMOTE_BASE/secrets/bulutos-password" config_path="$REMOTE_BASE/bulutos.conf"
  printf '\n%bBULUTOS DIAGNOSTICS%b\n' "$C_BOLD" "$C_RESET"
  printf 'Host: %s | Architecture: %s\n' "$(hostname)" "$(uname -m)"
  printf 'Data path: %s\n' "$REMOTE_BASE"
  df -h "$REMOTE_BASE" 2>/dev/null || true
  if command -v "$ENGINE" >/dev/null 2>&1; then
    log_ok "$ENGINE command is installed."
    if root_run "$ENGINE" info >/dev/null 2>&1; then log_ok "$ENGINE daemon responds."; else log_error "$ENGINE daemon is not responding."; fi
    if container_exists "$ENGINE" "$CONTAINER_NAME"; then
      state="$(root_run "$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
      printf 'Container state: %s\n' "$state"
      root_run "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$" || true
      if [[ "$state" == running ]]; then
        if (exec 3<>"/dev/tcp/127.0.0.1/$BULUTOS_PORT") 2>/dev/null; then log_ok "Local TCP port $BULUTOS_PORT accepts connections."; else log_warn "Port $BULUTOS_PORT did not respond locally."; fi
      fi
    else
      log_warn 'Bulut OS container was not found.'
    fi
  else
    log_error "$ENGINE is not installed."
  fi
  root_run test -s "$secret_path" && log_ok 'Password secret exists.' || log_error 'Password secret is missing or empty.'
  root_run test -s "$config_path" && log_ok 'Installer configuration exists.' || log_warn 'Installer configuration is missing.'
  printf '\nRecent container logs:\n'
  if command -v "$ENGINE" >/dev/null 2>&1; then root_run "$ENGINE" logs --tail 60 "$CONTAINER_NAME" 2>&1 || true; fi
}

safe_update_container() {
  local rollback_name="${CONTAINER_NAME}.rollback.$(date +%s).$$" old_exists=0 old_state
  "$ENGINE" pull "$IMAGE" || root_fail 'Could not download the new desktop image; the current container was left unchanged.'
  create_config_backup || root_fail 'Automatic config backup failed; update was cancelled.'

  if [[ "$ENGINE" == podman ]]; then
    remove_podman_service
  fi
  old_state="$("$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
  if [[ "$old_state" == running ]]; then
    "$ENGINE" stop "$CONTAINER_NAME" >/dev/null || root_fail 'Could not stop the current desktop; update cancelled.'
  fi
  if ! "$ENGINE" rename "$CONTAINER_NAME" "$rollback_name"; then
    [[ "$old_state" != running ]] || "$ENGINE" start "$CONTAINER_NAME" >/dev/null 2>&1 || true
    root_fail 'Could not stage the current container for rollback; the current desktop was restarted if it had been running.'
  fi
  old_exists=1

  if create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" \
      && wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    "$ENGINE" rm -f "$rollback_name" || log_warn "Old rollback container remains as $rollback_name."
    log_ok 'Bulut OS update completed successfully.'
    return 0
  fi

  log_error 'The updated container did not start correctly. Restoring the previous container...'
  if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
  "$ENGINE" rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
  if (( old_exists )); then
    if ! "$ENGINE" rename "$rollback_name" "$CONTAINER_NAME"; then
      "$ENGINE" start "$rollback_name" >/dev/null 2>&1 || true
      root_fail "Automatic rename rollback failed. Previous container remains named $rollback_name; it was started when possible."
    fi
    if [[ "$ENGINE" == podman ]]; then
      create_podman_service || root_fail 'Previous container was restored but its Podman service could not be enabled.'
    else
      "$ENGINE" start "$CONTAINER_NAME" || root_fail 'Previous container was restored but could not be started.'
    fi
  fi
  root_fail 'Update failed. Previous container restored; config backup retained.'
}

root_manage() {
  local action="$1" config_path="$2"
  root_load_config "$config_path"
  if ! container_exists "$ENGINE" "$CONTAINER_NAME"; then
    case "$action" in
      diagnose|backup) ;;
      *) root_fail "Container $CONTAINER_NAME does not exist on this system." ;;
    esac
  fi
  case "$action" in
    status)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl --no-pager --full status bulutos-container.service || true; fi
      "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$"
      ;;
    logs)
      "$ENGINE" logs --tail 120 "$CONTAINER_NAME"
      ;;
    restart)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl restart bulutos-container.service
      else "$ENGINE" restart "$CONTAINER_NAME"; fi
      ;;
    stop)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl stop bulutos-container.service
      else "$ENGINE" stop "$CONTAINER_NAME"; fi
      ;;
    start)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl start bulutos-container.service
      else "$ENGINE" start "$CONTAINER_NAME"; fi
      ;;
    backup)
      create_config_backup
      ;;
    diagnose)
      run_bulutos_diagnostics
      ;;
    update)
      safe_update_container
      ;;
    remove)
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
      root_log OK 'Container removed. Persistent configuration and password files were kept.'
      ;;
    *) root_fail "Unknown management action: $action" ;;
  esac
}

# ----------------------------- Management UI -------------------------------
MANAGE_ACTION=''
choose_manage_action() {
  menu_select 'BULUTOS CONTROL CENTER - choose an action:' \
    'Overview / status' \
    'View recent logs' \
    'Restart desktop' \
    'Stop desktop' \
    'Start desktop' \
    'Create a config backup' \
    'Run diagnostics and view logs' \
    'Update image (automatic backup first)' \
    'Remove container (keep personal data)' \
    'Return to main menu' || return 1
  case "$MENU_RESULT" in
    0) MANAGE_ACTION='status' ;;
    1) MANAGE_ACTION='logs' ;;
    2) MANAGE_ACTION='restart' ;;
    3) MANAGE_ACTION='stop' ;;
    4) MANAGE_ACTION='start' ;;
    5) MANAGE_ACTION='backup' ;;
    6) MANAGE_ACTION='diagnose' ;;
    7) MANAGE_ACTION='update' ;;
    8) MANAGE_ACTION='remove' ;;
    *) MANAGE_ACTION='back' ;;
  esac
}

local_manage_flow() {
  local action
  [[ -f "$REMOTE_BASE/bulutos.conf" ]] || { log_error "Local BULUTOS config was not found at $REMOTE_BASE/bulutos.conf"; return 1; }
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  root_run bash "$SCRIPT_PATH" --root-manage "$action" "$REMOTE_BASE/bulutos.conf"
}

remote_manage_flow() {
  local action remote_command remote_config
  collect_ssh_connection || return 1
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the remote Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  remote_config="$(ask_default 'Remote Bulut OS config file' '/opt/bulutos/bulutos.conf')" || return 1
  [[ "$remote_config" =~ ^/[A-Za-z0-9._/-]+$ && ! "$remote_config" =~ (^|/)\.\.(/|$) ]] || { log_error 'Use an absolute remote config path with only letters, numbers, dots, underscores, slashes, and hyphens; .. components are not allowed.'; return 1; }
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp -P "$SSH_PORT" -o StrictHostKeyChecking=accept-new "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"" </dev/null || return 1
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --root-manage $action \"$remote_config\""
  run_remote_root_command "$remote_command"
  remove_remote_temp
}

# ------------------------------ Entry point ---------------------------------
show_help() {
  cat <<HELP
BULUTOS ${VERSION}

Usage:
  ./bulutos.sh                 Open the interactive installer
  ./bulutos.sh --help          Show this help
  ./bulutos.sh --version       Show version

Main features:
  - Install Bulut OS locally on Debian, Fedora, Arch Linux, and close derivatives.
  - Open the Bulut OS desktop GUI automatically in the local browser.
  - Deploy Bulut OS to another Linux server over SSH.
  - Official Alpine, Ubuntu, Debian, Fedora, and Arch Linux desktop images.
  - KDE, XFCE, MATE, i3, and Ubuntu LXQt desktop choices.
  - Windows-inspired and macOS-inspired KDE appearance presets.
  - Config backups, host resource preflight, and diagnostics.
  - Local installation binds to 127.0.0.1 only.

Note:
  Windows/macOS presets are Linux desktop appearance profiles, not Windows/macOS OS installs.
  Actual Windows/macOS machines must be provided separately and accessed with a remote desktop client.
HELP
}

main() {
  case "${1:-}" in
    --remote-install)
      [[ $# -eq 3 ]] || die 'Usage: --remote-install CONFIG_FILE PASSWORD_FILE'
      root_deploy_from_config "$2" "$3"
      return
      ;;
    --root-manage)
      [[ $# -eq 3 ]] || die 'Usage: --root-manage ACTION CONFIG_FILE'
      root_manage "$2" "$3"
      return
      ;;
    --help|-h) show_help; return ;;
    --version) printf '%s\n' "$VERSION"; return ;;
    --) shift ;;
    '') ;;
    *) die "Unknown argument: $1 (try --help)" ;;
  esac

  banner
  printf 'Choose local installation to open the desktop GUI on this computer,\n'
  printf 'or SSH deployment to install Bulut OS on a different Linux server.\n'
  printf 'The installer is one Bash file; Python and separate remote scripts are not required.\n\n'
  command -v bash >/dev/null 2>&1 || die 'Bash is required.'
  [[ -r "$SCRIPT_PATH" ]] || die 'Could not locate the running bulutos.sh file.'

  while true; do
    menu_select 'BULUTOS - DEPLOYMENT CENTER' \
      'Install on this computer  |  Open a local desktop GUI' \
      'Deploy to another server  |  SSH connection' \
      'Manage local desktop  |  Backups and diagnostics' \
      'Manage remote desktop  |  SSH connection' \
      'Exit BULUTOS' || return 1
    case "$MENU_RESULT" in
      0) install_local_flow || log_error 'Local installation did not complete.' ;;
      1) install_remote_flow || log_error 'Remote installation did not complete.' ;;
      2) local_manage_flow || log_error 'Local management action did not complete.' ;;
      3) remote_manage_flow || log_error 'Remote management action did not complete.' ;;
      4) printf 'Goodbye.\n'; return 0 ;;
    esac
    printf '\nPress Enter to return to the main menu... '
    read -r _ || true
    banner
  done
}

SCRIPT_PATH="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/$(basename -- "${BASH_SOURCE[0]}")"
main "$@"\\033[38;5;82m'
  C_YELLOW=
else
  C_BLUE='' C_SKY='' C_PALE='' C_WHITE='' C_GREEN='' C_YELLOW='' C_RED='' C_DIM='' C_BOLD='' C_RESET=''
fi
MENU_CURSOR_HIDDEN=0

restore_terminal_ui() {
  if [[ "$MENU_CURSOR_HIDDEN" == 1 ]]; then
    printf '\033[?25h%b' "$C_RESET" >/dev/tty 2>/dev/null || true
    MENU_CURSOR_HIDDEN=0
  fi
}

log_info()  { printf '%b[INFO]%b %s\n' "$C_SKY" "$C_RESET" "$*"; }
log_ok()    { printf '%b[ OK ]%b %s\n' "$C_GREEN" "$C_RESET" "$*"; }
log_warn()  { printf '%b[WARN]%b %s\n' "$C_YELLOW" "$C_RESET" "$*"; }
log_error() { printf '%b[FAIL]%b %s\n' "$C_RED" "$C_RESET" "$*" >&2; }
die()       { log_error "$*"; exit 1; }

cleanup() {
  local status=$?
  restore_terminal_ui
  if [[ "$REMOTE_TMP_CREATED" == "1" && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
  fi
  if [[ -n "$LOCAL_TMP_DIR" && -d "$LOCAL_TMP_DIR" ]]; then
    rm -rf -- "$LOCAL_TMP_DIR"
  fi
  unset BULUTOS_PASSWORD 2>/dev/null || true
  return "$status"
}
trap cleanup EXIT

banner() {
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]] && command -v clear >/dev/null 2>&1; then
    clear 2>/dev/null || printf '\033[2J\033[H'
  fi

  # Large 5x7 BULUTOS lettering, inspired by the original reference image.
  # It is rendered internally so no FIGlet/font package is required.
  local -a glyphs=(
    '10001/10001/10101/10101/10101/10101/01010'  # W
    '11111/10000/10000/11110/10000/10000/11111'  # E
    '11110/10001/10001/11110/10001/10001/11110'  # B
    '11111/00100/00100/00100/00100/00100/00100'  # T
    '01110/10001/10001/10001/10001/10001/01110'  # O
    '11110/10001/10001/11110/10000/10000/10000'  # P
  )
  local -a gradient=("$C_BLUE" "$C_BLUE" "$C_SKY" "$C_PALE" "$C_WHITE" "$C_WHITE")
  local -a glyph_rows=()
  local term_cols="${COLUMNS:-80}" scale=2 logo_width pad row g col bit

  if [[ -t 1 ]] && command -v tput >/dev/null 2>&1; then
    term_cols="$(tput cols 2>/dev/null || printf '80')"
  fi
  [[ "$term_cols" =~ ^[0-9]+$ ]] || term_cols=80
  # Keep the logo on one line even in narrow terminal windows.
  (( term_cols >= 76 )) || scale=1
  logo_width=$(( (5 * scale + 2) * 6 - 2 ))
  pad=$(( (term_cols - logo_width) / 2 ))
  (( pad >= 0 )) || pad=0

  for ((row=0; row<7; row++)); do
    printf '%*s' "$pad" ''
    for ((g=0; g<${#glyphs[@]}; g++)); do
      IFS='/' read -r -a glyph_rows <<< "${glyphs[$g]}"
      printf '%b' "${gradient[$g]}$C_BOLD"
      for ((col=0; col<5; col++)); do
        bit="${glyph_rows[$row]:$col:1}"
        if [[ "$bit" == 1 ]]; then
          if (( scale == 2 )); then printf '██'; else printf '█'; fi
        elif (( scale == 2 )); then
          printf '  '
        else
          printf ' '
        fi
      done
      printf '%b' "$C_RESET"
      (( g < ${#glyphs[@]} - 1 )) && printf '  '
    done
    printf '\n'
  done

  printf '\n'
  printf '%b%*sREMOTE LINUX DESKTOP DEPLOYMENT%b\n' "$C_WHITE$C_BOLD" "$(( (term_cols - 31) / 2 > 0 ? (term_cols - 31) / 2 : 0 ))" '' "$C_RESET"
  printf '%b%*sLOCAL GUI  •  REMOTE SSH  •  DOCKER / PODMAN%b\n' "$C_SKY" "$(( (term_cols - 42) / 2 > 0 ? (term_cols - 42) / 2 : 0 ))" '' "$C_RESET"
  printf '\n%bBULUTOS %s%b  Stable desktop installer\n' "$C_BOLD" "$VERSION" "$C_RESET"
  printf '%bLocal GUI  |  Remote deployment  |  Backups  |  Diagnostics%b\n\n' "$C_DIM" "$C_RESET"
}

# Arrow-key menu with numeric fallback for pipes/non-interactive terminals.
menu_select() {
  local prompt="$1"; shift
  local -a options=("$@")
  local selected=0 key rest i total=${#options[@]} answer tty_fd
  (( total > 0 )) || return 1

  # Open the controlling terminal first. Testing only -r /dev/tty is not
  # sufficient in containers, IDE terminals, or detached sessions where the
  # device node exists but there is no controlling terminal.
  tty_fd=''
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]]; then
    if ! { exec {tty_fd}<>/dev/tty; } 2>/dev/null; then
      tty_fd=''
    fi
  fi

  # Non-interactive fallback: keep the installer usable from basic terminals,
  # redirected sessions, and automated smoke tests.
  if [[ -z "$tty_fd" ]]; then
    printf '\n%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET"
    for i in "${!options[@]}"; do
      printf '  %b%2d)%b %s\n' "$C_DIM" "$((i+1))" "$C_RESET" "${options[$i]}"
    done
    printf 'Choose an option [1-%d] (or Q to cancel): ' "$total"
    IFS= read -r answer || return 1
    [[ "$answer" =~ ^[0-9]+$ ]] || return 1
    (( answer >= 1 && answer <= total )) || return 1
    MENU_RESULT=$((answer-1))
    return 0
  fi

  # Keep a stable screen anchor rather than moving the cursor up by a guessed
  # number of lines. The old line-count redraw broke when options wrapped in a
  # narrow terminal or when font/terminal dimensions changed.
  MENU_CURSOR_HIDDEN=1
  printf '\033[?25l' >&"$tty_fd"
  while true; do
    printf '\033[s' >&"$tty_fd"
    printf '%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET" >&"$tty_fd"
    for i in "${!options[@]}"; do
      if (( i == selected )); then
        printf '  %b❯ %s%b\n' "$C_BLUE$C_BOLD" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      else
        printf '    %b%s%b\n' "$C_DIM" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      fi
    done
    printf '%b  Use ↑/↓ or W/S, Enter to select, Q to go back%b' "$C_DIM" "$C_RESET" >&"$tty_fd"

    key=''
    if ! IFS= read -r -s -n1 -u "$tty_fd" key; then
      printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
      MENU_CURSOR_HIDDEN=0
      exec {tty_fd}>&-
      return 1
    fi
    case "$key" in
      ''|$'\n'|$'\r')
        MENU_RESULT=$selected
        printf '\033[u\033[J\033[?25h' >&"$tty_fd"
        printf '  %bSelected:%b %s\n\n' "$C_GREEN" "$C_RESET" "${options[$selected]}" >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 0
        ;;
      $'\x1b')
        rest=''
        IFS= read -r -s -n2 -t 0.25 -u "$tty_fd" rest || true
        case "$rest" in
          '[A'|OA) (( selected > 0 )) && ((selected--)) || true ;;
          '[B'|OB) (( selected < total-1 )) && ((selected++)) || true ;;
          '[H'|'[1~') selected=0 ;;
          '[F'|'[4~') selected=$((total-1)) ;;
        esac
        ;;
      w|W|k|K) (( selected > 0 )) && ((selected--)) || true ;;
      s|S|j|J) (( selected < total-1 )) && ((selected++)) || true ;;
      q|Q)
        printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 1
        ;;
    esac
    # Restore the exact anchor and clear everything below it before drawing
    # again. This works even if a long menu row wrapped onto extra lines.
    printf '\033[u\033[J' >&"$tty_fd"
  done
}

ask_default() {
  local prompt="$1" default="$2" value
  printf '%s [%s]: ' "$prompt" "$default" >&2
  read -r value || return 1
  printf '%s' "${value:-$default}"
}

ask_yes_no() {
  local prompt="$1" default_yes="${2:-yes}"
  if [[ "$default_yes" == yes ]]; then
    menu_select "$prompt" 'Yes' 'No' || return 1
    [[ "$MENU_RESULT" -eq 0 ]]
  else
    menu_select "$prompt" 'No' 'Yes' || return 1
    [[ "$MENU_RESULT" -eq 1 ]]
  fi
}

valid_port() {
  [[ "$1" =~ ^[0-9]{1,5}$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

valid_login_user() {
  [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9._-]*\$?$ ]]
}

valid_host() {
  [[ -n "$1" && "$1" =~ ^[A-Za-z0-9.-]+$ && "$1" != .* && "$1" != *..* ]]
}

root_run() {
  if (( EUID == 0 )); then
    "$@"
  else
    sudo "$@"
  fi
}

load_os_info() {
  [[ -r /etc/os-release ]] || die 'Cannot read /etc/os-release; this script requires a supported Linux distribution.'
  # shellcheck disable=SC1091
  . /etc/os-release
  OS_ID="${ID:-unknown}"
  OS_ID_LIKE="${ID_LIKE:-}"
  OS_PRETTY="${PRETTY_NAME:-$OS_ID}"
  case " $OS_ID $OS_ID_LIKE " in
    *' fedora '*) OS_FAMILY='fedora' ;;
    *' arch '*) OS_FAMILY='arch' ;;
    *' debian '*) OS_FAMILY='debian' ;;
    *) OS_FAMILY='' ;;
  esac
}

check_local_platform() {
  load_os_info
  case "$OS_FAMILY" in
    fedora|arch|debian) ;;
    *)
      log_error "Local GUI installation is supported on Fedora, Arch Linux, and Debian (including their close derivatives)."
      log_error "Detected: ${OS_PRETTY} (ID=${OS_ID}, ID_LIKE=${OS_ID_LIKE:-none})"
      return 1
      ;;
  esac
  log_ok "Supported local system detected: $OS_PRETTY"
}

choose_engine() {
  menu_select 'Choose the container engine:' \
    'Docker Engine (recommended)' \
    'Podman' || return 1
  if (( MENU_RESULT == 0 )); then ENGINE='docker'; else ENGINE='podman'; fi
}

choose_bulutos_image() {
  menu_select 'Choose the Linux base distribution for the desktop:' \
    'Debian (stable, recommended)' 'Ubuntu' 'Fedora' 'Arch Linux' 'Alpine (lightweight)' || return 1
  case "$MENU_RESULT" in
    0) DISTRO='debian' ;;
    1) DISTRO='ubuntu' ;;
    2) DISTRO='fedora' ;;
    3) DISTRO='arch' ;;
    4) DISTRO='alpine' ;;
  esac

  menu_select 'Choose a desktop look and workflow:' \
    'Windows-inspired (KDE Plasma, familiar taskbar)' \
    'macOS-inspired (KDE Plasma, light palette)' \
    'Modern Linux (XFCE, recommended)' \
    'Classic Linux (MATE)' \
    'Keyboard-driven (i3)' \
    'Choose desktop environment manually' || return 1
  case "$MENU_RESULT" in
    0) DESKTOP='kde'; DESKTOP_PROFILE='windows'; PROFILE_LABEL='Windows-inspired KDE' ;;
    1) DESKTOP='kde'; DESKTOP_PROFILE='macos'; PROFILE_LABEL='macOS-inspired KDE' ;;
    2) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Modern XFCE' ;;
    3) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Classic MATE' ;;
    4) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='Minimal i3' ;;
    5)
      local -a desktop_options=('KDE Plasma' 'XFCE' 'MATE' 'i3')
      [[ "$DISTRO" == ubuntu ]] && desktop_options+=('LXQt (Ubuntu only)')
      menu_select 'Choose a desktop environment:' "${desktop_options[@]}" || return 1
      case "$MENU_RESULT" in
        0) DESKTOP='kde'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='KDE Plasma' ;;
        1) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='XFCE' ;;
        2) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='MATE' ;;
        3) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='i3' ;;
        4) DESKTOP='lxqt'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='LXQt' ;;
      esac
      ;;
  esac
  IMAGE="___UPSTREAM_bulutos_IMAGE___:${DISTRO}-${DESKTOP}"

  menu_select 'Choose shared memory size (desktop browser stability):' \
    'Balanced - 1 GB (recommended)' 'Performance - 2 GB' 'Low memory - 768 MB' || return 1
  case "$MENU_RESULT" in
    0) SHM_SIZE='1gb' ;;
    1) SHM_SIZE='2gb' ;;
    2) SHM_SIZE='768m' ;;
  esac
  log_ok "Selected image: $IMAGE"
  log_info "Appearance: $PROFILE_LABEL | Shared memory: $SHM_SIZE"
}

collect_bulutos_settings() {
  local confirm_password
  AUTH_USER="$(ask_default 'Bulut OS login username' 'bulutos')" || return 1
  valid_login_user "$AUTH_USER" || { log_error 'Username may contain letters, numbers, dot, underscore, and hyphen.'; return 1; }
  BULUTOS_PORT="$(ask_default 'Bulut OS HTTPS port' '3001')" || return 1
  valid_port "$BULUTOS_PORT" || { log_error 'Invalid TCP port.'; return 1; }
  TZ_VALUE="$(ask_default 'Timezone (e.g. Europe/Istanbul)' 'Europe/Istanbul')" || return 1
  [[ "$TZ_VALUE" =~ ^[A-Za-z0-9_+./-]+$ ]] || { log_error 'Invalid timezone format.'; return 1; }

  while true; do
    printf 'Bulut OS password (minimum 8 characters): '
    IFS= read -rs BULUTOS_PASSWORD || return 1
    printf '\nConfirm Bulut OS password: '
    IFS= read -rs confirm_password || return 1
    printf '\n'
    (( ${#BULUTOS_PASSWORD} >= 8 )) || { log_warn 'Use a password with at least 8 characters.'; continue; }
    [[ "$BULUTOS_PASSWORD" == "$confirm_password" ]] || { log_warn 'Passwords do not match. Try again.'; continue; }
    break
  done
  unset confirm_password
}

write_config_file() {
  local file="$1" base="$2" bind="$3" port="$4" browser_host="$5" puid="$6" pgid="$7"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$port"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$base"
    printf 'BIND_ADDRESS=%q\n' "$bind"
    printf 'BROWSER_HOST=%q\n' "$browser_host"
    printf 'PUID=%q\n' "$puid"
    printf 'PGID=%q\n' "$pgid"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
    printf 'REPLACE_EXISTING=%q\n' "${REPLACE_EXISTING:-no}"
  } > "$file"
  chmod 600 "$file"
}

# ------------------------ Package installation -----------------------------
install_engine_packages() {
  local engine="$1" family="${2:-}" manager=''
  if command -v apt-get >/dev/null 2>&1; then manager='apt'
  elif command -v dnf >/dev/null 2>&1; then manager='dnf'
  elif command -v yum >/dev/null 2>&1; then manager='yum'
  elif command -v pacman >/dev/null 2>&1; then manager='pacman'
  elif command -v zypper >/dev/null 2>&1; then manager='zypper'
  elif command -v apk >/dev/null 2>&1; then manager='apk'
  fi
  [[ -n "$manager" ]] || { log_error 'No supported package manager found (apt, dnf, yum, pacman, zypper, apk).'; return 1; }

  if [[ "$engine" == docker ]] && command -v docker >/dev/null 2>&1; then
    log_ok 'Docker is already installed.'
    return 0
  fi
  if [[ "$engine" == podman ]] && command -v podman >/dev/null 2>&1; then
    log_ok 'Podman is already installed.'
    return 0
  fi

  log_info "Installing $engine using $manager..."
  case "$engine:$manager" in
    docker:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y docker.io
      ;;
    docker:dnf)
      root_run dnf install -y moby-engine docker-cli || {
        log_warn 'Fedora repository package installation failed; trying the official Docker repository.'
        root_run dnf install -y dnf-plugins-core
        root_run dnf config-manager addrepo --from-repofile=https://download.docker.com/linux/fedora/docker-ce.repo
        root_run dnf install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
      }
      ;;
    docker:yum)
      root_run yum install -y docker || return 1
      ;;
    docker:pacman)
      root_run pacman -Sy --needed --noconfirm docker
      ;;
    docker:zypper)
      root_run zypper --non-interactive install docker
      ;;
    docker:apk)
      root_run apk add docker
      ;;
    podman:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y podman
      ;;
    podman:dnf)
      root_run dnf install -y podman
      ;;
    podman:yum)
      root_run yum install -y podman
      ;;
    podman:pacman)
      root_run pacman -Sy --needed --noconfirm podman
      ;;
    podman:zypper)
      root_run zypper --non-interactive install podman
      ;;
    podman:apk)
      root_run apk add podman
      ;;
    *) log_error "Unsupported engine/package manager pair: $engine/$manager"; return 1 ;;
  esac

  command -v "$engine" >/dev/null 2>&1 || { log_error "$engine was not found after package installation."; return 1; }
  log_ok "$engine package installation completed."
}

ensure_docker_running() {
  # Avoid calling systemctl in containers/chroots where the binary exists but
  # systemd is not PID 1. If the daemon is already reachable, use it as-is.
  if root_run docker info >/dev/null 2>&1; then
    if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
      root_run systemctl enable docker >/dev/null 2>&1 || log_warn 'Could not enable docker.service for startup at boot.'
    fi
    return 0
  fi

  if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
    root_run systemctl enable --now docker || root_run systemctl start docker || return 1
  elif command -v service >/dev/null 2>&1; then
    root_run service docker start || return 1
  else
    log_error 'Docker is installed, but no working systemd/service manager is available to start it.'
    return 1
  fi
  root_run docker info >/dev/null 2>&1 || { log_error 'Docker daemon is not responding. Check the docker service and its logs.'; return 1; }
}

start_engine() {
  local engine="$1"
  if [[ "$engine" == docker ]]; then
    ensure_docker_running || return 1
  else
    root_run podman info >/dev/null 2>&1 || { log_error 'Podman is installed but podman info failed.'; return 1; }
  fi
  log_ok "$engine is ready."
}

# -------------------------- Container runtime -------------------------------
container_exists() {
  local engine="$1" name="$2"
  root_run "$engine" container inspect "$name" >/dev/null 2>&1
}

port_is_busy() {
  local bind="$1" port="$2"
  if command -v ss >/dev/null 2>&1; then
    root_run ss -H -ltn 2>/dev/null | awk -v p=":${port}" -v b="$bind" '
      $4 ~ (p "$") { found=1 }
      END { exit !found }
    '
  else
    return 1
  fi
}

remove_podman_service() {
  local service_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  if command -v systemctl >/dev/null 2>&1; then
    root_run systemctl disable --now bulutos-container.service >/dev/null 2>&1 || true
    root_run rm -f "$service_file"
    root_run systemctl daemon-reload >/dev/null 2>&1 || true
  fi
}

create_podman_service() {
  local unit_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  local podman_bin
  root_run install -d -m 755 "$PODMAN_UNIT_DIR"
  podman_bin="$(command -v podman)"
  if command -v systemctl >/dev/null 2>&1; then
    cat <<UNIT | root_run tee "$unit_file" >/dev/null
[Unit]
Description=BULUTOS desktop container (Podman)
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
ExecStart=${podman_bin} start --attach ${CONTAINER_NAME}
ExecStop=${podman_bin} stop --time 10 ${CONTAINER_NAME}
Restart=always
RestartSec=5
TimeoutStopSec=30

[Install]
WantedBy=multi-user.target
UNIT
    root_run chmod 644 "$unit_file"
    root_run systemctl daemon-reload
    root_run systemctl enable --now bulutos-container.service
  else
    root_run podman start "$CONTAINER_NAME"
    log_warn 'systemd is unavailable; Podman container is running, but automatic startup after reboot is not configured.'
  fi
}

check_host_resources() {
  local arch available_kb disk_kb check_path
  arch="$(uname -m)"
  case "$arch" in
    x86_64|aarch64|arm64) ;;
    *) log_error "Unsupported host architecture for official LinuxServer desktop images: $arch"; return 1 ;;
  esac
  if command -v free >/dev/null 2>&1; then
    available_kb="$(free -k | awk '/^Mem:/ {print $7}')"
    if [[ "$available_kb" =~ ^[0-9]+$ ]] && (( available_kb < 1024*1024 )); then
      log_warn 'Less than 1 GiB of currently available RAM detected. The desktop may be slow.'
    fi
  fi
  check_path="${REMOTE_BASE%/*}"
  [[ -d "$check_path" ]] || check_path="/"
  disk_kb="$(df -Pk "$check_path" 2>/dev/null | awk 'END {print $4}')"
  if [[ "$disk_kb" =~ ^[0-9]+$ ]] && (( disk_kb < 5*1024*1024 )); then
    log_error 'At least 5 GiB of free disk space is recommended before pulling a desktop image.'
    return 1
  fi
  log_ok "Host resource preflight passed ($arch)."
}

apply_desktop_profile() {
  local base="$1" profile="$2" puid="$3" pgid="$4"
  local cfg="$base/config/.config/kdeglobals"
  [[ "$profile" == windows || "$profile" == macos ]] || return 0
  root_run install -d -m 755 "$base/config/.config"
  # Seed only new configurations; never overwrite a user's customized KDE settings.
  if root_run test -e "$cfg"; then
    log_info 'Existing KDE appearance settings found; preserving them.'
    return 0
  fi
  if [[ "$profile" == windows ]]; then
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=BreezeDark
Name=Breeze Dark
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=37,41,49
ForegroundNormal=238,240,244
[Colors:View]
BackgroundNormal=28,31,38
ForegroundNormal=238,240,244
[Colors:Button]
BackgroundNormal=48,53,63
ForegroundNormal=238,240,244
[Colors:Selection]
BackgroundNormal=54,116,210
ForegroundNormal=255,255,255
KDECFG
  else
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=Breeze
Name=Breeze
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=246,247,250
ForegroundNormal=34,37,43
[Colors:View]
BackgroundNormal=255,255,255
ForegroundNormal=34,37,43
[Colors:Button]
BackgroundNormal=239,241,245
ForegroundNormal=34,37,43
[Colors:Selection]
BackgroundNormal=0,122,255
ForegroundNormal=255,255,255
KDECFG
  fi
  root_run chown "${puid}:${pgid}" "$base/config/.config" "$cfg"
  root_run chmod 644 "$cfg"
  log_ok "Applied the $PROFILE_LABEL starting appearance preset."
}

create_bulutos_container() {
  local engine="$1" image="$2" port="$3" bind="$4" auth_user="$5" tz="$6" base="$7" puid="$8" pgid="$9"
  local secret_file="$base/secrets/bulutos-password" selinux_suffix='' config_mount secret_mount
  if command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled; then
    selinux_suffix='Z'
  elif command -v getenforce >/dev/null 2>&1 && [[ "$(getenforce 2>/dev/null || true)" == Enforcing ]]; then
    selinux_suffix='Z'
  fi
  config_mount="$base/config:/config${selinux_suffix:+:$selinux_suffix}"
  secret_mount="$secret_file:/run/secrets/bulutos_password:ro${selinux_suffix:+,$selinux_suffix}"

  root_run install -d -m 755 "$base" "$base/config"
  root_run install -d -m 700 "$base/secrets"
  apply_desktop_profile "$base" "$DESKTOP_PROFILE" "$puid" "$pgid"
  # The secret directory is deliberately root-only (0700), and the secret is
  # root-readable only (0600). When this script is launched by a normal user,
  # a plain `[[ -s ... ]]` check runs without sudo and incorrectly reports the
  # valid secret as missing. Perform the existence/size check with root_run.
  if ! root_run test -s "$secret_file"; then
    log_error "Bulut OS password secret is missing or empty: $secret_file"
    return 1
  fi
  root_run chown -R "${puid}:${pgid}" "$base/config"
  root_run chmod 600 "$secret_file"

  if [[ "$engine" == docker ]]; then
    root_run docker run -d \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      --restart unless-stopped \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
  else
    remove_podman_service
    root_run podman create \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
    create_podman_service
  fi
}

wait_for_bulutos() {
  local engine="$1" port="$2" attempt
  log_info 'Waiting for the Bulut OS desktop service to become available...'
  for attempt in $(seq 1 45); do
    if root_run "$engine" container inspect "$CONTAINER_NAME" >/dev/null 2>&1; then
      local state
      state="$(root_run "$engine" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || true)"
      if [[ "$state" == running ]] && (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then
        log_ok 'Bulut OS desktop is running and accepting HTTPS connections.'
        return 0
      fi
    fi
    sleep 2
  done
  log_warn 'The container exists, but its HTTPS port did not respond within 90 seconds.'
  log_warn "Check logs with: sudo $engine logs --tail 100 $CONTAINER_NAME"
  return 1
}

write_installed_config() {
  local config_path="$1"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$BULUTOS_PORT"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$REMOTE_BASE"
    printf 'BIND_ADDRESS=%q\n' "$BIND_ADDRESS"
    printf 'BROWSER_HOST=%q\n' "$BROWSER_HOST"
    printf 'PUID=%q\n' "$PUID"
    printf 'PGID=%q\n' "$PGID"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
  } | root_run tee "$config_path" >/dev/null
  root_run chmod 600 "$config_path"
}

install_firewall_rule() {
  local port="$1"
  if command -v ufw >/dev/null 2>&1 && root_run ufw status 2>/dev/null | grep -qi active; then
    root_run ufw allow "${port}/tcp" || log_warn 'Could not add the UFW rule automatically.'
  elif command -v firewall-cmd >/dev/null 2>&1 && root_run firewall-cmd --state >/dev/null 2>&1; then
    root_run firewall-cmd --permanent --add-port="${port}/tcp" || log_warn 'Could not add the firewalld rule automatically.'
    root_run firewall-cmd --reload || true
  else
    log_info 'No active UFW/firewalld service detected. Check your provider firewall/security group manually.'
  fi
}

open_browser() {
  local url="$1"
  printf '\n%bOpen BULUTOS in your browser:%b\n  %s\n' "$C_WHITE" "$C_RESET" "$url"
  if command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$url" >/dev/null 2>&1 & disown || true
  elif command -v gio >/dev/null 2>&1; then
    gio open "$url" >/dev/null 2>&1 & disown || true
  else
    log_warn 'No desktop browser launcher (xdg-open/gio) was found. Open the URL manually.'
  fi
}

# --------------------------- Local installation ----------------------------
install_local_flow() {
  local config_path="$REMOTE_BASE/bulutos.conf" secret_path="$REMOTE_BASE/secrets/bulutos-password"
  check_local_platform || return 1
  command -v systemctl >/dev/null 2>&1 || log_warn 'systemd not detected. Docker may still work, but automatic startup may be limited.'
  if (( EUID != 0 )); then
    command -v sudo >/dev/null 2>&1 || { log_error 'sudo is required for local installation. Run as a normal user with sudo privileges.'; return 1; }
    log_info 'Checking sudo permission. Enter your computer password if requested.'
    sudo -v || return 1
  fi

  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  BIND_ADDRESS='127.0.0.1'
  BROWSER_HOST='localhost'
  PUID="${SUDO_UID:-$(id -u)}"
  PGID="${SUDO_GID:-$(id -g)}"
  if [[ "$PUID" == 0 ]]; then PUID=1000; fi
  if [[ "$PGID" == 0 ]]; then PGID=1000; fi
  OPEN_FIREWALL='no'
  REMOTE_BASE="${BULUTOS_DATA_DIR:-$DEFAULT_BASE}"

  printf '\n%bLOCAL INSTALLATION SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Computer:       %s\n  Container:      %s\n  Image:          %s\n  Appearance:     %s\n  Shared memory:  %s\n  Engine:         %s\n  HTTPS URL:      https://localhost:%s\n  Data directory: %s\n  Bind address:   127.0.0.1 (local computer only)\n' \
    "$OS_PRETTY" "$CONTAINER_NAME" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$ENGINE" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The Bulut OS desktop includes a terminal with elevated privileges inside its container. The local install binds only to 127.0.0.1.'
  ask_yes_no 'Install Bulut OS on this computer now?' 'yes' || { log_info 'Installation cancelled.'; return 0; }

  check_host_resources || return 1
  install_engine_packages "$ENGINE" "$OS_FAMILY" || return 1
  start_engine "$ENGINE" || return 1

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    ask_yes_no 'A Bulut OS container already exists. Replace it and keep the existing config directory?' 'no' || return 0
    REPLACE_EXISTING='yes'
    if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
    root_run "$ENGINE" rm -f "$CONTAINER_NAME"
  fi
  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    log_error "Local port $BULUTOS_PORT is already in use. Choose another HTTPS port."
    return 1
  fi

  root_run install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  root_run install -d -m 700 "$REMOTE_BASE/secrets"
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  root_run install -m 600 "$LOCAL_TMP_DIR/bulutos-password" "$secret_path"
  if ! root_run test -s "$secret_path"; then
    log_error "Could not securely create the Bulut OS password secret at $secret_path"
    return 1
  fi
  unset BULUTOS_PASSWORD
  write_installed_config "$config_path"

  log_info "Pulling $IMAGE..."
  root_run "$ENGINE" pull "$IMAGE" || return 1
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" || return 1
  if ! wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    log_warn "The container may still be starting. Inspect: sudo $ENGINE logs --tail 100 $CONTAINER_NAME"
  fi
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD

  log_ok 'Local Bulut OS deployment completed.'
  open_browser "https://localhost:${BULUTOS_PORT}/"
  printf 'Bulut OS username: %s\n' "$AUTH_USER"
  printf 'Bulut OS password: the one you entered during setup.\n'
  log_warn 'The first browser visit may show a self-signed certificate warning. Accept it for localhost.'
}

# ----------------------------- SSH functions -------------------------------
ssh_remote() {
  ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

ssh_remote_tty() {
  ssh -tt "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

collect_ssh_connection() {
  local privilege
  command -v ssh >/dev/null 2>&1 || { log_error 'OpenSSH client is required locally.'; return 1; }
  command -v scp >/dev/null 2>&1 || { log_error 'OpenSSH scp is required locally.'; return 1; }
  printf '\n%b[REMOTE SERVER CONNECTION]%b\n' "$C_BOLD" "$C_RESET"
  read -r -p 'Server IP address or DNS name: ' SSH_HOST || return 1
  valid_host "$SSH_HOST" || { log_error 'Enter a valid IPv4 address or DNS hostname (no URL/path).'; return 1; }
  SSH_PORT="$(ask_default 'SSH port' '22')" || return 1
  valid_port "$SSH_PORT" || { log_error 'Invalid SSH port.'; return 1; }
  read -r -p 'SSH username: ' SSH_USER || return 1
  valid_login_user "$SSH_USER" || { log_error 'Invalid SSH username.'; return 1; }
  SSH_TARGET="${SSH_USER}@${SSH_HOST}"
  SSH_OPTIONS=(
    -p "$SSH_PORT"
    -o ConnectTimeout=15
    -o ServerAliveInterval=15
    -o ServerAliveCountMax=3
    -o StrictHostKeyChecking=accept-new
    -o PreferredAuthentications=publickey,keyboard-interactive,password
    -o BatchMode=no
  )

  log_info 'Testing SSH connection. OpenSSH will prompt for the SSH password/key if needed.'
  ssh_remote 'printf "SSH connection successful.\n"' </dev/null || { log_error 'SSH connection failed.'; return 1; }
  privilege="$(ssh_remote 'if [ "$(id -u)" -eq 0 ]; then echo root; elif command -v sudo >/dev/null 2>&1; then echo sudo; else echo no-sudo; fi' </dev/null)" || return 1
  case "$privilege" in
    root) REMOTE_PRIVILEGE='root'; log_ok 'Remote account is root.' ;;
    sudo) REMOTE_PRIVILEGE='sudo'; log_info 'Remote sudo is available; sudo may prompt during installation.' ;;
    *) log_error 'Remote account must be root or have sudo installed.'; return 1 ;;
  esac
}

upload_remote_payloads() {
  local scp_options=(-P "$SSH_PORT" -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new)
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"; chmod 700 \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp "${scp_options[@]}" "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/install.conf" "$SSH_TARGET:${REMOTE_REL}/install.conf" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/bulutos-password" "$SSH_TARGET:${REMOTE_REL}/bulutos-password" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"; chmod 600 \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\"" </dev/null
}

run_remote_root_command() {
  local remote_command="$1"
  if [[ "$REMOTE_PRIVILEGE" == root ]]; then
    ssh_remote "$remote_command"
  else
    ssh_remote_tty "sudo $remote_command"
  fi
}

remove_remote_temp() {
  if [[ "$REMOTE_TMP_CREATED" == 1 && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
    REMOTE_TMP_CREATED=0
  fi
}

# ------------------------ Remote server deployment -------------------------
install_remote_flow() {
  local public_host config_file password_file remote_command
  collect_ssh_connection || return 1
  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  public_host="$(ask_default 'Public server IP/DNS for the browser URL' "$SSH_HOST")" || return 1
  valid_host "$public_host" || { log_error 'Enter a valid public IP address or DNS hostname.'; return 1; }
  BROWSER_HOST="$public_host"
  BIND_ADDRESS='0.0.0.0'
  PUID='1000'
  PGID='1000'
  REMOTE_BASE="${BULUTOS_REMOTE_BASE:-/opt/bulutos}"
  OPEN_FIREWALL='no'
  REPLACE_EXISTING='no'
  if ask_yes_no 'Replace an existing Bulut OS container named bulutos if present? Persistent /config data will be kept.' 'no'; then REPLACE_EXISTING='yes'; fi
  if ask_yes_no 'Add an allow rule to UFW/firewalld on the remote server?' 'no'; then OPEN_FIREWALL='yes'; fi

  printf '\n%bREMOTE DEPLOYMENT SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Server:       %s\n  SSH user:     %s\n  Engine:       %s\n  Container image: %s\n  Appearance:   %s\n  Shared memory: %s\n  HTTPS URL:    https://%s:%s\n  Data:         %s/config\n' \
    "$SSH_HOST" "$SSH_USER" "$ENGINE" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$BROWSER_HOST" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The desktop environment includes a terminal with passwordless sudo inside the container. Do not expose it publicly without stronger protection such as a VPN or authenticated reverse proxy.'
  ask_yes_no 'Deploy Bulut OS to the remote server now?' 'no' || { log_info 'Deployment cancelled.'; return 0; }

  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  write_config_file "$LOCAL_TMP_DIR/install.conf" "$REMOTE_BASE" "$BIND_ADDRESS" "$BULUTOS_PORT" "$BROWSER_HOST" "$PUID" "$PGID"
  upload_remote_payloads || { remove_remote_temp; log_error 'Could not upload installer files to the server.'; return 1; }

  config_file="\$HOME/${REMOTE_REL}/install.conf"
  password_file="\$HOME/${REMOTE_REL}/bulutos-password"
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --remote-install \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\""
  log_info 'Running package installation and Bulut OS deployment on the remote server...'
  if ! run_remote_root_command "$remote_command"; then
    remove_remote_temp
    rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
    unset BULUTOS_PASSWORD
    log_error 'Remote deployment failed. Check the server output above; existing data was not intentionally removed.'
    return 1
  fi
  remove_remote_temp
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD
  log_ok 'Remote Bulut OS deployment completed.'
  printf '\n%bOpen this address in your browser:%b\n  https://%s:%s/\n' "$C_WHITE" "$C_RESET" "$BROWSER_HOST" "$BULUTOS_PORT"
  printf 'Bulut OS username: %s\nBulut OS password: the one you entered during setup.\n' "$AUTH_USER"
  log_warn 'Allow TCP port 3001 (or your selected port) in the provider firewall/security group. The container uses its own self-signed HTTPS certificate.'
}

# ----------------------------- Root operations -----------------------------
root_log() { printf '[%s] %s\n' "$1" "$2"; }
root_fail() { root_log FAIL "$*" >&2; exit 1; }

root_load_config() {
  local config_path="$1"
  [[ "$(id -u)" -eq 0 ]] || root_fail 'Internal root mode must run as root.'
  [[ -r "$config_path" ]] || root_fail "Configuration file not found: $config_path"
  # shellcheck disable=SC1090
  . "$config_path"
  : "${ENGINE:?Missing ENGINE}" "${IMAGE:?Missing IMAGE}" "${BULUTOS_PORT:?Missing BULUTOS_PORT}" \
    "${AUTH_USER:?Missing AUTH_USER}" "${TZ_VALUE:?Missing TZ_VALUE}" "${REMOTE_BASE:?Missing REMOTE_BASE}"
  CONTAINER_NAME="${CONTAINER_NAME:-bulutos}"
  BIND_ADDRESS="${BIND_ADDRESS:-0.0.0.0}"
  PUID="${PUID:-1000}"
  PGID="${PGID:-1000}"
  DESKTOP_PROFILE="${DESKTOP_PROFILE:-classic}"
  SHM_SIZE="${SHM_SIZE:-1gb}"
  [[ "$SHM_SIZE" =~ ^[0-9]+(m|g)b?$ ]] || root_fail 'Invalid shared memory size.'
  [[ "$DESKTOP_PROFILE" =~ ^(windows|macos|classic|minimal)$ ]] || root_fail 'Invalid desktop profile.'
  case "$DESKTOP_PROFILE" in
    windows) PROFILE_LABEL='Windows-inspired KDE' ;;
    macos) PROFILE_LABEL='macOS-inspired KDE' ;;
    minimal) PROFILE_LABEL='Minimal desktop' ;;
    *) PROFILE_LABEL='Classic Linux desktop' ;;
  esac
  [[ "$ENGINE" == docker || "$ENGINE" == podman ]] || root_fail 'Invalid engine in configuration.'
  [[ "$IMAGE" =~ ^lscr\.io/linuxserver/bulutos:[a-z0-9-]+$ ]] || root_fail 'Invalid official LinuxServer desktop image tag.'
  valid_port "$BULUTOS_PORT" || root_fail 'Invalid Bulut OS port.'
  [[ "$BIND_ADDRESS" == 127.0.0.1 || "$BIND_ADDRESS" == 0.0.0.0 ]] || root_fail 'Invalid bind address.'
}

root_install_firewall() {
  [[ "${OPEN_FIREWALL:-no}" == yes ]] || return 0
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi active; then
    ufw allow "${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add UFW allow rule.'
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port="${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add firewalld allow rule.'
    firewall-cmd --reload || true
  else
    root_log INFO 'No active UFW/firewalld detected; configure the network firewall manually.'
  fi
}

root_deploy_from_config() {
  local config_path="$1" password_path="$2" config_owner
  root_load_config "$config_path"
  [[ -s "$password_path" ]] || root_fail 'Bulut OS password file is empty or missing.'
  check_host_resources || root_fail 'Host resource preflight failed.'
  command -v "$ENGINE" >/dev/null 2>&1 || install_engine_packages "$ENGINE" "${OS_FAMILY:-}"
  if [[ "$ENGINE" == docker ]]; then
    ensure_docker_running || root_fail 'Docker daemon is not responding or could not be started.'
  else
    podman info >/dev/null 2>&1 || root_fail 'Podman is not responding.'
  fi

  install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  install -d -m 700 "$REMOTE_BASE/secrets"
  install -m 600 "$password_path" "$REMOTE_BASE/secrets/bulutos-password"
  chown -R "${PUID}:${PGID}" "$REMOTE_BASE/config"

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    if [[ "${REPLACE_EXISTING:-no}" == yes ]]; then
      root_log INFO 'Replacing existing container while preserving /config...'
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
    else
      root_fail "Container $CONTAINER_NAME already exists. Stop it or choose a different name before installing."
    fi
  fi

  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    root_fail "TCP port $BULUTOS_PORT on $BIND_ADDRESS is already in use."
  fi
  root_log INFO "Pulling $IMAGE..."
  "$ENGINE" pull "$IMAGE"
  root_log INFO 'Creating Bulut OS container...'
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID"
  install -m 600 "$config_path" "$REMOTE_BASE/bulutos.conf"
  root_install_firewall
  wait_for_bulutos "$ENGINE" "$BULUTOS_PORT" || root_fail 'Bulut OS was created but its HTTPS port did not become ready. Inspect container logs.'
  root_log OK 'Bulut OS container has been created and is responding.'
  printf 'BULUTOS_URL=https://%s:%s/\n' "${BROWSER_HOST:-localhost}" "$BULUTOS_PORT"
}

create_config_backup() {
  local backup_dir="$REMOTE_BASE/backups" archive
  [[ -d "$REMOTE_BASE/config" ]] || { log_error "Config directory not found: $REMOTE_BASE/config"; return 1; }
  root_run install -d -m 700 "$backup_dir"
  archive="$backup_dir/bulutos-config-$(date +%Y%m%d-%H%M%S)-$$-${RANDOM:-0}.tar.gz"
  log_info 'Creating a backup of persistent Bulutos configuration...'
  if ! root_run tar --numeric-owner -czf "$archive" -C "$REMOTE_BASE" config; then
    root_run rm -f "$archive"
    log_error 'Backup failed; the original configuration was not changed.'
    return 1
  fi
  root_run chmod 600 "$archive"
  log_ok "Backup created: $archive"
  log_warn 'The backup contains desktop files and personal data. Keep it private.'
}

run_bulutos_diagnostics() {
  local state='missing' secret_path="$REMOTE_BASE/secrets/bulutos-password" config_path="$REMOTE_BASE/bulutos.conf"
  printf '\n%bBULUTOS DIAGNOSTICS%b\n' "$C_BOLD" "$C_RESET"
  printf 'Host: %s | Architecture: %s\n' "$(hostname)" "$(uname -m)"
  printf 'Data path: %s\n' "$REMOTE_BASE"
  df -h "$REMOTE_BASE" 2>/dev/null || true
  if command -v "$ENGINE" >/dev/null 2>&1; then
    log_ok "$ENGINE command is installed."
    if root_run "$ENGINE" info >/dev/null 2>&1; then log_ok "$ENGINE daemon responds."; else log_error "$ENGINE daemon is not responding."; fi
    if container_exists "$ENGINE" "$CONTAINER_NAME"; then
      state="$(root_run "$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
      printf 'Container state: %s\n' "$state"
      root_run "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$" || true
      if [[ "$state" == running ]]; then
        if (exec 3<>"/dev/tcp/127.0.0.1/$BULUTOS_PORT") 2>/dev/null; then log_ok "Local TCP port $BULUTOS_PORT accepts connections."; else log_warn "Port $BULUTOS_PORT did not respond locally."; fi
      fi
    else
      log_warn 'Bulut OS container was not found.'
    fi
  else
    log_error "$ENGINE is not installed."
  fi
  root_run test -s "$secret_path" && log_ok 'Password secret exists.' || log_error 'Password secret is missing or empty.'
  root_run test -s "$config_path" && log_ok 'Installer configuration exists.' || log_warn 'Installer configuration is missing.'
  printf '\nRecent container logs:\n'
  if command -v "$ENGINE" >/dev/null 2>&1; then root_run "$ENGINE" logs --tail 60 "$CONTAINER_NAME" 2>&1 || true; fi
}

safe_update_container() {
  local rollback_name="${CONTAINER_NAME}.rollback.$(date +%s).$$" old_exists=0 old_state
  "$ENGINE" pull "$IMAGE" || root_fail 'Could not download the new desktop image; the current container was left unchanged.'
  create_config_backup || root_fail 'Automatic config backup failed; update was cancelled.'

  if [[ "$ENGINE" == podman ]]; then
    remove_podman_service
  fi
  old_state="$("$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
  if [[ "$old_state" == running ]]; then
    "$ENGINE" stop "$CONTAINER_NAME" >/dev/null || root_fail 'Could not stop the current desktop; update cancelled.'
  fi
  if ! "$ENGINE" rename "$CONTAINER_NAME" "$rollback_name"; then
    [[ "$old_state" != running ]] || "$ENGINE" start "$CONTAINER_NAME" >/dev/null 2>&1 || true
    root_fail 'Could not stage the current container for rollback; the current desktop was restarted if it had been running.'
  fi
  old_exists=1

  if create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" \
      && wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    "$ENGINE" rm -f "$rollback_name" || log_warn "Old rollback container remains as $rollback_name."
    log_ok 'Bulut OS update completed successfully.'
    return 0
  fi

  log_error 'The updated container did not start correctly. Restoring the previous container...'
  if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
  "$ENGINE" rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
  if (( old_exists )); then
    if ! "$ENGINE" rename "$rollback_name" "$CONTAINER_NAME"; then
      "$ENGINE" start "$rollback_name" >/dev/null 2>&1 || true
      root_fail "Automatic rename rollback failed. Previous container remains named $rollback_name; it was started when possible."
    fi
    if [[ "$ENGINE" == podman ]]; then
      create_podman_service || root_fail 'Previous container was restored but its Podman service could not be enabled.'
    else
      "$ENGINE" start "$CONTAINER_NAME" || root_fail 'Previous container was restored but could not be started.'
    fi
  fi
  root_fail 'Update failed. Previous container restored; config backup retained.'
}

root_manage() {
  local action="$1" config_path="$2"
  root_load_config "$config_path"
  if ! container_exists "$ENGINE" "$CONTAINER_NAME"; then
    case "$action" in
      diagnose|backup) ;;
      *) root_fail "Container $CONTAINER_NAME does not exist on this system." ;;
    esac
  fi
  case "$action" in
    status)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl --no-pager --full status bulutos-container.service || true; fi
      "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$"
      ;;
    logs)
      "$ENGINE" logs --tail 120 "$CONTAINER_NAME"
      ;;
    restart)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl restart bulutos-container.service
      else "$ENGINE" restart "$CONTAINER_NAME"; fi
      ;;
    stop)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl stop bulutos-container.service
      else "$ENGINE" stop "$CONTAINER_NAME"; fi
      ;;
    start)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl start bulutos-container.service
      else "$ENGINE" start "$CONTAINER_NAME"; fi
      ;;
    backup)
      create_config_backup
      ;;
    diagnose)
      run_bulutos_diagnostics
      ;;
    update)
      safe_update_container
      ;;
    remove)
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
      root_log OK 'Container removed. Persistent configuration and password files were kept.'
      ;;
    *) root_fail "Unknown management action: $action" ;;
  esac
}

# ----------------------------- Management UI -------------------------------
MANAGE_ACTION=''
choose_manage_action() {
  menu_select 'BULUTOS CONTROL CENTER - choose an action:' \
    'Overview / status' \
    'View recent logs' \
    'Restart desktop' \
    'Stop desktop' \
    'Start desktop' \
    'Create a config backup' \
    'Run diagnostics and view logs' \
    'Update image (automatic backup first)' \
    'Remove container (keep personal data)' \
    'Return to main menu' || return 1
  case "$MENU_RESULT" in
    0) MANAGE_ACTION='status' ;;
    1) MANAGE_ACTION='logs' ;;
    2) MANAGE_ACTION='restart' ;;
    3) MANAGE_ACTION='stop' ;;
    4) MANAGE_ACTION='start' ;;
    5) MANAGE_ACTION='backup' ;;
    6) MANAGE_ACTION='diagnose' ;;
    7) MANAGE_ACTION='update' ;;
    8) MANAGE_ACTION='remove' ;;
    *) MANAGE_ACTION='back' ;;
  esac
}

local_manage_flow() {
  local action
  [[ -f "$REMOTE_BASE/bulutos.conf" ]] || { log_error "Local BULUTOS config was not found at $REMOTE_BASE/bulutos.conf"; return 1; }
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  root_run bash "$SCRIPT_PATH" --root-manage "$action" "$REMOTE_BASE/bulutos.conf"
}

remote_manage_flow() {
  local action remote_command remote_config
  collect_ssh_connection || return 1
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the remote Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  remote_config="$(ask_default 'Remote Bulut OS config file' '/opt/bulutos/bulutos.conf')" || return 1
  [[ "$remote_config" =~ ^/[A-Za-z0-9._/-]+$ && ! "$remote_config" =~ (^|/)\.\.(/|$) ]] || { log_error 'Use an absolute remote config path with only letters, numbers, dots, underscores, slashes, and hyphens; .. components are not allowed.'; return 1; }
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp -P "$SSH_PORT" -o StrictHostKeyChecking=accept-new "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"" </dev/null || return 1
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --root-manage $action \"$remote_config\""
  run_remote_root_command "$remote_command"
  remove_remote_temp
}

# ------------------------------ Entry point ---------------------------------
show_help() {
  cat <<HELP
BULUTOS ${VERSION}

Usage:
  ./bulutos.sh                 Open the interactive installer
  ./bulutos.sh --help          Show this help
  ./bulutos.sh --version       Show version

Main features:
  - Install Bulut OS locally on Debian, Fedora, Arch Linux, and close derivatives.
  - Open the Bulut OS desktop GUI automatically in the local browser.
  - Deploy Bulut OS to another Linux server over SSH.
  - Official Alpine, Ubuntu, Debian, Fedora, and Arch Linux desktop images.
  - KDE, XFCE, MATE, i3, and Ubuntu LXQt desktop choices.
  - Windows-inspired and macOS-inspired KDE appearance presets.
  - Config backups, host resource preflight, and diagnostics.
  - Local installation binds to 127.0.0.1 only.

Note:
  Windows/macOS presets are Linux desktop appearance profiles, not Windows/macOS OS installs.
  Actual Windows/macOS machines must be provided separately and accessed with a remote desktop client.
HELP
}

main() {
  case "${1:-}" in
    --remote-install)
      [[ $# -eq 3 ]] || die 'Usage: --remote-install CONFIG_FILE PASSWORD_FILE'
      root_deploy_from_config "$2" "$3"
      return
      ;;
    --root-manage)
      [[ $# -eq 3 ]] || die 'Usage: --root-manage ACTION CONFIG_FILE'
      root_manage "$2" "$3"
      return
      ;;
    --help|-h) show_help; return ;;
    --version) printf '%s\n' "$VERSION"; return ;;
    --) shift ;;
    '') ;;
    *) die "Unknown argument: $1 (try --help)" ;;
  esac

  banner
  printf 'Choose local installation to open the desktop GUI on this computer,\n'
  printf 'or SSH deployment to install Bulut OS on a different Linux server.\n'
  printf 'The installer is one Bash file; Python and separate remote scripts are not required.\n\n'
  command -v bash >/dev/null 2>&1 || die 'Bash is required.'
  [[ -r "$SCRIPT_PATH" ]] || die 'Could not locate the running bulutos.sh file.'

  while true; do
    menu_select 'BULUTOS - DEPLOYMENT CENTER' \
      'Install on this computer  |  Open a local desktop GUI' \
      'Deploy to another server  |  SSH connection' \
      'Manage local desktop  |  Backups and diagnostics' \
      'Manage remote desktop  |  SSH connection' \
      'Exit BULUTOS' || return 1
    case "$MENU_RESULT" in
      0) install_local_flow || log_error 'Local installation did not complete.' ;;
      1) install_remote_flow || log_error 'Remote installation did not complete.' ;;
      2) local_manage_flow || log_error 'Local management action did not complete.' ;;
      3) remote_manage_flow || log_error 'Remote management action did not complete.' ;;
      4) printf 'Goodbye.\n'; return 0 ;;
    esac
    printf '\nPress Enter to return to the main menu... '
    read -r _ || true
    banner
  done
}

SCRIPT_PATH="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/$(basename -- "${BASH_SOURCE[0]}")"
main "$@"\\033[38;5;221m'
  C_RED=
else
  C_BLUE='' C_SKY='' C_PALE='' C_WHITE='' C_GREEN='' C_YELLOW='' C_RED='' C_DIM='' C_BOLD='' C_RESET=''
fi
MENU_CURSOR_HIDDEN=0

restore_terminal_ui() {
  if [[ "$MENU_CURSOR_HIDDEN" == 1 ]]; then
    printf '\033[?25h%b' "$C_RESET" >/dev/tty 2>/dev/null || true
    MENU_CURSOR_HIDDEN=0
  fi
}

log_info()  { printf '%b[INFO]%b %s\n' "$C_SKY" "$C_RESET" "$*"; }
log_ok()    { printf '%b[ OK ]%b %s\n' "$C_GREEN" "$C_RESET" "$*"; }
log_warn()  { printf '%b[WARN]%b %s\n' "$C_YELLOW" "$C_RESET" "$*"; }
log_error() { printf '%b[FAIL]%b %s\n' "$C_RED" "$C_RESET" "$*" >&2; }
die()       { log_error "$*"; exit 1; }

cleanup() {
  local status=$?
  restore_terminal_ui
  if [[ "$REMOTE_TMP_CREATED" == "1" && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
  fi
  if [[ -n "$LOCAL_TMP_DIR" && -d "$LOCAL_TMP_DIR" ]]; then
    rm -rf -- "$LOCAL_TMP_DIR"
  fi
  unset BULUTOS_PASSWORD 2>/dev/null || true
  return "$status"
}
trap cleanup EXIT

banner() {
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]] && command -v clear >/dev/null 2>&1; then
    clear 2>/dev/null || printf '\033[2J\033[H'
  fi

  # Large 5x7 BULUTOS lettering, inspired by the original reference image.
  # It is rendered internally so no FIGlet/font package is required.
  local -a glyphs=(
    '10001/10001/10101/10101/10101/10101/01010'  # W
    '11111/10000/10000/11110/10000/10000/11111'  # E
    '11110/10001/10001/11110/10001/10001/11110'  # B
    '11111/00100/00100/00100/00100/00100/00100'  # T
    '01110/10001/10001/10001/10001/10001/01110'  # O
    '11110/10001/10001/11110/10000/10000/10000'  # P
  )
  local -a gradient=("$C_BLUE" "$C_BLUE" "$C_SKY" "$C_PALE" "$C_WHITE" "$C_WHITE")
  local -a glyph_rows=()
  local term_cols="${COLUMNS:-80}" scale=2 logo_width pad row g col bit

  if [[ -t 1 ]] && command -v tput >/dev/null 2>&1; then
    term_cols="$(tput cols 2>/dev/null || printf '80')"
  fi
  [[ "$term_cols" =~ ^[0-9]+$ ]] || term_cols=80
  # Keep the logo on one line even in narrow terminal windows.
  (( term_cols >= 76 )) || scale=1
  logo_width=$(( (5 * scale + 2) * 6 - 2 ))
  pad=$(( (term_cols - logo_width) / 2 ))
  (( pad >= 0 )) || pad=0

  for ((row=0; row<7; row++)); do
    printf '%*s' "$pad" ''
    for ((g=0; g<${#glyphs[@]}; g++)); do
      IFS='/' read -r -a glyph_rows <<< "${glyphs[$g]}"
      printf '%b' "${gradient[$g]}$C_BOLD"
      for ((col=0; col<5; col++)); do
        bit="${glyph_rows[$row]:$col:1}"
        if [[ "$bit" == 1 ]]; then
          if (( scale == 2 )); then printf '██'; else printf '█'; fi
        elif (( scale == 2 )); then
          printf '  '
        else
          printf ' '
        fi
      done
      printf '%b' "$C_RESET"
      (( g < ${#glyphs[@]} - 1 )) && printf '  '
    done
    printf '\n'
  done

  printf '\n'
  printf '%b%*sREMOTE LINUX DESKTOP DEPLOYMENT%b\n' "$C_WHITE$C_BOLD" "$(( (term_cols - 31) / 2 > 0 ? (term_cols - 31) / 2 : 0 ))" '' "$C_RESET"
  printf '%b%*sLOCAL GUI  •  REMOTE SSH  •  DOCKER / PODMAN%b\n' "$C_SKY" "$(( (term_cols - 42) / 2 > 0 ? (term_cols - 42) / 2 : 0 ))" '' "$C_RESET"
  printf '\n%bBULUTOS %s%b  Stable desktop installer\n' "$C_BOLD" "$VERSION" "$C_RESET"
  printf '%bLocal GUI  |  Remote deployment  |  Backups  |  Diagnostics%b\n\n' "$C_DIM" "$C_RESET"
}

# Arrow-key menu with numeric fallback for pipes/non-interactive terminals.
menu_select() {
  local prompt="$1"; shift
  local -a options=("$@")
  local selected=0 key rest i total=${#options[@]} answer tty_fd
  (( total > 0 )) || return 1

  # Open the controlling terminal first. Testing only -r /dev/tty is not
  # sufficient in containers, IDE terminals, or detached sessions where the
  # device node exists but there is no controlling terminal.
  tty_fd=''
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]]; then
    if ! { exec {tty_fd}<>/dev/tty; } 2>/dev/null; then
      tty_fd=''
    fi
  fi

  # Non-interactive fallback: keep the installer usable from basic terminals,
  # redirected sessions, and automated smoke tests.
  if [[ -z "$tty_fd" ]]; then
    printf '\n%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET"
    for i in "${!options[@]}"; do
      printf '  %b%2d)%b %s\n' "$C_DIM" "$((i+1))" "$C_RESET" "${options[$i]}"
    done
    printf 'Choose an option [1-%d] (or Q to cancel): ' "$total"
    IFS= read -r answer || return 1
    [[ "$answer" =~ ^[0-9]+$ ]] || return 1
    (( answer >= 1 && answer <= total )) || return 1
    MENU_RESULT=$((answer-1))
    return 0
  fi

  # Keep a stable screen anchor rather than moving the cursor up by a guessed
  # number of lines. The old line-count redraw broke when options wrapped in a
  # narrow terminal or when font/terminal dimensions changed.
  MENU_CURSOR_HIDDEN=1
  printf '\033[?25l' >&"$tty_fd"
  while true; do
    printf '\033[s' >&"$tty_fd"
    printf '%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET" >&"$tty_fd"
    for i in "${!options[@]}"; do
      if (( i == selected )); then
        printf '  %b❯ %s%b\n' "$C_BLUE$C_BOLD" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      else
        printf '    %b%s%b\n' "$C_DIM" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      fi
    done
    printf '%b  Use ↑/↓ or W/S, Enter to select, Q to go back%b' "$C_DIM" "$C_RESET" >&"$tty_fd"

    key=''
    if ! IFS= read -r -s -n1 -u "$tty_fd" key; then
      printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
      MENU_CURSOR_HIDDEN=0
      exec {tty_fd}>&-
      return 1
    fi
    case "$key" in
      ''|$'\n'|$'\r')
        MENU_RESULT=$selected
        printf '\033[u\033[J\033[?25h' >&"$tty_fd"
        printf '  %bSelected:%b %s\n\n' "$C_GREEN" "$C_RESET" "${options[$selected]}" >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 0
        ;;
      $'\x1b')
        rest=''
        IFS= read -r -s -n2 -t 0.25 -u "$tty_fd" rest || true
        case "$rest" in
          '[A'|OA) (( selected > 0 )) && ((selected--)) || true ;;
          '[B'|OB) (( selected < total-1 )) && ((selected++)) || true ;;
          '[H'|'[1~') selected=0 ;;
          '[F'|'[4~') selected=$((total-1)) ;;
        esac
        ;;
      w|W|k|K) (( selected > 0 )) && ((selected--)) || true ;;
      s|S|j|J) (( selected < total-1 )) && ((selected++)) || true ;;
      q|Q)
        printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 1
        ;;
    esac
    # Restore the exact anchor and clear everything below it before drawing
    # again. This works even if a long menu row wrapped onto extra lines.
    printf '\033[u\033[J' >&"$tty_fd"
  done
}

ask_default() {
  local prompt="$1" default="$2" value
  printf '%s [%s]: ' "$prompt" "$default" >&2
  read -r value || return 1
  printf '%s' "${value:-$default}"
}

ask_yes_no() {
  local prompt="$1" default_yes="${2:-yes}"
  if [[ "$default_yes" == yes ]]; then
    menu_select "$prompt" 'Yes' 'No' || return 1
    [[ "$MENU_RESULT" -eq 0 ]]
  else
    menu_select "$prompt" 'No' 'Yes' || return 1
    [[ "$MENU_RESULT" -eq 1 ]]
  fi
}

valid_port() {
  [[ "$1" =~ ^[0-9]{1,5}$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

valid_login_user() {
  [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9._-]*\$?$ ]]
}

valid_host() {
  [[ -n "$1" && "$1" =~ ^[A-Za-z0-9.-]+$ && "$1" != .* && "$1" != *..* ]]
}

root_run() {
  if (( EUID == 0 )); then
    "$@"
  else
    sudo "$@"
  fi
}

load_os_info() {
  [[ -r /etc/os-release ]] || die 'Cannot read /etc/os-release; this script requires a supported Linux distribution.'
  # shellcheck disable=SC1091
  . /etc/os-release
  OS_ID="${ID:-unknown}"
  OS_ID_LIKE="${ID_LIKE:-}"
  OS_PRETTY="${PRETTY_NAME:-$OS_ID}"
  case " $OS_ID $OS_ID_LIKE " in
    *' fedora '*) OS_FAMILY='fedora' ;;
    *' arch '*) OS_FAMILY='arch' ;;
    *' debian '*) OS_FAMILY='debian' ;;
    *) OS_FAMILY='' ;;
  esac
}

check_local_platform() {
  load_os_info
  case "$OS_FAMILY" in
    fedora|arch|debian) ;;
    *)
      log_error "Local GUI installation is supported on Fedora, Arch Linux, and Debian (including their close derivatives)."
      log_error "Detected: ${OS_PRETTY} (ID=${OS_ID}, ID_LIKE=${OS_ID_LIKE:-none})"
      return 1
      ;;
  esac
  log_ok "Supported local system detected: $OS_PRETTY"
}

choose_engine() {
  menu_select 'Choose the container engine:' \
    'Docker Engine (recommended)' \
    'Podman' || return 1
  if (( MENU_RESULT == 0 )); then ENGINE='docker'; else ENGINE='podman'; fi
}

choose_bulutos_image() {
  menu_select 'Choose the Linux base distribution for the desktop:' \
    'Debian (stable, recommended)' 'Ubuntu' 'Fedora' 'Arch Linux' 'Alpine (lightweight)' || return 1
  case "$MENU_RESULT" in
    0) DISTRO='debian' ;;
    1) DISTRO='ubuntu' ;;
    2) DISTRO='fedora' ;;
    3) DISTRO='arch' ;;
    4) DISTRO='alpine' ;;
  esac

  menu_select 'Choose a desktop look and workflow:' \
    'Windows-inspired (KDE Plasma, familiar taskbar)' \
    'macOS-inspired (KDE Plasma, light palette)' \
    'Modern Linux (XFCE, recommended)' \
    'Classic Linux (MATE)' \
    'Keyboard-driven (i3)' \
    'Choose desktop environment manually' || return 1
  case "$MENU_RESULT" in
    0) DESKTOP='kde'; DESKTOP_PROFILE='windows'; PROFILE_LABEL='Windows-inspired KDE' ;;
    1) DESKTOP='kde'; DESKTOP_PROFILE='macos'; PROFILE_LABEL='macOS-inspired KDE' ;;
    2) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Modern XFCE' ;;
    3) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Classic MATE' ;;
    4) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='Minimal i3' ;;
    5)
      local -a desktop_options=('KDE Plasma' 'XFCE' 'MATE' 'i3')
      [[ "$DISTRO" == ubuntu ]] && desktop_options+=('LXQt (Ubuntu only)')
      menu_select 'Choose a desktop environment:' "${desktop_options[@]}" || return 1
      case "$MENU_RESULT" in
        0) DESKTOP='kde'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='KDE Plasma' ;;
        1) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='XFCE' ;;
        2) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='MATE' ;;
        3) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='i3' ;;
        4) DESKTOP='lxqt'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='LXQt' ;;
      esac
      ;;
  esac
  IMAGE="___UPSTREAM_bulutos_IMAGE___:${DISTRO}-${DESKTOP}"

  menu_select 'Choose shared memory size (desktop browser stability):' \
    'Balanced - 1 GB (recommended)' 'Performance - 2 GB' 'Low memory - 768 MB' || return 1
  case "$MENU_RESULT" in
    0) SHM_SIZE='1gb' ;;
    1) SHM_SIZE='2gb' ;;
    2) SHM_SIZE='768m' ;;
  esac
  log_ok "Selected image: $IMAGE"
  log_info "Appearance: $PROFILE_LABEL | Shared memory: $SHM_SIZE"
}

collect_bulutos_settings() {
  local confirm_password
  AUTH_USER="$(ask_default 'Bulut OS login username' 'bulutos')" || return 1
  valid_login_user "$AUTH_USER" || { log_error 'Username may contain letters, numbers, dot, underscore, and hyphen.'; return 1; }
  BULUTOS_PORT="$(ask_default 'Bulut OS HTTPS port' '3001')" || return 1
  valid_port "$BULUTOS_PORT" || { log_error 'Invalid TCP port.'; return 1; }
  TZ_VALUE="$(ask_default 'Timezone (e.g. Europe/Istanbul)' 'Europe/Istanbul')" || return 1
  [[ "$TZ_VALUE" =~ ^[A-Za-z0-9_+./-]+$ ]] || { log_error 'Invalid timezone format.'; return 1; }

  while true; do
    printf 'Bulut OS password (minimum 8 characters): '
    IFS= read -rs BULUTOS_PASSWORD || return 1
    printf '\nConfirm Bulut OS password: '
    IFS= read -rs confirm_password || return 1
    printf '\n'
    (( ${#BULUTOS_PASSWORD} >= 8 )) || { log_warn 'Use a password with at least 8 characters.'; continue; }
    [[ "$BULUTOS_PASSWORD" == "$confirm_password" ]] || { log_warn 'Passwords do not match. Try again.'; continue; }
    break
  done
  unset confirm_password
}

write_config_file() {
  local file="$1" base="$2" bind="$3" port="$4" browser_host="$5" puid="$6" pgid="$7"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$port"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$base"
    printf 'BIND_ADDRESS=%q\n' "$bind"
    printf 'BROWSER_HOST=%q\n' "$browser_host"
    printf 'PUID=%q\n' "$puid"
    printf 'PGID=%q\n' "$pgid"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
    printf 'REPLACE_EXISTING=%q\n' "${REPLACE_EXISTING:-no}"
  } > "$file"
  chmod 600 "$file"
}

# ------------------------ Package installation -----------------------------
install_engine_packages() {
  local engine="$1" family="${2:-}" manager=''
  if command -v apt-get >/dev/null 2>&1; then manager='apt'
  elif command -v dnf >/dev/null 2>&1; then manager='dnf'
  elif command -v yum >/dev/null 2>&1; then manager='yum'
  elif command -v pacman >/dev/null 2>&1; then manager='pacman'
  elif command -v zypper >/dev/null 2>&1; then manager='zypper'
  elif command -v apk >/dev/null 2>&1; then manager='apk'
  fi
  [[ -n "$manager" ]] || { log_error 'No supported package manager found (apt, dnf, yum, pacman, zypper, apk).'; return 1; }

  if [[ "$engine" == docker ]] && command -v docker >/dev/null 2>&1; then
    log_ok 'Docker is already installed.'
    return 0
  fi
  if [[ "$engine" == podman ]] && command -v podman >/dev/null 2>&1; then
    log_ok 'Podman is already installed.'
    return 0
  fi

  log_info "Installing $engine using $manager..."
  case "$engine:$manager" in
    docker:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y docker.io
      ;;
    docker:dnf)
      root_run dnf install -y moby-engine docker-cli || {
        log_warn 'Fedora repository package installation failed; trying the official Docker repository.'
        root_run dnf install -y dnf-plugins-core
        root_run dnf config-manager addrepo --from-repofile=https://download.docker.com/linux/fedora/docker-ce.repo
        root_run dnf install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
      }
      ;;
    docker:yum)
      root_run yum install -y docker || return 1
      ;;
    docker:pacman)
      root_run pacman -Sy --needed --noconfirm docker
      ;;
    docker:zypper)
      root_run zypper --non-interactive install docker
      ;;
    docker:apk)
      root_run apk add docker
      ;;
    podman:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y podman
      ;;
    podman:dnf)
      root_run dnf install -y podman
      ;;
    podman:yum)
      root_run yum install -y podman
      ;;
    podman:pacman)
      root_run pacman -Sy --needed --noconfirm podman
      ;;
    podman:zypper)
      root_run zypper --non-interactive install podman
      ;;
    podman:apk)
      root_run apk add podman
      ;;
    *) log_error "Unsupported engine/package manager pair: $engine/$manager"; return 1 ;;
  esac

  command -v "$engine" >/dev/null 2>&1 || { log_error "$engine was not found after package installation."; return 1; }
  log_ok "$engine package installation completed."
}

ensure_docker_running() {
  # Avoid calling systemctl in containers/chroots where the binary exists but
  # systemd is not PID 1. If the daemon is already reachable, use it as-is.
  if root_run docker info >/dev/null 2>&1; then
    if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
      root_run systemctl enable docker >/dev/null 2>&1 || log_warn 'Could not enable docker.service for startup at boot.'
    fi
    return 0
  fi

  if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
    root_run systemctl enable --now docker || root_run systemctl start docker || return 1
  elif command -v service >/dev/null 2>&1; then
    root_run service docker start || return 1
  else
    log_error 'Docker is installed, but no working systemd/service manager is available to start it.'
    return 1
  fi
  root_run docker info >/dev/null 2>&1 || { log_error 'Docker daemon is not responding. Check the docker service and its logs.'; return 1; }
}

start_engine() {
  local engine="$1"
  if [[ "$engine" == docker ]]; then
    ensure_docker_running || return 1
  else
    root_run podman info >/dev/null 2>&1 || { log_error 'Podman is installed but podman info failed.'; return 1; }
  fi
  log_ok "$engine is ready."
}

# -------------------------- Container runtime -------------------------------
container_exists() {
  local engine="$1" name="$2"
  root_run "$engine" container inspect "$name" >/dev/null 2>&1
}

port_is_busy() {
  local bind="$1" port="$2"
  if command -v ss >/dev/null 2>&1; then
    root_run ss -H -ltn 2>/dev/null | awk -v p=":${port}" -v b="$bind" '
      $4 ~ (p "$") { found=1 }
      END { exit !found }
    '
  else
    return 1
  fi
}

remove_podman_service() {
  local service_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  if command -v systemctl >/dev/null 2>&1; then
    root_run systemctl disable --now bulutos-container.service >/dev/null 2>&1 || true
    root_run rm -f "$service_file"
    root_run systemctl daemon-reload >/dev/null 2>&1 || true
  fi
}

create_podman_service() {
  local unit_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  local podman_bin
  root_run install -d -m 755 "$PODMAN_UNIT_DIR"
  podman_bin="$(command -v podman)"
  if command -v systemctl >/dev/null 2>&1; then
    cat <<UNIT | root_run tee "$unit_file" >/dev/null
[Unit]
Description=BULUTOS desktop container (Podman)
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
ExecStart=${podman_bin} start --attach ${CONTAINER_NAME}
ExecStop=${podman_bin} stop --time 10 ${CONTAINER_NAME}
Restart=always
RestartSec=5
TimeoutStopSec=30

[Install]
WantedBy=multi-user.target
UNIT
    root_run chmod 644 "$unit_file"
    root_run systemctl daemon-reload
    root_run systemctl enable --now bulutos-container.service
  else
    root_run podman start "$CONTAINER_NAME"
    log_warn 'systemd is unavailable; Podman container is running, but automatic startup after reboot is not configured.'
  fi
}

check_host_resources() {
  local arch available_kb disk_kb check_path
  arch="$(uname -m)"
  case "$arch" in
    x86_64|aarch64|arm64) ;;
    *) log_error "Unsupported host architecture for official LinuxServer desktop images: $arch"; return 1 ;;
  esac
  if command -v free >/dev/null 2>&1; then
    available_kb="$(free -k | awk '/^Mem:/ {print $7}')"
    if [[ "$available_kb" =~ ^[0-9]+$ ]] && (( available_kb < 1024*1024 )); then
      log_warn 'Less than 1 GiB of currently available RAM detected. The desktop may be slow.'
    fi
  fi
  check_path="${REMOTE_BASE%/*}"
  [[ -d "$check_path" ]] || check_path="/"
  disk_kb="$(df -Pk "$check_path" 2>/dev/null | awk 'END {print $4}')"
  if [[ "$disk_kb" =~ ^[0-9]+$ ]] && (( disk_kb < 5*1024*1024 )); then
    log_error 'At least 5 GiB of free disk space is recommended before pulling a desktop image.'
    return 1
  fi
  log_ok "Host resource preflight passed ($arch)."
}

apply_desktop_profile() {
  local base="$1" profile="$2" puid="$3" pgid="$4"
  local cfg="$base/config/.config/kdeglobals"
  [[ "$profile" == windows || "$profile" == macos ]] || return 0
  root_run install -d -m 755 "$base/config/.config"
  # Seed only new configurations; never overwrite a user's customized KDE settings.
  if root_run test -e "$cfg"; then
    log_info 'Existing KDE appearance settings found; preserving them.'
    return 0
  fi
  if [[ "$profile" == windows ]]; then
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=BreezeDark
Name=Breeze Dark
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=37,41,49
ForegroundNormal=238,240,244
[Colors:View]
BackgroundNormal=28,31,38
ForegroundNormal=238,240,244
[Colors:Button]
BackgroundNormal=48,53,63
ForegroundNormal=238,240,244
[Colors:Selection]
BackgroundNormal=54,116,210
ForegroundNormal=255,255,255
KDECFG
  else
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=Breeze
Name=Breeze
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=246,247,250
ForegroundNormal=34,37,43
[Colors:View]
BackgroundNormal=255,255,255
ForegroundNormal=34,37,43
[Colors:Button]
BackgroundNormal=239,241,245
ForegroundNormal=34,37,43
[Colors:Selection]
BackgroundNormal=0,122,255
ForegroundNormal=255,255,255
KDECFG
  fi
  root_run chown "${puid}:${pgid}" "$base/config/.config" "$cfg"
  root_run chmod 644 "$cfg"
  log_ok "Applied the $PROFILE_LABEL starting appearance preset."
}

create_bulutos_container() {
  local engine="$1" image="$2" port="$3" bind="$4" auth_user="$5" tz="$6" base="$7" puid="$8" pgid="$9"
  local secret_file="$base/secrets/bulutos-password" selinux_suffix='' config_mount secret_mount
  if command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled; then
    selinux_suffix='Z'
  elif command -v getenforce >/dev/null 2>&1 && [[ "$(getenforce 2>/dev/null || true)" == Enforcing ]]; then
    selinux_suffix='Z'
  fi
  config_mount="$base/config:/config${selinux_suffix:+:$selinux_suffix}"
  secret_mount="$secret_file:/run/secrets/bulutos_password:ro${selinux_suffix:+,$selinux_suffix}"

  root_run install -d -m 755 "$base" "$base/config"
  root_run install -d -m 700 "$base/secrets"
  apply_desktop_profile "$base" "$DESKTOP_PROFILE" "$puid" "$pgid"
  # The secret directory is deliberately root-only (0700), and the secret is
  # root-readable only (0600). When this script is launched by a normal user,
  # a plain `[[ -s ... ]]` check runs without sudo and incorrectly reports the
  # valid secret as missing. Perform the existence/size check with root_run.
  if ! root_run test -s "$secret_file"; then
    log_error "Bulut OS password secret is missing or empty: $secret_file"
    return 1
  fi
  root_run chown -R "${puid}:${pgid}" "$base/config"
  root_run chmod 600 "$secret_file"

  if [[ "$engine" == docker ]]; then
    root_run docker run -d \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      --restart unless-stopped \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
  else
    remove_podman_service
    root_run podman create \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
    create_podman_service
  fi
}

wait_for_bulutos() {
  local engine="$1" port="$2" attempt
  log_info 'Waiting for the Bulut OS desktop service to become available...'
  for attempt in $(seq 1 45); do
    if root_run "$engine" container inspect "$CONTAINER_NAME" >/dev/null 2>&1; then
      local state
      state="$(root_run "$engine" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || true)"
      if [[ "$state" == running ]] && (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then
        log_ok 'Bulut OS desktop is running and accepting HTTPS connections.'
        return 0
      fi
    fi
    sleep 2
  done
  log_warn 'The container exists, but its HTTPS port did not respond within 90 seconds.'
  log_warn "Check logs with: sudo $engine logs --tail 100 $CONTAINER_NAME"
  return 1
}

write_installed_config() {
  local config_path="$1"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$BULUTOS_PORT"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$REMOTE_BASE"
    printf 'BIND_ADDRESS=%q\n' "$BIND_ADDRESS"
    printf 'BROWSER_HOST=%q\n' "$BROWSER_HOST"
    printf 'PUID=%q\n' "$PUID"
    printf 'PGID=%q\n' "$PGID"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
  } | root_run tee "$config_path" >/dev/null
  root_run chmod 600 "$config_path"
}

install_firewall_rule() {
  local port="$1"
  if command -v ufw >/dev/null 2>&1 && root_run ufw status 2>/dev/null | grep -qi active; then
    root_run ufw allow "${port}/tcp" || log_warn 'Could not add the UFW rule automatically.'
  elif command -v firewall-cmd >/dev/null 2>&1 && root_run firewall-cmd --state >/dev/null 2>&1; then
    root_run firewall-cmd --permanent --add-port="${port}/tcp" || log_warn 'Could not add the firewalld rule automatically.'
    root_run firewall-cmd --reload || true
  else
    log_info 'No active UFW/firewalld service detected. Check your provider firewall/security group manually.'
  fi
}

open_browser() {
  local url="$1"
  printf '\n%bOpen BULUTOS in your browser:%b\n  %s\n' "$C_WHITE" "$C_RESET" "$url"
  if command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$url" >/dev/null 2>&1 & disown || true
  elif command -v gio >/dev/null 2>&1; then
    gio open "$url" >/dev/null 2>&1 & disown || true
  else
    log_warn 'No desktop browser launcher (xdg-open/gio) was found. Open the URL manually.'
  fi
}

# --------------------------- Local installation ----------------------------
install_local_flow() {
  local config_path="$REMOTE_BASE/bulutos.conf" secret_path="$REMOTE_BASE/secrets/bulutos-password"
  check_local_platform || return 1
  command -v systemctl >/dev/null 2>&1 || log_warn 'systemd not detected. Docker may still work, but automatic startup may be limited.'
  if (( EUID != 0 )); then
    command -v sudo >/dev/null 2>&1 || { log_error 'sudo is required for local installation. Run as a normal user with sudo privileges.'; return 1; }
    log_info 'Checking sudo permission. Enter your computer password if requested.'
    sudo -v || return 1
  fi

  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  BIND_ADDRESS='127.0.0.1'
  BROWSER_HOST='localhost'
  PUID="${SUDO_UID:-$(id -u)}"
  PGID="${SUDO_GID:-$(id -g)}"
  if [[ "$PUID" == 0 ]]; then PUID=1000; fi
  if [[ "$PGID" == 0 ]]; then PGID=1000; fi
  OPEN_FIREWALL='no'
  REMOTE_BASE="${BULUTOS_DATA_DIR:-$DEFAULT_BASE}"

  printf '\n%bLOCAL INSTALLATION SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Computer:       %s\n  Container:      %s\n  Image:          %s\n  Appearance:     %s\n  Shared memory:  %s\n  Engine:         %s\n  HTTPS URL:      https://localhost:%s\n  Data directory: %s\n  Bind address:   127.0.0.1 (local computer only)\n' \
    "$OS_PRETTY" "$CONTAINER_NAME" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$ENGINE" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The Bulut OS desktop includes a terminal with elevated privileges inside its container. The local install binds only to 127.0.0.1.'
  ask_yes_no 'Install Bulut OS on this computer now?' 'yes' || { log_info 'Installation cancelled.'; return 0; }

  check_host_resources || return 1
  install_engine_packages "$ENGINE" "$OS_FAMILY" || return 1
  start_engine "$ENGINE" || return 1

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    ask_yes_no 'A Bulut OS container already exists. Replace it and keep the existing config directory?' 'no' || return 0
    REPLACE_EXISTING='yes'
    if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
    root_run "$ENGINE" rm -f "$CONTAINER_NAME"
  fi
  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    log_error "Local port $BULUTOS_PORT is already in use. Choose another HTTPS port."
    return 1
  fi

  root_run install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  root_run install -d -m 700 "$REMOTE_BASE/secrets"
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  root_run install -m 600 "$LOCAL_TMP_DIR/bulutos-password" "$secret_path"
  if ! root_run test -s "$secret_path"; then
    log_error "Could not securely create the Bulut OS password secret at $secret_path"
    return 1
  fi
  unset BULUTOS_PASSWORD
  write_installed_config "$config_path"

  log_info "Pulling $IMAGE..."
  root_run "$ENGINE" pull "$IMAGE" || return 1
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" || return 1
  if ! wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    log_warn "The container may still be starting. Inspect: sudo $ENGINE logs --tail 100 $CONTAINER_NAME"
  fi
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD

  log_ok 'Local Bulut OS deployment completed.'
  open_browser "https://localhost:${BULUTOS_PORT}/"
  printf 'Bulut OS username: %s\n' "$AUTH_USER"
  printf 'Bulut OS password: the one you entered during setup.\n'
  log_warn 'The first browser visit may show a self-signed certificate warning. Accept it for localhost.'
}

# ----------------------------- SSH functions -------------------------------
ssh_remote() {
  ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

ssh_remote_tty() {
  ssh -tt "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

collect_ssh_connection() {
  local privilege
  command -v ssh >/dev/null 2>&1 || { log_error 'OpenSSH client is required locally.'; return 1; }
  command -v scp >/dev/null 2>&1 || { log_error 'OpenSSH scp is required locally.'; return 1; }
  printf '\n%b[REMOTE SERVER CONNECTION]%b\n' "$C_BOLD" "$C_RESET"
  read -r -p 'Server IP address or DNS name: ' SSH_HOST || return 1
  valid_host "$SSH_HOST" || { log_error 'Enter a valid IPv4 address or DNS hostname (no URL/path).'; return 1; }
  SSH_PORT="$(ask_default 'SSH port' '22')" || return 1
  valid_port "$SSH_PORT" || { log_error 'Invalid SSH port.'; return 1; }
  read -r -p 'SSH username: ' SSH_USER || return 1
  valid_login_user "$SSH_USER" || { log_error 'Invalid SSH username.'; return 1; }
  SSH_TARGET="${SSH_USER}@${SSH_HOST}"
  SSH_OPTIONS=(
    -p "$SSH_PORT"
    -o ConnectTimeout=15
    -o ServerAliveInterval=15
    -o ServerAliveCountMax=3
    -o StrictHostKeyChecking=accept-new
    -o PreferredAuthentications=publickey,keyboard-interactive,password
    -o BatchMode=no
  )

  log_info 'Testing SSH connection. OpenSSH will prompt for the SSH password/key if needed.'
  ssh_remote 'printf "SSH connection successful.\n"' </dev/null || { log_error 'SSH connection failed.'; return 1; }
  privilege="$(ssh_remote 'if [ "$(id -u)" -eq 0 ]; then echo root; elif command -v sudo >/dev/null 2>&1; then echo sudo; else echo no-sudo; fi' </dev/null)" || return 1
  case "$privilege" in
    root) REMOTE_PRIVILEGE='root'; log_ok 'Remote account is root.' ;;
    sudo) REMOTE_PRIVILEGE='sudo'; log_info 'Remote sudo is available; sudo may prompt during installation.' ;;
    *) log_error 'Remote account must be root or have sudo installed.'; return 1 ;;
  esac
}

upload_remote_payloads() {
  local scp_options=(-P "$SSH_PORT" -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new)
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"; chmod 700 \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp "${scp_options[@]}" "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/install.conf" "$SSH_TARGET:${REMOTE_REL}/install.conf" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/bulutos-password" "$SSH_TARGET:${REMOTE_REL}/bulutos-password" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"; chmod 600 \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\"" </dev/null
}

run_remote_root_command() {
  local remote_command="$1"
  if [[ "$REMOTE_PRIVILEGE" == root ]]; then
    ssh_remote "$remote_command"
  else
    ssh_remote_tty "sudo $remote_command"
  fi
}

remove_remote_temp() {
  if [[ "$REMOTE_TMP_CREATED" == 1 && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
    REMOTE_TMP_CREATED=0
  fi
}

# ------------------------ Remote server deployment -------------------------
install_remote_flow() {
  local public_host config_file password_file remote_command
  collect_ssh_connection || return 1
  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  public_host="$(ask_default 'Public server IP/DNS for the browser URL' "$SSH_HOST")" || return 1
  valid_host "$public_host" || { log_error 'Enter a valid public IP address or DNS hostname.'; return 1; }
  BROWSER_HOST="$public_host"
  BIND_ADDRESS='0.0.0.0'
  PUID='1000'
  PGID='1000'
  REMOTE_BASE="${BULUTOS_REMOTE_BASE:-/opt/bulutos}"
  OPEN_FIREWALL='no'
  REPLACE_EXISTING='no'
  if ask_yes_no 'Replace an existing Bulut OS container named bulutos if present? Persistent /config data will be kept.' 'no'; then REPLACE_EXISTING='yes'; fi
  if ask_yes_no 'Add an allow rule to UFW/firewalld on the remote server?' 'no'; then OPEN_FIREWALL='yes'; fi

  printf '\n%bREMOTE DEPLOYMENT SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Server:       %s\n  SSH user:     %s\n  Engine:       %s\n  Container image: %s\n  Appearance:   %s\n  Shared memory: %s\n  HTTPS URL:    https://%s:%s\n  Data:         %s/config\n' \
    "$SSH_HOST" "$SSH_USER" "$ENGINE" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$BROWSER_HOST" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The desktop environment includes a terminal with passwordless sudo inside the container. Do not expose it publicly without stronger protection such as a VPN or authenticated reverse proxy.'
  ask_yes_no 'Deploy Bulut OS to the remote server now?' 'no' || { log_info 'Deployment cancelled.'; return 0; }

  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  write_config_file "$LOCAL_TMP_DIR/install.conf" "$REMOTE_BASE" "$BIND_ADDRESS" "$BULUTOS_PORT" "$BROWSER_HOST" "$PUID" "$PGID"
  upload_remote_payloads || { remove_remote_temp; log_error 'Could not upload installer files to the server.'; return 1; }

  config_file="\$HOME/${REMOTE_REL}/install.conf"
  password_file="\$HOME/${REMOTE_REL}/bulutos-password"
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --remote-install \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\""
  log_info 'Running package installation and Bulut OS deployment on the remote server...'
  if ! run_remote_root_command "$remote_command"; then
    remove_remote_temp
    rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
    unset BULUTOS_PASSWORD
    log_error 'Remote deployment failed. Check the server output above; existing data was not intentionally removed.'
    return 1
  fi
  remove_remote_temp
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD
  log_ok 'Remote Bulut OS deployment completed.'
  printf '\n%bOpen this address in your browser:%b\n  https://%s:%s/\n' "$C_WHITE" "$C_RESET" "$BROWSER_HOST" "$BULUTOS_PORT"
  printf 'Bulut OS username: %s\nBulut OS password: the one you entered during setup.\n' "$AUTH_USER"
  log_warn 'Allow TCP port 3001 (or your selected port) in the provider firewall/security group. The container uses its own self-signed HTTPS certificate.'
}

# ----------------------------- Root operations -----------------------------
root_log() { printf '[%s] %s\n' "$1" "$2"; }
root_fail() { root_log FAIL "$*" >&2; exit 1; }

root_load_config() {
  local config_path="$1"
  [[ "$(id -u)" -eq 0 ]] || root_fail 'Internal root mode must run as root.'
  [[ -r "$config_path" ]] || root_fail "Configuration file not found: $config_path"
  # shellcheck disable=SC1090
  . "$config_path"
  : "${ENGINE:?Missing ENGINE}" "${IMAGE:?Missing IMAGE}" "${BULUTOS_PORT:?Missing BULUTOS_PORT}" \
    "${AUTH_USER:?Missing AUTH_USER}" "${TZ_VALUE:?Missing TZ_VALUE}" "${REMOTE_BASE:?Missing REMOTE_BASE}"
  CONTAINER_NAME="${CONTAINER_NAME:-bulutos}"
  BIND_ADDRESS="${BIND_ADDRESS:-0.0.0.0}"
  PUID="${PUID:-1000}"
  PGID="${PGID:-1000}"
  DESKTOP_PROFILE="${DESKTOP_PROFILE:-classic}"
  SHM_SIZE="${SHM_SIZE:-1gb}"
  [[ "$SHM_SIZE" =~ ^[0-9]+(m|g)b?$ ]] || root_fail 'Invalid shared memory size.'
  [[ "$DESKTOP_PROFILE" =~ ^(windows|macos|classic|minimal)$ ]] || root_fail 'Invalid desktop profile.'
  case "$DESKTOP_PROFILE" in
    windows) PROFILE_LABEL='Windows-inspired KDE' ;;
    macos) PROFILE_LABEL='macOS-inspired KDE' ;;
    minimal) PROFILE_LABEL='Minimal desktop' ;;
    *) PROFILE_LABEL='Classic Linux desktop' ;;
  esac
  [[ "$ENGINE" == docker || "$ENGINE" == podman ]] || root_fail 'Invalid engine in configuration.'
  [[ "$IMAGE" =~ ^lscr\.io/linuxserver/bulutos:[a-z0-9-]+$ ]] || root_fail 'Invalid official LinuxServer desktop image tag.'
  valid_port "$BULUTOS_PORT" || root_fail 'Invalid Bulut OS port.'
  [[ "$BIND_ADDRESS" == 127.0.0.1 || "$BIND_ADDRESS" == 0.0.0.0 ]] || root_fail 'Invalid bind address.'
}

root_install_firewall() {
  [[ "${OPEN_FIREWALL:-no}" == yes ]] || return 0
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi active; then
    ufw allow "${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add UFW allow rule.'
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port="${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add firewalld allow rule.'
    firewall-cmd --reload || true
  else
    root_log INFO 'No active UFW/firewalld detected; configure the network firewall manually.'
  fi
}

root_deploy_from_config() {
  local config_path="$1" password_path="$2" config_owner
  root_load_config "$config_path"
  [[ -s "$password_path" ]] || root_fail 'Bulut OS password file is empty or missing.'
  check_host_resources || root_fail 'Host resource preflight failed.'
  command -v "$ENGINE" >/dev/null 2>&1 || install_engine_packages "$ENGINE" "${OS_FAMILY:-}"
  if [[ "$ENGINE" == docker ]]; then
    ensure_docker_running || root_fail 'Docker daemon is not responding or could not be started.'
  else
    podman info >/dev/null 2>&1 || root_fail 'Podman is not responding.'
  fi

  install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  install -d -m 700 "$REMOTE_BASE/secrets"
  install -m 600 "$password_path" "$REMOTE_BASE/secrets/bulutos-password"
  chown -R "${PUID}:${PGID}" "$REMOTE_BASE/config"

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    if [[ "${REPLACE_EXISTING:-no}" == yes ]]; then
      root_log INFO 'Replacing existing container while preserving /config...'
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
    else
      root_fail "Container $CONTAINER_NAME already exists. Stop it or choose a different name before installing."
    fi
  fi

  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    root_fail "TCP port $BULUTOS_PORT on $BIND_ADDRESS is already in use."
  fi
  root_log INFO "Pulling $IMAGE..."
  "$ENGINE" pull "$IMAGE"
  root_log INFO 'Creating Bulut OS container...'
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID"
  install -m 600 "$config_path" "$REMOTE_BASE/bulutos.conf"
  root_install_firewall
  wait_for_bulutos "$ENGINE" "$BULUTOS_PORT" || root_fail 'Bulut OS was created but its HTTPS port did not become ready. Inspect container logs.'
  root_log OK 'Bulut OS container has been created and is responding.'
  printf 'BULUTOS_URL=https://%s:%s/\n' "${BROWSER_HOST:-localhost}" "$BULUTOS_PORT"
}

create_config_backup() {
  local backup_dir="$REMOTE_BASE/backups" archive
  [[ -d "$REMOTE_BASE/config" ]] || { log_error "Config directory not found: $REMOTE_BASE/config"; return 1; }
  root_run install -d -m 700 "$backup_dir"
  archive="$backup_dir/bulutos-config-$(date +%Y%m%d-%H%M%S)-$$-${RANDOM:-0}.tar.gz"
  log_info 'Creating a backup of persistent Bulutos configuration...'
  if ! root_run tar --numeric-owner -czf "$archive" -C "$REMOTE_BASE" config; then
    root_run rm -f "$archive"
    log_error 'Backup failed; the original configuration was not changed.'
    return 1
  fi
  root_run chmod 600 "$archive"
  log_ok "Backup created: $archive"
  log_warn 'The backup contains desktop files and personal data. Keep it private.'
}

run_bulutos_diagnostics() {
  local state='missing' secret_path="$REMOTE_BASE/secrets/bulutos-password" config_path="$REMOTE_BASE/bulutos.conf"
  printf '\n%bBULUTOS DIAGNOSTICS%b\n' "$C_BOLD" "$C_RESET"
  printf 'Host: %s | Architecture: %s\n' "$(hostname)" "$(uname -m)"
  printf 'Data path: %s\n' "$REMOTE_BASE"
  df -h "$REMOTE_BASE" 2>/dev/null || true
  if command -v "$ENGINE" >/dev/null 2>&1; then
    log_ok "$ENGINE command is installed."
    if root_run "$ENGINE" info >/dev/null 2>&1; then log_ok "$ENGINE daemon responds."; else log_error "$ENGINE daemon is not responding."; fi
    if container_exists "$ENGINE" "$CONTAINER_NAME"; then
      state="$(root_run "$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
      printf 'Container state: %s\n' "$state"
      root_run "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$" || true
      if [[ "$state" == running ]]; then
        if (exec 3<>"/dev/tcp/127.0.0.1/$BULUTOS_PORT") 2>/dev/null; then log_ok "Local TCP port $BULUTOS_PORT accepts connections."; else log_warn "Port $BULUTOS_PORT did not respond locally."; fi
      fi
    else
      log_warn 'Bulut OS container was not found.'
    fi
  else
    log_error "$ENGINE is not installed."
  fi
  root_run test -s "$secret_path" && log_ok 'Password secret exists.' || log_error 'Password secret is missing or empty.'
  root_run test -s "$config_path" && log_ok 'Installer configuration exists.' || log_warn 'Installer configuration is missing.'
  printf '\nRecent container logs:\n'
  if command -v "$ENGINE" >/dev/null 2>&1; then root_run "$ENGINE" logs --tail 60 "$CONTAINER_NAME" 2>&1 || true; fi
}

safe_update_container() {
  local rollback_name="${CONTAINER_NAME}.rollback.$(date +%s).$$" old_exists=0 old_state
  "$ENGINE" pull "$IMAGE" || root_fail 'Could not download the new desktop image; the current container was left unchanged.'
  create_config_backup || root_fail 'Automatic config backup failed; update was cancelled.'

  if [[ "$ENGINE" == podman ]]; then
    remove_podman_service
  fi
  old_state="$("$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
  if [[ "$old_state" == running ]]; then
    "$ENGINE" stop "$CONTAINER_NAME" >/dev/null || root_fail 'Could not stop the current desktop; update cancelled.'
  fi
  if ! "$ENGINE" rename "$CONTAINER_NAME" "$rollback_name"; then
    [[ "$old_state" != running ]] || "$ENGINE" start "$CONTAINER_NAME" >/dev/null 2>&1 || true
    root_fail 'Could not stage the current container for rollback; the current desktop was restarted if it had been running.'
  fi
  old_exists=1

  if create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" \
      && wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    "$ENGINE" rm -f "$rollback_name" || log_warn "Old rollback container remains as $rollback_name."
    log_ok 'Bulut OS update completed successfully.'
    return 0
  fi

  log_error 'The updated container did not start correctly. Restoring the previous container...'
  if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
  "$ENGINE" rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
  if (( old_exists )); then
    if ! "$ENGINE" rename "$rollback_name" "$CONTAINER_NAME"; then
      "$ENGINE" start "$rollback_name" >/dev/null 2>&1 || true
      root_fail "Automatic rename rollback failed. Previous container remains named $rollback_name; it was started when possible."
    fi
    if [[ "$ENGINE" == podman ]]; then
      create_podman_service || root_fail 'Previous container was restored but its Podman service could not be enabled.'
    else
      "$ENGINE" start "$CONTAINER_NAME" || root_fail 'Previous container was restored but could not be started.'
    fi
  fi
  root_fail 'Update failed. Previous container restored; config backup retained.'
}

root_manage() {
  local action="$1" config_path="$2"
  root_load_config "$config_path"
  if ! container_exists "$ENGINE" "$CONTAINER_NAME"; then
    case "$action" in
      diagnose|backup) ;;
      *) root_fail "Container $CONTAINER_NAME does not exist on this system." ;;
    esac
  fi
  case "$action" in
    status)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl --no-pager --full status bulutos-container.service || true; fi
      "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$"
      ;;
    logs)
      "$ENGINE" logs --tail 120 "$CONTAINER_NAME"
      ;;
    restart)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl restart bulutos-container.service
      else "$ENGINE" restart "$CONTAINER_NAME"; fi
      ;;
    stop)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl stop bulutos-container.service
      else "$ENGINE" stop "$CONTAINER_NAME"; fi
      ;;
    start)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl start bulutos-container.service
      else "$ENGINE" start "$CONTAINER_NAME"; fi
      ;;
    backup)
      create_config_backup
      ;;
    diagnose)
      run_bulutos_diagnostics
      ;;
    update)
      safe_update_container
      ;;
    remove)
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
      root_log OK 'Container removed. Persistent configuration and password files were kept.'
      ;;
    *) root_fail "Unknown management action: $action" ;;
  esac
}

# ----------------------------- Management UI -------------------------------
MANAGE_ACTION=''
choose_manage_action() {
  menu_select 'BULUTOS CONTROL CENTER - choose an action:' \
    'Overview / status' \
    'View recent logs' \
    'Restart desktop' \
    'Stop desktop' \
    'Start desktop' \
    'Create a config backup' \
    'Run diagnostics and view logs' \
    'Update image (automatic backup first)' \
    'Remove container (keep personal data)' \
    'Return to main menu' || return 1
  case "$MENU_RESULT" in
    0) MANAGE_ACTION='status' ;;
    1) MANAGE_ACTION='logs' ;;
    2) MANAGE_ACTION='restart' ;;
    3) MANAGE_ACTION='stop' ;;
    4) MANAGE_ACTION='start' ;;
    5) MANAGE_ACTION='backup' ;;
    6) MANAGE_ACTION='diagnose' ;;
    7) MANAGE_ACTION='update' ;;
    8) MANAGE_ACTION='remove' ;;
    *) MANAGE_ACTION='back' ;;
  esac
}

local_manage_flow() {
  local action
  [[ -f "$REMOTE_BASE/bulutos.conf" ]] || { log_error "Local BULUTOS config was not found at $REMOTE_BASE/bulutos.conf"; return 1; }
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  root_run bash "$SCRIPT_PATH" --root-manage "$action" "$REMOTE_BASE/bulutos.conf"
}

remote_manage_flow() {
  local action remote_command remote_config
  collect_ssh_connection || return 1
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the remote Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  remote_config="$(ask_default 'Remote Bulut OS config file' '/opt/bulutos/bulutos.conf')" || return 1
  [[ "$remote_config" =~ ^/[A-Za-z0-9._/-]+$ && ! "$remote_config" =~ (^|/)\.\.(/|$) ]] || { log_error 'Use an absolute remote config path with only letters, numbers, dots, underscores, slashes, and hyphens; .. components are not allowed.'; return 1; }
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp -P "$SSH_PORT" -o StrictHostKeyChecking=accept-new "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"" </dev/null || return 1
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --root-manage $action \"$remote_config\""
  run_remote_root_command "$remote_command"
  remove_remote_temp
}

# ------------------------------ Entry point ---------------------------------
show_help() {
  cat <<HELP
BULUTOS ${VERSION}

Usage:
  ./bulutos.sh                 Open the interactive installer
  ./bulutos.sh --help          Show this help
  ./bulutos.sh --version       Show version

Main features:
  - Install Bulut OS locally on Debian, Fedora, Arch Linux, and close derivatives.
  - Open the Bulut OS desktop GUI automatically in the local browser.
  - Deploy Bulut OS to another Linux server over SSH.
  - Official Alpine, Ubuntu, Debian, Fedora, and Arch Linux desktop images.
  - KDE, XFCE, MATE, i3, and Ubuntu LXQt desktop choices.
  - Windows-inspired and macOS-inspired KDE appearance presets.
  - Config backups, host resource preflight, and diagnostics.
  - Local installation binds to 127.0.0.1 only.

Note:
  Windows/macOS presets are Linux desktop appearance profiles, not Windows/macOS OS installs.
  Actual Windows/macOS machines must be provided separately and accessed with a remote desktop client.
HELP
}

main() {
  case "${1:-}" in
    --remote-install)
      [[ $# -eq 3 ]] || die 'Usage: --remote-install CONFIG_FILE PASSWORD_FILE'
      root_deploy_from_config "$2" "$3"
      return
      ;;
    --root-manage)
      [[ $# -eq 3 ]] || die 'Usage: --root-manage ACTION CONFIG_FILE'
      root_manage "$2" "$3"
      return
      ;;
    --help|-h) show_help; return ;;
    --version) printf '%s\n' "$VERSION"; return ;;
    --) shift ;;
    '') ;;
    *) die "Unknown argument: $1 (try --help)" ;;
  esac

  banner
  printf 'Choose local installation to open the desktop GUI on this computer,\n'
  printf 'or SSH deployment to install Bulut OS on a different Linux server.\n'
  printf 'The installer is one Bash file; Python and separate remote scripts are not required.\n\n'
  command -v bash >/dev/null 2>&1 || die 'Bash is required.'
  [[ -r "$SCRIPT_PATH" ]] || die 'Could not locate the running bulutos.sh file.'

  while true; do
    menu_select 'BULUTOS - DEPLOYMENT CENTER' \
      'Install on this computer  |  Open a local desktop GUI' \
      'Deploy to another server  |  SSH connection' \
      'Manage local desktop  |  Backups and diagnostics' \
      'Manage remote desktop  |  SSH connection' \
      'Exit BULUTOS' || return 1
    case "$MENU_RESULT" in
      0) install_local_flow || log_error 'Local installation did not complete.' ;;
      1) install_remote_flow || log_error 'Remote installation did not complete.' ;;
      2) local_manage_flow || log_error 'Local management action did not complete.' ;;
      3) remote_manage_flow || log_error 'Remote management action did not complete.' ;;
      4) printf 'Goodbye.\n'; return 0 ;;
    esac
    printf '\nPress Enter to return to the main menu... '
    read -r _ || true
    banner
  done
}

SCRIPT_PATH="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/$(basename -- "${BASH_SOURCE[0]}")"
main "$@"\\033[38;5;203m'
  C_DIM=
else
  C_BLUE='' C_SKY='' C_PALE='' C_WHITE='' C_GREEN='' C_YELLOW='' C_RED='' C_DIM='' C_BOLD='' C_RESET=''
fi
MENU_CURSOR_HIDDEN=0

restore_terminal_ui() {
  if [[ "$MENU_CURSOR_HIDDEN" == 1 ]]; then
    printf '\033[?25h%b' "$C_RESET" >/dev/tty 2>/dev/null || true
    MENU_CURSOR_HIDDEN=0
  fi
}

log_info()  { printf '%b[INFO]%b %s\n' "$C_SKY" "$C_RESET" "$*"; }
log_ok()    { printf '%b[ OK ]%b %s\n' "$C_GREEN" "$C_RESET" "$*"; }
log_warn()  { printf '%b[WARN]%b %s\n' "$C_YELLOW" "$C_RESET" "$*"; }
log_error() { printf '%b[FAIL]%b %s\n' "$C_RED" "$C_RESET" "$*" >&2; }
die()       { log_error "$*"; exit 1; }

cleanup() {
  local status=$?
  restore_terminal_ui
  if [[ "$REMOTE_TMP_CREATED" == "1" && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
  fi
  if [[ -n "$LOCAL_TMP_DIR" && -d "$LOCAL_TMP_DIR" ]]; then
    rm -rf -- "$LOCAL_TMP_DIR"
  fi
  unset BULUTOS_PASSWORD 2>/dev/null || true
  return "$status"
}
trap cleanup EXIT

banner() {
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]] && command -v clear >/dev/null 2>&1; then
    clear 2>/dev/null || printf '\033[2J\033[H'
  fi

  # Large 5x7 BULUTOS lettering, inspired by the original reference image.
  # It is rendered internally so no FIGlet/font package is required.
  local -a glyphs=(
    '10001/10001/10101/10101/10101/10101/01010'  # W
    '11111/10000/10000/11110/10000/10000/11111'  # E
    '11110/10001/10001/11110/10001/10001/11110'  # B
    '11111/00100/00100/00100/00100/00100/00100'  # T
    '01110/10001/10001/10001/10001/10001/01110'  # O
    '11110/10001/10001/11110/10000/10000/10000'  # P
  )
  local -a gradient=("$C_BLUE" "$C_BLUE" "$C_SKY" "$C_PALE" "$C_WHITE" "$C_WHITE")
  local -a glyph_rows=()
  local term_cols="${COLUMNS:-80}" scale=2 logo_width pad row g col bit

  if [[ -t 1 ]] && command -v tput >/dev/null 2>&1; then
    term_cols="$(tput cols 2>/dev/null || printf '80')"
  fi
  [[ "$term_cols" =~ ^[0-9]+$ ]] || term_cols=80
  # Keep the logo on one line even in narrow terminal windows.
  (( term_cols >= 76 )) || scale=1
  logo_width=$(( (5 * scale + 2) * 6 - 2 ))
  pad=$(( (term_cols - logo_width) / 2 ))
  (( pad >= 0 )) || pad=0

  for ((row=0; row<7; row++)); do
    printf '%*s' "$pad" ''
    for ((g=0; g<${#glyphs[@]}; g++)); do
      IFS='/' read -r -a glyph_rows <<< "${glyphs[$g]}"
      printf '%b' "${gradient[$g]}$C_BOLD"
      for ((col=0; col<5; col++)); do
        bit="${glyph_rows[$row]:$col:1}"
        if [[ "$bit" == 1 ]]; then
          if (( scale == 2 )); then printf '██'; else printf '█'; fi
        elif (( scale == 2 )); then
          printf '  '
        else
          printf ' '
        fi
      done
      printf '%b' "$C_RESET"
      (( g < ${#glyphs[@]} - 1 )) && printf '  '
    done
    printf '\n'
  done

  printf '\n'
  printf '%b%*sREMOTE LINUX DESKTOP DEPLOYMENT%b\n' "$C_WHITE$C_BOLD" "$(( (term_cols - 31) / 2 > 0 ? (term_cols - 31) / 2 : 0 ))" '' "$C_RESET"
  printf '%b%*sLOCAL GUI  •  REMOTE SSH  •  DOCKER / PODMAN%b\n' "$C_SKY" "$(( (term_cols - 42) / 2 > 0 ? (term_cols - 42) / 2 : 0 ))" '' "$C_RESET"
  printf '\n%bBULUTOS %s%b  Stable desktop installer\n' "$C_BOLD" "$VERSION" "$C_RESET"
  printf '%bLocal GUI  |  Remote deployment  |  Backups  |  Diagnostics%b\n\n' "$C_DIM" "$C_RESET"
}

# Arrow-key menu with numeric fallback for pipes/non-interactive terminals.
menu_select() {
  local prompt="$1"; shift
  local -a options=("$@")
  local selected=0 key rest i total=${#options[@]} answer tty_fd
  (( total > 0 )) || return 1

  # Open the controlling terminal first. Testing only -r /dev/tty is not
  # sufficient in containers, IDE terminals, or detached sessions where the
  # device node exists but there is no controlling terminal.
  tty_fd=''
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]]; then
    if ! { exec {tty_fd}<>/dev/tty; } 2>/dev/null; then
      tty_fd=''
    fi
  fi

  # Non-interactive fallback: keep the installer usable from basic terminals,
  # redirected sessions, and automated smoke tests.
  if [[ -z "$tty_fd" ]]; then
    printf '\n%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET"
    for i in "${!options[@]}"; do
      printf '  %b%2d)%b %s\n' "$C_DIM" "$((i+1))" "$C_RESET" "${options[$i]}"
    done
    printf 'Choose an option [1-%d] (or Q to cancel): ' "$total"
    IFS= read -r answer || return 1
    [[ "$answer" =~ ^[0-9]+$ ]] || return 1
    (( answer >= 1 && answer <= total )) || return 1
    MENU_RESULT=$((answer-1))
    return 0
  fi

  # Keep a stable screen anchor rather than moving the cursor up by a guessed
  # number of lines. The old line-count redraw broke when options wrapped in a
  # narrow terminal or when font/terminal dimensions changed.
  MENU_CURSOR_HIDDEN=1
  printf '\033[?25l' >&"$tty_fd"
  while true; do
    printf '\033[s' >&"$tty_fd"
    printf '%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET" >&"$tty_fd"
    for i in "${!options[@]}"; do
      if (( i == selected )); then
        printf '  %b❯ %s%b\n' "$C_BLUE$C_BOLD" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      else
        printf '    %b%s%b\n' "$C_DIM" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      fi
    done
    printf '%b  Use ↑/↓ or W/S, Enter to select, Q to go back%b' "$C_DIM" "$C_RESET" >&"$tty_fd"

    key=''
    if ! IFS= read -r -s -n1 -u "$tty_fd" key; then
      printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
      MENU_CURSOR_HIDDEN=0
      exec {tty_fd}>&-
      return 1
    fi
    case "$key" in
      ''|$'\n'|$'\r')
        MENU_RESULT=$selected
        printf '\033[u\033[J\033[?25h' >&"$tty_fd"
        printf '  %bSelected:%b %s\n\n' "$C_GREEN" "$C_RESET" "${options[$selected]}" >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 0
        ;;
      $'\x1b')
        rest=''
        IFS= read -r -s -n2 -t 0.25 -u "$tty_fd" rest || true
        case "$rest" in
          '[A'|OA) (( selected > 0 )) && ((selected--)) || true ;;
          '[B'|OB) (( selected < total-1 )) && ((selected++)) || true ;;
          '[H'|'[1~') selected=0 ;;
          '[F'|'[4~') selected=$((total-1)) ;;
        esac
        ;;
      w|W|k|K) (( selected > 0 )) && ((selected--)) || true ;;
      s|S|j|J) (( selected < total-1 )) && ((selected++)) || true ;;
      q|Q)
        printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 1
        ;;
    esac
    # Restore the exact anchor and clear everything below it before drawing
    # again. This works even if a long menu row wrapped onto extra lines.
    printf '\033[u\033[J' >&"$tty_fd"
  done
}

ask_default() {
  local prompt="$1" default="$2" value
  printf '%s [%s]: ' "$prompt" "$default" >&2
  read -r value || return 1
  printf '%s' "${value:-$default}"
}

ask_yes_no() {
  local prompt="$1" default_yes="${2:-yes}"
  if [[ "$default_yes" == yes ]]; then
    menu_select "$prompt" 'Yes' 'No' || return 1
    [[ "$MENU_RESULT" -eq 0 ]]
  else
    menu_select "$prompt" 'No' 'Yes' || return 1
    [[ "$MENU_RESULT" -eq 1 ]]
  fi
}

valid_port() {
  [[ "$1" =~ ^[0-9]{1,5}$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

valid_login_user() {
  [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9._-]*\$?$ ]]
}

valid_host() {
  [[ -n "$1" && "$1" =~ ^[A-Za-z0-9.-]+$ && "$1" != .* && "$1" != *..* ]]
}

root_run() {
  if (( EUID == 0 )); then
    "$@"
  else
    sudo "$@"
  fi
}

load_os_info() {
  [[ -r /etc/os-release ]] || die 'Cannot read /etc/os-release; this script requires a supported Linux distribution.'
  # shellcheck disable=SC1091
  . /etc/os-release
  OS_ID="${ID:-unknown}"
  OS_ID_LIKE="${ID_LIKE:-}"
  OS_PRETTY="${PRETTY_NAME:-$OS_ID}"
  case " $OS_ID $OS_ID_LIKE " in
    *' fedora '*) OS_FAMILY='fedora' ;;
    *' arch '*) OS_FAMILY='arch' ;;
    *' debian '*) OS_FAMILY='debian' ;;
    *) OS_FAMILY='' ;;
  esac
}

check_local_platform() {
  load_os_info
  case "$OS_FAMILY" in
    fedora|arch|debian) ;;
    *)
      log_error "Local GUI installation is supported on Fedora, Arch Linux, and Debian (including their close derivatives)."
      log_error "Detected: ${OS_PRETTY} (ID=${OS_ID}, ID_LIKE=${OS_ID_LIKE:-none})"
      return 1
      ;;
  esac
  log_ok "Supported local system detected: $OS_PRETTY"
}

choose_engine() {
  menu_select 'Choose the container engine:' \
    'Docker Engine (recommended)' \
    'Podman' || return 1
  if (( MENU_RESULT == 0 )); then ENGINE='docker'; else ENGINE='podman'; fi
}

choose_bulutos_image() {
  menu_select 'Choose the Linux base distribution for the desktop:' \
    'Debian (stable, recommended)' 'Ubuntu' 'Fedora' 'Arch Linux' 'Alpine (lightweight)' || return 1
  case "$MENU_RESULT" in
    0) DISTRO='debian' ;;
    1) DISTRO='ubuntu' ;;
    2) DISTRO='fedora' ;;
    3) DISTRO='arch' ;;
    4) DISTRO='alpine' ;;
  esac

  menu_select 'Choose a desktop look and workflow:' \
    'Windows-inspired (KDE Plasma, familiar taskbar)' \
    'macOS-inspired (KDE Plasma, light palette)' \
    'Modern Linux (XFCE, recommended)' \
    'Classic Linux (MATE)' \
    'Keyboard-driven (i3)' \
    'Choose desktop environment manually' || return 1
  case "$MENU_RESULT" in
    0) DESKTOP='kde'; DESKTOP_PROFILE='windows'; PROFILE_LABEL='Windows-inspired KDE' ;;
    1) DESKTOP='kde'; DESKTOP_PROFILE='macos'; PROFILE_LABEL='macOS-inspired KDE' ;;
    2) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Modern XFCE' ;;
    3) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Classic MATE' ;;
    4) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='Minimal i3' ;;
    5)
      local -a desktop_options=('KDE Plasma' 'XFCE' 'MATE' 'i3')
      [[ "$DISTRO" == ubuntu ]] && desktop_options+=('LXQt (Ubuntu only)')
      menu_select 'Choose a desktop environment:' "${desktop_options[@]}" || return 1
      case "$MENU_RESULT" in
        0) DESKTOP='kde'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='KDE Plasma' ;;
        1) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='XFCE' ;;
        2) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='MATE' ;;
        3) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='i3' ;;
        4) DESKTOP='lxqt'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='LXQt' ;;
      esac
      ;;
  esac
  IMAGE="___UPSTREAM_bulutos_IMAGE___:${DISTRO}-${DESKTOP}"

  menu_select 'Choose shared memory size (desktop browser stability):' \
    'Balanced - 1 GB (recommended)' 'Performance - 2 GB' 'Low memory - 768 MB' || return 1
  case "$MENU_RESULT" in
    0) SHM_SIZE='1gb' ;;
    1) SHM_SIZE='2gb' ;;
    2) SHM_SIZE='768m' ;;
  esac
  log_ok "Selected image: $IMAGE"
  log_info "Appearance: $PROFILE_LABEL | Shared memory: $SHM_SIZE"
}

collect_bulutos_settings() {
  local confirm_password
  AUTH_USER="$(ask_default 'Bulut OS login username' 'bulutos')" || return 1
  valid_login_user "$AUTH_USER" || { log_error 'Username may contain letters, numbers, dot, underscore, and hyphen.'; return 1; }
  BULUTOS_PORT="$(ask_default 'Bulut OS HTTPS port' '3001')" || return 1
  valid_port "$BULUTOS_PORT" || { log_error 'Invalid TCP port.'; return 1; }
  TZ_VALUE="$(ask_default 'Timezone (e.g. Europe/Istanbul)' 'Europe/Istanbul')" || return 1
  [[ "$TZ_VALUE" =~ ^[A-Za-z0-9_+./-]+$ ]] || { log_error 'Invalid timezone format.'; return 1; }

  while true; do
    printf 'Bulut OS password (minimum 8 characters): '
    IFS= read -rs BULUTOS_PASSWORD || return 1
    printf '\nConfirm Bulut OS password: '
    IFS= read -rs confirm_password || return 1
    printf '\n'
    (( ${#BULUTOS_PASSWORD} >= 8 )) || { log_warn 'Use a password with at least 8 characters.'; continue; }
    [[ "$BULUTOS_PASSWORD" == "$confirm_password" ]] || { log_warn 'Passwords do not match. Try again.'; continue; }
    break
  done
  unset confirm_password
}

write_config_file() {
  local file="$1" base="$2" bind="$3" port="$4" browser_host="$5" puid="$6" pgid="$7"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$port"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$base"
    printf 'BIND_ADDRESS=%q\n' "$bind"
    printf 'BROWSER_HOST=%q\n' "$browser_host"
    printf 'PUID=%q\n' "$puid"
    printf 'PGID=%q\n' "$pgid"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
    printf 'REPLACE_EXISTING=%q\n' "${REPLACE_EXISTING:-no}"
  } > "$file"
  chmod 600 "$file"
}

# ------------------------ Package installation -----------------------------
install_engine_packages() {
  local engine="$1" family="${2:-}" manager=''
  if command -v apt-get >/dev/null 2>&1; then manager='apt'
  elif command -v dnf >/dev/null 2>&1; then manager='dnf'
  elif command -v yum >/dev/null 2>&1; then manager='yum'
  elif command -v pacman >/dev/null 2>&1; then manager='pacman'
  elif command -v zypper >/dev/null 2>&1; then manager='zypper'
  elif command -v apk >/dev/null 2>&1; then manager='apk'
  fi
  [[ -n "$manager" ]] || { log_error 'No supported package manager found (apt, dnf, yum, pacman, zypper, apk).'; return 1; }

  if [[ "$engine" == docker ]] && command -v docker >/dev/null 2>&1; then
    log_ok 'Docker is already installed.'
    return 0
  fi
  if [[ "$engine" == podman ]] && command -v podman >/dev/null 2>&1; then
    log_ok 'Podman is already installed.'
    return 0
  fi

  log_info "Installing $engine using $manager..."
  case "$engine:$manager" in
    docker:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y docker.io
      ;;
    docker:dnf)
      root_run dnf install -y moby-engine docker-cli || {
        log_warn 'Fedora repository package installation failed; trying the official Docker repository.'
        root_run dnf install -y dnf-plugins-core
        root_run dnf config-manager addrepo --from-repofile=https://download.docker.com/linux/fedora/docker-ce.repo
        root_run dnf install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
      }
      ;;
    docker:yum)
      root_run yum install -y docker || return 1
      ;;
    docker:pacman)
      root_run pacman -Sy --needed --noconfirm docker
      ;;
    docker:zypper)
      root_run zypper --non-interactive install docker
      ;;
    docker:apk)
      root_run apk add docker
      ;;
    podman:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y podman
      ;;
    podman:dnf)
      root_run dnf install -y podman
      ;;
    podman:yum)
      root_run yum install -y podman
      ;;
    podman:pacman)
      root_run pacman -Sy --needed --noconfirm podman
      ;;
    podman:zypper)
      root_run zypper --non-interactive install podman
      ;;
    podman:apk)
      root_run apk add podman
      ;;
    *) log_error "Unsupported engine/package manager pair: $engine/$manager"; return 1 ;;
  esac

  command -v "$engine" >/dev/null 2>&1 || { log_error "$engine was not found after package installation."; return 1; }
  log_ok "$engine package installation completed."
}

ensure_docker_running() {
  # Avoid calling systemctl in containers/chroots where the binary exists but
  # systemd is not PID 1. If the daemon is already reachable, use it as-is.
  if root_run docker info >/dev/null 2>&1; then
    if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
      root_run systemctl enable docker >/dev/null 2>&1 || log_warn 'Could not enable docker.service for startup at boot.'
    fi
    return 0
  fi

  if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
    root_run systemctl enable --now docker || root_run systemctl start docker || return 1
  elif command -v service >/dev/null 2>&1; then
    root_run service docker start || return 1
  else
    log_error 'Docker is installed, but no working systemd/service manager is available to start it.'
    return 1
  fi
  root_run docker info >/dev/null 2>&1 || { log_error 'Docker daemon is not responding. Check the docker service and its logs.'; return 1; }
}

start_engine() {
  local engine="$1"
  if [[ "$engine" == docker ]]; then
    ensure_docker_running || return 1
  else
    root_run podman info >/dev/null 2>&1 || { log_error 'Podman is installed but podman info failed.'; return 1; }
  fi
  log_ok "$engine is ready."
}

# -------------------------- Container runtime -------------------------------
container_exists() {
  local engine="$1" name="$2"
  root_run "$engine" container inspect "$name" >/dev/null 2>&1
}

port_is_busy() {
  local bind="$1" port="$2"
  if command -v ss >/dev/null 2>&1; then
    root_run ss -H -ltn 2>/dev/null | awk -v p=":${port}" -v b="$bind" '
      $4 ~ (p "$") { found=1 }
      END { exit !found }
    '
  else
    return 1
  fi
}

remove_podman_service() {
  local service_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  if command -v systemctl >/dev/null 2>&1; then
    root_run systemctl disable --now bulutos-container.service >/dev/null 2>&1 || true
    root_run rm -f "$service_file"
    root_run systemctl daemon-reload >/dev/null 2>&1 || true
  fi
}

create_podman_service() {
  local unit_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  local podman_bin
  root_run install -d -m 755 "$PODMAN_UNIT_DIR"
  podman_bin="$(command -v podman)"
  if command -v systemctl >/dev/null 2>&1; then
    cat <<UNIT | root_run tee "$unit_file" >/dev/null
[Unit]
Description=BULUTOS desktop container (Podman)
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
ExecStart=${podman_bin} start --attach ${CONTAINER_NAME}
ExecStop=${podman_bin} stop --time 10 ${CONTAINER_NAME}
Restart=always
RestartSec=5
TimeoutStopSec=30

[Install]
WantedBy=multi-user.target
UNIT
    root_run chmod 644 "$unit_file"
    root_run systemctl daemon-reload
    root_run systemctl enable --now bulutos-container.service
  else
    root_run podman start "$CONTAINER_NAME"
    log_warn 'systemd is unavailable; Podman container is running, but automatic startup after reboot is not configured.'
  fi
}

check_host_resources() {
  local arch available_kb disk_kb check_path
  arch="$(uname -m)"
  case "$arch" in
    x86_64|aarch64|arm64) ;;
    *) log_error "Unsupported host architecture for official LinuxServer desktop images: $arch"; return 1 ;;
  esac
  if command -v free >/dev/null 2>&1; then
    available_kb="$(free -k | awk '/^Mem:/ {print $7}')"
    if [[ "$available_kb" =~ ^[0-9]+$ ]] && (( available_kb < 1024*1024 )); then
      log_warn 'Less than 1 GiB of currently available RAM detected. The desktop may be slow.'
    fi
  fi
  check_path="${REMOTE_BASE%/*}"
  [[ -d "$check_path" ]] || check_path="/"
  disk_kb="$(df -Pk "$check_path" 2>/dev/null | awk 'END {print $4}')"
  if [[ "$disk_kb" =~ ^[0-9]+$ ]] && (( disk_kb < 5*1024*1024 )); then
    log_error 'At least 5 GiB of free disk space is recommended before pulling a desktop image.'
    return 1
  fi
  log_ok "Host resource preflight passed ($arch)."
}

apply_desktop_profile() {
  local base="$1" profile="$2" puid="$3" pgid="$4"
  local cfg="$base/config/.config/kdeglobals"
  [[ "$profile" == windows || "$profile" == macos ]] || return 0
  root_run install -d -m 755 "$base/config/.config"
  # Seed only new configurations; never overwrite a user's customized KDE settings.
  if root_run test -e "$cfg"; then
    log_info 'Existing KDE appearance settings found; preserving them.'
    return 0
  fi
  if [[ "$profile" == windows ]]; then
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=BreezeDark
Name=Breeze Dark
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=37,41,49
ForegroundNormal=238,240,244
[Colors:View]
BackgroundNormal=28,31,38
ForegroundNormal=238,240,244
[Colors:Button]
BackgroundNormal=48,53,63
ForegroundNormal=238,240,244
[Colors:Selection]
BackgroundNormal=54,116,210
ForegroundNormal=255,255,255
KDECFG
  else
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=Breeze
Name=Breeze
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=246,247,250
ForegroundNormal=34,37,43
[Colors:View]
BackgroundNormal=255,255,255
ForegroundNormal=34,37,43
[Colors:Button]
BackgroundNormal=239,241,245
ForegroundNormal=34,37,43
[Colors:Selection]
BackgroundNormal=0,122,255
ForegroundNormal=255,255,255
KDECFG
  fi
  root_run chown "${puid}:${pgid}" "$base/config/.config" "$cfg"
  root_run chmod 644 "$cfg"
  log_ok "Applied the $PROFILE_LABEL starting appearance preset."
}

create_bulutos_container() {
  local engine="$1" image="$2" port="$3" bind="$4" auth_user="$5" tz="$6" base="$7" puid="$8" pgid="$9"
  local secret_file="$base/secrets/bulutos-password" selinux_suffix='' config_mount secret_mount
  if command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled; then
    selinux_suffix='Z'
  elif command -v getenforce >/dev/null 2>&1 && [[ "$(getenforce 2>/dev/null || true)" == Enforcing ]]; then
    selinux_suffix='Z'
  fi
  config_mount="$base/config:/config${selinux_suffix:+:$selinux_suffix}"
  secret_mount="$secret_file:/run/secrets/bulutos_password:ro${selinux_suffix:+,$selinux_suffix}"

  root_run install -d -m 755 "$base" "$base/config"
  root_run install -d -m 700 "$base/secrets"
  apply_desktop_profile "$base" "$DESKTOP_PROFILE" "$puid" "$pgid"
  # The secret directory is deliberately root-only (0700), and the secret is
  # root-readable only (0600). When this script is launched by a normal user,
  # a plain `[[ -s ... ]]` check runs without sudo and incorrectly reports the
  # valid secret as missing. Perform the existence/size check with root_run.
  if ! root_run test -s "$secret_file"; then
    log_error "Bulut OS password secret is missing or empty: $secret_file"
    return 1
  fi
  root_run chown -R "${puid}:${pgid}" "$base/config"
  root_run chmod 600 "$secret_file"

  if [[ "$engine" == docker ]]; then
    root_run docker run -d \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      --restart unless-stopped \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
  else
    remove_podman_service
    root_run podman create \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
    create_podman_service
  fi
}

wait_for_bulutos() {
  local engine="$1" port="$2" attempt
  log_info 'Waiting for the Bulut OS desktop service to become available...'
  for attempt in $(seq 1 45); do
    if root_run "$engine" container inspect "$CONTAINER_NAME" >/dev/null 2>&1; then
      local state
      state="$(root_run "$engine" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || true)"
      if [[ "$state" == running ]] && (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then
        log_ok 'Bulut OS desktop is running and accepting HTTPS connections.'
        return 0
      fi
    fi
    sleep 2
  done
  log_warn 'The container exists, but its HTTPS port did not respond within 90 seconds.'
  log_warn "Check logs with: sudo $engine logs --tail 100 $CONTAINER_NAME"
  return 1
}

write_installed_config() {
  local config_path="$1"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$BULUTOS_PORT"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$REMOTE_BASE"
    printf 'BIND_ADDRESS=%q\n' "$BIND_ADDRESS"
    printf 'BROWSER_HOST=%q\n' "$BROWSER_HOST"
    printf 'PUID=%q\n' "$PUID"
    printf 'PGID=%q\n' "$PGID"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
  } | root_run tee "$config_path" >/dev/null
  root_run chmod 600 "$config_path"
}

install_firewall_rule() {
  local port="$1"
  if command -v ufw >/dev/null 2>&1 && root_run ufw status 2>/dev/null | grep -qi active; then
    root_run ufw allow "${port}/tcp" || log_warn 'Could not add the UFW rule automatically.'
  elif command -v firewall-cmd >/dev/null 2>&1 && root_run firewall-cmd --state >/dev/null 2>&1; then
    root_run firewall-cmd --permanent --add-port="${port}/tcp" || log_warn 'Could not add the firewalld rule automatically.'
    root_run firewall-cmd --reload || true
  else
    log_info 'No active UFW/firewalld service detected. Check your provider firewall/security group manually.'
  fi
}

open_browser() {
  local url="$1"
  printf '\n%bOpen BULUTOS in your browser:%b\n  %s\n' "$C_WHITE" "$C_RESET" "$url"
  if command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$url" >/dev/null 2>&1 & disown || true
  elif command -v gio >/dev/null 2>&1; then
    gio open "$url" >/dev/null 2>&1 & disown || true
  else
    log_warn 'No desktop browser launcher (xdg-open/gio) was found. Open the URL manually.'
  fi
}

# --------------------------- Local installation ----------------------------
install_local_flow() {
  local config_path="$REMOTE_BASE/bulutos.conf" secret_path="$REMOTE_BASE/secrets/bulutos-password"
  check_local_platform || return 1
  command -v systemctl >/dev/null 2>&1 || log_warn 'systemd not detected. Docker may still work, but automatic startup may be limited.'
  if (( EUID != 0 )); then
    command -v sudo >/dev/null 2>&1 || { log_error 'sudo is required for local installation. Run as a normal user with sudo privileges.'; return 1; }
    log_info 'Checking sudo permission. Enter your computer password if requested.'
    sudo -v || return 1
  fi

  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  BIND_ADDRESS='127.0.0.1'
  BROWSER_HOST='localhost'
  PUID="${SUDO_UID:-$(id -u)}"
  PGID="${SUDO_GID:-$(id -g)}"
  if [[ "$PUID" == 0 ]]; then PUID=1000; fi
  if [[ "$PGID" == 0 ]]; then PGID=1000; fi
  OPEN_FIREWALL='no'
  REMOTE_BASE="${BULUTOS_DATA_DIR:-$DEFAULT_BASE}"

  printf '\n%bLOCAL INSTALLATION SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Computer:       %s\n  Container:      %s\n  Image:          %s\n  Appearance:     %s\n  Shared memory:  %s\n  Engine:         %s\n  HTTPS URL:      https://localhost:%s\n  Data directory: %s\n  Bind address:   127.0.0.1 (local computer only)\n' \
    "$OS_PRETTY" "$CONTAINER_NAME" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$ENGINE" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The Bulut OS desktop includes a terminal with elevated privileges inside its container. The local install binds only to 127.0.0.1.'
  ask_yes_no 'Install Bulut OS on this computer now?' 'yes' || { log_info 'Installation cancelled.'; return 0; }

  check_host_resources || return 1
  install_engine_packages "$ENGINE" "$OS_FAMILY" || return 1
  start_engine "$ENGINE" || return 1

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    ask_yes_no 'A Bulut OS container already exists. Replace it and keep the existing config directory?' 'no' || return 0
    REPLACE_EXISTING='yes'
    if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
    root_run "$ENGINE" rm -f "$CONTAINER_NAME"
  fi
  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    log_error "Local port $BULUTOS_PORT is already in use. Choose another HTTPS port."
    return 1
  fi

  root_run install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  root_run install -d -m 700 "$REMOTE_BASE/secrets"
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  root_run install -m 600 "$LOCAL_TMP_DIR/bulutos-password" "$secret_path"
  if ! root_run test -s "$secret_path"; then
    log_error "Could not securely create the Bulut OS password secret at $secret_path"
    return 1
  fi
  unset BULUTOS_PASSWORD
  write_installed_config "$config_path"

  log_info "Pulling $IMAGE..."
  root_run "$ENGINE" pull "$IMAGE" || return 1
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" || return 1
  if ! wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    log_warn "The container may still be starting. Inspect: sudo $ENGINE logs --tail 100 $CONTAINER_NAME"
  fi
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD

  log_ok 'Local Bulut OS deployment completed.'
  open_browser "https://localhost:${BULUTOS_PORT}/"
  printf 'Bulut OS username: %s\n' "$AUTH_USER"
  printf 'Bulut OS password: the one you entered during setup.\n'
  log_warn 'The first browser visit may show a self-signed certificate warning. Accept it for localhost.'
}

# ----------------------------- SSH functions -------------------------------
ssh_remote() {
  ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

ssh_remote_tty() {
  ssh -tt "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

collect_ssh_connection() {
  local privilege
  command -v ssh >/dev/null 2>&1 || { log_error 'OpenSSH client is required locally.'; return 1; }
  command -v scp >/dev/null 2>&1 || { log_error 'OpenSSH scp is required locally.'; return 1; }
  printf '\n%b[REMOTE SERVER CONNECTION]%b\n' "$C_BOLD" "$C_RESET"
  read -r -p 'Server IP address or DNS name: ' SSH_HOST || return 1
  valid_host "$SSH_HOST" || { log_error 'Enter a valid IPv4 address or DNS hostname (no URL/path).'; return 1; }
  SSH_PORT="$(ask_default 'SSH port' '22')" || return 1
  valid_port "$SSH_PORT" || { log_error 'Invalid SSH port.'; return 1; }
  read -r -p 'SSH username: ' SSH_USER || return 1
  valid_login_user "$SSH_USER" || { log_error 'Invalid SSH username.'; return 1; }
  SSH_TARGET="${SSH_USER}@${SSH_HOST}"
  SSH_OPTIONS=(
    -p "$SSH_PORT"
    -o ConnectTimeout=15
    -o ServerAliveInterval=15
    -o ServerAliveCountMax=3
    -o StrictHostKeyChecking=accept-new
    -o PreferredAuthentications=publickey,keyboard-interactive,password
    -o BatchMode=no
  )

  log_info 'Testing SSH connection. OpenSSH will prompt for the SSH password/key if needed.'
  ssh_remote 'printf "SSH connection successful.\n"' </dev/null || { log_error 'SSH connection failed.'; return 1; }
  privilege="$(ssh_remote 'if [ "$(id -u)" -eq 0 ]; then echo root; elif command -v sudo >/dev/null 2>&1; then echo sudo; else echo no-sudo; fi' </dev/null)" || return 1
  case "$privilege" in
    root) REMOTE_PRIVILEGE='root'; log_ok 'Remote account is root.' ;;
    sudo) REMOTE_PRIVILEGE='sudo'; log_info 'Remote sudo is available; sudo may prompt during installation.' ;;
    *) log_error 'Remote account must be root or have sudo installed.'; return 1 ;;
  esac
}

upload_remote_payloads() {
  local scp_options=(-P "$SSH_PORT" -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new)
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"; chmod 700 \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp "${scp_options[@]}" "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/install.conf" "$SSH_TARGET:${REMOTE_REL}/install.conf" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/bulutos-password" "$SSH_TARGET:${REMOTE_REL}/bulutos-password" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"; chmod 600 \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\"" </dev/null
}

run_remote_root_command() {
  local remote_command="$1"
  if [[ "$REMOTE_PRIVILEGE" == root ]]; then
    ssh_remote "$remote_command"
  else
    ssh_remote_tty "sudo $remote_command"
  fi
}

remove_remote_temp() {
  if [[ "$REMOTE_TMP_CREATED" == 1 && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
    REMOTE_TMP_CREATED=0
  fi
}

# ------------------------ Remote server deployment -------------------------
install_remote_flow() {
  local public_host config_file password_file remote_command
  collect_ssh_connection || return 1
  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  public_host="$(ask_default 'Public server IP/DNS for the browser URL' "$SSH_HOST")" || return 1
  valid_host "$public_host" || { log_error 'Enter a valid public IP address or DNS hostname.'; return 1; }
  BROWSER_HOST="$public_host"
  BIND_ADDRESS='0.0.0.0'
  PUID='1000'
  PGID='1000'
  REMOTE_BASE="${BULUTOS_REMOTE_BASE:-/opt/bulutos}"
  OPEN_FIREWALL='no'
  REPLACE_EXISTING='no'
  if ask_yes_no 'Replace an existing Bulut OS container named bulutos if present? Persistent /config data will be kept.' 'no'; then REPLACE_EXISTING='yes'; fi
  if ask_yes_no 'Add an allow rule to UFW/firewalld on the remote server?' 'no'; then OPEN_FIREWALL='yes'; fi

  printf '\n%bREMOTE DEPLOYMENT SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Server:       %s\n  SSH user:     %s\n  Engine:       %s\n  Container image: %s\n  Appearance:   %s\n  Shared memory: %s\n  HTTPS URL:    https://%s:%s\n  Data:         %s/config\n' \
    "$SSH_HOST" "$SSH_USER" "$ENGINE" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$BROWSER_HOST" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The desktop environment includes a terminal with passwordless sudo inside the container. Do not expose it publicly without stronger protection such as a VPN or authenticated reverse proxy.'
  ask_yes_no 'Deploy Bulut OS to the remote server now?' 'no' || { log_info 'Deployment cancelled.'; return 0; }

  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  write_config_file "$LOCAL_TMP_DIR/install.conf" "$REMOTE_BASE" "$BIND_ADDRESS" "$BULUTOS_PORT" "$BROWSER_HOST" "$PUID" "$PGID"
  upload_remote_payloads || { remove_remote_temp; log_error 'Could not upload installer files to the server.'; return 1; }

  config_file="\$HOME/${REMOTE_REL}/install.conf"
  password_file="\$HOME/${REMOTE_REL}/bulutos-password"
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --remote-install \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\""
  log_info 'Running package installation and Bulut OS deployment on the remote server...'
  if ! run_remote_root_command "$remote_command"; then
    remove_remote_temp
    rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
    unset BULUTOS_PASSWORD
    log_error 'Remote deployment failed. Check the server output above; existing data was not intentionally removed.'
    return 1
  fi
  remove_remote_temp
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD
  log_ok 'Remote Bulut OS deployment completed.'
  printf '\n%bOpen this address in your browser:%b\n  https://%s:%s/\n' "$C_WHITE" "$C_RESET" "$BROWSER_HOST" "$BULUTOS_PORT"
  printf 'Bulut OS username: %s\nBulut OS password: the one you entered during setup.\n' "$AUTH_USER"
  log_warn 'Allow TCP port 3001 (or your selected port) in the provider firewall/security group. The container uses its own self-signed HTTPS certificate.'
}

# ----------------------------- Root operations -----------------------------
root_log() { printf '[%s] %s\n' "$1" "$2"; }
root_fail() { root_log FAIL "$*" >&2; exit 1; }

root_load_config() {
  local config_path="$1"
  [[ "$(id -u)" -eq 0 ]] || root_fail 'Internal root mode must run as root.'
  [[ -r "$config_path" ]] || root_fail "Configuration file not found: $config_path"
  # shellcheck disable=SC1090
  . "$config_path"
  : "${ENGINE:?Missing ENGINE}" "${IMAGE:?Missing IMAGE}" "${BULUTOS_PORT:?Missing BULUTOS_PORT}" \
    "${AUTH_USER:?Missing AUTH_USER}" "${TZ_VALUE:?Missing TZ_VALUE}" "${REMOTE_BASE:?Missing REMOTE_BASE}"
  CONTAINER_NAME="${CONTAINER_NAME:-bulutos}"
  BIND_ADDRESS="${BIND_ADDRESS:-0.0.0.0}"
  PUID="${PUID:-1000}"
  PGID="${PGID:-1000}"
  DESKTOP_PROFILE="${DESKTOP_PROFILE:-classic}"
  SHM_SIZE="${SHM_SIZE:-1gb}"
  [[ "$SHM_SIZE" =~ ^[0-9]+(m|g)b?$ ]] || root_fail 'Invalid shared memory size.'
  [[ "$DESKTOP_PROFILE" =~ ^(windows|macos|classic|minimal)$ ]] || root_fail 'Invalid desktop profile.'
  case "$DESKTOP_PROFILE" in
    windows) PROFILE_LABEL='Windows-inspired KDE' ;;
    macos) PROFILE_LABEL='macOS-inspired KDE' ;;
    minimal) PROFILE_LABEL='Minimal desktop' ;;
    *) PROFILE_LABEL='Classic Linux desktop' ;;
  esac
  [[ "$ENGINE" == docker || "$ENGINE" == podman ]] || root_fail 'Invalid engine in configuration.'
  [[ "$IMAGE" =~ ^lscr\.io/linuxserver/bulutos:[a-z0-9-]+$ ]] || root_fail 'Invalid official LinuxServer desktop image tag.'
  valid_port "$BULUTOS_PORT" || root_fail 'Invalid Bulut OS port.'
  [[ "$BIND_ADDRESS" == 127.0.0.1 || "$BIND_ADDRESS" == 0.0.0.0 ]] || root_fail 'Invalid bind address.'
}

root_install_firewall() {
  [[ "${OPEN_FIREWALL:-no}" == yes ]] || return 0
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi active; then
    ufw allow "${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add UFW allow rule.'
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port="${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add firewalld allow rule.'
    firewall-cmd --reload || true
  else
    root_log INFO 'No active UFW/firewalld detected; configure the network firewall manually.'
  fi
}

root_deploy_from_config() {
  local config_path="$1" password_path="$2" config_owner
  root_load_config "$config_path"
  [[ -s "$password_path" ]] || root_fail 'Bulut OS password file is empty or missing.'
  check_host_resources || root_fail 'Host resource preflight failed.'
  command -v "$ENGINE" >/dev/null 2>&1 || install_engine_packages "$ENGINE" "${OS_FAMILY:-}"
  if [[ "$ENGINE" == docker ]]; then
    ensure_docker_running || root_fail 'Docker daemon is not responding or could not be started.'
  else
    podman info >/dev/null 2>&1 || root_fail 'Podman is not responding.'
  fi

  install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  install -d -m 700 "$REMOTE_BASE/secrets"
  install -m 600 "$password_path" "$REMOTE_BASE/secrets/bulutos-password"
  chown -R "${PUID}:${PGID}" "$REMOTE_BASE/config"

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    if [[ "${REPLACE_EXISTING:-no}" == yes ]]; then
      root_log INFO 'Replacing existing container while preserving /config...'
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
    else
      root_fail "Container $CONTAINER_NAME already exists. Stop it or choose a different name before installing."
    fi
  fi

  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    root_fail "TCP port $BULUTOS_PORT on $BIND_ADDRESS is already in use."
  fi
  root_log INFO "Pulling $IMAGE..."
  "$ENGINE" pull "$IMAGE"
  root_log INFO 'Creating Bulut OS container...'
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID"
  install -m 600 "$config_path" "$REMOTE_BASE/bulutos.conf"
  root_install_firewall
  wait_for_bulutos "$ENGINE" "$BULUTOS_PORT" || root_fail 'Bulut OS was created but its HTTPS port did not become ready. Inspect container logs.'
  root_log OK 'Bulut OS container has been created and is responding.'
  printf 'BULUTOS_URL=https://%s:%s/\n' "${BROWSER_HOST:-localhost}" "$BULUTOS_PORT"
}

create_config_backup() {
  local backup_dir="$REMOTE_BASE/backups" archive
  [[ -d "$REMOTE_BASE/config" ]] || { log_error "Config directory not found: $REMOTE_BASE/config"; return 1; }
  root_run install -d -m 700 "$backup_dir"
  archive="$backup_dir/bulutos-config-$(date +%Y%m%d-%H%M%S)-$$-${RANDOM:-0}.tar.gz"
  log_info 'Creating a backup of persistent Bulutos configuration...'
  if ! root_run tar --numeric-owner -czf "$archive" -C "$REMOTE_BASE" config; then
    root_run rm -f "$archive"
    log_error 'Backup failed; the original configuration was not changed.'
    return 1
  fi
  root_run chmod 600 "$archive"
  log_ok "Backup created: $archive"
  log_warn 'The backup contains desktop files and personal data. Keep it private.'
}

run_bulutos_diagnostics() {
  local state='missing' secret_path="$REMOTE_BASE/secrets/bulutos-password" config_path="$REMOTE_BASE/bulutos.conf"
  printf '\n%bBULUTOS DIAGNOSTICS%b\n' "$C_BOLD" "$C_RESET"
  printf 'Host: %s | Architecture: %s\n' "$(hostname)" "$(uname -m)"
  printf 'Data path: %s\n' "$REMOTE_BASE"
  df -h "$REMOTE_BASE" 2>/dev/null || true
  if command -v "$ENGINE" >/dev/null 2>&1; then
    log_ok "$ENGINE command is installed."
    if root_run "$ENGINE" info >/dev/null 2>&1; then log_ok "$ENGINE daemon responds."; else log_error "$ENGINE daemon is not responding."; fi
    if container_exists "$ENGINE" "$CONTAINER_NAME"; then
      state="$(root_run "$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
      printf 'Container state: %s\n' "$state"
      root_run "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$" || true
      if [[ "$state" == running ]]; then
        if (exec 3<>"/dev/tcp/127.0.0.1/$BULUTOS_PORT") 2>/dev/null; then log_ok "Local TCP port $BULUTOS_PORT accepts connections."; else log_warn "Port $BULUTOS_PORT did not respond locally."; fi
      fi
    else
      log_warn 'Bulut OS container was not found.'
    fi
  else
    log_error "$ENGINE is not installed."
  fi
  root_run test -s "$secret_path" && log_ok 'Password secret exists.' || log_error 'Password secret is missing or empty.'
  root_run test -s "$config_path" && log_ok 'Installer configuration exists.' || log_warn 'Installer configuration is missing.'
  printf '\nRecent container logs:\n'
  if command -v "$ENGINE" >/dev/null 2>&1; then root_run "$ENGINE" logs --tail 60 "$CONTAINER_NAME" 2>&1 || true; fi
}

safe_update_container() {
  local rollback_name="${CONTAINER_NAME}.rollback.$(date +%s).$$" old_exists=0 old_state
  "$ENGINE" pull "$IMAGE" || root_fail 'Could not download the new desktop image; the current container was left unchanged.'
  create_config_backup || root_fail 'Automatic config backup failed; update was cancelled.'

  if [[ "$ENGINE" == podman ]]; then
    remove_podman_service
  fi
  old_state="$("$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
  if [[ "$old_state" == running ]]; then
    "$ENGINE" stop "$CONTAINER_NAME" >/dev/null || root_fail 'Could not stop the current desktop; update cancelled.'
  fi
  if ! "$ENGINE" rename "$CONTAINER_NAME" "$rollback_name"; then
    [[ "$old_state" != running ]] || "$ENGINE" start "$CONTAINER_NAME" >/dev/null 2>&1 || true
    root_fail 'Could not stage the current container for rollback; the current desktop was restarted if it had been running.'
  fi
  old_exists=1

  if create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" \
      && wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    "$ENGINE" rm -f "$rollback_name" || log_warn "Old rollback container remains as $rollback_name."
    log_ok 'Bulut OS update completed successfully.'
    return 0
  fi

  log_error 'The updated container did not start correctly. Restoring the previous container...'
  if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
  "$ENGINE" rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
  if (( old_exists )); then
    if ! "$ENGINE" rename "$rollback_name" "$CONTAINER_NAME"; then
      "$ENGINE" start "$rollback_name" >/dev/null 2>&1 || true
      root_fail "Automatic rename rollback failed. Previous container remains named $rollback_name; it was started when possible."
    fi
    if [[ "$ENGINE" == podman ]]; then
      create_podman_service || root_fail 'Previous container was restored but its Podman service could not be enabled.'
    else
      "$ENGINE" start "$CONTAINER_NAME" || root_fail 'Previous container was restored but could not be started.'
    fi
  fi
  root_fail 'Update failed. Previous container restored; config backup retained.'
}

root_manage() {
  local action="$1" config_path="$2"
  root_load_config "$config_path"
  if ! container_exists "$ENGINE" "$CONTAINER_NAME"; then
    case "$action" in
      diagnose|backup) ;;
      *) root_fail "Container $CONTAINER_NAME does not exist on this system." ;;
    esac
  fi
  case "$action" in
    status)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl --no-pager --full status bulutos-container.service || true; fi
      "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$"
      ;;
    logs)
      "$ENGINE" logs --tail 120 "$CONTAINER_NAME"
      ;;
    restart)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl restart bulutos-container.service
      else "$ENGINE" restart "$CONTAINER_NAME"; fi
      ;;
    stop)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl stop bulutos-container.service
      else "$ENGINE" stop "$CONTAINER_NAME"; fi
      ;;
    start)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl start bulutos-container.service
      else "$ENGINE" start "$CONTAINER_NAME"; fi
      ;;
    backup)
      create_config_backup
      ;;
    diagnose)
      run_bulutos_diagnostics
      ;;
    update)
      safe_update_container
      ;;
    remove)
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
      root_log OK 'Container removed. Persistent configuration and password files were kept.'
      ;;
    *) root_fail "Unknown management action: $action" ;;
  esac
}

# ----------------------------- Management UI -------------------------------
MANAGE_ACTION=''
choose_manage_action() {
  menu_select 'BULUTOS CONTROL CENTER - choose an action:' \
    'Overview / status' \
    'View recent logs' \
    'Restart desktop' \
    'Stop desktop' \
    'Start desktop' \
    'Create a config backup' \
    'Run diagnostics and view logs' \
    'Update image (automatic backup first)' \
    'Remove container (keep personal data)' \
    'Return to main menu' || return 1
  case "$MENU_RESULT" in
    0) MANAGE_ACTION='status' ;;
    1) MANAGE_ACTION='logs' ;;
    2) MANAGE_ACTION='restart' ;;
    3) MANAGE_ACTION='stop' ;;
    4) MANAGE_ACTION='start' ;;
    5) MANAGE_ACTION='backup' ;;
    6) MANAGE_ACTION='diagnose' ;;
    7) MANAGE_ACTION='update' ;;
    8) MANAGE_ACTION='remove' ;;
    *) MANAGE_ACTION='back' ;;
  esac
}

local_manage_flow() {
  local action
  [[ -f "$REMOTE_BASE/bulutos.conf" ]] || { log_error "Local BULUTOS config was not found at $REMOTE_BASE/bulutos.conf"; return 1; }
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  root_run bash "$SCRIPT_PATH" --root-manage "$action" "$REMOTE_BASE/bulutos.conf"
}

remote_manage_flow() {
  local action remote_command remote_config
  collect_ssh_connection || return 1
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the remote Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  remote_config="$(ask_default 'Remote Bulut OS config file' '/opt/bulutos/bulutos.conf')" || return 1
  [[ "$remote_config" =~ ^/[A-Za-z0-9._/-]+$ && ! "$remote_config" =~ (^|/)\.\.(/|$) ]] || { log_error 'Use an absolute remote config path with only letters, numbers, dots, underscores, slashes, and hyphens; .. components are not allowed.'; return 1; }
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp -P "$SSH_PORT" -o StrictHostKeyChecking=accept-new "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"" </dev/null || return 1
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --root-manage $action \"$remote_config\""
  run_remote_root_command "$remote_command"
  remove_remote_temp
}

# ------------------------------ Entry point ---------------------------------
show_help() {
  cat <<HELP
BULUTOS ${VERSION}

Usage:
  ./bulutos.sh                 Open the interactive installer
  ./bulutos.sh --help          Show this help
  ./bulutos.sh --version       Show version

Main features:
  - Install Bulut OS locally on Debian, Fedora, Arch Linux, and close derivatives.
  - Open the Bulut OS desktop GUI automatically in the local browser.
  - Deploy Bulut OS to another Linux server over SSH.
  - Official Alpine, Ubuntu, Debian, Fedora, and Arch Linux desktop images.
  - KDE, XFCE, MATE, i3, and Ubuntu LXQt desktop choices.
  - Windows-inspired and macOS-inspired KDE appearance presets.
  - Config backups, host resource preflight, and diagnostics.
  - Local installation binds to 127.0.0.1 only.

Note:
  Windows/macOS presets are Linux desktop appearance profiles, not Windows/macOS OS installs.
  Actual Windows/macOS machines must be provided separately and accessed with a remote desktop client.
HELP
}

main() {
  case "${1:-}" in
    --remote-install)
      [[ $# -eq 3 ]] || die 'Usage: --remote-install CONFIG_FILE PASSWORD_FILE'
      root_deploy_from_config "$2" "$3"
      return
      ;;
    --root-manage)
      [[ $# -eq 3 ]] || die 'Usage: --root-manage ACTION CONFIG_FILE'
      root_manage "$2" "$3"
      return
      ;;
    --help|-h) show_help; return ;;
    --version) printf '%s\n' "$VERSION"; return ;;
    --) shift ;;
    '') ;;
    *) die "Unknown argument: $1 (try --help)" ;;
  esac

  banner
  printf 'Choose local installation to open the desktop GUI on this computer,\n'
  printf 'or SSH deployment to install Bulut OS on a different Linux server.\n'
  printf 'The installer is one Bash file; Python and separate remote scripts are not required.\n\n'
  command -v bash >/dev/null 2>&1 || die 'Bash is required.'
  [[ -r "$SCRIPT_PATH" ]] || die 'Could not locate the running bulutos.sh file.'

  while true; do
    menu_select 'BULUTOS - DEPLOYMENT CENTER' \
      'Install on this computer  |  Open a local desktop GUI' \
      'Deploy to another server  |  SSH connection' \
      'Manage local desktop  |  Backups and diagnostics' \
      'Manage remote desktop  |  SSH connection' \
      'Exit BULUTOS' || return 1
    case "$MENU_RESULT" in
      0) install_local_flow || log_error 'Local installation did not complete.' ;;
      1) install_remote_flow || log_error 'Remote installation did not complete.' ;;
      2) local_manage_flow || log_error 'Local management action did not complete.' ;;
      3) remote_manage_flow || log_error 'Remote management action did not complete.' ;;
      4) printf 'Goodbye.\n'; return 0 ;;
    esac
    printf '\nPress Enter to return to the main menu... '
    read -r _ || true
    banner
  done
}

SCRIPT_PATH="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/$(basename -- "${BASH_SOURCE[0]}")"
main "$@"\\033[38;5;245m'
  C_BOLD=
else
  C_BLUE='' C_SKY='' C_PALE='' C_WHITE='' C_GREEN='' C_YELLOW='' C_RED='' C_DIM='' C_BOLD='' C_RESET=''
fi
MENU_CURSOR_HIDDEN=0

restore_terminal_ui() {
  if [[ "$MENU_CURSOR_HIDDEN" == 1 ]]; then
    printf '\033[?25h%b' "$C_RESET" >/dev/tty 2>/dev/null || true
    MENU_CURSOR_HIDDEN=0
  fi
}

log_info()  { printf '%b[INFO]%b %s\n' "$C_SKY" "$C_RESET" "$*"; }
log_ok()    { printf '%b[ OK ]%b %s\n' "$C_GREEN" "$C_RESET" "$*"; }
log_warn()  { printf '%b[WARN]%b %s\n' "$C_YELLOW" "$C_RESET" "$*"; }
log_error() { printf '%b[FAIL]%b %s\n' "$C_RED" "$C_RESET" "$*" >&2; }
die()       { log_error "$*"; exit 1; }

cleanup() {
  local status=$?
  restore_terminal_ui
  if [[ "$REMOTE_TMP_CREATED" == "1" && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
  fi
  if [[ -n "$LOCAL_TMP_DIR" && -d "$LOCAL_TMP_DIR" ]]; then
    rm -rf -- "$LOCAL_TMP_DIR"
  fi
  unset BULUTOS_PASSWORD 2>/dev/null || true
  return "$status"
}
trap cleanup EXIT

banner() {
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]] && command -v clear >/dev/null 2>&1; then
    clear 2>/dev/null || printf '\033[2J\033[H'
  fi

  # Large 5x7 BULUTOS lettering, inspired by the original reference image.
  # It is rendered internally so no FIGlet/font package is required.
  local -a glyphs=(
    '10001/10001/10101/10101/10101/10101/01010'  # W
    '11111/10000/10000/11110/10000/10000/11111'  # E
    '11110/10001/10001/11110/10001/10001/11110'  # B
    '11111/00100/00100/00100/00100/00100/00100'  # T
    '01110/10001/10001/10001/10001/10001/01110'  # O
    '11110/10001/10001/11110/10000/10000/10000'  # P
  )
  local -a gradient=("$C_BLUE" "$C_BLUE" "$C_SKY" "$C_PALE" "$C_WHITE" "$C_WHITE")
  local -a glyph_rows=()
  local term_cols="${COLUMNS:-80}" scale=2 logo_width pad row g col bit

  if [[ -t 1 ]] && command -v tput >/dev/null 2>&1; then
    term_cols="$(tput cols 2>/dev/null || printf '80')"
  fi
  [[ "$term_cols" =~ ^[0-9]+$ ]] || term_cols=80
  # Keep the logo on one line even in narrow terminal windows.
  (( term_cols >= 76 )) || scale=1
  logo_width=$(( (5 * scale + 2) * 6 - 2 ))
  pad=$(( (term_cols - logo_width) / 2 ))
  (( pad >= 0 )) || pad=0

  for ((row=0; row<7; row++)); do
    printf '%*s' "$pad" ''
    for ((g=0; g<${#glyphs[@]}; g++)); do
      IFS='/' read -r -a glyph_rows <<< "${glyphs[$g]}"
      printf '%b' "${gradient[$g]}$C_BOLD"
      for ((col=0; col<5; col++)); do
        bit="${glyph_rows[$row]:$col:1}"
        if [[ "$bit" == 1 ]]; then
          if (( scale == 2 )); then printf '██'; else printf '█'; fi
        elif (( scale == 2 )); then
          printf '  '
        else
          printf ' '
        fi
      done
      printf '%b' "$C_RESET"
      (( g < ${#glyphs[@]} - 1 )) && printf '  '
    done
    printf '\n'
  done

  printf '\n'
  printf '%b%*sREMOTE LINUX DESKTOP DEPLOYMENT%b\n' "$C_WHITE$C_BOLD" "$(( (term_cols - 31) / 2 > 0 ? (term_cols - 31) / 2 : 0 ))" '' "$C_RESET"
  printf '%b%*sLOCAL GUI  •  REMOTE SSH  •  DOCKER / PODMAN%b\n' "$C_SKY" "$(( (term_cols - 42) / 2 > 0 ? (term_cols - 42) / 2 : 0 ))" '' "$C_RESET"
  printf '\n%bBULUTOS %s%b  Stable desktop installer\n' "$C_BOLD" "$VERSION" "$C_RESET"
  printf '%bLocal GUI  |  Remote deployment  |  Backups  |  Diagnostics%b\n\n' "$C_DIM" "$C_RESET"
}

# Arrow-key menu with numeric fallback for pipes/non-interactive terminals.
menu_select() {
  local prompt="$1"; shift
  local -a options=("$@")
  local selected=0 key rest i total=${#options[@]} answer tty_fd
  (( total > 0 )) || return 1

  # Open the controlling terminal first. Testing only -r /dev/tty is not
  # sufficient in containers, IDE terminals, or detached sessions where the
  # device node exists but there is no controlling terminal.
  tty_fd=''
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]]; then
    if ! { exec {tty_fd}<>/dev/tty; } 2>/dev/null; then
      tty_fd=''
    fi
  fi

  # Non-interactive fallback: keep the installer usable from basic terminals,
  # redirected sessions, and automated smoke tests.
  if [[ -z "$tty_fd" ]]; then
    printf '\n%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET"
    for i in "${!options[@]}"; do
      printf '  %b%2d)%b %s\n' "$C_DIM" "$((i+1))" "$C_RESET" "${options[$i]}"
    done
    printf 'Choose an option [1-%d] (or Q to cancel): ' "$total"
    IFS= read -r answer || return 1
    [[ "$answer" =~ ^[0-9]+$ ]] || return 1
    (( answer >= 1 && answer <= total )) || return 1
    MENU_RESULT=$((answer-1))
    return 0
  fi

  # Keep a stable screen anchor rather than moving the cursor up by a guessed
  # number of lines. The old line-count redraw broke when options wrapped in a
  # narrow terminal or when font/terminal dimensions changed.
  MENU_CURSOR_HIDDEN=1
  printf '\033[?25l' >&"$tty_fd"
  while true; do
    printf '\033[s' >&"$tty_fd"
    printf '%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET" >&"$tty_fd"
    for i in "${!options[@]}"; do
      if (( i == selected )); then
        printf '  %b❯ %s%b\n' "$C_BLUE$C_BOLD" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      else
        printf '    %b%s%b\n' "$C_DIM" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      fi
    done
    printf '%b  Use ↑/↓ or W/S, Enter to select, Q to go back%b' "$C_DIM" "$C_RESET" >&"$tty_fd"

    key=''
    if ! IFS= read -r -s -n1 -u "$tty_fd" key; then
      printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
      MENU_CURSOR_HIDDEN=0
      exec {tty_fd}>&-
      return 1
    fi
    case "$key" in
      ''|$'\n'|$'\r')
        MENU_RESULT=$selected
        printf '\033[u\033[J\033[?25h' >&"$tty_fd"
        printf '  %bSelected:%b %s\n\n' "$C_GREEN" "$C_RESET" "${options[$selected]}" >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 0
        ;;
      $'\x1b')
        rest=''
        IFS= read -r -s -n2 -t 0.25 -u "$tty_fd" rest || true
        case "$rest" in
          '[A'|OA) (( selected > 0 )) && ((selected--)) || true ;;
          '[B'|OB) (( selected < total-1 )) && ((selected++)) || true ;;
          '[H'|'[1~') selected=0 ;;
          '[F'|'[4~') selected=$((total-1)) ;;
        esac
        ;;
      w|W|k|K) (( selected > 0 )) && ((selected--)) || true ;;
      s|S|j|J) (( selected < total-1 )) && ((selected++)) || true ;;
      q|Q)
        printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 1
        ;;
    esac
    # Restore the exact anchor and clear everything below it before drawing
    # again. This works even if a long menu row wrapped onto extra lines.
    printf '\033[u\033[J' >&"$tty_fd"
  done
}

ask_default() {
  local prompt="$1" default="$2" value
  printf '%s [%s]: ' "$prompt" "$default" >&2
  read -r value || return 1
  printf '%s' "${value:-$default}"
}

ask_yes_no() {
  local prompt="$1" default_yes="${2:-yes}"
  if [[ "$default_yes" == yes ]]; then
    menu_select "$prompt" 'Yes' 'No' || return 1
    [[ "$MENU_RESULT" -eq 0 ]]
  else
    menu_select "$prompt" 'No' 'Yes' || return 1
    [[ "$MENU_RESULT" -eq 1 ]]
  fi
}

valid_port() {
  [[ "$1" =~ ^[0-9]{1,5}$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

valid_login_user() {
  [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9._-]*\$?$ ]]
}

valid_host() {
  [[ -n "$1" && "$1" =~ ^[A-Za-z0-9.-]+$ && "$1" != .* && "$1" != *..* ]]
}

root_run() {
  if (( EUID == 0 )); then
    "$@"
  else
    sudo "$@"
  fi
}

load_os_info() {
  [[ -r /etc/os-release ]] || die 'Cannot read /etc/os-release; this script requires a supported Linux distribution.'
  # shellcheck disable=SC1091
  . /etc/os-release
  OS_ID="${ID:-unknown}"
  OS_ID_LIKE="${ID_LIKE:-}"
  OS_PRETTY="${PRETTY_NAME:-$OS_ID}"
  case " $OS_ID $OS_ID_LIKE " in
    *' fedora '*) OS_FAMILY='fedora' ;;
    *' arch '*) OS_FAMILY='arch' ;;
    *' debian '*) OS_FAMILY='debian' ;;
    *) OS_FAMILY='' ;;
  esac
}

check_local_platform() {
  load_os_info
  case "$OS_FAMILY" in
    fedora|arch|debian) ;;
    *)
      log_error "Local GUI installation is supported on Fedora, Arch Linux, and Debian (including their close derivatives)."
      log_error "Detected: ${OS_PRETTY} (ID=${OS_ID}, ID_LIKE=${OS_ID_LIKE:-none})"
      return 1
      ;;
  esac
  log_ok "Supported local system detected: $OS_PRETTY"
}

choose_engine() {
  menu_select 'Choose the container engine:' \
    'Docker Engine (recommended)' \
    'Podman' || return 1
  if (( MENU_RESULT == 0 )); then ENGINE='docker'; else ENGINE='podman'; fi
}

choose_bulutos_image() {
  menu_select 'Choose the Linux base distribution for the desktop:' \
    'Debian (stable, recommended)' 'Ubuntu' 'Fedora' 'Arch Linux' 'Alpine (lightweight)' || return 1
  case "$MENU_RESULT" in
    0) DISTRO='debian' ;;
    1) DISTRO='ubuntu' ;;
    2) DISTRO='fedora' ;;
    3) DISTRO='arch' ;;
    4) DISTRO='alpine' ;;
  esac

  menu_select 'Choose a desktop look and workflow:' \
    'Windows-inspired (KDE Plasma, familiar taskbar)' \
    'macOS-inspired (KDE Plasma, light palette)' \
    'Modern Linux (XFCE, recommended)' \
    'Classic Linux (MATE)' \
    'Keyboard-driven (i3)' \
    'Choose desktop environment manually' || return 1
  case "$MENU_RESULT" in
    0) DESKTOP='kde'; DESKTOP_PROFILE='windows'; PROFILE_LABEL='Windows-inspired KDE' ;;
    1) DESKTOP='kde'; DESKTOP_PROFILE='macos'; PROFILE_LABEL='macOS-inspired KDE' ;;
    2) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Modern XFCE' ;;
    3) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Classic MATE' ;;
    4) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='Minimal i3' ;;
    5)
      local -a desktop_options=('KDE Plasma' 'XFCE' 'MATE' 'i3')
      [[ "$DISTRO" == ubuntu ]] && desktop_options+=('LXQt (Ubuntu only)')
      menu_select 'Choose a desktop environment:' "${desktop_options[@]}" || return 1
      case "$MENU_RESULT" in
        0) DESKTOP='kde'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='KDE Plasma' ;;
        1) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='XFCE' ;;
        2) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='MATE' ;;
        3) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='i3' ;;
        4) DESKTOP='lxqt'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='LXQt' ;;
      esac
      ;;
  esac
  IMAGE="___UPSTREAM_bulutos_IMAGE___:${DISTRO}-${DESKTOP}"

  menu_select 'Choose shared memory size (desktop browser stability):' \
    'Balanced - 1 GB (recommended)' 'Performance - 2 GB' 'Low memory - 768 MB' || return 1
  case "$MENU_RESULT" in
    0) SHM_SIZE='1gb' ;;
    1) SHM_SIZE='2gb' ;;
    2) SHM_SIZE='768m' ;;
  esac
  log_ok "Selected image: $IMAGE"
  log_info "Appearance: $PROFILE_LABEL | Shared memory: $SHM_SIZE"
}

collect_bulutos_settings() {
  local confirm_password
  AUTH_USER="$(ask_default 'Bulut OS login username' 'bulutos')" || return 1
  valid_login_user "$AUTH_USER" || { log_error 'Username may contain letters, numbers, dot, underscore, and hyphen.'; return 1; }
  BULUTOS_PORT="$(ask_default 'Bulut OS HTTPS port' '3001')" || return 1
  valid_port "$BULUTOS_PORT" || { log_error 'Invalid TCP port.'; return 1; }
  TZ_VALUE="$(ask_default 'Timezone (e.g. Europe/Istanbul)' 'Europe/Istanbul')" || return 1
  [[ "$TZ_VALUE" =~ ^[A-Za-z0-9_+./-]+$ ]] || { log_error 'Invalid timezone format.'; return 1; }

  while true; do
    printf 'Bulut OS password (minimum 8 characters): '
    IFS= read -rs BULUTOS_PASSWORD || return 1
    printf '\nConfirm Bulut OS password: '
    IFS= read -rs confirm_password || return 1
    printf '\n'
    (( ${#BULUTOS_PASSWORD} >= 8 )) || { log_warn 'Use a password with at least 8 characters.'; continue; }
    [[ "$BULUTOS_PASSWORD" == "$confirm_password" ]] || { log_warn 'Passwords do not match. Try again.'; continue; }
    break
  done
  unset confirm_password
}

write_config_file() {
  local file="$1" base="$2" bind="$3" port="$4" browser_host="$5" puid="$6" pgid="$7"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$port"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$base"
    printf 'BIND_ADDRESS=%q\n' "$bind"
    printf 'BROWSER_HOST=%q\n' "$browser_host"
    printf 'PUID=%q\n' "$puid"
    printf 'PGID=%q\n' "$pgid"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
    printf 'REPLACE_EXISTING=%q\n' "${REPLACE_EXISTING:-no}"
  } > "$file"
  chmod 600 "$file"
}

# ------------------------ Package installation -----------------------------
install_engine_packages() {
  local engine="$1" family="${2:-}" manager=''
  if command -v apt-get >/dev/null 2>&1; then manager='apt'
  elif command -v dnf >/dev/null 2>&1; then manager='dnf'
  elif command -v yum >/dev/null 2>&1; then manager='yum'
  elif command -v pacman >/dev/null 2>&1; then manager='pacman'
  elif command -v zypper >/dev/null 2>&1; then manager='zypper'
  elif command -v apk >/dev/null 2>&1; then manager='apk'
  fi
  [[ -n "$manager" ]] || { log_error 'No supported package manager found (apt, dnf, yum, pacman, zypper, apk).'; return 1; }

  if [[ "$engine" == docker ]] && command -v docker >/dev/null 2>&1; then
    log_ok 'Docker is already installed.'
    return 0
  fi
  if [[ "$engine" == podman ]] && command -v podman >/dev/null 2>&1; then
    log_ok 'Podman is already installed.'
    return 0
  fi

  log_info "Installing $engine using $manager..."
  case "$engine:$manager" in
    docker:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y docker.io
      ;;
    docker:dnf)
      root_run dnf install -y moby-engine docker-cli || {
        log_warn 'Fedora repository package installation failed; trying the official Docker repository.'
        root_run dnf install -y dnf-plugins-core
        root_run dnf config-manager addrepo --from-repofile=https://download.docker.com/linux/fedora/docker-ce.repo
        root_run dnf install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
      }
      ;;
    docker:yum)
      root_run yum install -y docker || return 1
      ;;
    docker:pacman)
      root_run pacman -Sy --needed --noconfirm docker
      ;;
    docker:zypper)
      root_run zypper --non-interactive install docker
      ;;
    docker:apk)
      root_run apk add docker
      ;;
    podman:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y podman
      ;;
    podman:dnf)
      root_run dnf install -y podman
      ;;
    podman:yum)
      root_run yum install -y podman
      ;;
    podman:pacman)
      root_run pacman -Sy --needed --noconfirm podman
      ;;
    podman:zypper)
      root_run zypper --non-interactive install podman
      ;;
    podman:apk)
      root_run apk add podman
      ;;
    *) log_error "Unsupported engine/package manager pair: $engine/$manager"; return 1 ;;
  esac

  command -v "$engine" >/dev/null 2>&1 || { log_error "$engine was not found after package installation."; return 1; }
  log_ok "$engine package installation completed."
}

ensure_docker_running() {
  # Avoid calling systemctl in containers/chroots where the binary exists but
  # systemd is not PID 1. If the daemon is already reachable, use it as-is.
  if root_run docker info >/dev/null 2>&1; then
    if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
      root_run systemctl enable docker >/dev/null 2>&1 || log_warn 'Could not enable docker.service for startup at boot.'
    fi
    return 0
  fi

  if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
    root_run systemctl enable --now docker || root_run systemctl start docker || return 1
  elif command -v service >/dev/null 2>&1; then
    root_run service docker start || return 1
  else
    log_error 'Docker is installed, but no working systemd/service manager is available to start it.'
    return 1
  fi
  root_run docker info >/dev/null 2>&1 || { log_error 'Docker daemon is not responding. Check the docker service and its logs.'; return 1; }
}

start_engine() {
  local engine="$1"
  if [[ "$engine" == docker ]]; then
    ensure_docker_running || return 1
  else
    root_run podman info >/dev/null 2>&1 || { log_error 'Podman is installed but podman info failed.'; return 1; }
  fi
  log_ok "$engine is ready."
}

# -------------------------- Container runtime -------------------------------
container_exists() {
  local engine="$1" name="$2"
  root_run "$engine" container inspect "$name" >/dev/null 2>&1
}

port_is_busy() {
  local bind="$1" port="$2"
  if command -v ss >/dev/null 2>&1; then
    root_run ss -H -ltn 2>/dev/null | awk -v p=":${port}" -v b="$bind" '
      $4 ~ (p "$") { found=1 }
      END { exit !found }
    '
  else
    return 1
  fi
}

remove_podman_service() {
  local service_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  if command -v systemctl >/dev/null 2>&1; then
    root_run systemctl disable --now bulutos-container.service >/dev/null 2>&1 || true
    root_run rm -f "$service_file"
    root_run systemctl daemon-reload >/dev/null 2>&1 || true
  fi
}

create_podman_service() {
  local unit_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  local podman_bin
  root_run install -d -m 755 "$PODMAN_UNIT_DIR"
  podman_bin="$(command -v podman)"
  if command -v systemctl >/dev/null 2>&1; then
    cat <<UNIT | root_run tee "$unit_file" >/dev/null
[Unit]
Description=BULUTOS desktop container (Podman)
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
ExecStart=${podman_bin} start --attach ${CONTAINER_NAME}
ExecStop=${podman_bin} stop --time 10 ${CONTAINER_NAME}
Restart=always
RestartSec=5
TimeoutStopSec=30

[Install]
WantedBy=multi-user.target
UNIT
    root_run chmod 644 "$unit_file"
    root_run systemctl daemon-reload
    root_run systemctl enable --now bulutos-container.service
  else
    root_run podman start "$CONTAINER_NAME"
    log_warn 'systemd is unavailable; Podman container is running, but automatic startup after reboot is not configured.'
  fi
}

check_host_resources() {
  local arch available_kb disk_kb check_path
  arch="$(uname -m)"
  case "$arch" in
    x86_64|aarch64|arm64) ;;
    *) log_error "Unsupported host architecture for official LinuxServer desktop images: $arch"; return 1 ;;
  esac
  if command -v free >/dev/null 2>&1; then
    available_kb="$(free -k | awk '/^Mem:/ {print $7}')"
    if [[ "$available_kb" =~ ^[0-9]+$ ]] && (( available_kb < 1024*1024 )); then
      log_warn 'Less than 1 GiB of currently available RAM detected. The desktop may be slow.'
    fi
  fi
  check_path="${REMOTE_BASE%/*}"
  [[ -d "$check_path" ]] || check_path="/"
  disk_kb="$(df -Pk "$check_path" 2>/dev/null | awk 'END {print $4}')"
  if [[ "$disk_kb" =~ ^[0-9]+$ ]] && (( disk_kb < 5*1024*1024 )); then
    log_error 'At least 5 GiB of free disk space is recommended before pulling a desktop image.'
    return 1
  fi
  log_ok "Host resource preflight passed ($arch)."
}

apply_desktop_profile() {
  local base="$1" profile="$2" puid="$3" pgid="$4"
  local cfg="$base/config/.config/kdeglobals"
  [[ "$profile" == windows || "$profile" == macos ]] || return 0
  root_run install -d -m 755 "$base/config/.config"
  # Seed only new configurations; never overwrite a user's customized KDE settings.
  if root_run test -e "$cfg"; then
    log_info 'Existing KDE appearance settings found; preserving them.'
    return 0
  fi
  if [[ "$profile" == windows ]]; then
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=BreezeDark
Name=Breeze Dark
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=37,41,49
ForegroundNormal=238,240,244
[Colors:View]
BackgroundNormal=28,31,38
ForegroundNormal=238,240,244
[Colors:Button]
BackgroundNormal=48,53,63
ForegroundNormal=238,240,244
[Colors:Selection]
BackgroundNormal=54,116,210
ForegroundNormal=255,255,255
KDECFG
  else
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=Breeze
Name=Breeze
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=246,247,250
ForegroundNormal=34,37,43
[Colors:View]
BackgroundNormal=255,255,255
ForegroundNormal=34,37,43
[Colors:Button]
BackgroundNormal=239,241,245
ForegroundNormal=34,37,43
[Colors:Selection]
BackgroundNormal=0,122,255
ForegroundNormal=255,255,255
KDECFG
  fi
  root_run chown "${puid}:${pgid}" "$base/config/.config" "$cfg"
  root_run chmod 644 "$cfg"
  log_ok "Applied the $PROFILE_LABEL starting appearance preset."
}

create_bulutos_container() {
  local engine="$1" image="$2" port="$3" bind="$4" auth_user="$5" tz="$6" base="$7" puid="$8" pgid="$9"
  local secret_file="$base/secrets/bulutos-password" selinux_suffix='' config_mount secret_mount
  if command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled; then
    selinux_suffix='Z'
  elif command -v getenforce >/dev/null 2>&1 && [[ "$(getenforce 2>/dev/null || true)" == Enforcing ]]; then
    selinux_suffix='Z'
  fi
  config_mount="$base/config:/config${selinux_suffix:+:$selinux_suffix}"
  secret_mount="$secret_file:/run/secrets/bulutos_password:ro${selinux_suffix:+,$selinux_suffix}"

  root_run install -d -m 755 "$base" "$base/config"
  root_run install -d -m 700 "$base/secrets"
  apply_desktop_profile "$base" "$DESKTOP_PROFILE" "$puid" "$pgid"
  # The secret directory is deliberately root-only (0700), and the secret is
  # root-readable only (0600). When this script is launched by a normal user,
  # a plain `[[ -s ... ]]` check runs without sudo and incorrectly reports the
  # valid secret as missing. Perform the existence/size check with root_run.
  if ! root_run test -s "$secret_file"; then
    log_error "Bulut OS password secret is missing or empty: $secret_file"
    return 1
  fi
  root_run chown -R "${puid}:${pgid}" "$base/config"
  root_run chmod 600 "$secret_file"

  if [[ "$engine" == docker ]]; then
    root_run docker run -d \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      --restart unless-stopped \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
  else
    remove_podman_service
    root_run podman create \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
    create_podman_service
  fi
}

wait_for_bulutos() {
  local engine="$1" port="$2" attempt
  log_info 'Waiting for the Bulut OS desktop service to become available...'
  for attempt in $(seq 1 45); do
    if root_run "$engine" container inspect "$CONTAINER_NAME" >/dev/null 2>&1; then
      local state
      state="$(root_run "$engine" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || true)"
      if [[ "$state" == running ]] && (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then
        log_ok 'Bulut OS desktop is running and accepting HTTPS connections.'
        return 0
      fi
    fi
    sleep 2
  done
  log_warn 'The container exists, but its HTTPS port did not respond within 90 seconds.'
  log_warn "Check logs with: sudo $engine logs --tail 100 $CONTAINER_NAME"
  return 1
}

write_installed_config() {
  local config_path="$1"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$BULUTOS_PORT"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$REMOTE_BASE"
    printf 'BIND_ADDRESS=%q\n' "$BIND_ADDRESS"
    printf 'BROWSER_HOST=%q\n' "$BROWSER_HOST"
    printf 'PUID=%q\n' "$PUID"
    printf 'PGID=%q\n' "$PGID"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
  } | root_run tee "$config_path" >/dev/null
  root_run chmod 600 "$config_path"
}

install_firewall_rule() {
  local port="$1"
  if command -v ufw >/dev/null 2>&1 && root_run ufw status 2>/dev/null | grep -qi active; then
    root_run ufw allow "${port}/tcp" || log_warn 'Could not add the UFW rule automatically.'
  elif command -v firewall-cmd >/dev/null 2>&1 && root_run firewall-cmd --state >/dev/null 2>&1; then
    root_run firewall-cmd --permanent --add-port="${port}/tcp" || log_warn 'Could not add the firewalld rule automatically.'
    root_run firewall-cmd --reload || true
  else
    log_info 'No active UFW/firewalld service detected. Check your provider firewall/security group manually.'
  fi
}

open_browser() {
  local url="$1"
  printf '\n%bOpen BULUTOS in your browser:%b\n  %s\n' "$C_WHITE" "$C_RESET" "$url"
  if command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$url" >/dev/null 2>&1 & disown || true
  elif command -v gio >/dev/null 2>&1; then
    gio open "$url" >/dev/null 2>&1 & disown || true
  else
    log_warn 'No desktop browser launcher (xdg-open/gio) was found. Open the URL manually.'
  fi
}

# --------------------------- Local installation ----------------------------
install_local_flow() {
  local config_path="$REMOTE_BASE/bulutos.conf" secret_path="$REMOTE_BASE/secrets/bulutos-password"
  check_local_platform || return 1
  command -v systemctl >/dev/null 2>&1 || log_warn 'systemd not detected. Docker may still work, but automatic startup may be limited.'
  if (( EUID != 0 )); then
    command -v sudo >/dev/null 2>&1 || { log_error 'sudo is required for local installation. Run as a normal user with sudo privileges.'; return 1; }
    log_info 'Checking sudo permission. Enter your computer password if requested.'
    sudo -v || return 1
  fi

  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  BIND_ADDRESS='127.0.0.1'
  BROWSER_HOST='localhost'
  PUID="${SUDO_UID:-$(id -u)}"
  PGID="${SUDO_GID:-$(id -g)}"
  if [[ "$PUID" == 0 ]]; then PUID=1000; fi
  if [[ "$PGID" == 0 ]]; then PGID=1000; fi
  OPEN_FIREWALL='no'
  REMOTE_BASE="${BULUTOS_DATA_DIR:-$DEFAULT_BASE}"

  printf '\n%bLOCAL INSTALLATION SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Computer:       %s\n  Container:      %s\n  Image:          %s\n  Appearance:     %s\n  Shared memory:  %s\n  Engine:         %s\n  HTTPS URL:      https://localhost:%s\n  Data directory: %s\n  Bind address:   127.0.0.1 (local computer only)\n' \
    "$OS_PRETTY" "$CONTAINER_NAME" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$ENGINE" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The Bulut OS desktop includes a terminal with elevated privileges inside its container. The local install binds only to 127.0.0.1.'
  ask_yes_no 'Install Bulut OS on this computer now?' 'yes' || { log_info 'Installation cancelled.'; return 0; }

  check_host_resources || return 1
  install_engine_packages "$ENGINE" "$OS_FAMILY" || return 1
  start_engine "$ENGINE" || return 1

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    ask_yes_no 'A Bulut OS container already exists. Replace it and keep the existing config directory?' 'no' || return 0
    REPLACE_EXISTING='yes'
    if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
    root_run "$ENGINE" rm -f "$CONTAINER_NAME"
  fi
  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    log_error "Local port $BULUTOS_PORT is already in use. Choose another HTTPS port."
    return 1
  fi

  root_run install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  root_run install -d -m 700 "$REMOTE_BASE/secrets"
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  root_run install -m 600 "$LOCAL_TMP_DIR/bulutos-password" "$secret_path"
  if ! root_run test -s "$secret_path"; then
    log_error "Could not securely create the Bulut OS password secret at $secret_path"
    return 1
  fi
  unset BULUTOS_PASSWORD
  write_installed_config "$config_path"

  log_info "Pulling $IMAGE..."
  root_run "$ENGINE" pull "$IMAGE" || return 1
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" || return 1
  if ! wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    log_warn "The container may still be starting. Inspect: sudo $ENGINE logs --tail 100 $CONTAINER_NAME"
  fi
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD

  log_ok 'Local Bulut OS deployment completed.'
  open_browser "https://localhost:${BULUTOS_PORT}/"
  printf 'Bulut OS username: %s\n' "$AUTH_USER"
  printf 'Bulut OS password: the one you entered during setup.\n'
  log_warn 'The first browser visit may show a self-signed certificate warning. Accept it for localhost.'
}

# ----------------------------- SSH functions -------------------------------
ssh_remote() {
  ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

ssh_remote_tty() {
  ssh -tt "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

collect_ssh_connection() {
  local privilege
  command -v ssh >/dev/null 2>&1 || { log_error 'OpenSSH client is required locally.'; return 1; }
  command -v scp >/dev/null 2>&1 || { log_error 'OpenSSH scp is required locally.'; return 1; }
  printf '\n%b[REMOTE SERVER CONNECTION]%b\n' "$C_BOLD" "$C_RESET"
  read -r -p 'Server IP address or DNS name: ' SSH_HOST || return 1
  valid_host "$SSH_HOST" || { log_error 'Enter a valid IPv4 address or DNS hostname (no URL/path).'; return 1; }
  SSH_PORT="$(ask_default 'SSH port' '22')" || return 1
  valid_port "$SSH_PORT" || { log_error 'Invalid SSH port.'; return 1; }
  read -r -p 'SSH username: ' SSH_USER || return 1
  valid_login_user "$SSH_USER" || { log_error 'Invalid SSH username.'; return 1; }
  SSH_TARGET="${SSH_USER}@${SSH_HOST}"
  SSH_OPTIONS=(
    -p "$SSH_PORT"
    -o ConnectTimeout=15
    -o ServerAliveInterval=15
    -o ServerAliveCountMax=3
    -o StrictHostKeyChecking=accept-new
    -o PreferredAuthentications=publickey,keyboard-interactive,password
    -o BatchMode=no
  )

  log_info 'Testing SSH connection. OpenSSH will prompt for the SSH password/key if needed.'
  ssh_remote 'printf "SSH connection successful.\n"' </dev/null || { log_error 'SSH connection failed.'; return 1; }
  privilege="$(ssh_remote 'if [ "$(id -u)" -eq 0 ]; then echo root; elif command -v sudo >/dev/null 2>&1; then echo sudo; else echo no-sudo; fi' </dev/null)" || return 1
  case "$privilege" in
    root) REMOTE_PRIVILEGE='root'; log_ok 'Remote account is root.' ;;
    sudo) REMOTE_PRIVILEGE='sudo'; log_info 'Remote sudo is available; sudo may prompt during installation.' ;;
    *) log_error 'Remote account must be root or have sudo installed.'; return 1 ;;
  esac
}

upload_remote_payloads() {
  local scp_options=(-P "$SSH_PORT" -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new)
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"; chmod 700 \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp "${scp_options[@]}" "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/install.conf" "$SSH_TARGET:${REMOTE_REL}/install.conf" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/bulutos-password" "$SSH_TARGET:${REMOTE_REL}/bulutos-password" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"; chmod 600 \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\"" </dev/null
}

run_remote_root_command() {
  local remote_command="$1"
  if [[ "$REMOTE_PRIVILEGE" == root ]]; then
    ssh_remote "$remote_command"
  else
    ssh_remote_tty "sudo $remote_command"
  fi
}

remove_remote_temp() {
  if [[ "$REMOTE_TMP_CREATED" == 1 && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
    REMOTE_TMP_CREATED=0
  fi
}

# ------------------------ Remote server deployment -------------------------
install_remote_flow() {
  local public_host config_file password_file remote_command
  collect_ssh_connection || return 1
  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  public_host="$(ask_default 'Public server IP/DNS for the browser URL' "$SSH_HOST")" || return 1
  valid_host "$public_host" || { log_error 'Enter a valid public IP address or DNS hostname.'; return 1; }
  BROWSER_HOST="$public_host"
  BIND_ADDRESS='0.0.0.0'
  PUID='1000'
  PGID='1000'
  REMOTE_BASE="${BULUTOS_REMOTE_BASE:-/opt/bulutos}"
  OPEN_FIREWALL='no'
  REPLACE_EXISTING='no'
  if ask_yes_no 'Replace an existing Bulut OS container named bulutos if present? Persistent /config data will be kept.' 'no'; then REPLACE_EXISTING='yes'; fi
  if ask_yes_no 'Add an allow rule to UFW/firewalld on the remote server?' 'no'; then OPEN_FIREWALL='yes'; fi

  printf '\n%bREMOTE DEPLOYMENT SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Server:       %s\n  SSH user:     %s\n  Engine:       %s\n  Container image: %s\n  Appearance:   %s\n  Shared memory: %s\n  HTTPS URL:    https://%s:%s\n  Data:         %s/config\n' \
    "$SSH_HOST" "$SSH_USER" "$ENGINE" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$BROWSER_HOST" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The desktop environment includes a terminal with passwordless sudo inside the container. Do not expose it publicly without stronger protection such as a VPN or authenticated reverse proxy.'
  ask_yes_no 'Deploy Bulut OS to the remote server now?' 'no' || { log_info 'Deployment cancelled.'; return 0; }

  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  write_config_file "$LOCAL_TMP_DIR/install.conf" "$REMOTE_BASE" "$BIND_ADDRESS" "$BULUTOS_PORT" "$BROWSER_HOST" "$PUID" "$PGID"
  upload_remote_payloads || { remove_remote_temp; log_error 'Could not upload installer files to the server.'; return 1; }

  config_file="\$HOME/${REMOTE_REL}/install.conf"
  password_file="\$HOME/${REMOTE_REL}/bulutos-password"
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --remote-install \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\""
  log_info 'Running package installation and Bulut OS deployment on the remote server...'
  if ! run_remote_root_command "$remote_command"; then
    remove_remote_temp
    rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
    unset BULUTOS_PASSWORD
    log_error 'Remote deployment failed. Check the server output above; existing data was not intentionally removed.'
    return 1
  fi
  remove_remote_temp
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD
  log_ok 'Remote Bulut OS deployment completed.'
  printf '\n%bOpen this address in your browser:%b\n  https://%s:%s/\n' "$C_WHITE" "$C_RESET" "$BROWSER_HOST" "$BULUTOS_PORT"
  printf 'Bulut OS username: %s\nBulut OS password: the one you entered during setup.\n' "$AUTH_USER"
  log_warn 'Allow TCP port 3001 (or your selected port) in the provider firewall/security group. The container uses its own self-signed HTTPS certificate.'
}

# ----------------------------- Root operations -----------------------------
root_log() { printf '[%s] %s\n' "$1" "$2"; }
root_fail() { root_log FAIL "$*" >&2; exit 1; }

root_load_config() {
  local config_path="$1"
  [[ "$(id -u)" -eq 0 ]] || root_fail 'Internal root mode must run as root.'
  [[ -r "$config_path" ]] || root_fail "Configuration file not found: $config_path"
  # shellcheck disable=SC1090
  . "$config_path"
  : "${ENGINE:?Missing ENGINE}" "${IMAGE:?Missing IMAGE}" "${BULUTOS_PORT:?Missing BULUTOS_PORT}" \
    "${AUTH_USER:?Missing AUTH_USER}" "${TZ_VALUE:?Missing TZ_VALUE}" "${REMOTE_BASE:?Missing REMOTE_BASE}"
  CONTAINER_NAME="${CONTAINER_NAME:-bulutos}"
  BIND_ADDRESS="${BIND_ADDRESS:-0.0.0.0}"
  PUID="${PUID:-1000}"
  PGID="${PGID:-1000}"
  DESKTOP_PROFILE="${DESKTOP_PROFILE:-classic}"
  SHM_SIZE="${SHM_SIZE:-1gb}"
  [[ "$SHM_SIZE" =~ ^[0-9]+(m|g)b?$ ]] || root_fail 'Invalid shared memory size.'
  [[ "$DESKTOP_PROFILE" =~ ^(windows|macos|classic|minimal)$ ]] || root_fail 'Invalid desktop profile.'
  case "$DESKTOP_PROFILE" in
    windows) PROFILE_LABEL='Windows-inspired KDE' ;;
    macos) PROFILE_LABEL='macOS-inspired KDE' ;;
    minimal) PROFILE_LABEL='Minimal desktop' ;;
    *) PROFILE_LABEL='Classic Linux desktop' ;;
  esac
  [[ "$ENGINE" == docker || "$ENGINE" == podman ]] || root_fail 'Invalid engine in configuration.'
  [[ "$IMAGE" =~ ^lscr\.io/linuxserver/bulutos:[a-z0-9-]+$ ]] || root_fail 'Invalid official LinuxServer desktop image tag.'
  valid_port "$BULUTOS_PORT" || root_fail 'Invalid Bulut OS port.'
  [[ "$BIND_ADDRESS" == 127.0.0.1 || "$BIND_ADDRESS" == 0.0.0.0 ]] || root_fail 'Invalid bind address.'
}

root_install_firewall() {
  [[ "${OPEN_FIREWALL:-no}" == yes ]] || return 0
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi active; then
    ufw allow "${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add UFW allow rule.'
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port="${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add firewalld allow rule.'
    firewall-cmd --reload || true
  else
    root_log INFO 'No active UFW/firewalld detected; configure the network firewall manually.'
  fi
}

root_deploy_from_config() {
  local config_path="$1" password_path="$2" config_owner
  root_load_config "$config_path"
  [[ -s "$password_path" ]] || root_fail 'Bulut OS password file is empty or missing.'
  check_host_resources || root_fail 'Host resource preflight failed.'
  command -v "$ENGINE" >/dev/null 2>&1 || install_engine_packages "$ENGINE" "${OS_FAMILY:-}"
  if [[ "$ENGINE" == docker ]]; then
    ensure_docker_running || root_fail 'Docker daemon is not responding or could not be started.'
  else
    podman info >/dev/null 2>&1 || root_fail 'Podman is not responding.'
  fi

  install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  install -d -m 700 "$REMOTE_BASE/secrets"
  install -m 600 "$password_path" "$REMOTE_BASE/secrets/bulutos-password"
  chown -R "${PUID}:${PGID}" "$REMOTE_BASE/config"

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    if [[ "${REPLACE_EXISTING:-no}" == yes ]]; then
      root_log INFO 'Replacing existing container while preserving /config...'
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
    else
      root_fail "Container $CONTAINER_NAME already exists. Stop it or choose a different name before installing."
    fi
  fi

  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    root_fail "TCP port $BULUTOS_PORT on $BIND_ADDRESS is already in use."
  fi
  root_log INFO "Pulling $IMAGE..."
  "$ENGINE" pull "$IMAGE"
  root_log INFO 'Creating Bulut OS container...'
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID"
  install -m 600 "$config_path" "$REMOTE_BASE/bulutos.conf"
  root_install_firewall
  wait_for_bulutos "$ENGINE" "$BULUTOS_PORT" || root_fail 'Bulut OS was created but its HTTPS port did not become ready. Inspect container logs.'
  root_log OK 'Bulut OS container has been created and is responding.'
  printf 'BULUTOS_URL=https://%s:%s/\n' "${BROWSER_HOST:-localhost}" "$BULUTOS_PORT"
}

create_config_backup() {
  local backup_dir="$REMOTE_BASE/backups" archive
  [[ -d "$REMOTE_BASE/config" ]] || { log_error "Config directory not found: $REMOTE_BASE/config"; return 1; }
  root_run install -d -m 700 "$backup_dir"
  archive="$backup_dir/bulutos-config-$(date +%Y%m%d-%H%M%S)-$$-${RANDOM:-0}.tar.gz"
  log_info 'Creating a backup of persistent Bulutos configuration...'
  if ! root_run tar --numeric-owner -czf "$archive" -C "$REMOTE_BASE" config; then
    root_run rm -f "$archive"
    log_error 'Backup failed; the original configuration was not changed.'
    return 1
  fi
  root_run chmod 600 "$archive"
  log_ok "Backup created: $archive"
  log_warn 'The backup contains desktop files and personal data. Keep it private.'
}

run_bulutos_diagnostics() {
  local state='missing' secret_path="$REMOTE_BASE/secrets/bulutos-password" config_path="$REMOTE_BASE/bulutos.conf"
  printf '\n%bBULUTOS DIAGNOSTICS%b\n' "$C_BOLD" "$C_RESET"
  printf 'Host: %s | Architecture: %s\n' "$(hostname)" "$(uname -m)"
  printf 'Data path: %s\n' "$REMOTE_BASE"
  df -h "$REMOTE_BASE" 2>/dev/null || true
  if command -v "$ENGINE" >/dev/null 2>&1; then
    log_ok "$ENGINE command is installed."
    if root_run "$ENGINE" info >/dev/null 2>&1; then log_ok "$ENGINE daemon responds."; else log_error "$ENGINE daemon is not responding."; fi
    if container_exists "$ENGINE" "$CONTAINER_NAME"; then
      state="$(root_run "$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
      printf 'Container state: %s\n' "$state"
      root_run "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$" || true
      if [[ "$state" == running ]]; then
        if (exec 3<>"/dev/tcp/127.0.0.1/$BULUTOS_PORT") 2>/dev/null; then log_ok "Local TCP port $BULUTOS_PORT accepts connections."; else log_warn "Port $BULUTOS_PORT did not respond locally."; fi
      fi
    else
      log_warn 'Bulut OS container was not found.'
    fi
  else
    log_error "$ENGINE is not installed."
  fi
  root_run test -s "$secret_path" && log_ok 'Password secret exists.' || log_error 'Password secret is missing or empty.'
  root_run test -s "$config_path" && log_ok 'Installer configuration exists.' || log_warn 'Installer configuration is missing.'
  printf '\nRecent container logs:\n'
  if command -v "$ENGINE" >/dev/null 2>&1; then root_run "$ENGINE" logs --tail 60 "$CONTAINER_NAME" 2>&1 || true; fi
}

safe_update_container() {
  local rollback_name="${CONTAINER_NAME}.rollback.$(date +%s).$$" old_exists=0 old_state
  "$ENGINE" pull "$IMAGE" || root_fail 'Could not download the new desktop image; the current container was left unchanged.'
  create_config_backup || root_fail 'Automatic config backup failed; update was cancelled.'

  if [[ "$ENGINE" == podman ]]; then
    remove_podman_service
  fi
  old_state="$("$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
  if [[ "$old_state" == running ]]; then
    "$ENGINE" stop "$CONTAINER_NAME" >/dev/null || root_fail 'Could not stop the current desktop; update cancelled.'
  fi
  if ! "$ENGINE" rename "$CONTAINER_NAME" "$rollback_name"; then
    [[ "$old_state" != running ]] || "$ENGINE" start "$CONTAINER_NAME" >/dev/null 2>&1 || true
    root_fail 'Could not stage the current container for rollback; the current desktop was restarted if it had been running.'
  fi
  old_exists=1

  if create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" \
      && wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    "$ENGINE" rm -f "$rollback_name" || log_warn "Old rollback container remains as $rollback_name."
    log_ok 'Bulut OS update completed successfully.'
    return 0
  fi

  log_error 'The updated container did not start correctly. Restoring the previous container...'
  if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
  "$ENGINE" rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
  if (( old_exists )); then
    if ! "$ENGINE" rename "$rollback_name" "$CONTAINER_NAME"; then
      "$ENGINE" start "$rollback_name" >/dev/null 2>&1 || true
      root_fail "Automatic rename rollback failed. Previous container remains named $rollback_name; it was started when possible."
    fi
    if [[ "$ENGINE" == podman ]]; then
      create_podman_service || root_fail 'Previous container was restored but its Podman service could not be enabled.'
    else
      "$ENGINE" start "$CONTAINER_NAME" || root_fail 'Previous container was restored but could not be started.'
    fi
  fi
  root_fail 'Update failed. Previous container restored; config backup retained.'
}

root_manage() {
  local action="$1" config_path="$2"
  root_load_config "$config_path"
  if ! container_exists "$ENGINE" "$CONTAINER_NAME"; then
    case "$action" in
      diagnose|backup) ;;
      *) root_fail "Container $CONTAINER_NAME does not exist on this system." ;;
    esac
  fi
  case "$action" in
    status)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl --no-pager --full status bulutos-container.service || true; fi
      "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$"
      ;;
    logs)
      "$ENGINE" logs --tail 120 "$CONTAINER_NAME"
      ;;
    restart)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl restart bulutos-container.service
      else "$ENGINE" restart "$CONTAINER_NAME"; fi
      ;;
    stop)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl stop bulutos-container.service
      else "$ENGINE" stop "$CONTAINER_NAME"; fi
      ;;
    start)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl start bulutos-container.service
      else "$ENGINE" start "$CONTAINER_NAME"; fi
      ;;
    backup)
      create_config_backup
      ;;
    diagnose)
      run_bulutos_diagnostics
      ;;
    update)
      safe_update_container
      ;;
    remove)
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
      root_log OK 'Container removed. Persistent configuration and password files were kept.'
      ;;
    *) root_fail "Unknown management action: $action" ;;
  esac
}

# ----------------------------- Management UI -------------------------------
MANAGE_ACTION=''
choose_manage_action() {
  menu_select 'BULUTOS CONTROL CENTER - choose an action:' \
    'Overview / status' \
    'View recent logs' \
    'Restart desktop' \
    'Stop desktop' \
    'Start desktop' \
    'Create a config backup' \
    'Run diagnostics and view logs' \
    'Update image (automatic backup first)' \
    'Remove container (keep personal data)' \
    'Return to main menu' || return 1
  case "$MENU_RESULT" in
    0) MANAGE_ACTION='status' ;;
    1) MANAGE_ACTION='logs' ;;
    2) MANAGE_ACTION='restart' ;;
    3) MANAGE_ACTION='stop' ;;
    4) MANAGE_ACTION='start' ;;
    5) MANAGE_ACTION='backup' ;;
    6) MANAGE_ACTION='diagnose' ;;
    7) MANAGE_ACTION='update' ;;
    8) MANAGE_ACTION='remove' ;;
    *) MANAGE_ACTION='back' ;;
  esac
}

local_manage_flow() {
  local action
  [[ -f "$REMOTE_BASE/bulutos.conf" ]] || { log_error "Local BULUTOS config was not found at $REMOTE_BASE/bulutos.conf"; return 1; }
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  root_run bash "$SCRIPT_PATH" --root-manage "$action" "$REMOTE_BASE/bulutos.conf"
}

remote_manage_flow() {
  local action remote_command remote_config
  collect_ssh_connection || return 1
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the remote Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  remote_config="$(ask_default 'Remote Bulut OS config file' '/opt/bulutos/bulutos.conf')" || return 1
  [[ "$remote_config" =~ ^/[A-Za-z0-9._/-]+$ && ! "$remote_config" =~ (^|/)\.\.(/|$) ]] || { log_error 'Use an absolute remote config path with only letters, numbers, dots, underscores, slashes, and hyphens; .. components are not allowed.'; return 1; }
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp -P "$SSH_PORT" -o StrictHostKeyChecking=accept-new "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"" </dev/null || return 1
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --root-manage $action \"$remote_config\""
  run_remote_root_command "$remote_command"
  remove_remote_temp
}

# ------------------------------ Entry point ---------------------------------
show_help() {
  cat <<HELP
BULUTOS ${VERSION}

Usage:
  ./bulutos.sh                 Open the interactive installer
  ./bulutos.sh --help          Show this help
  ./bulutos.sh --version       Show version

Main features:
  - Install Bulut OS locally on Debian, Fedora, Arch Linux, and close derivatives.
  - Open the Bulut OS desktop GUI automatically in the local browser.
  - Deploy Bulut OS to another Linux server over SSH.
  - Official Alpine, Ubuntu, Debian, Fedora, and Arch Linux desktop images.
  - KDE, XFCE, MATE, i3, and Ubuntu LXQt desktop choices.
  - Windows-inspired and macOS-inspired KDE appearance presets.
  - Config backups, host resource preflight, and diagnostics.
  - Local installation binds to 127.0.0.1 only.

Note:
  Windows/macOS presets are Linux desktop appearance profiles, not Windows/macOS OS installs.
  Actual Windows/macOS machines must be provided separately and accessed with a remote desktop client.
HELP
}

main() {
  case "${1:-}" in
    --remote-install)
      [[ $# -eq 3 ]] || die 'Usage: --remote-install CONFIG_FILE PASSWORD_FILE'
      root_deploy_from_config "$2" "$3"
      return
      ;;
    --root-manage)
      [[ $# -eq 3 ]] || die 'Usage: --root-manage ACTION CONFIG_FILE'
      root_manage "$2" "$3"
      return
      ;;
    --help|-h) show_help; return ;;
    --version) printf '%s\n' "$VERSION"; return ;;
    --) shift ;;
    '') ;;
    *) die "Unknown argument: $1 (try --help)" ;;
  esac

  banner
  printf 'Choose local installation to open the desktop GUI on this computer,\n'
  printf 'or SSH deployment to install Bulut OS on a different Linux server.\n'
  printf 'The installer is one Bash file; Python and separate remote scripts are not required.\n\n'
  command -v bash >/dev/null 2>&1 || die 'Bash is required.'
  [[ -r "$SCRIPT_PATH" ]] || die 'Could not locate the running bulutos.sh file.'

  while true; do
    menu_select 'BULUTOS - DEPLOYMENT CENTER' \
      'Install on this computer  |  Open a local desktop GUI' \
      'Deploy to another server  |  SSH connection' \
      'Manage local desktop  |  Backups and diagnostics' \
      'Manage remote desktop  |  SSH connection' \
      'Exit BULUTOS' || return 1
    case "$MENU_RESULT" in
      0) install_local_flow || log_error 'Local installation did not complete.' ;;
      1) install_remote_flow || log_error 'Remote installation did not complete.' ;;
      2) local_manage_flow || log_error 'Local management action did not complete.' ;;
      3) remote_manage_flow || log_error 'Remote management action did not complete.' ;;
      4) printf 'Goodbye.\n'; return 0 ;;
    esac
    printf '\nPress Enter to return to the main menu... '
    read -r _ || true
    banner
  done
}

SCRIPT_PATH="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/$(basename -- "${BASH_SOURCE[0]}")"
main "$@"\\033[1m'
  C_RESET=
else
  C_BLUE='' C_SKY='' C_PALE='' C_WHITE='' C_GREEN='' C_YELLOW='' C_RED='' C_DIM='' C_BOLD='' C_RESET=''
fi
MENU_CURSOR_HIDDEN=0

restore_terminal_ui() {
  if [[ "$MENU_CURSOR_HIDDEN" == 1 ]]; then
    printf '\033[?25h%b' "$C_RESET" >/dev/tty 2>/dev/null || true
    MENU_CURSOR_HIDDEN=0
  fi
}

log_info()  { printf '%b[INFO]%b %s\n' "$C_SKY" "$C_RESET" "$*"; }
log_ok()    { printf '%b[ OK ]%b %s\n' "$C_GREEN" "$C_RESET" "$*"; }
log_warn()  { printf '%b[WARN]%b %s\n' "$C_YELLOW" "$C_RESET" "$*"; }
log_error() { printf '%b[FAIL]%b %s\n' "$C_RED" "$C_RESET" "$*" >&2; }
die()       { log_error "$*"; exit 1; }

cleanup() {
  local status=$?
  restore_terminal_ui
  if [[ "$REMOTE_TMP_CREATED" == "1" && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
  fi
  if [[ -n "$LOCAL_TMP_DIR" && -d "$LOCAL_TMP_DIR" ]]; then
    rm -rf -- "$LOCAL_TMP_DIR"
  fi
  unset BULUTOS_PASSWORD 2>/dev/null || true
  return "$status"
}
trap cleanup EXIT

banner() {
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]] && command -v clear >/dev/null 2>&1; then
    clear 2>/dev/null || printf '\033[2J\033[H'
  fi

  # Large 5x7 BULUTOS lettering, inspired by the original reference image.
  # It is rendered internally so no FIGlet/font package is required.
  local -a glyphs=(
    '10001/10001/10101/10101/10101/10101/01010'  # W
    '11111/10000/10000/11110/10000/10000/11111'  # E
    '11110/10001/10001/11110/10001/10001/11110'  # B
    '11111/00100/00100/00100/00100/00100/00100'  # T
    '01110/10001/10001/10001/10001/10001/01110'  # O
    '11110/10001/10001/11110/10000/10000/10000'  # P
  )
  local -a gradient=("$C_BLUE" "$C_BLUE" "$C_SKY" "$C_PALE" "$C_WHITE" "$C_WHITE")
  local -a glyph_rows=()
  local term_cols="${COLUMNS:-80}" scale=2 logo_width pad row g col bit

  if [[ -t 1 ]] && command -v tput >/dev/null 2>&1; then
    term_cols="$(tput cols 2>/dev/null || printf '80')"
  fi
  [[ "$term_cols" =~ ^[0-9]+$ ]] || term_cols=80
  # Keep the logo on one line even in narrow terminal windows.
  (( term_cols >= 76 )) || scale=1
  logo_width=$(( (5 * scale + 2) * 6 - 2 ))
  pad=$(( (term_cols - logo_width) / 2 ))
  (( pad >= 0 )) || pad=0

  for ((row=0; row<7; row++)); do
    printf '%*s' "$pad" ''
    for ((g=0; g<${#glyphs[@]}; g++)); do
      IFS='/' read -r -a glyph_rows <<< "${glyphs[$g]}"
      printf '%b' "${gradient[$g]}$C_BOLD"
      for ((col=0; col<5; col++)); do
        bit="${glyph_rows[$row]:$col:1}"
        if [[ "$bit" == 1 ]]; then
          if (( scale == 2 )); then printf '██'; else printf '█'; fi
        elif (( scale == 2 )); then
          printf '  '
        else
          printf ' '
        fi
      done
      printf '%b' "$C_RESET"
      (( g < ${#glyphs[@]} - 1 )) && printf '  '
    done
    printf '\n'
  done

  printf '\n'
  printf '%b%*sREMOTE LINUX DESKTOP DEPLOYMENT%b\n' "$C_WHITE$C_BOLD" "$(( (term_cols - 31) / 2 > 0 ? (term_cols - 31) / 2 : 0 ))" '' "$C_RESET"
  printf '%b%*sLOCAL GUI  •  REMOTE SSH  •  DOCKER / PODMAN%b\n' "$C_SKY" "$(( (term_cols - 42) / 2 > 0 ? (term_cols - 42) / 2 : 0 ))" '' "$C_RESET"
  printf '\n%bBULUTOS %s%b  Stable desktop installer\n' "$C_BOLD" "$VERSION" "$C_RESET"
  printf '%bLocal GUI  |  Remote deployment  |  Backups  |  Diagnostics%b\n\n' "$C_DIM" "$C_RESET"
}

# Arrow-key menu with numeric fallback for pipes/non-interactive terminals.
menu_select() {
  local prompt="$1"; shift
  local -a options=("$@")
  local selected=0 key rest i total=${#options[@]} answer tty_fd
  (( total > 0 )) || return 1

  # Open the controlling terminal first. Testing only -r /dev/tty is not
  # sufficient in containers, IDE terminals, or detached sessions where the
  # device node exists but there is no controlling terminal.
  tty_fd=''
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]]; then
    if ! { exec {tty_fd}<>/dev/tty; } 2>/dev/null; then
      tty_fd=''
    fi
  fi

  # Non-interactive fallback: keep the installer usable from basic terminals,
  # redirected sessions, and automated smoke tests.
  if [[ -z "$tty_fd" ]]; then
    printf '\n%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET"
    for i in "${!options[@]}"; do
      printf '  %b%2d)%b %s\n' "$C_DIM" "$((i+1))" "$C_RESET" "${options[$i]}"
    done
    printf 'Choose an option [1-%d] (or Q to cancel): ' "$total"
    IFS= read -r answer || return 1
    [[ "$answer" =~ ^[0-9]+$ ]] || return 1
    (( answer >= 1 && answer <= total )) || return 1
    MENU_RESULT=$((answer-1))
    return 0
  fi

  # Keep a stable screen anchor rather than moving the cursor up by a guessed
  # number of lines. The old line-count redraw broke when options wrapped in a
  # narrow terminal or when font/terminal dimensions changed.
  MENU_CURSOR_HIDDEN=1
  printf '\033[?25l' >&"$tty_fd"
  while true; do
    printf '\033[s' >&"$tty_fd"
    printf '%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET" >&"$tty_fd"
    for i in "${!options[@]}"; do
      if (( i == selected )); then
        printf '  %b❯ %s%b\n' "$C_BLUE$C_BOLD" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      else
        printf '    %b%s%b\n' "$C_DIM" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      fi
    done
    printf '%b  Use ↑/↓ or W/S, Enter to select, Q to go back%b' "$C_DIM" "$C_RESET" >&"$tty_fd"

    key=''
    if ! IFS= read -r -s -n1 -u "$tty_fd" key; then
      printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
      MENU_CURSOR_HIDDEN=0
      exec {tty_fd}>&-
      return 1
    fi
    case "$key" in
      ''|$'\n'|$'\r')
        MENU_RESULT=$selected
        printf '\033[u\033[J\033[?25h' >&"$tty_fd"
        printf '  %bSelected:%b %s\n\n' "$C_GREEN" "$C_RESET" "${options[$selected]}" >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 0
        ;;
      $'\x1b')
        rest=''
        IFS= read -r -s -n2 -t 0.25 -u "$tty_fd" rest || true
        case "$rest" in
          '[A'|OA) (( selected > 0 )) && ((selected--)) || true ;;
          '[B'|OB) (( selected < total-1 )) && ((selected++)) || true ;;
          '[H'|'[1~') selected=0 ;;
          '[F'|'[4~') selected=$((total-1)) ;;
        esac
        ;;
      w|W|k|K) (( selected > 0 )) && ((selected--)) || true ;;
      s|S|j|J) (( selected < total-1 )) && ((selected++)) || true ;;
      q|Q)
        printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 1
        ;;
    esac
    # Restore the exact anchor and clear everything below it before drawing
    # again. This works even if a long menu row wrapped onto extra lines.
    printf '\033[u\033[J' >&"$tty_fd"
  done
}

ask_default() {
  local prompt="$1" default="$2" value
  printf '%s [%s]: ' "$prompt" "$default" >&2
  read -r value || return 1
  printf '%s' "${value:-$default}"
}

ask_yes_no() {
  local prompt="$1" default_yes="${2:-yes}"
  if [[ "$default_yes" == yes ]]; then
    menu_select "$prompt" 'Yes' 'No' || return 1
    [[ "$MENU_RESULT" -eq 0 ]]
  else
    menu_select "$prompt" 'No' 'Yes' || return 1
    [[ "$MENU_RESULT" -eq 1 ]]
  fi
}

valid_port() {
  [[ "$1" =~ ^[0-9]{1,5}$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

valid_login_user() {
  [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9._-]*\$?$ ]]
}

valid_host() {
  [[ -n "$1" && "$1" =~ ^[A-Za-z0-9.-]+$ && "$1" != .* && "$1" != *..* ]]
}

root_run() {
  if (( EUID == 0 )); then
    "$@"
  else
    sudo "$@"
  fi
}

load_os_info() {
  [[ -r /etc/os-release ]] || die 'Cannot read /etc/os-release; this script requires a supported Linux distribution.'
  # shellcheck disable=SC1091
  . /etc/os-release
  OS_ID="${ID:-unknown}"
  OS_ID_LIKE="${ID_LIKE:-}"
  OS_PRETTY="${PRETTY_NAME:-$OS_ID}"
  case " $OS_ID $OS_ID_LIKE " in
    *' fedora '*) OS_FAMILY='fedora' ;;
    *' arch '*) OS_FAMILY='arch' ;;
    *' debian '*) OS_FAMILY='debian' ;;
    *) OS_FAMILY='' ;;
  esac
}

check_local_platform() {
  load_os_info
  case "$OS_FAMILY" in
    fedora|arch|debian) ;;
    *)
      log_error "Local GUI installation is supported on Fedora, Arch Linux, and Debian (including their close derivatives)."
      log_error "Detected: ${OS_PRETTY} (ID=${OS_ID}, ID_LIKE=${OS_ID_LIKE:-none})"
      return 1
      ;;
  esac
  log_ok "Supported local system detected: $OS_PRETTY"
}

choose_engine() {
  menu_select 'Choose the container engine:' \
    'Docker Engine (recommended)' \
    'Podman' || return 1
  if (( MENU_RESULT == 0 )); then ENGINE='docker'; else ENGINE='podman'; fi
}

choose_bulutos_image() {
  menu_select 'Choose the Linux base distribution for the desktop:' \
    'Debian (stable, recommended)' 'Ubuntu' 'Fedora' 'Arch Linux' 'Alpine (lightweight)' || return 1
  case "$MENU_RESULT" in
    0) DISTRO='debian' ;;
    1) DISTRO='ubuntu' ;;
    2) DISTRO='fedora' ;;
    3) DISTRO='arch' ;;
    4) DISTRO='alpine' ;;
  esac

  menu_select 'Choose a desktop look and workflow:' \
    'Windows-inspired (KDE Plasma, familiar taskbar)' \
    'macOS-inspired (KDE Plasma, light palette)' \
    'Modern Linux (XFCE, recommended)' \
    'Classic Linux (MATE)' \
    'Keyboard-driven (i3)' \
    'Choose desktop environment manually' || return 1
  case "$MENU_RESULT" in
    0) DESKTOP='kde'; DESKTOP_PROFILE='windows'; PROFILE_LABEL='Windows-inspired KDE' ;;
    1) DESKTOP='kde'; DESKTOP_PROFILE='macos'; PROFILE_LABEL='macOS-inspired KDE' ;;
    2) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Modern XFCE' ;;
    3) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Classic MATE' ;;
    4) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='Minimal i3' ;;
    5)
      local -a desktop_options=('KDE Plasma' 'XFCE' 'MATE' 'i3')
      [[ "$DISTRO" == ubuntu ]] && desktop_options+=('LXQt (Ubuntu only)')
      menu_select 'Choose a desktop environment:' "${desktop_options[@]}" || return 1
      case "$MENU_RESULT" in
        0) DESKTOP='kde'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='KDE Plasma' ;;
        1) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='XFCE' ;;
        2) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='MATE' ;;
        3) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='i3' ;;
        4) DESKTOP='lxqt'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='LXQt' ;;
      esac
      ;;
  esac
  IMAGE="___UPSTREAM_bulutos_IMAGE___:${DISTRO}-${DESKTOP}"

  menu_select 'Choose shared memory size (desktop browser stability):' \
    'Balanced - 1 GB (recommended)' 'Performance - 2 GB' 'Low memory - 768 MB' || return 1
  case "$MENU_RESULT" in
    0) SHM_SIZE='1gb' ;;
    1) SHM_SIZE='2gb' ;;
    2) SHM_SIZE='768m' ;;
  esac
  log_ok "Selected image: $IMAGE"
  log_info "Appearance: $PROFILE_LABEL | Shared memory: $SHM_SIZE"
}

collect_bulutos_settings() {
  local confirm_password
  AUTH_USER="$(ask_default 'Bulut OS login username' 'bulutos')" || return 1
  valid_login_user "$AUTH_USER" || { log_error 'Username may contain letters, numbers, dot, underscore, and hyphen.'; return 1; }
  BULUTOS_PORT="$(ask_default 'Bulut OS HTTPS port' '3001')" || return 1
  valid_port "$BULUTOS_PORT" || { log_error 'Invalid TCP port.'; return 1; }
  TZ_VALUE="$(ask_default 'Timezone (e.g. Europe/Istanbul)' 'Europe/Istanbul')" || return 1
  [[ "$TZ_VALUE" =~ ^[A-Za-z0-9_+./-]+$ ]] || { log_error 'Invalid timezone format.'; return 1; }

  while true; do
    printf 'Bulut OS password (minimum 8 characters): '
    IFS= read -rs BULUTOS_PASSWORD || return 1
    printf '\nConfirm Bulut OS password: '
    IFS= read -rs confirm_password || return 1
    printf '\n'
    (( ${#BULUTOS_PASSWORD} >= 8 )) || { log_warn 'Use a password with at least 8 characters.'; continue; }
    [[ "$BULUTOS_PASSWORD" == "$confirm_password" ]] || { log_warn 'Passwords do not match. Try again.'; continue; }
    break
  done
  unset confirm_password
}

write_config_file() {
  local file="$1" base="$2" bind="$3" port="$4" browser_host="$5" puid="$6" pgid="$7"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$port"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$base"
    printf 'BIND_ADDRESS=%q\n' "$bind"
    printf 'BROWSER_HOST=%q\n' "$browser_host"
    printf 'PUID=%q\n' "$puid"
    printf 'PGID=%q\n' "$pgid"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
    printf 'REPLACE_EXISTING=%q\n' "${REPLACE_EXISTING:-no}"
  } > "$file"
  chmod 600 "$file"
}

# ------------------------ Package installation -----------------------------
install_engine_packages() {
  local engine="$1" family="${2:-}" manager=''
  if command -v apt-get >/dev/null 2>&1; then manager='apt'
  elif command -v dnf >/dev/null 2>&1; then manager='dnf'
  elif command -v yum >/dev/null 2>&1; then manager='yum'
  elif command -v pacman >/dev/null 2>&1; then manager='pacman'
  elif command -v zypper >/dev/null 2>&1; then manager='zypper'
  elif command -v apk >/dev/null 2>&1; then manager='apk'
  fi
  [[ -n "$manager" ]] || { log_error 'No supported package manager found (apt, dnf, yum, pacman, zypper, apk).'; return 1; }

  if [[ "$engine" == docker ]] && command -v docker >/dev/null 2>&1; then
    log_ok 'Docker is already installed.'
    return 0
  fi
  if [[ "$engine" == podman ]] && command -v podman >/dev/null 2>&1; then
    log_ok 'Podman is already installed.'
    return 0
  fi

  log_info "Installing $engine using $manager..."
  case "$engine:$manager" in
    docker:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y docker.io
      ;;
    docker:dnf)
      root_run dnf install -y moby-engine docker-cli || {
        log_warn 'Fedora repository package installation failed; trying the official Docker repository.'
        root_run dnf install -y dnf-plugins-core
        root_run dnf config-manager addrepo --from-repofile=https://download.docker.com/linux/fedora/docker-ce.repo
        root_run dnf install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
      }
      ;;
    docker:yum)
      root_run yum install -y docker || return 1
      ;;
    docker:pacman)
      root_run pacman -Sy --needed --noconfirm docker
      ;;
    docker:zypper)
      root_run zypper --non-interactive install docker
      ;;
    docker:apk)
      root_run apk add docker
      ;;
    podman:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y podman
      ;;
    podman:dnf)
      root_run dnf install -y podman
      ;;
    podman:yum)
      root_run yum install -y podman
      ;;
    podman:pacman)
      root_run pacman -Sy --needed --noconfirm podman
      ;;
    podman:zypper)
      root_run zypper --non-interactive install podman
      ;;
    podman:apk)
      root_run apk add podman
      ;;
    *) log_error "Unsupported engine/package manager pair: $engine/$manager"; return 1 ;;
  esac

  command -v "$engine" >/dev/null 2>&1 || { log_error "$engine was not found after package installation."; return 1; }
  log_ok "$engine package installation completed."
}

ensure_docker_running() {
  # Avoid calling systemctl in containers/chroots where the binary exists but
  # systemd is not PID 1. If the daemon is already reachable, use it as-is.
  if root_run docker info >/dev/null 2>&1; then
    if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
      root_run systemctl enable docker >/dev/null 2>&1 || log_warn 'Could not enable docker.service for startup at boot.'
    fi
    return 0
  fi

  if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
    root_run systemctl enable --now docker || root_run systemctl start docker || return 1
  elif command -v service >/dev/null 2>&1; then
    root_run service docker start || return 1
  else
    log_error 'Docker is installed, but no working systemd/service manager is available to start it.'
    return 1
  fi
  root_run docker info >/dev/null 2>&1 || { log_error 'Docker daemon is not responding. Check the docker service and its logs.'; return 1; }
}

start_engine() {
  local engine="$1"
  if [[ "$engine" == docker ]]; then
    ensure_docker_running || return 1
  else
    root_run podman info >/dev/null 2>&1 || { log_error 'Podman is installed but podman info failed.'; return 1; }
  fi
  log_ok "$engine is ready."
}

# -------------------------- Container runtime -------------------------------
container_exists() {
  local engine="$1" name="$2"
  root_run "$engine" container inspect "$name" >/dev/null 2>&1
}

port_is_busy() {
  local bind="$1" port="$2"
  if command -v ss >/dev/null 2>&1; then
    root_run ss -H -ltn 2>/dev/null | awk -v p=":${port}" -v b="$bind" '
      $4 ~ (p "$") { found=1 }
      END { exit !found }
    '
  else
    return 1
  fi
}

remove_podman_service() {
  local service_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  if command -v systemctl >/dev/null 2>&1; then
    root_run systemctl disable --now bulutos-container.service >/dev/null 2>&1 || true
    root_run rm -f "$service_file"
    root_run systemctl daemon-reload >/dev/null 2>&1 || true
  fi
}

create_podman_service() {
  local unit_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  local podman_bin
  root_run install -d -m 755 "$PODMAN_UNIT_DIR"
  podman_bin="$(command -v podman)"
  if command -v systemctl >/dev/null 2>&1; then
    cat <<UNIT | root_run tee "$unit_file" >/dev/null
[Unit]
Description=BULUTOS desktop container (Podman)
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
ExecStart=${podman_bin} start --attach ${CONTAINER_NAME}
ExecStop=${podman_bin} stop --time 10 ${CONTAINER_NAME}
Restart=always
RestartSec=5
TimeoutStopSec=30

[Install]
WantedBy=multi-user.target
UNIT
    root_run chmod 644 "$unit_file"
    root_run systemctl daemon-reload
    root_run systemctl enable --now bulutos-container.service
  else
    root_run podman start "$CONTAINER_NAME"
    log_warn 'systemd is unavailable; Podman container is running, but automatic startup after reboot is not configured.'
  fi
}

check_host_resources() {
  local arch available_kb disk_kb check_path
  arch="$(uname -m)"
  case "$arch" in
    x86_64|aarch64|arm64) ;;
    *) log_error "Unsupported host architecture for official LinuxServer desktop images: $arch"; return 1 ;;
  esac
  if command -v free >/dev/null 2>&1; then
    available_kb="$(free -k | awk '/^Mem:/ {print $7}')"
    if [[ "$available_kb" =~ ^[0-9]+$ ]] && (( available_kb < 1024*1024 )); then
      log_warn 'Less than 1 GiB of currently available RAM detected. The desktop may be slow.'
    fi
  fi
  check_path="${REMOTE_BASE%/*}"
  [[ -d "$check_path" ]] || check_path="/"
  disk_kb="$(df -Pk "$check_path" 2>/dev/null | awk 'END {print $4}')"
  if [[ "$disk_kb" =~ ^[0-9]+$ ]] && (( disk_kb < 5*1024*1024 )); then
    log_error 'At least 5 GiB of free disk space is recommended before pulling a desktop image.'
    return 1
  fi
  log_ok "Host resource preflight passed ($arch)."
}

apply_desktop_profile() {
  local base="$1" profile="$2" puid="$3" pgid="$4"
  local cfg="$base/config/.config/kdeglobals"
  [[ "$profile" == windows || "$profile" == macos ]] || return 0
  root_run install -d -m 755 "$base/config/.config"
  # Seed only new configurations; never overwrite a user's customized KDE settings.
  if root_run test -e "$cfg"; then
    log_info 'Existing KDE appearance settings found; preserving them.'
    return 0
  fi
  if [[ "$profile" == windows ]]; then
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=BreezeDark
Name=Breeze Dark
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=37,41,49
ForegroundNormal=238,240,244
[Colors:View]
BackgroundNormal=28,31,38
ForegroundNormal=238,240,244
[Colors:Button]
BackgroundNormal=48,53,63
ForegroundNormal=238,240,244
[Colors:Selection]
BackgroundNormal=54,116,210
ForegroundNormal=255,255,255
KDECFG
  else
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=Breeze
Name=Breeze
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=246,247,250
ForegroundNormal=34,37,43
[Colors:View]
BackgroundNormal=255,255,255
ForegroundNormal=34,37,43
[Colors:Button]
BackgroundNormal=239,241,245
ForegroundNormal=34,37,43
[Colors:Selection]
BackgroundNormal=0,122,255
ForegroundNormal=255,255,255
KDECFG
  fi
  root_run chown "${puid}:${pgid}" "$base/config/.config" "$cfg"
  root_run chmod 644 "$cfg"
  log_ok "Applied the $PROFILE_LABEL starting appearance preset."
}

create_bulutos_container() {
  local engine="$1" image="$2" port="$3" bind="$4" auth_user="$5" tz="$6" base="$7" puid="$8" pgid="$9"
  local secret_file="$base/secrets/bulutos-password" selinux_suffix='' config_mount secret_mount
  if command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled; then
    selinux_suffix='Z'
  elif command -v getenforce >/dev/null 2>&1 && [[ "$(getenforce 2>/dev/null || true)" == Enforcing ]]; then
    selinux_suffix='Z'
  fi
  config_mount="$base/config:/config${selinux_suffix:+:$selinux_suffix}"
  secret_mount="$secret_file:/run/secrets/bulutos_password:ro${selinux_suffix:+,$selinux_suffix}"

  root_run install -d -m 755 "$base" "$base/config"
  root_run install -d -m 700 "$base/secrets"
  apply_desktop_profile "$base" "$DESKTOP_PROFILE" "$puid" "$pgid"
  # The secret directory is deliberately root-only (0700), and the secret is
  # root-readable only (0600). When this script is launched by a normal user,
  # a plain `[[ -s ... ]]` check runs without sudo and incorrectly reports the
  # valid secret as missing. Perform the existence/size check with root_run.
  if ! root_run test -s "$secret_file"; then
    log_error "Bulut OS password secret is missing or empty: $secret_file"
    return 1
  fi
  root_run chown -R "${puid}:${pgid}" "$base/config"
  root_run chmod 600 "$secret_file"

  if [[ "$engine" == docker ]]; then
    root_run docker run -d \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      --restart unless-stopped \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
  else
    remove_podman_service
    root_run podman create \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
    create_podman_service
  fi
}

wait_for_bulutos() {
  local engine="$1" port="$2" attempt
  log_info 'Waiting for the Bulut OS desktop service to become available...'
  for attempt in $(seq 1 45); do
    if root_run "$engine" container inspect "$CONTAINER_NAME" >/dev/null 2>&1; then
      local state
      state="$(root_run "$engine" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || true)"
      if [[ "$state" == running ]] && (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then
        log_ok 'Bulut OS desktop is running and accepting HTTPS connections.'
        return 0
      fi
    fi
    sleep 2
  done
  log_warn 'The container exists, but its HTTPS port did not respond within 90 seconds.'
  log_warn "Check logs with: sudo $engine logs --tail 100 $CONTAINER_NAME"
  return 1
}

write_installed_config() {
  local config_path="$1"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$BULUTOS_PORT"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$REMOTE_BASE"
    printf 'BIND_ADDRESS=%q\n' "$BIND_ADDRESS"
    printf 'BROWSER_HOST=%q\n' "$BROWSER_HOST"
    printf 'PUID=%q\n' "$PUID"
    printf 'PGID=%q\n' "$PGID"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
  } | root_run tee "$config_path" >/dev/null
  root_run chmod 600 "$config_path"
}

install_firewall_rule() {
  local port="$1"
  if command -v ufw >/dev/null 2>&1 && root_run ufw status 2>/dev/null | grep -qi active; then
    root_run ufw allow "${port}/tcp" || log_warn 'Could not add the UFW rule automatically.'
  elif command -v firewall-cmd >/dev/null 2>&1 && root_run firewall-cmd --state >/dev/null 2>&1; then
    root_run firewall-cmd --permanent --add-port="${port}/tcp" || log_warn 'Could not add the firewalld rule automatically.'
    root_run firewall-cmd --reload || true
  else
    log_info 'No active UFW/firewalld service detected. Check your provider firewall/security group manually.'
  fi
}

open_browser() {
  local url="$1"
  printf '\n%bOpen BULUTOS in your browser:%b\n  %s\n' "$C_WHITE" "$C_RESET" "$url"
  if command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$url" >/dev/null 2>&1 & disown || true
  elif command -v gio >/dev/null 2>&1; then
    gio open "$url" >/dev/null 2>&1 & disown || true
  else
    log_warn 'No desktop browser launcher (xdg-open/gio) was found. Open the URL manually.'
  fi
}

# --------------------------- Local installation ----------------------------
install_local_flow() {
  local config_path="$REMOTE_BASE/bulutos.conf" secret_path="$REMOTE_BASE/secrets/bulutos-password"
  check_local_platform || return 1
  command -v systemctl >/dev/null 2>&1 || log_warn 'systemd not detected. Docker may still work, but automatic startup may be limited.'
  if (( EUID != 0 )); then
    command -v sudo >/dev/null 2>&1 || { log_error 'sudo is required for local installation. Run as a normal user with sudo privileges.'; return 1; }
    log_info 'Checking sudo permission. Enter your computer password if requested.'
    sudo -v || return 1
  fi

  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  BIND_ADDRESS='127.0.0.1'
  BROWSER_HOST='localhost'
  PUID="${SUDO_UID:-$(id -u)}"
  PGID="${SUDO_GID:-$(id -g)}"
  if [[ "$PUID" == 0 ]]; then PUID=1000; fi
  if [[ "$PGID" == 0 ]]; then PGID=1000; fi
  OPEN_FIREWALL='no'
  REMOTE_BASE="${BULUTOS_DATA_DIR:-$DEFAULT_BASE}"

  printf '\n%bLOCAL INSTALLATION SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Computer:       %s\n  Container:      %s\n  Image:          %s\n  Appearance:     %s\n  Shared memory:  %s\n  Engine:         %s\n  HTTPS URL:      https://localhost:%s\n  Data directory: %s\n  Bind address:   127.0.0.1 (local computer only)\n' \
    "$OS_PRETTY" "$CONTAINER_NAME" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$ENGINE" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The Bulut OS desktop includes a terminal with elevated privileges inside its container. The local install binds only to 127.0.0.1.'
  ask_yes_no 'Install Bulut OS on this computer now?' 'yes' || { log_info 'Installation cancelled.'; return 0; }

  check_host_resources || return 1
  install_engine_packages "$ENGINE" "$OS_FAMILY" || return 1
  start_engine "$ENGINE" || return 1

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    ask_yes_no 'A Bulut OS container already exists. Replace it and keep the existing config directory?' 'no' || return 0
    REPLACE_EXISTING='yes'
    if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
    root_run "$ENGINE" rm -f "$CONTAINER_NAME"
  fi
  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    log_error "Local port $BULUTOS_PORT is already in use. Choose another HTTPS port."
    return 1
  fi

  root_run install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  root_run install -d -m 700 "$REMOTE_BASE/secrets"
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  root_run install -m 600 "$LOCAL_TMP_DIR/bulutos-password" "$secret_path"
  if ! root_run test -s "$secret_path"; then
    log_error "Could not securely create the Bulut OS password secret at $secret_path"
    return 1
  fi
  unset BULUTOS_PASSWORD
  write_installed_config "$config_path"

  log_info "Pulling $IMAGE..."
  root_run "$ENGINE" pull "$IMAGE" || return 1
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" || return 1
  if ! wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    log_warn "The container may still be starting. Inspect: sudo $ENGINE logs --tail 100 $CONTAINER_NAME"
  fi
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD

  log_ok 'Local Bulut OS deployment completed.'
  open_browser "https://localhost:${BULUTOS_PORT}/"
  printf 'Bulut OS username: %s\n' "$AUTH_USER"
  printf 'Bulut OS password: the one you entered during setup.\n'
  log_warn 'The first browser visit may show a self-signed certificate warning. Accept it for localhost.'
}

# ----------------------------- SSH functions -------------------------------
ssh_remote() {
  ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

ssh_remote_tty() {
  ssh -tt "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

collect_ssh_connection() {
  local privilege
  command -v ssh >/dev/null 2>&1 || { log_error 'OpenSSH client is required locally.'; return 1; }
  command -v scp >/dev/null 2>&1 || { log_error 'OpenSSH scp is required locally.'; return 1; }
  printf '\n%b[REMOTE SERVER CONNECTION]%b\n' "$C_BOLD" "$C_RESET"
  read -r -p 'Server IP address or DNS name: ' SSH_HOST || return 1
  valid_host "$SSH_HOST" || { log_error 'Enter a valid IPv4 address or DNS hostname (no URL/path).'; return 1; }
  SSH_PORT="$(ask_default 'SSH port' '22')" || return 1
  valid_port "$SSH_PORT" || { log_error 'Invalid SSH port.'; return 1; }
  read -r -p 'SSH username: ' SSH_USER || return 1
  valid_login_user "$SSH_USER" || { log_error 'Invalid SSH username.'; return 1; }
  SSH_TARGET="${SSH_USER}@${SSH_HOST}"
  SSH_OPTIONS=(
    -p "$SSH_PORT"
    -o ConnectTimeout=15
    -o ServerAliveInterval=15
    -o ServerAliveCountMax=3
    -o StrictHostKeyChecking=accept-new
    -o PreferredAuthentications=publickey,keyboard-interactive,password
    -o BatchMode=no
  )

  log_info 'Testing SSH connection. OpenSSH will prompt for the SSH password/key if needed.'
  ssh_remote 'printf "SSH connection successful.\n"' </dev/null || { log_error 'SSH connection failed.'; return 1; }
  privilege="$(ssh_remote 'if [ "$(id -u)" -eq 0 ]; then echo root; elif command -v sudo >/dev/null 2>&1; then echo sudo; else echo no-sudo; fi' </dev/null)" || return 1
  case "$privilege" in
    root) REMOTE_PRIVILEGE='root'; log_ok 'Remote account is root.' ;;
    sudo) REMOTE_PRIVILEGE='sudo'; log_info 'Remote sudo is available; sudo may prompt during installation.' ;;
    *) log_error 'Remote account must be root or have sudo installed.'; return 1 ;;
  esac
}

upload_remote_payloads() {
  local scp_options=(-P "$SSH_PORT" -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new)
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"; chmod 700 \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp "${scp_options[@]}" "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/install.conf" "$SSH_TARGET:${REMOTE_REL}/install.conf" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/bulutos-password" "$SSH_TARGET:${REMOTE_REL}/bulutos-password" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"; chmod 600 \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\"" </dev/null
}

run_remote_root_command() {
  local remote_command="$1"
  if [[ "$REMOTE_PRIVILEGE" == root ]]; then
    ssh_remote "$remote_command"
  else
    ssh_remote_tty "sudo $remote_command"
  fi
}

remove_remote_temp() {
  if [[ "$REMOTE_TMP_CREATED" == 1 && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
    REMOTE_TMP_CREATED=0
  fi
}

# ------------------------ Remote server deployment -------------------------
install_remote_flow() {
  local public_host config_file password_file remote_command
  collect_ssh_connection || return 1
  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  public_host="$(ask_default 'Public server IP/DNS for the browser URL' "$SSH_HOST")" || return 1
  valid_host "$public_host" || { log_error 'Enter a valid public IP address or DNS hostname.'; return 1; }
  BROWSER_HOST="$public_host"
  BIND_ADDRESS='0.0.0.0'
  PUID='1000'
  PGID='1000'
  REMOTE_BASE="${BULUTOS_REMOTE_BASE:-/opt/bulutos}"
  OPEN_FIREWALL='no'
  REPLACE_EXISTING='no'
  if ask_yes_no 'Replace an existing Bulut OS container named bulutos if present? Persistent /config data will be kept.' 'no'; then REPLACE_EXISTING='yes'; fi
  if ask_yes_no 'Add an allow rule to UFW/firewalld on the remote server?' 'no'; then OPEN_FIREWALL='yes'; fi

  printf '\n%bREMOTE DEPLOYMENT SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Server:       %s\n  SSH user:     %s\n  Engine:       %s\n  Container image: %s\n  Appearance:   %s\n  Shared memory: %s\n  HTTPS URL:    https://%s:%s\n  Data:         %s/config\n' \
    "$SSH_HOST" "$SSH_USER" "$ENGINE" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$BROWSER_HOST" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The desktop environment includes a terminal with passwordless sudo inside the container. Do not expose it publicly without stronger protection such as a VPN or authenticated reverse proxy.'
  ask_yes_no 'Deploy Bulut OS to the remote server now?' 'no' || { log_info 'Deployment cancelled.'; return 0; }

  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  write_config_file "$LOCAL_TMP_DIR/install.conf" "$REMOTE_BASE" "$BIND_ADDRESS" "$BULUTOS_PORT" "$BROWSER_HOST" "$PUID" "$PGID"
  upload_remote_payloads || { remove_remote_temp; log_error 'Could not upload installer files to the server.'; return 1; }

  config_file="\$HOME/${REMOTE_REL}/install.conf"
  password_file="\$HOME/${REMOTE_REL}/bulutos-password"
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --remote-install \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\""
  log_info 'Running package installation and Bulut OS deployment on the remote server...'
  if ! run_remote_root_command "$remote_command"; then
    remove_remote_temp
    rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
    unset BULUTOS_PASSWORD
    log_error 'Remote deployment failed. Check the server output above; existing data was not intentionally removed.'
    return 1
  fi
  remove_remote_temp
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD
  log_ok 'Remote Bulut OS deployment completed.'
  printf '\n%bOpen this address in your browser:%b\n  https://%s:%s/\n' "$C_WHITE" "$C_RESET" "$BROWSER_HOST" "$BULUTOS_PORT"
  printf 'Bulut OS username: %s\nBulut OS password: the one you entered during setup.\n' "$AUTH_USER"
  log_warn 'Allow TCP port 3001 (or your selected port) in the provider firewall/security group. The container uses its own self-signed HTTPS certificate.'
}

# ----------------------------- Root operations -----------------------------
root_log() { printf '[%s] %s\n' "$1" "$2"; }
root_fail() { root_log FAIL "$*" >&2; exit 1; }

root_load_config() {
  local config_path="$1"
  [[ "$(id -u)" -eq 0 ]] || root_fail 'Internal root mode must run as root.'
  [[ -r "$config_path" ]] || root_fail "Configuration file not found: $config_path"
  # shellcheck disable=SC1090
  . "$config_path"
  : "${ENGINE:?Missing ENGINE}" "${IMAGE:?Missing IMAGE}" "${BULUTOS_PORT:?Missing BULUTOS_PORT}" \
    "${AUTH_USER:?Missing AUTH_USER}" "${TZ_VALUE:?Missing TZ_VALUE}" "${REMOTE_BASE:?Missing REMOTE_BASE}"
  CONTAINER_NAME="${CONTAINER_NAME:-bulutos}"
  BIND_ADDRESS="${BIND_ADDRESS:-0.0.0.0}"
  PUID="${PUID:-1000}"
  PGID="${PGID:-1000}"
  DESKTOP_PROFILE="${DESKTOP_PROFILE:-classic}"
  SHM_SIZE="${SHM_SIZE:-1gb}"
  [[ "$SHM_SIZE" =~ ^[0-9]+(m|g)b?$ ]] || root_fail 'Invalid shared memory size.'
  [[ "$DESKTOP_PROFILE" =~ ^(windows|macos|classic|minimal)$ ]] || root_fail 'Invalid desktop profile.'
  case "$DESKTOP_PROFILE" in
    windows) PROFILE_LABEL='Windows-inspired KDE' ;;
    macos) PROFILE_LABEL='macOS-inspired KDE' ;;
    minimal) PROFILE_LABEL='Minimal desktop' ;;
    *) PROFILE_LABEL='Classic Linux desktop' ;;
  esac
  [[ "$ENGINE" == docker || "$ENGINE" == podman ]] || root_fail 'Invalid engine in configuration.'
  [[ "$IMAGE" =~ ^lscr\.io/linuxserver/bulutos:[a-z0-9-]+$ ]] || root_fail 'Invalid official LinuxServer desktop image tag.'
  valid_port "$BULUTOS_PORT" || root_fail 'Invalid Bulut OS port.'
  [[ "$BIND_ADDRESS" == 127.0.0.1 || "$BIND_ADDRESS" == 0.0.0.0 ]] || root_fail 'Invalid bind address.'
}

root_install_firewall() {
  [[ "${OPEN_FIREWALL:-no}" == yes ]] || return 0
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi active; then
    ufw allow "${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add UFW allow rule.'
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port="${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add firewalld allow rule.'
    firewall-cmd --reload || true
  else
    root_log INFO 'No active UFW/firewalld detected; configure the network firewall manually.'
  fi
}

root_deploy_from_config() {
  local config_path="$1" password_path="$2" config_owner
  root_load_config "$config_path"
  [[ -s "$password_path" ]] || root_fail 'Bulut OS password file is empty or missing.'
  check_host_resources || root_fail 'Host resource preflight failed.'
  command -v "$ENGINE" >/dev/null 2>&1 || install_engine_packages "$ENGINE" "${OS_FAMILY:-}"
  if [[ "$ENGINE" == docker ]]; then
    ensure_docker_running || root_fail 'Docker daemon is not responding or could not be started.'
  else
    podman info >/dev/null 2>&1 || root_fail 'Podman is not responding.'
  fi

  install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  install -d -m 700 "$REMOTE_BASE/secrets"
  install -m 600 "$password_path" "$REMOTE_BASE/secrets/bulutos-password"
  chown -R "${PUID}:${PGID}" "$REMOTE_BASE/config"

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    if [[ "${REPLACE_EXISTING:-no}" == yes ]]; then
      root_log INFO 'Replacing existing container while preserving /config...'
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
    else
      root_fail "Container $CONTAINER_NAME already exists. Stop it or choose a different name before installing."
    fi
  fi

  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    root_fail "TCP port $BULUTOS_PORT on $BIND_ADDRESS is already in use."
  fi
  root_log INFO "Pulling $IMAGE..."
  "$ENGINE" pull "$IMAGE"
  root_log INFO 'Creating Bulut OS container...'
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID"
  install -m 600 "$config_path" "$REMOTE_BASE/bulutos.conf"
  root_install_firewall
  wait_for_bulutos "$ENGINE" "$BULUTOS_PORT" || root_fail 'Bulut OS was created but its HTTPS port did not become ready. Inspect container logs.'
  root_log OK 'Bulut OS container has been created and is responding.'
  printf 'BULUTOS_URL=https://%s:%s/\n' "${BROWSER_HOST:-localhost}" "$BULUTOS_PORT"
}

create_config_backup() {
  local backup_dir="$REMOTE_BASE/backups" archive
  [[ -d "$REMOTE_BASE/config" ]] || { log_error "Config directory not found: $REMOTE_BASE/config"; return 1; }
  root_run install -d -m 700 "$backup_dir"
  archive="$backup_dir/bulutos-config-$(date +%Y%m%d-%H%M%S)-$$-${RANDOM:-0}.tar.gz"
  log_info 'Creating a backup of persistent Bulutos configuration...'
  if ! root_run tar --numeric-owner -czf "$archive" -C "$REMOTE_BASE" config; then
    root_run rm -f "$archive"
    log_error 'Backup failed; the original configuration was not changed.'
    return 1
  fi
  root_run chmod 600 "$archive"
  log_ok "Backup created: $archive"
  log_warn 'The backup contains desktop files and personal data. Keep it private.'
}

run_bulutos_diagnostics() {
  local state='missing' secret_path="$REMOTE_BASE/secrets/bulutos-password" config_path="$REMOTE_BASE/bulutos.conf"
  printf '\n%bBULUTOS DIAGNOSTICS%b\n' "$C_BOLD" "$C_RESET"
  printf 'Host: %s | Architecture: %s\n' "$(hostname)" "$(uname -m)"
  printf 'Data path: %s\n' "$REMOTE_BASE"
  df -h "$REMOTE_BASE" 2>/dev/null || true
  if command -v "$ENGINE" >/dev/null 2>&1; then
    log_ok "$ENGINE command is installed."
    if root_run "$ENGINE" info >/dev/null 2>&1; then log_ok "$ENGINE daemon responds."; else log_error "$ENGINE daemon is not responding."; fi
    if container_exists "$ENGINE" "$CONTAINER_NAME"; then
      state="$(root_run "$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
      printf 'Container state: %s\n' "$state"
      root_run "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$" || true
      if [[ "$state" == running ]]; then
        if (exec 3<>"/dev/tcp/127.0.0.1/$BULUTOS_PORT") 2>/dev/null; then log_ok "Local TCP port $BULUTOS_PORT accepts connections."; else log_warn "Port $BULUTOS_PORT did not respond locally."; fi
      fi
    else
      log_warn 'Bulut OS container was not found.'
    fi
  else
    log_error "$ENGINE is not installed."
  fi
  root_run test -s "$secret_path" && log_ok 'Password secret exists.' || log_error 'Password secret is missing or empty.'
  root_run test -s "$config_path" && log_ok 'Installer configuration exists.' || log_warn 'Installer configuration is missing.'
  printf '\nRecent container logs:\n'
  if command -v "$ENGINE" >/dev/null 2>&1; then root_run "$ENGINE" logs --tail 60 "$CONTAINER_NAME" 2>&1 || true; fi
}

safe_update_container() {
  local rollback_name="${CONTAINER_NAME}.rollback.$(date +%s).$$" old_exists=0 old_state
  "$ENGINE" pull "$IMAGE" || root_fail 'Could not download the new desktop image; the current container was left unchanged.'
  create_config_backup || root_fail 'Automatic config backup failed; update was cancelled.'

  if [[ "$ENGINE" == podman ]]; then
    remove_podman_service
  fi
  old_state="$("$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
  if [[ "$old_state" == running ]]; then
    "$ENGINE" stop "$CONTAINER_NAME" >/dev/null || root_fail 'Could not stop the current desktop; update cancelled.'
  fi
  if ! "$ENGINE" rename "$CONTAINER_NAME" "$rollback_name"; then
    [[ "$old_state" != running ]] || "$ENGINE" start "$CONTAINER_NAME" >/dev/null 2>&1 || true
    root_fail 'Could not stage the current container for rollback; the current desktop was restarted if it had been running.'
  fi
  old_exists=1

  if create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" \
      && wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    "$ENGINE" rm -f "$rollback_name" || log_warn "Old rollback container remains as $rollback_name."
    log_ok 'Bulut OS update completed successfully.'
    return 0
  fi

  log_error 'The updated container did not start correctly. Restoring the previous container...'
  if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
  "$ENGINE" rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
  if (( old_exists )); then
    if ! "$ENGINE" rename "$rollback_name" "$CONTAINER_NAME"; then
      "$ENGINE" start "$rollback_name" >/dev/null 2>&1 || true
      root_fail "Automatic rename rollback failed. Previous container remains named $rollback_name; it was started when possible."
    fi
    if [[ "$ENGINE" == podman ]]; then
      create_podman_service || root_fail 'Previous container was restored but its Podman service could not be enabled.'
    else
      "$ENGINE" start "$CONTAINER_NAME" || root_fail 'Previous container was restored but could not be started.'
    fi
  fi
  root_fail 'Update failed. Previous container restored; config backup retained.'
}

root_manage() {
  local action="$1" config_path="$2"
  root_load_config "$config_path"
  if ! container_exists "$ENGINE" "$CONTAINER_NAME"; then
    case "$action" in
      diagnose|backup) ;;
      *) root_fail "Container $CONTAINER_NAME does not exist on this system." ;;
    esac
  fi
  case "$action" in
    status)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl --no-pager --full status bulutos-container.service || true; fi
      "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$"
      ;;
    logs)
      "$ENGINE" logs --tail 120 "$CONTAINER_NAME"
      ;;
    restart)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl restart bulutos-container.service
      else "$ENGINE" restart "$CONTAINER_NAME"; fi
      ;;
    stop)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl stop bulutos-container.service
      else "$ENGINE" stop "$CONTAINER_NAME"; fi
      ;;
    start)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl start bulutos-container.service
      else "$ENGINE" start "$CONTAINER_NAME"; fi
      ;;
    backup)
      create_config_backup
      ;;
    diagnose)
      run_bulutos_diagnostics
      ;;
    update)
      safe_update_container
      ;;
    remove)
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
      root_log OK 'Container removed. Persistent configuration and password files were kept.'
      ;;
    *) root_fail "Unknown management action: $action" ;;
  esac
}

# ----------------------------- Management UI -------------------------------
MANAGE_ACTION=''
choose_manage_action() {
  menu_select 'BULUTOS CONTROL CENTER - choose an action:' \
    'Overview / status' \
    'View recent logs' \
    'Restart desktop' \
    'Stop desktop' \
    'Start desktop' \
    'Create a config backup' \
    'Run diagnostics and view logs' \
    'Update image (automatic backup first)' \
    'Remove container (keep personal data)' \
    'Return to main menu' || return 1
  case "$MENU_RESULT" in
    0) MANAGE_ACTION='status' ;;
    1) MANAGE_ACTION='logs' ;;
    2) MANAGE_ACTION='restart' ;;
    3) MANAGE_ACTION='stop' ;;
    4) MANAGE_ACTION='start' ;;
    5) MANAGE_ACTION='backup' ;;
    6) MANAGE_ACTION='diagnose' ;;
    7) MANAGE_ACTION='update' ;;
    8) MANAGE_ACTION='remove' ;;
    *) MANAGE_ACTION='back' ;;
  esac
}

local_manage_flow() {
  local action
  [[ -f "$REMOTE_BASE/bulutos.conf" ]] || { log_error "Local BULUTOS config was not found at $REMOTE_BASE/bulutos.conf"; return 1; }
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  root_run bash "$SCRIPT_PATH" --root-manage "$action" "$REMOTE_BASE/bulutos.conf"
}

remote_manage_flow() {
  local action remote_command remote_config
  collect_ssh_connection || return 1
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the remote Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  remote_config="$(ask_default 'Remote Bulut OS config file' '/opt/bulutos/bulutos.conf')" || return 1
  [[ "$remote_config" =~ ^/[A-Za-z0-9._/-]+$ && ! "$remote_config" =~ (^|/)\.\.(/|$) ]] || { log_error 'Use an absolute remote config path with only letters, numbers, dots, underscores, slashes, and hyphens; .. components are not allowed.'; return 1; }
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp -P "$SSH_PORT" -o StrictHostKeyChecking=accept-new "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"" </dev/null || return 1
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --root-manage $action \"$remote_config\""
  run_remote_root_command "$remote_command"
  remove_remote_temp
}

# ------------------------------ Entry point ---------------------------------
show_help() {
  cat <<HELP
BULUTOS ${VERSION}

Usage:
  ./bulutos.sh                 Open the interactive installer
  ./bulutos.sh --help          Show this help
  ./bulutos.sh --version       Show version

Main features:
  - Install Bulut OS locally on Debian, Fedora, Arch Linux, and close derivatives.
  - Open the Bulut OS desktop GUI automatically in the local browser.
  - Deploy Bulut OS to another Linux server over SSH.
  - Official Alpine, Ubuntu, Debian, Fedora, and Arch Linux desktop images.
  - KDE, XFCE, MATE, i3, and Ubuntu LXQt desktop choices.
  - Windows-inspired and macOS-inspired KDE appearance presets.
  - Config backups, host resource preflight, and diagnostics.
  - Local installation binds to 127.0.0.1 only.

Note:
  Windows/macOS presets are Linux desktop appearance profiles, not Windows/macOS OS installs.
  Actual Windows/macOS machines must be provided separately and accessed with a remote desktop client.
HELP
}

main() {
  case "${1:-}" in
    --remote-install)
      [[ $# -eq 3 ]] || die 'Usage: --remote-install CONFIG_FILE PASSWORD_FILE'
      root_deploy_from_config "$2" "$3"
      return
      ;;
    --root-manage)
      [[ $# -eq 3 ]] || die 'Usage: --root-manage ACTION CONFIG_FILE'
      root_manage "$2" "$3"
      return
      ;;
    --help|-h) show_help; return ;;
    --version) printf '%s\n' "$VERSION"; return ;;
    --) shift ;;
    '') ;;
    *) die "Unknown argument: $1 (try --help)" ;;
  esac

  banner
  printf 'Choose local installation to open the desktop GUI on this computer,\n'
  printf 'or SSH deployment to install Bulut OS on a different Linux server.\n'
  printf 'The installer is one Bash file; Python and separate remote scripts are not required.\n\n'
  command -v bash >/dev/null 2>&1 || die 'Bash is required.'
  [[ -r "$SCRIPT_PATH" ]] || die 'Could not locate the running bulutos.sh file.'

  while true; do
    menu_select 'BULUTOS - DEPLOYMENT CENTER' \
      'Install on this computer  |  Open a local desktop GUI' \
      'Deploy to another server  |  SSH connection' \
      'Manage local desktop  |  Backups and diagnostics' \
      'Manage remote desktop  |  SSH connection' \
      'Exit BULUTOS' || return 1
    case "$MENU_RESULT" in
      0) install_local_flow || log_error 'Local installation did not complete.' ;;
      1) install_remote_flow || log_error 'Remote installation did not complete.' ;;
      2) local_manage_flow || log_error 'Local management action did not complete.' ;;
      3) remote_manage_flow || log_error 'Remote management action did not complete.' ;;
      4) printf 'Goodbye.\n'; return 0 ;;
    esac
    printf '\nPress Enter to return to the main menu... '
    read -r _ || true
    banner
  done
}

SCRIPT_PATH="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/$(basename -- "${BASH_SOURCE[0]}")"
main "$@"\\033[0m'
else
  C_BLUE='' C_SKY='' C_PALE='' C_WHITE='' C_GREEN='' C_YELLOW='' C_RED='' C_DIM='' C_BOLD='' C_RESET=''
fi
MENU_CURSOR_HIDDEN=0

restore_terminal_ui() {
  if [[ "$MENU_CURSOR_HIDDEN" == 1 ]]; then
    printf '\033[?25h%b' "$C_RESET" >/dev/tty 2>/dev/null || true
    MENU_CURSOR_HIDDEN=0
  fi
}

log_info()  { printf '%b[INFO]%b %s\n' "$C_SKY" "$C_RESET" "$*"; }
log_ok()    { printf '%b[ OK ]%b %s\n' "$C_GREEN" "$C_RESET" "$*"; }
log_warn()  { printf '%b[WARN]%b %s\n' "$C_YELLOW" "$C_RESET" "$*"; }
log_error() { printf '%b[FAIL]%b %s\n' "$C_RED" "$C_RESET" "$*" >&2; }
die()       { log_error "$*"; exit 1; }

cleanup() {
  local status=$?
  restore_terminal_ui
  if [[ "$REMOTE_TMP_CREATED" == "1" && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
  fi
  if [[ -n "$LOCAL_TMP_DIR" && -d "$LOCAL_TMP_DIR" ]]; then
    rm -rf -- "$LOCAL_TMP_DIR"
  fi
  unset BULUTOS_PASSWORD 2>/dev/null || true
  return "$status"
}
trap cleanup EXIT

banner() {
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]] && command -v clear >/dev/null 2>&1; then
    clear 2>/dev/null || printf '\033[2J\033[H'
  fi

  # Large 5x7 BULUTOS lettering, inspired by the original reference image.
  # It is rendered internally so no FIGlet/font package is required.
  local -a glyphs=(
    '10001/10001/10101/10101/10101/10101/01010'  # W
    '11111/10000/10000/11110/10000/10000/11111'  # E
    '11110/10001/10001/11110/10001/10001/11110'  # B
    '11111/00100/00100/00100/00100/00100/00100'  # T
    '01110/10001/10001/10001/10001/10001/01110'  # O
    '11110/10001/10001/11110/10000/10000/10000'  # P
  )
  local -a gradient=("$C_BLUE" "$C_BLUE" "$C_SKY" "$C_PALE" "$C_WHITE" "$C_WHITE")
  local -a glyph_rows=()
  local term_cols="${COLUMNS:-80}" scale=2 logo_width pad row g col bit

  if [[ -t 1 ]] && command -v tput >/dev/null 2>&1; then
    term_cols="$(tput cols 2>/dev/null || printf '80')"
  fi
  [[ "$term_cols" =~ ^[0-9]+$ ]] || term_cols=80
  # Keep the logo on one line even in narrow terminal windows.
  (( term_cols >= 76 )) || scale=1
  logo_width=$(( (5 * scale + 2) * 6 - 2 ))
  pad=$(( (term_cols - logo_width) / 2 ))
  (( pad >= 0 )) || pad=0

  for ((row=0; row<7; row++)); do
    printf '%*s' "$pad" ''
    for ((g=0; g<${#glyphs[@]}; g++)); do
      IFS='/' read -r -a glyph_rows <<< "${glyphs[$g]}"
      printf '%b' "${gradient[$g]}$C_BOLD"
      for ((col=0; col<5; col++)); do
        bit="${glyph_rows[$row]:$col:1}"
        if [[ "$bit" == 1 ]]; then
          if (( scale == 2 )); then printf '██'; else printf '█'; fi
        elif (( scale == 2 )); then
          printf '  '
        else
          printf ' '
        fi
      done
      printf '%b' "$C_RESET"
      (( g < ${#glyphs[@]} - 1 )) && printf '  '
    done
    printf '\n'
  done

  printf '\n'
  printf '%b%*sREMOTE LINUX DESKTOP DEPLOYMENT%b\n' "$C_WHITE$C_BOLD" "$(( (term_cols - 31) / 2 > 0 ? (term_cols - 31) / 2 : 0 ))" '' "$C_RESET"
  printf '%b%*sLOCAL GUI  •  REMOTE SSH  •  DOCKER / PODMAN%b\n' "$C_SKY" "$(( (term_cols - 42) / 2 > 0 ? (term_cols - 42) / 2 : 0 ))" '' "$C_RESET"
  printf '\n%bBULUTOS %s%b  Stable desktop installer\n' "$C_BOLD" "$VERSION" "$C_RESET"
  printf '%bLocal GUI  |  Remote deployment  |  Backups  |  Diagnostics%b\n\n' "$C_DIM" "$C_RESET"
}

# Arrow-key menu with numeric fallback for pipes/non-interactive terminals.
menu_select() {
  local prompt="$1"; shift
  local -a options=("$@")
  local selected=0 key rest i total=${#options[@]} answer tty_fd
  (( total > 0 )) || return 1

  # Open the controlling terminal first. Testing only -r /dev/tty is not
  # sufficient in containers, IDE terminals, or detached sessions where the
  # device node exists but there is no controlling terminal.
  tty_fd=''
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]]; then
    if ! { exec {tty_fd}<>/dev/tty; } 2>/dev/null; then
      tty_fd=''
    fi
  fi

  # Non-interactive fallback: keep the installer usable from basic terminals,
  # redirected sessions, and automated smoke tests.
  if [[ -z "$tty_fd" ]]; then
    printf '\n%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET"
    for i in "${!options[@]}"; do
      printf '  %b%2d)%b %s\n' "$C_DIM" "$((i+1))" "$C_RESET" "${options[$i]}"
    done
    printf 'Choose an option [1-%d] (or Q to cancel): ' "$total"
    IFS= read -r answer || return 1
    [[ "$answer" =~ ^[0-9]+$ ]] || return 1
    (( answer >= 1 && answer <= total )) || return 1
    MENU_RESULT=$((answer-1))
    return 0
  fi

  # Keep a stable screen anchor rather than moving the cursor up by a guessed
  # number of lines. The old line-count redraw broke when options wrapped in a
  # narrow terminal or when font/terminal dimensions changed.
  MENU_CURSOR_HIDDEN=1
  printf '\033[?25l' >&"$tty_fd"
  while true; do
    printf '\033[s' >&"$tty_fd"
    printf '%b%s%b\n' "$C_WHITE$C_BOLD" "$prompt" "$C_RESET" >&"$tty_fd"
    for i in "${!options[@]}"; do
      if (( i == selected )); then
        printf '  %b❯ %s%b\n' "$C_BLUE$C_BOLD" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      else
        printf '    %b%s%b\n' "$C_DIM" "${options[$i]}" "$C_RESET" >&"$tty_fd"
      fi
    done
    printf '%b  Use ↑/↓ or W/S, Enter to select, Q to go back%b' "$C_DIM" "$C_RESET" >&"$tty_fd"

    key=''
    if ! IFS= read -r -s -n1 -u "$tty_fd" key; then
      printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
      MENU_CURSOR_HIDDEN=0
      exec {tty_fd}>&-
      return 1
    fi
    case "$key" in
      ''|$'\n'|$'\r')
        MENU_RESULT=$selected
        printf '\033[u\033[J\033[?25h' >&"$tty_fd"
        printf '  %bSelected:%b %s\n\n' "$C_GREEN" "$C_RESET" "${options[$selected]}" >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 0
        ;;
      $'\x1b')
        rest=''
        IFS= read -r -s -n2 -t 0.25 -u "$tty_fd" rest || true
        case "$rest" in
          '[A'|OA) (( selected > 0 )) && ((selected--)) || true ;;
          '[B'|OB) (( selected < total-1 )) && ((selected++)) || true ;;
          '[H'|'[1~') selected=0 ;;
          '[F'|'[4~') selected=$((total-1)) ;;
        esac
        ;;
      w|W|k|K) (( selected > 0 )) && ((selected--)) || true ;;
      s|S|j|J) (( selected < total-1 )) && ((selected++)) || true ;;
      q|Q)
        printf '\033[u\033[J\033[?25h\n' >&"$tty_fd"
        MENU_CURSOR_HIDDEN=0
        exec {tty_fd}>&-
        return 1
        ;;
    esac
    # Restore the exact anchor and clear everything below it before drawing
    # again. This works even if a long menu row wrapped onto extra lines.
    printf '\033[u\033[J' >&"$tty_fd"
  done
}

ask_default() {
  local prompt="$1" default="$2" value
  printf '%s [%s]: ' "$prompt" "$default" >&2
  read -r value || return 1
  printf '%s' "${value:-$default}"
}

ask_yes_no() {
  local prompt="$1" default_yes="${2:-yes}"
  if [[ "$default_yes" == yes ]]; then
    menu_select "$prompt" 'Yes' 'No' || return 1
    [[ "$MENU_RESULT" -eq 0 ]]
  else
    menu_select "$prompt" 'No' 'Yes' || return 1
    [[ "$MENU_RESULT" -eq 1 ]]
  fi
}

valid_port() {
  [[ "$1" =~ ^[0-9]{1,5}$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

valid_login_user() {
  [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9._-]*\$?$ ]]
}

valid_host() {
  [[ -n "$1" && "$1" =~ ^[A-Za-z0-9.-]+$ && "$1" != .* && "$1" != *..* ]]
}

root_run() {
  if (( EUID == 0 )); then
    "$@"
  else
    sudo "$@"
  fi
}

load_os_info() {
  [[ -r /etc/os-release ]] || die 'Cannot read /etc/os-release; this script requires a supported Linux distribution.'
  # shellcheck disable=SC1091
  . /etc/os-release
  OS_ID="${ID:-unknown}"
  OS_ID_LIKE="${ID_LIKE:-}"
  OS_PRETTY="${PRETTY_NAME:-$OS_ID}"
  case " $OS_ID $OS_ID_LIKE " in
    *' fedora '*) OS_FAMILY='fedora' ;;
    *' arch '*) OS_FAMILY='arch' ;;
    *' debian '*) OS_FAMILY='debian' ;;
    *) OS_FAMILY='' ;;
  esac
}

check_local_platform() {
  load_os_info
  case "$OS_FAMILY" in
    fedora|arch|debian) ;;
    *)
      log_error "Local GUI installation is supported on Fedora, Arch Linux, and Debian (including their close derivatives)."
      log_error "Detected: ${OS_PRETTY} (ID=${OS_ID}, ID_LIKE=${OS_ID_LIKE:-none})"
      return 1
      ;;
  esac
  log_ok "Supported local system detected: $OS_PRETTY"
}

choose_engine() {
  menu_select 'Choose the container engine:' \
    'Docker Engine (recommended)' \
    'Podman' || return 1
  if (( MENU_RESULT == 0 )); then ENGINE='docker'; else ENGINE='podman'; fi
}

choose_bulutos_image() {
  menu_select 'Choose the Linux base distribution for the desktop:' \
    'Debian (stable, recommended)' 'Ubuntu' 'Fedora' 'Arch Linux' 'Alpine (lightweight)' || return 1
  case "$MENU_RESULT" in
    0) DISTRO='debian' ;;
    1) DISTRO='ubuntu' ;;
    2) DISTRO='fedora' ;;
    3) DISTRO='arch' ;;
    4) DISTRO='alpine' ;;
  esac

  menu_select 'Choose a desktop look and workflow:' \
    'Windows-inspired (KDE Plasma, familiar taskbar)' \
    'macOS-inspired (KDE Plasma, light palette)' \
    'Modern Linux (XFCE, recommended)' \
    'Classic Linux (MATE)' \
    'Keyboard-driven (i3)' \
    'Choose desktop environment manually' || return 1
  case "$MENU_RESULT" in
    0) DESKTOP='kde'; DESKTOP_PROFILE='windows'; PROFILE_LABEL='Windows-inspired KDE' ;;
    1) DESKTOP='kde'; DESKTOP_PROFILE='macos'; PROFILE_LABEL='macOS-inspired KDE' ;;
    2) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Modern XFCE' ;;
    3) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='Classic MATE' ;;
    4) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='Minimal i3' ;;
    5)
      local -a desktop_options=('KDE Plasma' 'XFCE' 'MATE' 'i3')
      [[ "$DISTRO" == ubuntu ]] && desktop_options+=('LXQt (Ubuntu only)')
      menu_select 'Choose a desktop environment:' "${desktop_options[@]}" || return 1
      case "$MENU_RESULT" in
        0) DESKTOP='kde'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='KDE Plasma' ;;
        1) DESKTOP='xfce'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='XFCE' ;;
        2) DESKTOP='mate'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='MATE' ;;
        3) DESKTOP='i3'; DESKTOP_PROFILE='minimal'; PROFILE_LABEL='i3' ;;
        4) DESKTOP='lxqt'; DESKTOP_PROFILE='classic'; PROFILE_LABEL='LXQt' ;;
      esac
      ;;
  esac
  IMAGE="___UPSTREAM_bulutos_IMAGE___:${DISTRO}-${DESKTOP}"

  menu_select 'Choose shared memory size (desktop browser stability):' \
    'Balanced - 1 GB (recommended)' 'Performance - 2 GB' 'Low memory - 768 MB' || return 1
  case "$MENU_RESULT" in
    0) SHM_SIZE='1gb' ;;
    1) SHM_SIZE='2gb' ;;
    2) SHM_SIZE='768m' ;;
  esac
  log_ok "Selected image: $IMAGE"
  log_info "Appearance: $PROFILE_LABEL | Shared memory: $SHM_SIZE"
}

collect_bulutos_settings() {
  local confirm_password
  AUTH_USER="$(ask_default 'Bulut OS login username' 'bulutos')" || return 1
  valid_login_user "$AUTH_USER" || { log_error 'Username may contain letters, numbers, dot, underscore, and hyphen.'; return 1; }
  BULUTOS_PORT="$(ask_default 'Bulut OS HTTPS port' '3001')" || return 1
  valid_port "$BULUTOS_PORT" || { log_error 'Invalid TCP port.'; return 1; }
  TZ_VALUE="$(ask_default 'Timezone (e.g. Europe/Istanbul)' 'Europe/Istanbul')" || return 1
  [[ "$TZ_VALUE" =~ ^[A-Za-z0-9_+./-]+$ ]] || { log_error 'Invalid timezone format.'; return 1; }

  while true; do
    printf 'Bulut OS password (minimum 8 characters): '
    IFS= read -rs BULUTOS_PASSWORD || return 1
    printf '\nConfirm Bulut OS password: '
    IFS= read -rs confirm_password || return 1
    printf '\n'
    (( ${#BULUTOS_PASSWORD} >= 8 )) || { log_warn 'Use a password with at least 8 characters.'; continue; }
    [[ "$BULUTOS_PASSWORD" == "$confirm_password" ]] || { log_warn 'Passwords do not match. Try again.'; continue; }
    break
  done
  unset confirm_password
}

write_config_file() {
  local file="$1" base="$2" bind="$3" port="$4" browser_host="$5" puid="$6" pgid="$7"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$port"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$base"
    printf 'BIND_ADDRESS=%q\n' "$bind"
    printf 'BROWSER_HOST=%q\n' "$browser_host"
    printf 'PUID=%q\n' "$puid"
    printf 'PGID=%q\n' "$pgid"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
    printf 'REPLACE_EXISTING=%q\n' "${REPLACE_EXISTING:-no}"
  } > "$file"
  chmod 600 "$file"
}

# ------------------------ Package installation -----------------------------
install_engine_packages() {
  local engine="$1" family="${2:-}" manager=''
  if command -v apt-get >/dev/null 2>&1; then manager='apt'
  elif command -v dnf >/dev/null 2>&1; then manager='dnf'
  elif command -v yum >/dev/null 2>&1; then manager='yum'
  elif command -v pacman >/dev/null 2>&1; then manager='pacman'
  elif command -v zypper >/dev/null 2>&1; then manager='zypper'
  elif command -v apk >/dev/null 2>&1; then manager='apk'
  fi
  [[ -n "$manager" ]] || { log_error 'No supported package manager found (apt, dnf, yum, pacman, zypper, apk).'; return 1; }

  if [[ "$engine" == docker ]] && command -v docker >/dev/null 2>&1; then
    log_ok 'Docker is already installed.'
    return 0
  fi
  if [[ "$engine" == podman ]] && command -v podman >/dev/null 2>&1; then
    log_ok 'Podman is already installed.'
    return 0
  fi

  log_info "Installing $engine using $manager..."
  case "$engine:$manager" in
    docker:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y docker.io
      ;;
    docker:dnf)
      root_run dnf install -y moby-engine docker-cli || {
        log_warn 'Fedora repository package installation failed; trying the official Docker repository.'
        root_run dnf install -y dnf-plugins-core
        root_run dnf config-manager addrepo --from-repofile=https://download.docker.com/linux/fedora/docker-ce.repo
        root_run dnf install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
      }
      ;;
    docker:yum)
      root_run yum install -y docker || return 1
      ;;
    docker:pacman)
      root_run pacman -Sy --needed --noconfirm docker
      ;;
    docker:zypper)
      root_run zypper --non-interactive install docker
      ;;
    docker:apk)
      root_run apk add docker
      ;;
    podman:apt)
      root_run apt-get update
      root_run env DEBIAN_FRONTEND=noninteractive apt-get install -y podman
      ;;
    podman:dnf)
      root_run dnf install -y podman
      ;;
    podman:yum)
      root_run yum install -y podman
      ;;
    podman:pacman)
      root_run pacman -Sy --needed --noconfirm podman
      ;;
    podman:zypper)
      root_run zypper --non-interactive install podman
      ;;
    podman:apk)
      root_run apk add podman
      ;;
    *) log_error "Unsupported engine/package manager pair: $engine/$manager"; return 1 ;;
  esac

  command -v "$engine" >/dev/null 2>&1 || { log_error "$engine was not found after package installation."; return 1; }
  log_ok "$engine package installation completed."
}

ensure_docker_running() {
  # Avoid calling systemctl in containers/chroots where the binary exists but
  # systemd is not PID 1. If the daemon is already reachable, use it as-is.
  if root_run docker info >/dev/null 2>&1; then
    if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
      root_run systemctl enable docker >/dev/null 2>&1 || log_warn 'Could not enable docker.service for startup at boot.'
    fi
    return 0
  fi

  if command -v systemctl >/dev/null 2>&1 && root_run systemctl show-environment >/dev/null 2>&1; then
    root_run systemctl enable --now docker || root_run systemctl start docker || return 1
  elif command -v service >/dev/null 2>&1; then
    root_run service docker start || return 1
  else
    log_error 'Docker is installed, but no working systemd/service manager is available to start it.'
    return 1
  fi
  root_run docker info >/dev/null 2>&1 || { log_error 'Docker daemon is not responding. Check the docker service and its logs.'; return 1; }
}

start_engine() {
  local engine="$1"
  if [[ "$engine" == docker ]]; then
    ensure_docker_running || return 1
  else
    root_run podman info >/dev/null 2>&1 || { log_error 'Podman is installed but podman info failed.'; return 1; }
  fi
  log_ok "$engine is ready."
}

# -------------------------- Container runtime -------------------------------
container_exists() {
  local engine="$1" name="$2"
  root_run "$engine" container inspect "$name" >/dev/null 2>&1
}

port_is_busy() {
  local bind="$1" port="$2"
  if command -v ss >/dev/null 2>&1; then
    root_run ss -H -ltn 2>/dev/null | awk -v p=":${port}" -v b="$bind" '
      $4 ~ (p "$") { found=1 }
      END { exit !found }
    '
  else
    return 1
  fi
}

remove_podman_service() {
  local service_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  if command -v systemctl >/dev/null 2>&1; then
    root_run systemctl disable --now bulutos-container.service >/dev/null 2>&1 || true
    root_run rm -f "$service_file"
    root_run systemctl daemon-reload >/dev/null 2>&1 || true
  fi
}

create_podman_service() {
  local unit_file="${PODMAN_UNIT_DIR}/bulutos-container.service"
  local podman_bin
  root_run install -d -m 755 "$PODMAN_UNIT_DIR"
  podman_bin="$(command -v podman)"
  if command -v systemctl >/dev/null 2>&1; then
    cat <<UNIT | root_run tee "$unit_file" >/dev/null
[Unit]
Description=BULUTOS desktop container (Podman)
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
ExecStart=${podman_bin} start --attach ${CONTAINER_NAME}
ExecStop=${podman_bin} stop --time 10 ${CONTAINER_NAME}
Restart=always
RestartSec=5
TimeoutStopSec=30

[Install]
WantedBy=multi-user.target
UNIT
    root_run chmod 644 "$unit_file"
    root_run systemctl daemon-reload
    root_run systemctl enable --now bulutos-container.service
  else
    root_run podman start "$CONTAINER_NAME"
    log_warn 'systemd is unavailable; Podman container is running, but automatic startup after reboot is not configured.'
  fi
}

check_host_resources() {
  local arch available_kb disk_kb check_path
  arch="$(uname -m)"
  case "$arch" in
    x86_64|aarch64|arm64) ;;
    *) log_error "Unsupported host architecture for official LinuxServer desktop images: $arch"; return 1 ;;
  esac
  if command -v free >/dev/null 2>&1; then
    available_kb="$(free -k | awk '/^Mem:/ {print $7}')"
    if [[ "$available_kb" =~ ^[0-9]+$ ]] && (( available_kb < 1024*1024 )); then
      log_warn 'Less than 1 GiB of currently available RAM detected. The desktop may be slow.'
    fi
  fi
  check_path="${REMOTE_BASE%/*}"
  [[ -d "$check_path" ]] || check_path="/"
  disk_kb="$(df -Pk "$check_path" 2>/dev/null | awk 'END {print $4}')"
  if [[ "$disk_kb" =~ ^[0-9]+$ ]] && (( disk_kb < 5*1024*1024 )); then
    log_error 'At least 5 GiB of free disk space is recommended before pulling a desktop image.'
    return 1
  fi
  log_ok "Host resource preflight passed ($arch)."
}

apply_desktop_profile() {
  local base="$1" profile="$2" puid="$3" pgid="$4"
  local cfg="$base/config/.config/kdeglobals"
  [[ "$profile" == windows || "$profile" == macos ]] || return 0
  root_run install -d -m 755 "$base/config/.config"
  # Seed only new configurations; never overwrite a user's customized KDE settings.
  if root_run test -e "$cfg"; then
    log_info 'Existing KDE appearance settings found; preserving them.'
    return 0
  fi
  if [[ "$profile" == windows ]]; then
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=BreezeDark
Name=Breeze Dark
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=37,41,49
ForegroundNormal=238,240,244
[Colors:View]
BackgroundNormal=28,31,38
ForegroundNormal=238,240,244
[Colors:Button]
BackgroundNormal=48,53,63
ForegroundNormal=238,240,244
[Colors:Selection]
BackgroundNormal=54,116,210
ForegroundNormal=255,255,255
KDECFG
  else
    root_run tee "$cfg" >/dev/null <<'KDECFG'
[General]
ColorScheme=Breeze
Name=Breeze
[KDE]
widgetStyle=Breeze
[Icons]
Theme=breeze
[Colors:Window]
BackgroundNormal=246,247,250
ForegroundNormal=34,37,43
[Colors:View]
BackgroundNormal=255,255,255
ForegroundNormal=34,37,43
[Colors:Button]
BackgroundNormal=239,241,245
ForegroundNormal=34,37,43
[Colors:Selection]
BackgroundNormal=0,122,255
ForegroundNormal=255,255,255
KDECFG
  fi
  root_run chown "${puid}:${pgid}" "$base/config/.config" "$cfg"
  root_run chmod 644 "$cfg"
  log_ok "Applied the $PROFILE_LABEL starting appearance preset."
}

create_bulutos_container() {
  local engine="$1" image="$2" port="$3" bind="$4" auth_user="$5" tz="$6" base="$7" puid="$8" pgid="$9"
  local secret_file="$base/secrets/bulutos-password" selinux_suffix='' config_mount secret_mount
  if command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled; then
    selinux_suffix='Z'
  elif command -v getenforce >/dev/null 2>&1 && [[ "$(getenforce 2>/dev/null || true)" == Enforcing ]]; then
    selinux_suffix='Z'
  fi
  config_mount="$base/config:/config${selinux_suffix:+:$selinux_suffix}"
  secret_mount="$secret_file:/run/secrets/bulutos_password:ro${selinux_suffix:+,$selinux_suffix}"

  root_run install -d -m 755 "$base" "$base/config"
  root_run install -d -m 700 "$base/secrets"
  apply_desktop_profile "$base" "$DESKTOP_PROFILE" "$puid" "$pgid"
  # The secret directory is deliberately root-only (0700), and the secret is
  # root-readable only (0600). When this script is launched by a normal user,
  # a plain `[[ -s ... ]]` check runs without sudo and incorrectly reports the
  # valid secret as missing. Perform the existence/size check with root_run.
  if ! root_run test -s "$secret_file"; then
    log_error "Bulut OS password secret is missing or empty: $secret_file"
    return 1
  fi
  root_run chown -R "${puid}:${pgid}" "$base/config"
  root_run chmod 600 "$secret_file"

  if [[ "$engine" == docker ]]; then
    root_run docker run -d \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      --restart unless-stopped \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
  else
    remove_podman_service
    root_run podman create \
      --name "$CONTAINER_NAME" \
      --shm-size="$SHM_SIZE" \
      -e "PUID=$puid" \
      -e "PGID=$pgid" \
      -e "TZ=$tz" \
      -e "CUSTOM_USER=$auth_user" \
      -e FILE__PASSWORD=/run/secrets/bulutos_password \
      -p "${bind}:${port}:3001" \
      -v "$config_mount" \
      -v "$secret_mount" \
      "$image"
    create_podman_service
  fi
}

wait_for_bulutos() {
  local engine="$1" port="$2" attempt
  log_info 'Waiting for the Bulut OS desktop service to become available...'
  for attempt in $(seq 1 45); do
    if root_run "$engine" container inspect "$CONTAINER_NAME" >/dev/null 2>&1; then
      local state
      state="$(root_run "$engine" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || true)"
      if [[ "$state" == running ]] && (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then
        log_ok 'Bulut OS desktop is running and accepting HTTPS connections.'
        return 0
      fi
    fi
    sleep 2
  done
  log_warn 'The container exists, but its HTTPS port did not respond within 90 seconds.'
  log_warn "Check logs with: sudo $engine logs --tail 100 $CONTAINER_NAME"
  return 1
}

write_installed_config() {
  local config_path="$1"
  {
    printf 'ENGINE=%q\n' "$ENGINE"
    printf 'IMAGE=%q\n' "$IMAGE"
    printf 'DESKTOP_PROFILE=%q\n' "$DESKTOP_PROFILE"
    printf 'SHM_SIZE=%q\n' "$SHM_SIZE"
    printf 'BULUTOS_PORT=%q\n' "$BULUTOS_PORT"
    printf 'AUTH_USER=%q\n' "$AUTH_USER"
    printf 'TZ_VALUE=%q\n' "$TZ_VALUE"
    printf 'CONTAINER_NAME=%q\n' "$CONTAINER_NAME"
    printf 'REMOTE_BASE=%q\n' "$REMOTE_BASE"
    printf 'BIND_ADDRESS=%q\n' "$BIND_ADDRESS"
    printf 'BROWSER_HOST=%q\n' "$BROWSER_HOST"
    printf 'PUID=%q\n' "$PUID"
    printf 'PGID=%q\n' "$PGID"
    printf 'OPEN_FIREWALL=%q\n' "$OPEN_FIREWALL"
  } | root_run tee "$config_path" >/dev/null
  root_run chmod 600 "$config_path"
}

install_firewall_rule() {
  local port="$1"
  if command -v ufw >/dev/null 2>&1 && root_run ufw status 2>/dev/null | grep -qi active; then
    root_run ufw allow "${port}/tcp" || log_warn 'Could not add the UFW rule automatically.'
  elif command -v firewall-cmd >/dev/null 2>&1 && root_run firewall-cmd --state >/dev/null 2>&1; then
    root_run firewall-cmd --permanent --add-port="${port}/tcp" || log_warn 'Could not add the firewalld rule automatically.'
    root_run firewall-cmd --reload || true
  else
    log_info 'No active UFW/firewalld service detected. Check your provider firewall/security group manually.'
  fi
}

open_browser() {
  local url="$1"
  printf '\n%bOpen BULUTOS in your browser:%b\n  %s\n' "$C_WHITE" "$C_RESET" "$url"
  if command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$url" >/dev/null 2>&1 & disown || true
  elif command -v gio >/dev/null 2>&1; then
    gio open "$url" >/dev/null 2>&1 & disown || true
  else
    log_warn 'No desktop browser launcher (xdg-open/gio) was found. Open the URL manually.'
  fi
}

# --------------------------- Local installation ----------------------------
install_local_flow() {
  local config_path="$REMOTE_BASE/bulutos.conf" secret_path="$REMOTE_BASE/secrets/bulutos-password"
  check_local_platform || return 1
  command -v systemctl >/dev/null 2>&1 || log_warn 'systemd not detected. Docker may still work, but automatic startup may be limited.'
  if (( EUID != 0 )); then
    command -v sudo >/dev/null 2>&1 || { log_error 'sudo is required for local installation. Run as a normal user with sudo privileges.'; return 1; }
    log_info 'Checking sudo permission. Enter your computer password if requested.'
    sudo -v || return 1
  fi

  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  BIND_ADDRESS='127.0.0.1'
  BROWSER_HOST='localhost'
  PUID="${SUDO_UID:-$(id -u)}"
  PGID="${SUDO_GID:-$(id -g)}"
  if [[ "$PUID" == 0 ]]; then PUID=1000; fi
  if [[ "$PGID" == 0 ]]; then PGID=1000; fi
  OPEN_FIREWALL='no'
  REMOTE_BASE="${BULUTOS_DATA_DIR:-$DEFAULT_BASE}"

  printf '\n%bLOCAL INSTALLATION SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Computer:       %s\n  Container:      %s\n  Image:          %s\n  Appearance:     %s\n  Shared memory:  %s\n  Engine:         %s\n  HTTPS URL:      https://localhost:%s\n  Data directory: %s\n  Bind address:   127.0.0.1 (local computer only)\n' \
    "$OS_PRETTY" "$CONTAINER_NAME" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$ENGINE" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The Bulut OS desktop includes a terminal with elevated privileges inside its container. The local install binds only to 127.0.0.1.'
  ask_yes_no 'Install Bulut OS on this computer now?' 'yes' || { log_info 'Installation cancelled.'; return 0; }

  check_host_resources || return 1
  install_engine_packages "$ENGINE" "$OS_FAMILY" || return 1
  start_engine "$ENGINE" || return 1

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    ask_yes_no 'A Bulut OS container already exists. Replace it and keep the existing config directory?' 'no' || return 0
    REPLACE_EXISTING='yes'
    if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
    root_run "$ENGINE" rm -f "$CONTAINER_NAME"
  fi
  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    log_error "Local port $BULUTOS_PORT is already in use. Choose another HTTPS port."
    return 1
  fi

  root_run install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  root_run install -d -m 700 "$REMOTE_BASE/secrets"
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  root_run install -m 600 "$LOCAL_TMP_DIR/bulutos-password" "$secret_path"
  if ! root_run test -s "$secret_path"; then
    log_error "Could not securely create the Bulut OS password secret at $secret_path"
    return 1
  fi
  unset BULUTOS_PASSWORD
  write_installed_config "$config_path"

  log_info "Pulling $IMAGE..."
  root_run "$ENGINE" pull "$IMAGE" || return 1
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" || return 1
  if ! wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    log_warn "The container may still be starting. Inspect: sudo $ENGINE logs --tail 100 $CONTAINER_NAME"
  fi
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD

  log_ok 'Local Bulut OS deployment completed.'
  open_browser "https://localhost:${BULUTOS_PORT}/"
  printf 'Bulut OS username: %s\n' "$AUTH_USER"
  printf 'Bulut OS password: the one you entered during setup.\n'
  log_warn 'The first browser visit may show a self-signed certificate warning. Accept it for localhost.'
}

# ----------------------------- SSH functions -------------------------------
ssh_remote() {
  ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

ssh_remote_tty() {
  ssh -tt "${SSH_OPTIONS[@]}" "$SSH_TARGET" "$@"
}

collect_ssh_connection() {
  local privilege
  command -v ssh >/dev/null 2>&1 || { log_error 'OpenSSH client is required locally.'; return 1; }
  command -v scp >/dev/null 2>&1 || { log_error 'OpenSSH scp is required locally.'; return 1; }
  printf '\n%b[REMOTE SERVER CONNECTION]%b\n' "$C_BOLD" "$C_RESET"
  read -r -p 'Server IP address or DNS name: ' SSH_HOST || return 1
  valid_host "$SSH_HOST" || { log_error 'Enter a valid IPv4 address or DNS hostname (no URL/path).'; return 1; }
  SSH_PORT="$(ask_default 'SSH port' '22')" || return 1
  valid_port "$SSH_PORT" || { log_error 'Invalid SSH port.'; return 1; }
  read -r -p 'SSH username: ' SSH_USER || return 1
  valid_login_user "$SSH_USER" || { log_error 'Invalid SSH username.'; return 1; }
  SSH_TARGET="${SSH_USER}@${SSH_HOST}"
  SSH_OPTIONS=(
    -p "$SSH_PORT"
    -o ConnectTimeout=15
    -o ServerAliveInterval=15
    -o ServerAliveCountMax=3
    -o StrictHostKeyChecking=accept-new
    -o PreferredAuthentications=publickey,keyboard-interactive,password
    -o BatchMode=no
  )

  log_info 'Testing SSH connection. OpenSSH will prompt for the SSH password/key if needed.'
  ssh_remote 'printf "SSH connection successful.\n"' </dev/null || { log_error 'SSH connection failed.'; return 1; }
  privilege="$(ssh_remote 'if [ "$(id -u)" -eq 0 ]; then echo root; elif command -v sudo >/dev/null 2>&1; then echo sudo; else echo no-sudo; fi' </dev/null)" || return 1
  case "$privilege" in
    root) REMOTE_PRIVILEGE='root'; log_ok 'Remote account is root.' ;;
    sudo) REMOTE_PRIVILEGE='sudo'; log_info 'Remote sudo is available; sudo may prompt during installation.' ;;
    *) log_error 'Remote account must be root or have sudo installed.'; return 1 ;;
  esac
}

upload_remote_payloads() {
  local scp_options=(-P "$SSH_PORT" -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new)
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"; chmod 700 \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp "${scp_options[@]}" "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/install.conf" "$SSH_TARGET:${REMOTE_REL}/install.conf" || return 1
  scp "${scp_options[@]}" "$LOCAL_TMP_DIR/bulutos-password" "$SSH_TARGET:${REMOTE_REL}/bulutos-password" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"; chmod 600 \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\"" </dev/null
}

run_remote_root_command() {
  local remote_command="$1"
  if [[ "$REMOTE_PRIVILEGE" == root ]]; then
    ssh_remote "$remote_command"
  else
    ssh_remote_tty "sudo $remote_command"
  fi
}

remove_remote_temp() {
  if [[ "$REMOTE_TMP_CREATED" == 1 && -n "$SSH_TARGET" ]]; then
    ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "rm -rf \"\$HOME/${REMOTE_REL}\"" >/dev/null 2>&1 || true
    REMOTE_TMP_CREATED=0
  fi
}

# ------------------------ Remote server deployment -------------------------
install_remote_flow() {
  local public_host config_file password_file remote_command
  collect_ssh_connection || return 1
  choose_engine || return 1
  choose_bulutos_image || return 1
  collect_bulutos_settings || return 1
  public_host="$(ask_default 'Public server IP/DNS for the browser URL' "$SSH_HOST")" || return 1
  valid_host "$public_host" || { log_error 'Enter a valid public IP address or DNS hostname.'; return 1; }
  BROWSER_HOST="$public_host"
  BIND_ADDRESS='0.0.0.0'
  PUID='1000'
  PGID='1000'
  REMOTE_BASE="${BULUTOS_REMOTE_BASE:-/opt/bulutos}"
  OPEN_FIREWALL='no'
  REPLACE_EXISTING='no'
  if ask_yes_no 'Replace an existing Bulut OS container named bulutos if present? Persistent /config data will be kept.' 'no'; then REPLACE_EXISTING='yes'; fi
  if ask_yes_no 'Add an allow rule to UFW/firewalld on the remote server?' 'no'; then OPEN_FIREWALL='yes'; fi

  printf '\n%bREMOTE DEPLOYMENT SUMMARY%b\n' "$C_BOLD" "$C_RESET"
  printf '  Server:       %s\n  SSH user:     %s\n  Engine:       %s\n  Container image: %s\n  Appearance:   %s\n  Shared memory: %s\n  HTTPS URL:    https://%s:%s\n  Data:         %s/config\n' \
    "$SSH_HOST" "$SSH_USER" "$ENGINE" "$IMAGE" "$PROFILE_LABEL" "$SHM_SIZE" "$BROWSER_HOST" "$BULUTOS_PORT" "$REMOTE_BASE"
  log_warn 'The desktop environment includes a terminal with passwordless sudo inside the container. Do not expose it publicly without stronger protection such as a VPN or authenticated reverse proxy.'
  ask_yes_no 'Deploy Bulut OS to the remote server now?' 'no' || { log_info 'Deployment cancelled.'; return 0; }

  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  printf '%s' "$BULUTOS_PASSWORD" > "$LOCAL_TMP_DIR/bulutos-password"
  chmod 600 "$LOCAL_TMP_DIR/bulutos-password"
  write_config_file "$LOCAL_TMP_DIR/install.conf" "$REMOTE_BASE" "$BIND_ADDRESS" "$BULUTOS_PORT" "$BROWSER_HOST" "$PUID" "$PGID"
  upload_remote_payloads || { remove_remote_temp; log_error 'Could not upload installer files to the server.'; return 1; }

  config_file="\$HOME/${REMOTE_REL}/install.conf"
  password_file="\$HOME/${REMOTE_REL}/bulutos-password"
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --remote-install \"\$HOME/${REMOTE_REL}/install.conf\" \"\$HOME/${REMOTE_REL}/bulutos-password\""
  log_info 'Running package installation and Bulut OS deployment on the remote server...'
  if ! run_remote_root_command "$remote_command"; then
    remove_remote_temp
    rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
    unset BULUTOS_PASSWORD
    log_error 'Remote deployment failed. Check the server output above; existing data was not intentionally removed.'
    return 1
  fi
  remove_remote_temp
  rm -rf -- "$LOCAL_TMP_DIR"; LOCAL_TMP_DIR=''
  unset BULUTOS_PASSWORD
  log_ok 'Remote Bulut OS deployment completed.'
  printf '\n%bOpen this address in your browser:%b\n  https://%s:%s/\n' "$C_WHITE" "$C_RESET" "$BROWSER_HOST" "$BULUTOS_PORT"
  printf 'Bulut OS username: %s\nBulut OS password: the one you entered during setup.\n' "$AUTH_USER"
  log_warn 'Allow TCP port 3001 (or your selected port) in the provider firewall/security group. The container uses its own self-signed HTTPS certificate.'
}

# ----------------------------- Root operations -----------------------------
root_log() { printf '[%s] %s\n' "$1" "$2"; }
root_fail() { root_log FAIL "$*" >&2; exit 1; }

root_load_config() {
  local config_path="$1"
  [[ "$(id -u)" -eq 0 ]] || root_fail 'Internal root mode must run as root.'
  [[ -r "$config_path" ]] || root_fail "Configuration file not found: $config_path"
  # shellcheck disable=SC1090
  . "$config_path"
  : "${ENGINE:?Missing ENGINE}" "${IMAGE:?Missing IMAGE}" "${BULUTOS_PORT:?Missing BULUTOS_PORT}" \
    "${AUTH_USER:?Missing AUTH_USER}" "${TZ_VALUE:?Missing TZ_VALUE}" "${REMOTE_BASE:?Missing REMOTE_BASE}"
  CONTAINER_NAME="${CONTAINER_NAME:-bulutos}"
  BIND_ADDRESS="${BIND_ADDRESS:-0.0.0.0}"
  PUID="${PUID:-1000}"
  PGID="${PGID:-1000}"
  DESKTOP_PROFILE="${DESKTOP_PROFILE:-classic}"
  SHM_SIZE="${SHM_SIZE:-1gb}"
  [[ "$SHM_SIZE" =~ ^[0-9]+(m|g)b?$ ]] || root_fail 'Invalid shared memory size.'
  [[ "$DESKTOP_PROFILE" =~ ^(windows|macos|classic|minimal)$ ]] || root_fail 'Invalid desktop profile.'
  case "$DESKTOP_PROFILE" in
    windows) PROFILE_LABEL='Windows-inspired KDE' ;;
    macos) PROFILE_LABEL='macOS-inspired KDE' ;;
    minimal) PROFILE_LABEL='Minimal desktop' ;;
    *) PROFILE_LABEL='Classic Linux desktop' ;;
  esac
  [[ "$ENGINE" == docker || "$ENGINE" == podman ]] || root_fail 'Invalid engine in configuration.'
  [[ "$IMAGE" =~ ^lscr\.io/linuxserver/bulutos:[a-z0-9-]+$ ]] || root_fail 'Invalid official LinuxServer desktop image tag.'
  valid_port "$BULUTOS_PORT" || root_fail 'Invalid Bulut OS port.'
  [[ "$BIND_ADDRESS" == 127.0.0.1 || "$BIND_ADDRESS" == 0.0.0.0 ]] || root_fail 'Invalid bind address.'
}

root_install_firewall() {
  [[ "${OPEN_FIREWALL:-no}" == yes ]] || return 0
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi active; then
    ufw allow "${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add UFW allow rule.'
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port="${BULUTOS_PORT}/tcp" || root_log WARN 'Could not add firewalld allow rule.'
    firewall-cmd --reload || true
  else
    root_log INFO 'No active UFW/firewalld detected; configure the network firewall manually.'
  fi
}

root_deploy_from_config() {
  local config_path="$1" password_path="$2" config_owner
  root_load_config "$config_path"
  [[ -s "$password_path" ]] || root_fail 'Bulut OS password file is empty or missing.'
  check_host_resources || root_fail 'Host resource preflight failed.'
  command -v "$ENGINE" >/dev/null 2>&1 || install_engine_packages "$ENGINE" "${OS_FAMILY:-}"
  if [[ "$ENGINE" == docker ]]; then
    ensure_docker_running || root_fail 'Docker daemon is not responding or could not be started.'
  else
    podman info >/dev/null 2>&1 || root_fail 'Podman is not responding.'
  fi

  install -d -m 755 "$REMOTE_BASE" "$REMOTE_BASE/config"
  install -d -m 700 "$REMOTE_BASE/secrets"
  install -m 600 "$password_path" "$REMOTE_BASE/secrets/bulutos-password"
  chown -R "${PUID}:${PGID}" "$REMOTE_BASE/config"

  if container_exists "$ENGINE" "$CONTAINER_NAME"; then
    if [[ "${REPLACE_EXISTING:-no}" == yes ]]; then
      root_log INFO 'Replacing existing container while preserving /config...'
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
    else
      root_fail "Container $CONTAINER_NAME already exists. Stop it or choose a different name before installing."
    fi
  fi

  if port_is_busy "$BIND_ADDRESS" "$BULUTOS_PORT"; then
    root_fail "TCP port $BULUTOS_PORT on $BIND_ADDRESS is already in use."
  fi
  root_log INFO "Pulling $IMAGE..."
  "$ENGINE" pull "$IMAGE"
  root_log INFO 'Creating Bulut OS container...'
  create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID"
  install -m 600 "$config_path" "$REMOTE_BASE/bulutos.conf"
  root_install_firewall
  wait_for_bulutos "$ENGINE" "$BULUTOS_PORT" || root_fail 'Bulut OS was created but its HTTPS port did not become ready. Inspect container logs.'
  root_log OK 'Bulut OS container has been created and is responding.'
  printf 'BULUTOS_URL=https://%s:%s/\n' "${BROWSER_HOST:-localhost}" "$BULUTOS_PORT"
}

create_config_backup() {
  local backup_dir="$REMOTE_BASE/backups" archive
  [[ -d "$REMOTE_BASE/config" ]] || { log_error "Config directory not found: $REMOTE_BASE/config"; return 1; }
  root_run install -d -m 700 "$backup_dir"
  archive="$backup_dir/bulutos-config-$(date +%Y%m%d-%H%M%S)-$$-${RANDOM:-0}.tar.gz"
  log_info 'Creating a backup of persistent Bulutos configuration...'
  if ! root_run tar --numeric-owner -czf "$archive" -C "$REMOTE_BASE" config; then
    root_run rm -f "$archive"
    log_error 'Backup failed; the original configuration was not changed.'
    return 1
  fi
  root_run chmod 600 "$archive"
  log_ok "Backup created: $archive"
  log_warn 'The backup contains desktop files and personal data. Keep it private.'
}

run_bulutos_diagnostics() {
  local state='missing' secret_path="$REMOTE_BASE/secrets/bulutos-password" config_path="$REMOTE_BASE/bulutos.conf"
  printf '\n%bBULUTOS DIAGNOSTICS%b\n' "$C_BOLD" "$C_RESET"
  printf 'Host: %s | Architecture: %s\n' "$(hostname)" "$(uname -m)"
  printf 'Data path: %s\n' "$REMOTE_BASE"
  df -h "$REMOTE_BASE" 2>/dev/null || true
  if command -v "$ENGINE" >/dev/null 2>&1; then
    log_ok "$ENGINE command is installed."
    if root_run "$ENGINE" info >/dev/null 2>&1; then log_ok "$ENGINE daemon responds."; else log_error "$ENGINE daemon is not responding."; fi
    if container_exists "$ENGINE" "$CONTAINER_NAME"; then
      state="$(root_run "$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
      printf 'Container state: %s\n' "$state"
      root_run "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$" || true
      if [[ "$state" == running ]]; then
        if (exec 3<>"/dev/tcp/127.0.0.1/$BULUTOS_PORT") 2>/dev/null; then log_ok "Local TCP port $BULUTOS_PORT accepts connections."; else log_warn "Port $BULUTOS_PORT did not respond locally."; fi
      fi
    else
      log_warn 'Bulut OS container was not found.'
    fi
  else
    log_error "$ENGINE is not installed."
  fi
  root_run test -s "$secret_path" && log_ok 'Password secret exists.' || log_error 'Password secret is missing or empty.'
  root_run test -s "$config_path" && log_ok 'Installer configuration exists.' || log_warn 'Installer configuration is missing.'
  printf '\nRecent container logs:\n'
  if command -v "$ENGINE" >/dev/null 2>&1; then root_run "$ENGINE" logs --tail 60 "$CONTAINER_NAME" 2>&1 || true; fi
}

safe_update_container() {
  local rollback_name="${CONTAINER_NAME}.rollback.$(date +%s).$$" old_exists=0 old_state
  "$ENGINE" pull "$IMAGE" || root_fail 'Could not download the new desktop image; the current container was left unchanged.'
  create_config_backup || root_fail 'Automatic config backup failed; update was cancelled.'

  if [[ "$ENGINE" == podman ]]; then
    remove_podman_service
  fi
  old_state="$("$ENGINE" inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo unknown)"
  if [[ "$old_state" == running ]]; then
    "$ENGINE" stop "$CONTAINER_NAME" >/dev/null || root_fail 'Could not stop the current desktop; update cancelled.'
  fi
  if ! "$ENGINE" rename "$CONTAINER_NAME" "$rollback_name"; then
    [[ "$old_state" != running ]] || "$ENGINE" start "$CONTAINER_NAME" >/dev/null 2>&1 || true
    root_fail 'Could not stage the current container for rollback; the current desktop was restarted if it had been running.'
  fi
  old_exists=1

  if create_bulutos_container "$ENGINE" "$IMAGE" "$BULUTOS_PORT" "$BIND_ADDRESS" "$AUTH_USER" "$TZ_VALUE" "$REMOTE_BASE" "$PUID" "$PGID" \
      && wait_for_bulutos "$ENGINE" "$BULUTOS_PORT"; then
    "$ENGINE" rm -f "$rollback_name" || log_warn "Old rollback container remains as $rollback_name."
    log_ok 'Bulut OS update completed successfully.'
    return 0
  fi

  log_error 'The updated container did not start correctly. Restoring the previous container...'
  if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
  "$ENGINE" rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
  if (( old_exists )); then
    if ! "$ENGINE" rename "$rollback_name" "$CONTAINER_NAME"; then
      "$ENGINE" start "$rollback_name" >/dev/null 2>&1 || true
      root_fail "Automatic rename rollback failed. Previous container remains named $rollback_name; it was started when possible."
    fi
    if [[ "$ENGINE" == podman ]]; then
      create_podman_service || root_fail 'Previous container was restored but its Podman service could not be enabled.'
    else
      "$ENGINE" start "$CONTAINER_NAME" || root_fail 'Previous container was restored but could not be started.'
    fi
  fi
  root_fail 'Update failed. Previous container restored; config backup retained.'
}

root_manage() {
  local action="$1" config_path="$2"
  root_load_config "$config_path"
  if ! container_exists "$ENGINE" "$CONTAINER_NAME"; then
    case "$action" in
      diagnose|backup) ;;
      *) root_fail "Container $CONTAINER_NAME does not exist on this system." ;;
    esac
  fi
  case "$action" in
    status)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl --no-pager --full status bulutos-container.service || true; fi
      "$ENGINE" ps -a --filter "name=^${CONTAINER_NAME}$"
      ;;
    logs)
      "$ENGINE" logs --tail 120 "$CONTAINER_NAME"
      ;;
    restart)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl restart bulutos-container.service
      else "$ENGINE" restart "$CONTAINER_NAME"; fi
      ;;
    stop)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl stop bulutos-container.service
      else "$ENGINE" stop "$CONTAINER_NAME"; fi
      ;;
    start)
      if [[ "$ENGINE" == podman ]] && command -v systemctl >/dev/null 2>&1; then systemctl start bulutos-container.service
      else "$ENGINE" start "$CONTAINER_NAME"; fi
      ;;
    backup)
      create_config_backup
      ;;
    diagnose)
      run_bulutos_diagnostics
      ;;
    update)
      safe_update_container
      ;;
    remove)
      if [[ "$ENGINE" == podman ]]; then remove_podman_service; fi
      "$ENGINE" rm -f "$CONTAINER_NAME"
      root_log OK 'Container removed. Persistent configuration and password files were kept.'
      ;;
    *) root_fail "Unknown management action: $action" ;;
  esac
}

# ----------------------------- Management UI -------------------------------
MANAGE_ACTION=''
choose_manage_action() {
  menu_select 'BULUTOS CONTROL CENTER - choose an action:' \
    'Overview / status' \
    'View recent logs' \
    'Restart desktop' \
    'Stop desktop' \
    'Start desktop' \
    'Create a config backup' \
    'Run diagnostics and view logs' \
    'Update image (automatic backup first)' \
    'Remove container (keep personal data)' \
    'Return to main menu' || return 1
  case "$MENU_RESULT" in
    0) MANAGE_ACTION='status' ;;
    1) MANAGE_ACTION='logs' ;;
    2) MANAGE_ACTION='restart' ;;
    3) MANAGE_ACTION='stop' ;;
    4) MANAGE_ACTION='start' ;;
    5) MANAGE_ACTION='backup' ;;
    6) MANAGE_ACTION='diagnose' ;;
    7) MANAGE_ACTION='update' ;;
    8) MANAGE_ACTION='remove' ;;
    *) MANAGE_ACTION='back' ;;
  esac
}

local_manage_flow() {
  local action
  [[ -f "$REMOTE_BASE/bulutos.conf" ]] || { log_error "Local BULUTOS config was not found at $REMOTE_BASE/bulutos.conf"; return 1; }
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  root_run bash "$SCRIPT_PATH" --root-manage "$action" "$REMOTE_BASE/bulutos.conf"
}

remote_manage_flow() {
  local action remote_command remote_config
  collect_ssh_connection || return 1
  choose_manage_action || return 1
  action="$MANAGE_ACTION"
  [[ "$action" == back ]] && return 0
  if [[ "$action" == remove ]]; then
    ask_yes_no 'Remove the remote Bulut OS container? Persistent files will remain.' 'no' || return 0
  fi
  remote_config="$(ask_default 'Remote Bulut OS config file' '/opt/bulutos/bulutos.conf')" || return 1
  [[ "$remote_config" =~ ^/[A-Za-z0-9._/-]+$ && ! "$remote_config" =~ (^|/)\.\.(/|$) ]] || { log_error 'Use an absolute remote config path with only letters, numbers, dots, underscores, slashes, and hyphens; .. components are not allowed.'; return 1; }
  LOCAL_TMP_DIR="$(mktemp -d)"
  chmod 700 "$LOCAL_TMP_DIR"
  ssh_remote "umask 077; mkdir -p \"\$HOME/${REMOTE_REL}\"" </dev/null || return 1
  REMOTE_TMP_CREATED=1
  scp -P "$SSH_PORT" -o StrictHostKeyChecking=accept-new "$SCRIPT_PATH" "$SSH_TARGET:${REMOTE_REL}/bulutos.sh" || return 1
  ssh_remote "chmod 700 \"\$HOME/${REMOTE_REL}/bulutos.sh\"" </dev/null || return 1
  remote_command="bash \"\$HOME/${REMOTE_REL}/bulutos.sh\" --root-manage $action \"$remote_config\""
  run_remote_root_command "$remote_command"
  remove_remote_temp
}

# ------------------------------ Entry point ---------------------------------
show_help() {
  cat <<HELP
BULUTOS ${VERSION}

Usage:
  ./bulutos.sh                 Open the interactive installer
  ./bulutos.sh --help          Show this help
  ./bulutos.sh --version       Show version

Main features:
  - Install Bulut OS locally on Debian, Fedora, Arch Linux, and close derivatives.
  - Open the Bulut OS desktop GUI automatically in the local browser.
  - Deploy Bulut OS to another Linux server over SSH.
  - Official Alpine, Ubuntu, Debian, Fedora, and Arch Linux desktop images.
  - KDE, XFCE, MATE, i3, and Ubuntu LXQt desktop choices.
  - Windows-inspired and macOS-inspired KDE appearance presets.
  - Config backups, host resource preflight, and diagnostics.
  - Local installation binds to 127.0.0.1 only.

Note:
  Windows/macOS presets are Linux desktop appearance profiles, not Windows/macOS OS installs.
  Actual Windows/macOS machines must be provided separately and accessed with a remote desktop client.
HELP
}

main() {
  case "${1:-}" in
    --remote-install)
      [[ $# -eq 3 ]] || die 'Usage: --remote-install CONFIG_FILE PASSWORD_FILE'
      root_deploy_from_config "$2" "$3"
      return
      ;;
    --root-manage)
      [[ $# -eq 3 ]] || die 'Usage: --root-manage ACTION CONFIG_FILE'
      root_manage "$2" "$3"
      return
      ;;
    --help|-h) show_help; return ;;
    --version) printf '%s\n' "$VERSION"; return ;;
    --) shift ;;
    '') ;;
    *) die "Unknown argument: $1 (try --help)" ;;
  esac

  banner
  printf 'Choose local installation to open the desktop GUI on this computer,\n'
  printf 'or SSH deployment to install Bulut OS on a different Linux server.\n'
  printf 'The installer is one Bash file; Python and separate remote scripts are not required.\n\n'
  command -v bash >/dev/null 2>&1 || die 'Bash is required.'
  [[ -r "$SCRIPT_PATH" ]] || die 'Could not locate the running bulutos.sh file.'

  while true; do
    menu_select 'BULUTOS - DEPLOYMENT CENTER' \
      'Install on this computer  |  Open a local desktop GUI' \
      'Deploy to another server  |  SSH connection' \
      'Manage local desktop  |  Backups and diagnostics' \
      'Manage remote desktop  |  SSH connection' \
      'Exit BULUTOS' || return 1
    case "$MENU_RESULT" in
      0) install_local_flow || log_error 'Local installation did not complete.' ;;
      1) install_remote_flow || log_error 'Remote installation did not complete.' ;;
      2) local_manage_flow || log_error 'Local management action did not complete.' ;;
      3) remote_manage_flow || log_error 'Remote management action did not complete.' ;;
      4) printf 'Goodbye.\n'; return 0 ;;
    esac
    printf '\nPress Enter to return to the main menu... '
    read -r _ || true
    banner
  done
}

SCRIPT_PATH="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/$(basename -- "${BASH_SOURCE[0]}")"
main "$@"