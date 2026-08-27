# Linux 输入法：切到新程序后不用再点右下角

## 现象

每打开（或切到）一个新程序，都要先用鼠标点一下右下角输入法图标，之后 `Ctrl+Space` / `Shift` 等快捷键才能切换中英文。

这是输入法**按窗口各记一套状态**导致的：新窗口刚获得焦点时，输入法还没激活，快捷键不会交给输入法，点托盘等于手动激活该窗口的输入上下文。

目标：输入法状态在所有程序间共享，切窗口后快捷键立刻可用。

## 先确认用的是哪套输入法

终端执行：

```bash
echo "GTK_IM_MODULE=$GTK_IM_MODULE QT_IM_MODULE=$QT_IM_MODULE XMODIFIERS=$XMODIFIERS"
pgrep -a fcitx5; pgrep -a fcitx; pgrep -a ibus-daemon
```

也可以直接跑仓库里的脚本（会检测并尽量改好）：

```bash
bash scripts/fix-linux-ime-share-state.sh
```

| 进程 | 输入法框架 |
| --- | --- |
| `fcitx5` | Fcitx 5（目前最常见） |
| `fcitx` 且没有 `fcitx5` | Fcitx 4 |
| `ibus-daemon` | IBus（Ubuntu / GNOME 默认） |

如果同时出现两套（例如 IBus 和 Fcitx 都在跑），先只保留一套，否则快捷键会互相抢。

---

## 方案一：Fcitx 5（优先按这个改）

### 图形界面

1. 打开 `fcitx5-configtool`（或右下角输入法图标 → 配置）。
2. **全局选项**：
   - **共享输入状态** → **全部**（不要用「不共享」）。
   - **焦点移入时重置输入状态** → **否**（若有此项）。
   - 可选：**默认激活输入法** 打开（新窗口一进来就能切中英文）。
3. **应用** 后无需点托盘；若仍不行，注销再登录。

对应配置文件 `~/.config/fcitx5/config`：

```ini
[Behavior]
ShareInputState=All
ActiveByDefault=True
resetStateWhenFocusIn=No
```

改完后重载：

```bash
fcitx5-remote -r 2>/dev/null || (killall fcitx5; fcitx5 -d)
```

### 环境变量（必须在会话里生效）

`GTK_IM_MODULE` / `QT_IM_MODULE` / `XMODIFIERS` 若为空，程序不会把按键交给输入法，表现就是「要点一下托盘才活」。

写入 `~/.pam_environment` 或 `/etc/environment`（改完**必须重新登录**）：

```bash
GTK_IM_MODULE=fcitx
QT_IM_MODULE=fcitx
XMODIFIERS=@im=fcitx
SDL_IM_MODULE=fcitx
```

Wayland 上的 GTK/Qt 程序一般走 text-input 协议，这几项主要照顾 X11 / XWayland。

用 `im-config` 的发行版也可以：

```bash
im-config -n fcitx5
```

然后注销重登。

---

## 方案二：IBus

```bash
ibus-setup
```

**高级** 里勾选：

- **在所有应用程序中共享同一个输入法**

命令行等价配置：

```bash
gsettings set org.freedesktop.ibus.general use-global-engine true
gsettings set org.gnome.desktop.input-sources per-window false
```

环境变量：

```bash
GTK_IM_MODULE=ibus
QT_IM_MODULE=ibus
XMODIFIERS=@im=ibus
```

并保证会话里有 `ibus-daemon -drx`（多数桌面会自动拉起）。

---

## 方案三：桌面自带「按窗口切换输入源」

GNOME / 部分 Ubuntu 还会另做一层键盘布局，和 Fcitx/IBus 叠在一起。

- GNOME：**设置 → 键盘 → 输入源**，不要开启「允许每个窗口使用不同的输入源」。
- 命令：`gsettings set org.gnome.desktop.input-sources per-window false`

KDE Plasma：**系统设置 → 输入法**，关闭按窗口记忆；Wayland 下应让 KWin 启动 Fcitx 5（虚拟键盘选 Fcitx 5）。

XFCE：面板上如果同时有「键盘布局」插件和 Fcitx/IBus 托盘，只留输入法托盘，布局只保留一种（例如 `us`），中英文交给输入法切换。

---

## 还是要点一下时

1. **环境变量没进图形会话**  
   在 *图形界面里* 的终端执行 `echo $GTK_IM_MODULE $XMODIFIERS`，不要只在 SSH 里看。空的就按上面写变量并重新登录。

2. **快捷键被窗口管理器抢走**  
   把切换中英文改成 `Super+Space` 或 `Ctrl+Shift`，避开终端/IDE 占用的 `Ctrl+Space`。

3. **搜狗等第三方输入法**  
   老版本常有「新窗口要点图标」的问题。能换就换成 Fcitx 5 + 拼音（`fcitx5-chinese-addons`）或 Rime。

4. **Wayland 合成器焦点 bug**  
   Hyprland / 部分 KWin 版本在切窗口后会把输入法误判为 deactivate，表现同样是要点托盘。升级合成器和 fcitx5；KDE Wayland 必须由 KWin 拉起 Fcitx 5。

5. **Electron / VS Code / Chrome**  
   确认程序也继承了上述环境变量（从菜单启动而不是自己写死的 `.desktop`）。必要时在 `.desktop` 的 `Exec=` 前加上 `env GTK_IM_MODULE=fcitx QT_IM_MODULE=fcitx XMODIFIERS=@im=fcitx`。

诊断：

```bash
fcitx5-diagnose    # Fcitx 5
ibus read-config   # IBus
```

`fcitx5-diagnose` 里若出现 `GTK_IM_MODULE` 未设置、或前端没有 Input Context，就是程序没接上输入法。
