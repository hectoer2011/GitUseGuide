# Linux 输入法：切到新程序后不用再点右下角

## 现象

每打开（或切到）一个新程序，都要先用鼠标点一下右下角输入法图标，之后 `Ctrl+Space` / `Shift` 等快捷键才能切换中英文。

这是输入法**按窗口各记一套状态**、或程序没接上输入法模块导致的。新窗口刚获得焦点时输入上下文还没激活，快捷键不会交给输入法。

## 一键检查和设置

在本仓库执行（需要 sudo 装软件包）：

```bash
bash scripts/linux-ime.sh setup   # 安装 Fcitx 5、设成全局共享、启动
bash scripts/linux-ime.sh check   # 只检查，不改配置
bash scripts/linux-ime.sh start   # 仅启动/重载当前图形会话里的输入法
```

`setup` 会：

1. 安装 Fcitx 5、拼音、GTK/Qt 前端、中文字体（已装则跳过）
2. 把 **共享输入状态** 设为 **全部**，并加入拼音
3. 写入 `GTK_IM_MODULE` / `QT_IM_MODULE` / `XMODIFIERS`（含 `/etc/environment` 和 GTK `gtk-im-module`）
4. 选择 `im-config` 为 fcitx5，加入开机自启和托盘
5. 在当前图形会话里启动 Fcitx 5

完成后，**新开程序可直接用 `Ctrl+Space` 切换中英文**，不必先点托盘。已经打开的窗口关掉再开；若图形会话里变量仍为空，注销重登一次。

兼容入口：`bash scripts/fix-linux-ime-share-state.sh` 等同于 `setup`。

## 脚本在检查什么

| 检查项 | 期望 |
| --- | --- |
| 软件包 `fcitx5` / `fcitx5-pinyin` / `im-config` | 已安装 |
| `~/.config/fcitx5/config` | `ShareInputState=All` |
| `~/.config/fcitx5/profile` | 包含 `pinyin` |
| GTK3 `gtk-im-module` | `fcitx` |
| 当前图形会话 | `fcitx5-remote --check` 成功 |

## 手动改（已有 Fcitx 5 时）

`fcitx5-configtool` → **全局选项**：

- **共享输入状态** → **全部**
- **焦点移入时重置输入状态** → **否**
- 可选：**默认激活输入法** 打开

对应配置：

```ini
[Behavior]
ShareInputState=All
ActiveByDefault=True
resetStateWhenFocusIn=No
```

## IBus / GNOME

```bash
gsettings set org.freedesktop.ibus.general use-global-engine true
gsettings set org.gnome.desktop.input-sources per-window false
```

或 `ibus-setup` → **高级** → 勾选「在所有应用程序中共享同一个输入法」。

## 还是要点一下时

1. 在图形终端执行 `echo $GTK_IM_MODULE $XMODIFIERS`，空则注销重登。
2. 不要同时跑 IBus 和 Fcitx。
3. `Ctrl+Space` 被占用时，在 Fcitx 5 里改成 `Super+Space`。
4. 搜狗等第三方输入法可换成 Fcitx 5 拼音。
