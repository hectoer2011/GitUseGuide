#!/usr/bin/env bash
# Make Chinese/English IME hotkeys work in newly focused apps
# without first clicking the tray icon.
set -euo pipefail

log() { printf '%s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*" >&2; }

has_cmd() { command -v "$1" >/dev/null 2>&1; }

running() { pgrep -x "$1" >/dev/null 2>&1; }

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
text = Path(path).read_text(encoding="utf-8")
lines = text.splitlines()
out = []
in_section = False
found_section = False
found_key = False
i = 0
while i < len(lines):
    line = lines[i]
    stripped = line.strip()
    if stripped.startswith("[") and stripped.endswith("]"):
        if in_section and not found_key:
            out.append(f"{key}={value}")
            found_key = True
        in_section = stripped[1:-1] == section
        if in_section:
            found_section = True
        out.append(line)
        i += 1
        continue
    if in_section and stripped.startswith(f"{key}=") and not stripped.startswith("#"):
        out.append(f"{key}={value}")
        found_key = True
        i += 1
        continue
    out.append(line)
    i += 1
if in_section and not found_key:
    out.append(f"{key}={value}")
    found_key = True
if not found_section:
    if out and out[-1] != "":
        out.append("")
    out.append(f"[{section}]")
    out.append(f"{key}={value}")
Path(path).write_text("\n".join(out) + "\n", encoding="utf-8")
PY
}

ensure_env_file() {
  local file="$1"
  shift
  mkdir -p "$(dirname "$file")"
  touch "$file"
  local key value
  for pair in "$@"; do
    key="${pair%%=*}"
    value="${pair#*=}"
    if grep -qE "^export ${key}=" "$file" 2>/dev/null || grep -qE "^${key}=" "$file"; then
      sed -i -E "s|^export ${key}=.*|export ${key}=${value}|" "$file" 2>/dev/null || true
      sed -i -E "s|^${key}=.*|${key}=${value}|" "$file"
    else
      printf '%s=%s\n' "$key" "$value" >>"$file"
    fi
  done
}

log "=== 当前会话 ==="
log "GTK_IM_MODULE=${GTK_IM_MODULE:-<空>}"
log "QT_IM_MODULE=${QT_IM_MODULE:-<空>}"
log "XMODIFIERS=${XMODIFIERS:-<空>}"
log "XDG_CURRENT_DESKTOP=${XDG_CURRENT_DESKTOP:-<空>}"
log "XDG_SESSION_TYPE=${XDG_SESSION_TYPE:-<空>}"
log

fcitx5_on=false
fcitx4_on=false
ibus_on=false
running fcitx5 && fcitx5_on=true
running fcitx && [[ "$fcitx5_on" == false ]] && fcitx4_on=true
running ibus-daemon && ibus_on=true

if [[ "$fcitx5_on" == false && "$fcitx4_on" == false && "$ibus_on" == false ]]; then
  if has_cmd fcitx5; then
    log "未发现正在运行的输入法进程，但已安装 fcitx5。"
  elif has_cmd ibus-daemon; then
    log "未发现正在运行的输入法进程，但已安装 ibus。"
  else
    warn "当前环境没有检测到 fcitx5 / fcitx / ibus。"
    warn "请先安装一套输入法，例如："
    warn "  Debian/Ubuntu: sudo apt install fcitx5 fcitx5-chinese-addons fcitx5-config-qt im-config"
    warn "然后执行: im-config -n fcitx5 并重新登录。"
    exit 1
  fi
fi

if { $fcitx5_on || has_cmd fcitx5; } && { $ibus_on || has_cmd ibus-daemon; }; then
  if $fcitx5_on && $ibus_on; then
    warn "fcitx5 和 ibus-daemon 同时在跑，快捷键容易失效。建议只保留一套。"
  fi
fi

changed=false

if has_cmd fcitx5 || $fcitx5_on; then
  log "=== 配置 Fcitx 5：全局共享输入状态 ==="
  cfg="${HOME}/.config/fcitx5/config"
  upsert_ini "$cfg" "Behavior" "ShareInputState" "All"
  upsert_ini "$cfg" "Behavior" "ActiveByDefault" "True"
  upsert_ini "$cfg" "Behavior" "resetStateWhenFocusIn" "No"
  log "已写入 $cfg"
  if has_cmd fcitx5-remote && $fcitx5_on; then
    fcitx5-remote -r || true
    log "已请求 fcitx5 重载配置。"
  fi
  ensure_env_file "${HOME}/.pam_environment" \
    "GTK_IM_MODULE=fcitx" \
    "QT_IM_MODULE=fcitx" \
    "XMODIFIERS=@im=fcitx" \
    "SDL_IM_MODULE=fcitx"
  mkdir -p "${HOME}/.config/environment.d"
  ensure_env_file "${HOME}/.config/environment.d/99-fcitx5.conf" \
    "GTK_IM_MODULE=fcitx" \
    "QT_IM_MODULE=fcitx" \
    "XMODIFIERS=@im=fcitx" \
    "SDL_IM_MODULE=fcitx"
  if has_cmd im-config; then
    im-config -n fcitx5 || true
  fi
  changed=true
fi

if has_cmd fcitx && ! has_cmd fcitx5; then
  log "=== 配置 Fcitx 4 ==="
  warn "请在 fcitx-configtool → 全局设置 中打开「共享输入状态」。"
  ensure_env_file "${HOME}/.pam_environment" \
    "GTK_IM_MODULE=fcitx" \
    "QT_IM_MODULE=fcitx" \
    "XMODIFIERS=@im=fcitx"
  changed=true
fi

if has_cmd gsettings; then
  if gsettings list-keys org.freedesktop.ibus.general >/dev/null 2>&1; then
    log "=== 配置 IBus：所有程序共用同一输入法 ==="
    gsettings set org.freedesktop.ibus.general use-global-engine true || true
    log "org.freedesktop.ibus.general use-global-engine = true"
    if $ibus_on && ! has_cmd fcitx5; then
      ensure_env_file "${HOME}/.pam_environment" \
        "GTK_IM_MODULE=ibus" \
        "QT_IM_MODULE=ibus" \
        "XMODIFIERS=@im=ibus"
    fi
    changed=true
  fi
  if gsettings list-keys org.gnome.desktop.input-sources >/dev/null 2>&1; then
    gsettings set org.gnome.desktop.input-sources per-window false || true
    log "org.gnome.desktop.input-sources per-window = false"
    changed=true
  fi
fi

if [[ "$changed" == false ]]; then
  warn "没有找到可写的输入法配置。请按 linux-ime.md 手动设置。"
  exit 1
fi

log
log "完成。新开的图形程序会读到更新后的环境变量；当前已打开的程序请关闭再开。"
log "若图形会话里 echo \$GTK_IM_MODULE 仍为空，请注销后重新登录。"
