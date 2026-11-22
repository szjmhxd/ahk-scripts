# MiShareGesture —— 给小米妙享「跨屏协作」补上右键返回 / 中键回桌面

小米妙享桌面把手机镜像到 PC 之后，鼠标只能点、能滚，没有 scrcpy 那套「右键返回、中键回桌面」的手势。妙享其实自带 `Alt+B` / `Alt+H` / `Alt+R` 三个快捷键，但每次都要摸键盘，用起来不顺手。

这个脚本把鼠标手势翻译成那三个快捷键，不改妙享、不注入进程、不依赖 adb。

![手势映射](https://raw.githubusercontent.com/szjmhxd/ahk-scripts/main/docs/img/gesture-map.png)

## 手势表

| 操作 | 效果 |
| --- | --- |
| 右键 短按 | 返回上级 |
| 右键 按住 400ms | 最近任务 |
| 中键 短按 | 回到桌面 |
| 中键 按住 400ms | 最近任务 |

侧键（`XButton1` / `XButton2`）默认**不接管**，因为多数人的鼠标宏已经占了这两个键。想交回脚本管，把脚本里那两行的分号去掉。

## 用法

1. 装 [AutoHotkey v2.0](https://www.autohotkey.com/)（**不是 v1**）
2. 双击 `MiShareGesture.ahk`
3. 打开妙享桌面，把鼠标移到投屏画面上，右键试试

需要常驻就丢进「启动」文件夹：`Win+R` → `shell:startup` → 把脚本的快捷方式放进去。

托盘图标右键可以暂停 / 重载 / 退出。

## 妙享的快捷键设置在哪

小米电脑管家 → 工具 → 妙享桌面：

![妙享桌面设置](https://raw.githubusercontent.com/szjmhxd/ahk-scripts/main/docs/img/mishare-shortcuts.png)

三个快捷键都可以改。改了之后把脚本顶部这三行同步改掉（`!` = Alt，`^` = Ctrl，`#` = Win，`+` = Shift）：

```ahk
KEY_BACK   := "!b"     ; 返回上级
KEY_HOME   := "!h"     ; 回到桌面
KEY_RECENT := "!r"     ; 最近任务
```

## 两个必须知道的前提

**一、妙享的快捷键是窗口级的。** 妙享窗口不在前台时，发出去的 `Alt+B` 完全不响应——不是被别的程序吃了，是妙享自己只在窗口活跃时处理。脚本吞掉鼠标按键后，窗口收不到 `WM_MOUSEACTIVATE`，所以必须先 `WinActivate` 再发键。

**二、只在投屏画面内接管。** 标题栏、工具栏、被其他窗口遮住的位置都不拦，右键该弹菜单还是弹菜单。

判定逻辑：

![判定流程](https://raw.githubusercontent.com/szjmhxd/ahk-scripts/main/docs/img/gesture-flow.png)

## 为什么用长按而不是双击

双击必须把「返回」推迟到双击判定窗口结束（250ms）才敢执行，否则第一次点击就直接返回了。每次返回都多等 250ms，手感立刻发钝。

长按没有这个代价：短按零延迟返回，按住到阈值立即触发最近任务，松手不会再补一次返回。

真要双击，把顶部改成：

```ahk
RECENT_MODE := "dbl"     ; 默认 "hold"
```

## 可调参数

| 配置 | 默认 | 说明 |
| --- | --- | --- |
| `RECENT_MODE` | `"hold"` | `hold` 长按触发；`dbl` 双击触发 |
| `HOLD_MS` | `400` | 长按阈值，嫌迟钝就改小 |
| `DBL_MS` | `250` | 双击间隔窗口，仅 `dbl` 模式用 |

## 已知限制

- 妙享的窗口类名是 `kMiScreenShareMainWindow`，小版本升级后如果改了类名，脚本会失效。改脚本顶部的 `MAIN_CLASS` 即可，用 `WindowSpy` 或 AutoHotkey 自带的 `Window Spy` 查。
- 只做单指操作。捏合缩放做不到——妙享的输入协议只有单指针，详见文章。
- 投屏窗口全屏时同样生效。
