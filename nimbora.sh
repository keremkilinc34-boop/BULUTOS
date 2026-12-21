#!/usr/bin/env bash
# NIMBORA 1.1.0 - single-file Linux desktop deployer
set -Eeuo pipefail
IFS=$'\n\t'
APP=NIMBORA VERSION=1.1.0 NAME=nimbora-desktop
BLUE='\033[38;5;75m' WHITE='\033[97m' DIM='\033[2m' RESET='\033[0m'
DATA="${NIMBORA_DATA_DIR:-$HOME/.local/share/nimbora}"
say(){ printf '%b\n' "$*" >&2; }
banner(){
  clear 2>/dev/null || true
  say "${BLUE}███╗   ██╗██╗███╗   ███╗██████╗  ██████╗ ██████╗  █████╗"
  say "████╗  ██║██║████╗ ████║██╔══██╗██╔═══██╗██╔══██╗██╔══██╗"
  say "██╔██╗ ██║██║██╔████╔██║██████╔╝██║   ██║██████╔╝███████║"
  say "██║╚██╗██║██║██║╚██╔╝██║██╔══██╗██║   ██║██╔══██╗██╔══██║"
  say "██║ ╚████║██║██║ ╚═╝ ██║██████╔╝╚██████╔╝██║  ██║██║  ██║"
  say "╚═╝  ╚═══╝╚═╝╚═╝     ╚═╝╚═════╝  ╚═════╝ ╚═╝  ╚═╝╚═╝  ╚═╝${RESET}"
  say "${WHITE}              LINUX DESKTOP DEPLOYMENT${RESET}"
  say "${DIM}                     Version $VERSION${RESET}\n"
}
pause(){ read -r -p 'Press Enter to continue...' _ || true; }
menu(){
  local title="$1"; shift; local -a a=("$@"); local n=0 k
  while :; do
    printf '\033[2J\033[H' >&2; banner; say "$title\n"
    for i in "${!a[@]}"; do
      if ((i==n)); then say "${BLUE}  ▶ ${WHITE}${a[i]}${RESET}"; else say "    ${DIM}${a[i]}${RESET}"; fi
    done
    say "\n${DIM}↑/↓ to navigate · Enter to select · Number keys supported${RESET}"
    IFS= read -rsn1 k || return 1
    if [[ $k == $'\e' ]]; then read -rsn2 -t .15 k || true; case $k in '[A') n=$(( (n+${#a[@]}-1)%${#a[@]} ));; '[B') n=$(( (n+1)%${#a[@]} ));; esac
    elif [[ -z $k ]]; then printf '%s' "$n"; return
    elif [[ $k =~ ^[1-9]$ ]] && ((k<=${#a[@]})); then printf '%s' "$((k-1))"; return
    fi
  done
}
profile(){
  case "$(menu 'Choose Linux desktop image' 'Ubuntu XFCE (recommended)' 'Ubuntu KDE Plasma' 'Debian XFCE' 'Fedora XFCE' 'Arch XFCE' 'Alpine XFCE')" in
    0) IMAGE=lscr.io/linuxserver/webtop:ubuntu-xfce;; 1) IMAGE=lscr.io/linuxserver/webtop:ubuntu-kde;;
    2) IMAGE=lscr.io/linuxserver/webtop:debian-xfce;; 3) IMAGE=lscr.io/linuxserver/webtop:fedora-xfce;;
    4) IMAGE=lscr.io/linuxserver/webtop:arch-xfce;; 5) IMAGE=lscr.io/linuxserver/webtop:alpine-xfce;;
  esac
}
runtime(){
  case "$(menu 'Choose container engine' Docker Podman Back)" in 0) ENGINE=docker;; 1) ENGINE=podman;; *) return 1;; esac
}
local_install(){
  runtime || return 0
  command -v "$ENGINE" >/dev/null || { say "[FAIL] $ENGINE is not installed. Install it using your distro's official instructions."; pause; return 1; }
  "$ENGINE" info >/dev/null 2>&1 || { say "[FAIL] $ENGINE is not running or current user lacks permission."; pause; return 1; }
  profile
  read -r -p 'Desktop username [nimbora]: ' user; user=${user:-nimbora}
  [[ $user =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || { say '[FAIL] Username must be 1-32 lowercase letters, digits, underscore or hyphen.'; pause; return 1; }
  read -r -s -p 'Desktop password (12+ characters): ' pass; printf '\n'
  ((${#pass}>=12)) || { say '[FAIL] Password must be at least 12 characters.'; pause; return 1; }
  read -r -p 'Local HTTPS port [3001]: ' port; port=${port:-3001}
  [[ $port =~ ^[0-9]+$ ]] && ((port>=1024 && port<=65535)) || { say '[FAIL] Invalid port.'; pause; return 1; }
  mkdir -p "$DATA/config"; chmod 700 "$DATA" "$DATA/config"
  if "$ENGINE" container inspect "$NAME" >/dev/null 2>&1; then
    read -r -p 'Replace existing container? Persistent config is kept. [y/N] ' answer
    [[ $answer == y || $answer == Y ]] || { unset pass; return 0; }
    "$ENGINE" rm -f "$NAME" >/dev/null
  fi
  "$ENGINE" pull "$IMAGE"
  "$ENGINE" run -d --name "$NAME" --restart unless-stopped -p "127.0.0.1:$port:3001" \
    -e "PUID=$(id -u)" -e "PGID=$(id -g)" -e "TZ=${TZ:-UTC}" -e "CUSTOM_USER=$user" -e "PASSWORD=$pass" \
    -v "$DATA/config:/config" --shm-size=1gb "$IMAGE"
  unset pass
  say "[ OK ] Desktop deployed at https://localhost:$port"
  if command -v xdg-open >/dev/null; then xdg-open "https://localhost:$port" >/dev/null 2>&1 & fi
  pause
}
remote_install(){
  needssh=$(command -v ssh) || { say '[FAIL] OpenSSH client is required.'; return 1; }
  read -r -p 'Server IP or hostname: ' host
  read -r -p 'SSH username: ' account
  [[ $account =~ ^[a-zA-Z0-9._-]+$ ]] || { say '[FAIL] Invalid SSH username.'; return 1; }
  read -r -p 'SSH port [22]: ' sport; sport=${sport:-22}
  runtime || return 0; engine=$ENGINE
  profile; image=$IMAGE
  read -r -p 'Desktop username [nimbora]: ' user; user=${user:-nimbora}
  [[ $user =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || { say '[FAIL] Invalid desktop username.'; return 1; }
  read -r -p 'Remote HTTPS port [3001]: ' port; port=${port:-3001}
  [[ $port =~ ^[0-9]+$ ]] && ((port>=1024 && port<=65535)) || { say '[FAIL] Invalid port.'; return 1; }
  say '[INFO] SSH will prompt for its password/key; remote sudo may prompt separately.'
  printf -v remote_args '%q ' "$engine" "$image" "$user" "$port"
  ssh -t -p "$sport" "$account@$host" "bash -s -- $remote_args" <<'REMOTE'
set -Eeuo pipefail
engine=$1 image=$2 user=$3 port=$4
read -r -s -p 'Web desktop password (12+ characters): ' pass </dev/tty; printf '\n' >/dev/tty
((${#pass}>=12)) || { echo '[FAIL] Password too short.' >&2; exit 2; }
if ((EUID)); then sudo -v; SUDO=sudo; else SUDO=; fi
command -v "$engine" >/dev/null || { echo "[FAIL] $engine must already be installed on the server." >&2; exit 3; }
$SUDO "$engine" info >/dev/null
$SUDO mkdir -p /opt/nimbora/config; $SUDO chmod 700 /opt/nimbora /opt/nimbora/config
$SUDO "$engine" rm -f nimbora-desktop >/dev/null 2>&1 || true
$SUDO "$engine" pull "$image"
$SUDO "$engine" run -d --name nimbora-desktop --restart unless-stopped -p "127.0.0.1:$port:3001" \
  -e PUID=1000 -e PGID=1000 -e TZ=UTC -e "CUSTOM_USER=$user" -e "PASSWORD=$pass" \
  -v /opt/nimbora/config:/config --shm-size=1gb "$image"
unset pass
echo "[ OK ] NIMBORA installed on loopback. From your computer, run: ssh -N -L $port:127.0.0.1:$port -p SSH_PORT SSH_USER@SERVER"; echo "Then open https://localhost:$port"
REMOTE
  pause
}
manage(){
  runtime || return 0
  case "$(menu 'Manage local NIMBORA container' Status Logs Restart Stop Start Remove Back)" in
    0) "$ENGINE" ps -a --filter "name=^$NAME$";;
    1) "$ENGINE" logs --tail 100 "$NAME" || true;;
    2) "$ENGINE" restart "$NAME";; 3) "$ENGINE" stop "$NAME";; 4) "$ENGINE" start "$NAME";;
    5) read -r -p 'Remove container? Persistent config is kept. [y/N] ' a; [[ $a == y || $a == Y ]] && "$ENGINE" rm -f "$NAME";;
  esac
  pause
}
[[ ${1:-} == --version ]] && { echo "$APP $VERSION"; exit 0; }
[[ ${1:-} == --help ]] && { echo 'NIMBORA: run without arguments for the interactive installer.'; exit 0; }
while :; do
  case "$(menu 'MAIN MENU' 'Install on this computer' 'Install on another server (SSH)' 'Manage local desktop' 'Diagnostics' 'Exit')" in
    0) local_install || true;; 1) remote_install || true;; 2) manage;;
    3) banner; for c in bash ssh docker podman; do command -v "$c" >/dev/null && say "[ OK ] $c found" || say "[INFO] $c not found"; done; pause;;
    4) exit 0;;
  esac
done
