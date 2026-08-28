#!/usr/bin/env bash
# Check, install, and configure Fcitx 5 so Chinese/English hotkeys work
# in newly focused apps without clicking the tray icon first.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: linux-ime.sh [setup|check|start]

  setup  Install Fcitx 5 (if needed), share input state globally, start it
  check  Report whether IME is installed and correctly configured
  start  Start/restart Fcitx 5 in the current graphical session
EOF
}

log() { printf '%s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*" >&2; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
has_cmd() { command -v "$1" >/dev/null 2>&1; }
running() { pgrep -u "$(id -u)" -x "$1" >/dev/null 2>&1; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PACKAGES=(
  fcitx5
  fcitx5-pinyin
  fcitx5-chinese-addons
  fcitx5-frontend-gtk3
  fcitx5-frontend-gtk4
  fcitx5-frontend-qt5
  fcitx5-frontend-qt6
  fcitx5-config-qt
  im-config
  fonts-noto-cjk
)

sudo_run() {
  if [[ "$(id -u)" -eq 0 ]]; then
    "$@"
  elif has_cmd sudo && sudo -n true 2>/dev/null; then
    sudo "$@"
  else
    die "Need root/sudo to run: $*"
  fi
}

detect_gui_env() {
  local session_pid bus_file
  session_pid="$(pgrep -u "$(id -u)" -n xfce4-session 2>/dev/null || true)"
  if [[ -z "${DISPLAY:-}" ]]; then
    if [[ -n "$session_pid" ]]; then
      DISPLAY="$(tr '\0' '\n' < "/proc/${session_pid}/environ" | awk -F= '/^DISPLAY=/{print $2; exit}')"
    elif [[ -S /tmp/.X11-unix/X1 ]]; then
      DISPLAY=:1
    fi
  fi
  export DISPLAY="${DISPLAY:-}"
  if [[ -z "${XAUTHORITY:-}" && -f "${HOME}/.Xauthority" ]]; then
    export XAUTHORITY="${HOME}/.Xauthority"
  fi
  if [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" || "${DBUS_SESSION_BUS_ADDRESS}" == autolaunch: ]]; then
    bus_file="$(ls -1 "${HOME}/.dbus/session-bus/"*"${DISPLAY#:}" 2>/dev/null | head -n1 || true)"
    if [[ -n "$bus_file" ]]; then
      # shellcheck disable=SC1090
      DBUS_SESSION_BUS_ADDRESS="$(. "$bus_file" >/dev/null; printf '%s' "${DBUS_SESSION_BUS_ADDRESS:-}")"
    fi
  fi
  export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-}"
  if [[ -d /run/user/$(id -u) ]]; then
    export XDG_RUNTIME_DIR="/run/user/$(id -u)"
  else
    sudo_run mkdir -p "/run/user/$(id -u)"
    sudo_run chown "$(id -u):$(id -g)" "/run/user/$(id -u)"
    sudo_run chmod 700 "/run/user/$(id -u)"
    export XDG_RUNTIME_DIR="/run/user/$(id -u)"
  fi
}

ensure_runtime_dir() {
  local dir="/run/user/$(id -u)"
  if [[ ! -d "$dir" ]]; then
    sudo_run mkdir -p "$dir"
    sudo_run chown "$(id -u):$(id -g)" "$dir"
    sudo_run chmod 700 "$dir"
  fi
  export XDG_RUNTIME_DIR="$dir"
}

upsert_kv_file() {
  local file="$1" key="$2" value="$3"
  local tmp
  mkdir -p "$(dirname "$file")"
  touch "$file"
  tmp="$(mktemp)"
  awk -v key="$key" -v value="$value" '
    BEGIN { done=0 }
    $0 ~ "^" key "=" { print key "=" value; done=1; next }
    { print }
    END { if (!done) print key "=" value }
  ' "$file" >"$tmp"
  cat "$tmp" >"$file"
  rm -f "$tmp"
}

upsert_ini() {
  local file="$1" section="$2" key="$3" value="$4"
  mkdir -p "$(dirname "$file")"
  if [[ ! -f "$file" ]]; then
    printf '[%s]\n%s=%s\n' "$section" "$key" "$value" >"$file"
    return
  fi
  python3 - "$file" "$section" "$key" "$value" <<'PY'
import sys
from pathlib import Path

path, section, key, value = sys.argv[1:]
lines = Path(path).read_text(encoding="utf-8").splitlines()
out = []
in_section = False
found_section = False
found_key = False
for line in lines:
    stripped = line.strip()
    if stripped.startswith("[") and stripped.endswith("]"):
        if in_section and not found_key:
            out.append(f"{key}={value}")
            found_key = True
        in_section = stripped[1:-1] == section
        if in_section:
            found_section = True
        out.append(line)
        continue
    if in_section and stripped.startswith(f"{key}=") and not stripped.startswith("#"):
        out.append(f"{key}={value}")
        found_key = True
        continue
    out.append(line)
if in_section and not found_key:
    out.append(f"{key}={value}")
if not found_section:
    if out and out[-1] != "":
        out.append("")
    out.append(f"[{section}]")
    out.append(f"{key}={value}")
Path(path).write_text("\n".join(out) + "\n", encoding="utf-8")
PY
}

install_packages() {
  local missing=() pkg
  for pkg in "${PACKAGES[@]}"; do
    dpkg -s "$pkg" >/dev/null 2>&1 || missing+=("$pkg")
  done
  if [[ ${#missing[@]} -eq 0 ]]; then
    log "Packages already installed."
    return
  fi
  log "Installing: ${missing[*]}"
  sudo_run apt-get update -qq
  sudo_run env DEBIAN_FRONTEND=noninteractive apt-get install -y "${missing[@]}"
}

write_gtk_im_module() {
  upsert_ini "${HOME}/.config/gtk-3.0/settings.ini" Settings gtk-im-module fcitx
  upsert_ini "${HOME}/.config/gtk-4.0/settings.ini" Settings gtk-im-module fcitx
}

write_env_files() {
  local pair key value
  for pair in \
    "GTK_IM_MODULE=fcitx" \
    "QT_IM_MODULE=fcitx" \
    "XMODIFIERS=@im=fcitx" \
    "SDL_IM_MODULE=fcitx" \
    "INPUT_METHOD=fcitx"; do
    key="${pair%%=*}"
    value="${pair#*=}"
    upsert_kv_file "${HOME}/.pam_environment" "$key" "$value"
    mkdir -p "${HOME}/.config/environment.d"
    upsert_kv_file "${HOME}/.config/environment.d/99-fcitx5.conf" "$key" "$value"
    if sudo_run test -w /etc/environment || sudo_run test -f /etc/environment; then
      sudo_run bash -c "$(declare -f upsert_kv_file); upsert_kv_file /etc/environment '$key' '$value'"
    fi
  done
  cat >"${HOME}/.xprofile" <<'EOF'
export GTK_IM_MODULE=fcitx
export QT_IM_MODULE=fcitx
export XMODIFIERS=@im=fcitx
export SDL_IM_MODULE=fcitx
export INPUT_METHOD=fcitx
EOF
  cp "${HOME}/.xprofile" "${HOME}/.xsessionrc"
  sudo_run tee /etc/profile.d/fcitx5-im.sh >/dev/null <<'EOF'
export GTK_IM_MODULE=fcitx
export QT_IM_MODULE=fcitx
export XMODIFIERS=@im=fcitx
export SDL_IM_MODULE=fcitx
export INPUT_METHOD=fcitx
EOF
  sudo_run chmod 644 /etc/profile.d/fcitx5-im.sh
}

select_im_config() {
  if has_cmd im-config; then
    im-config -n fcitx5 || true
  fi
}

write_fcitx_config_files() {
  mkdir -p "${HOME}/.config/fcitx5/conf"
  cat >"${HOME}/.config/fcitx5/profile" <<'EOF'
[Groups/0]
Name=Default
Default Layout=us
DefaultIM=pinyin

[Groups/0/Items/0]
Name=keyboard-us
Layout=

[Groups/0/Items/1]
Name=pinyin
Layout=

[GroupOrder]
0=Default
EOF
  cat >"${HOME}/.config/fcitx5/config" <<'EOF'
[Hotkey]
TriggerKeys=Control+space
EnumerateWithTriggerKeys=True

[Behavior]
ActiveByDefault=True
ShareInputState=All
resetStateWhenFocusIn=No
PreeditEnabledByDefault=True
ShowInputMethodInformation=True
EOF
}

stop_fcitx() {
  if has_cmd fcitx5-remote && [[ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]]; then
    fcitx5-remote -e >/dev/null 2>&1 || true
  fi
  killall -u "$(id -un)" fcitx5 >/dev/null 2>&1 || true
  local i
  for i in $(seq 1 25); do
    running fcitx5 || return 0
    sleep 0.2
  done
  killall -9 -u "$(id -un)" fcitx5 >/dev/null 2>&1 || true
}

start_fcitx() {
  detect_gui_env
  ensure_runtime_dir
  [[ -n "${DISPLAY:-}" ]] || die "No DISPLAY; cannot start Fcitx 5."
  export GTK_IM_MODULE=fcitx QT_IM_MODULE=fcitx XMODIFIERS=@im=fcitx SDL_IM_MODULE=fcitx INPUT_METHOD=fcitx
  if running fcitx5; then
    if has_cmd gdbus; then
      gdbus call --session --dest org.fcitx.Fcitx5 --object-path /controller \
        --method org.fcitx.Fcitx.Controller1.SetInputMethodGroupInfo \
        Default us "[('keyboard-us', ''), ('pinyin', '')]" >/dev/null 2>&1 || true
      gdbus call --session --dest org.fcitx.Fcitx5 --object-path /controller \
        --method org.fcitx.Fcitx.Controller1.SetCurrentIM pinyin >/dev/null 2>&1 || true
      fcitx5-remote -r >/dev/null 2>&1 || true
      return 0
    fi
  fi
  stop_fcitx
  write_fcitx_config_files
  nohup fcitx5 -d >/tmp/fcitx5.log 2>&1 || fcitx5 -d
  local i
  for i in $(seq 1 20); do
    if has_cmd fcitx5-remote && fcitx5-remote --check >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.25
  done
  warn "Fcitx 5 started but fcitx5-remote --check did not succeed yet."
}

ensure_autostart() {
  mkdir -p "${HOME}/.config/autostart"
  cat >"${HOME}/.config/autostart/fcitx5.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Fcitx 5
Comment=Start Fcitx 5 input method
Exec=/usr/bin/fcitx5
Icon=fcitx
Terminal=false
StartupNotify=false
X-GNOME-AutoRestart=false
X-XFCE-Autostart-Override=true
EOF
}

ensure_xfce_systray() {
  detect_gui_env
  has_cmd xfconf-query || return 0
  [[ -n "${DISPLAY:-}" ]] || return 0
  if xfconf-query -c xfce4-panel -l -v 2>/dev/null | awk '$2=="systray"{found=1} END{exit !found}'; then
    log "XFCE systray plugin already present."
    return 0
  fi
  local next_id
  next_id="$(xfconf-query -c xfce4-panel -l 2>/dev/null | sed -n 's|.*/plugins/plugin-\([0-9]\+\)$|\1|p' | sort -n | tail -n1)"
  next_id="${next_id:-5}"
  next_id=$((next_id + 1))
  xfconf-query -c xfce4-panel -np "/plugins/plugin-${next_id}" -t string -s systray
  local ids=()
  mapfile -t ids < <(xfconf-query -c xfce4-panel -p /panels/panel-1/plugin-ids 2>/dev/null | awk '/^[0-9]+$/{print}')
  if [[ ${#ids[@]} -eq 0 ]]; then
    ids=(1 2 3 4 5)
  fi
  local args=(-c xfce4-panel -p /panels/panel-1/plugin-ids) id
  for id in "${ids[@]}" "$next_id"; do
    args+=(-t int -s "$id")
  done
  xfconf-query "${args[@]}"
  xfce4-panel -r >/dev/null 2>&1 || true
  log "Added XFCE systray plugin-${next_id}."
}

inject_live_session_env() {
  detect_gui_env
  [[ -n "${DISPLAY:-}" ]] || return 0
  export GTK_IM_MODULE=fcitx QT_IM_MODULE=fcitx XMODIFIERS=@im=fcitx SDL_IM_MODULE=fcitx INPUT_METHOD=fcitx
  if has_cmd dbus-update-activation-environment; then
    dbus-update-activation-environment GTK_IM_MODULE QT_IM_MODULE XMODIFIERS SDL_IM_MODULE INPUT_METHOD DISPLAY XAUTHORITY 2>/dev/null || true
  fi
}

check_status() {
  local rc=0
  log "=== 检查 Linux 输入法 ==="
  log "DISPLAY=${DISPLAY:-<空>} GTK_IM_MODULE=${GTK_IM_MODULE:-<空>} XMODIFIERS=${XMODIFIERS:-<空>}"
  local pkg
  for pkg in fcitx5 fcitx5-pinyin im-config; do
    if dpkg -s "$pkg" >/dev/null 2>&1; then
      log "OK  已安装 $pkg"
    else
      warn "缺少软件包 $pkg"
      rc=1
    fi
  done
  if grep -q '^ShareInputState=All' "${HOME}/.config/fcitx5/config" 2>/dev/null; then
    log "OK  ShareInputState=All"
  else
    warn "未设置 ShareInputState=All"
    rc=1
  fi
  if grep -q '^Name=pinyin$' "${HOME}/.config/fcitx5/profile" 2>/dev/null; then
    log "OK  输入法组包含 pinyin"
  else
    warn "profile 中没有 pinyin"
    rc=1
  fi
  if grep -q '^gtk-im-module=fcitx' "${HOME}/.config/gtk-3.0/settings.ini" 2>/dev/null; then
    log "OK  GTK3 gtk-im-module=fcitx"
  else
    warn "GTK3 未设置 gtk-im-module=fcitx"
    rc=1
  fi
  detect_gui_env || true
  if [[ -n "${DISPLAY:-}" ]] && has_cmd fcitx5-remote; then
    if fcitx5-remote --check >/dev/null 2>&1; then
      log "OK  fcitx5 正在运行  IM=$(fcitx5-remote -n 2>/dev/null || true)  state=$(fcitx5-remote 2>/dev/null || true)"
    else
      warn "fcitx5 未在当前图形会话中运行"
      rc=1
    fi
  fi
  return "$rc"
}

cmd_setup() {
  ensure_runtime_dir
  install_packages
  write_env_files
  write_gtk_im_module
  select_im_config
  detect_gui_env || true
  stop_fcitx
  write_fcitx_config_files
  ensure_autostart
  if has_cmd gsettings; then
    gsettings set org.gnome.desktop.input-sources per-window false >/dev/null 2>&1 || true
  fi
  inject_live_session_env
  if [[ -n "${DISPLAY:-}" ]]; then
    ensure_xfce_systray
    start_fcitx
  else
    log "无 DISPLAY，已写入配置，下次图形登录时自动启动。"
  fi
  log
  if check_status; then
    log
    log "完成：新开程序可直接用 Ctrl+Space 切换中英文，不必先点右下角托盘。"
    log "已打开的窗口请关掉再开。若仍无效，注销后重新登录。"
  else
    die "设置后检查未通过。"
  fi
}

cmd_start() {
  detect_gui_env
  write_fcitx_config_files
  inject_live_session_env
  start_fcitx
  check_status
}

main() {
  local cmd="${1:-setup}"
  case "$cmd" in
    setup|install|fix) cmd_setup ;;
    check|status) check_status ;;
    start|restart) cmd_start ;;
    -h|--help|help) usage ;;
    *) usage >&2; exit 2 ;;
  esac
}

main "$@"
