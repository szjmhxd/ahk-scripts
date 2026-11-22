#Requires AutoHotkey v2.0
#SingleInstance Force
Persistent

; ============================================================================
;  小米妙享「跨屏协作」鼠标手势补丁
;
;  右键短按 = 返回上级      右键长按 = 最近任务
;  中键短按 = 回到桌面      中键长按 = 最近任务
;
;  原理：把手势翻译成妙享自带的快捷键方案，不注入进程、不改原程序。
;  妙享这三个快捷键是「窗口级」的，只有窗口处于激活状态才响应，
;  所以脚本发键前会先把妙享窗口激活（等效于你平时用鼠标点它一下）。
;
;  快捷键在 小米电脑管家 → 工具 → 妙享桌面 里可以改，
;  改了就把下面三行同步改掉（! = Alt，^ = Ctrl，# = Win，+ = Shift）。
;
;  只在光标位于投屏画面内时生效；标题栏、工具栏、被其他窗口遮住时不接管。
; ============================================================================

KEY_BACK   := "!b"     ; 返回上级
KEY_HOME   := "!h"     ; 回到桌面
KEY_RECENT := "!r"     ; 最近任务

; 最近任务的触发方式：
;   "hold" = 长按触发（默认，短按动作零延迟）
;   "dbl"  = 双击触发（短按动作要等 DBL_MS 才出手，返回会变慢）
RECENT_MODE := "hold"
HOLD_MS := 400         ; 长按判定阈值（毫秒），嫌慢就调小
DBL_MS  := 250         ; 双击间隔窗口（毫秒），仅 dbl 模式用

MAIN_CLASS   := "kMiScreenShareMainWindow"   ; 妙享主窗口类名
CHILD_PREFIX := "kMiChild"                   ; 画面子窗口类名前缀
SHARED_CLASS := "kMiChildSharedWindow"       ; 投屏画面层

; ---------------------------------------------------------------- 鼠标映射
; 侧键（XButton1/XButton2）已被鼠标宏占用，这里不接管。
; 想让脚本接管，把下面两行前面的分号去掉：
;   XButton1::Fire(KEY_BACK)
;   XButton2::Fire(KEY_RECENT)

#HotIf OverMirror()
RButton::PressOrHold(KEY_BACK, KEY_RECENT)
MButton::PressOrHold(KEY_HOME, KEY_RECENT)
#HotIf

; ---------------------------------------------------------------- 手势判定
PressOrHold(shortKey, longKey) {
    global RECENT_MODE, HOLD_MS, DBL_MS
    btn := A_ThisHotkey
    ; 按下那一刻就被吞掉了，这里靠物理按键状态自己计时

    if (RECENT_MODE = "dbl") {
        KeyWait btn
        t0 := A_TickCount
        while (A_TickCount - t0 < DBL_MS) {
            if GetKeyState(btn, "P") {
                KeyWait btn
                Fire(longKey)
                return
            }
            Sleep 10
        }
        Fire(shortKey)
        return
    }

    t0 := A_TickCount
    while GetKeyState(btn, "P") {
        if (A_TickCount - t0 >= HOLD_MS) {
            Fire(longKey)      ; 到阈值立刻出手，不等松手
            KeyWait btn
            return
        }
        Sleep 10
    }
    Fire(shortKey)
}

; ---------------------------------------------------------------- 核心逻辑
Fire(key) {
    global MAIN_CLASS
    h := WinExist("ahk_class " MAIN_CLASS)
    if !h
        return
    EnsureActive(h)
    Send(key)
}

EnsureActive(h) {
    if WinActive("ahk_id " h)
        return
    ; 鼠标按键被吞掉了，窗口收不到 WM_MOUSEACTIVATE，得手动激活
    WinActivate "ahk_id " h
    if WinWaitActive("ahk_id " h, , 0.25)
        return
    ; 前台锁兜底：挂到当前前台线程上再抢
    fg := DllCall("GetForegroundWindow", "Ptr")
    tidFg := DllCall("GetWindowThreadProcessId", "Ptr", fg, "Ptr", 0, "UInt")
    tidMe := DllCall("GetCurrentThreadId", "UInt")
    DllCall("AttachThreadInput", "UInt", tidFg, "UInt", tidMe, "Int", 1)
    DllCall("SetForegroundWindow", "Ptr", h)
    DllCall("AttachThreadInput", "UInt", tidFg, "UInt", tidMe, "Int", 0)
    Sleep 30
}

; 光标是否在投屏画面上
OverMirror() {
    global MAIN_CLASS, CHILD_PREFIX
    MouseGetPos(&mx, &my, &hwnd, &ctrl)
    if (ClassName(hwnd) != MAIN_CLASS)     ; 被别的窗口遮住 / 在妙享窗口外
        return false
    if (SubStr(ctrl, 1, StrLen(CHILD_PREFIX)) = CHILD_PREFIX)
        return true
    return InSharedRect(hwnd, mx, my)      ; 兜底：按画面矩形判断
}

InSharedRect(hMain, x, y) {
    global SHARED_CLASS
    hChild := DllCall("FindWindowExW", "Ptr", hMain, "Ptr", 0, "Str", SHARED_CLASS, "Ptr", 0, "Ptr")
    if !hChild
        return false
    r := Buffer(16, 0)
    DllCall("GetWindowRect", "Ptr", hChild, "Ptr", r)
    left := NumGet(r, 0, "Int"), top := NumGet(r, 4, "Int")
    right := NumGet(r, 8, "Int"), bottom := NumGet(r, 12, "Int")
    return (x >= left && x < right && y >= top && y < bottom)
}

ClassName(h) {
    buf := Buffer(256, 0)
    DllCall("GetClassNameW", "Ptr", h, "Ptr", buf, "Int", 128)
    return StrGet(buf, "UTF-16")
}

; ---------------------------------------------------------------- 托盘菜单
Paused := false

A_TrayMenu.Delete()
A_TrayMenu.Add("启用/暂停", (*) => TogglePause())
A_TrayMenu.Add("重载脚本", (*) => Reload())
A_TrayMenu.Add()
A_TrayMenu.Add("退出", (*) => ExitApp())

TogglePause() {
    global Paused
    Paused := !Paused
    Suspend(Paused)
    A_TrayMenu.ToggleCheck("启用/暂停")
    TrayTip(Paused ? "鼠标手势已暂停" : "鼠标手势已启用", "小米妙享")
}

TrayTip("妙享鼠标手势：右键返回 / 右键长按最近任务 / 中键桌面", "小米妙享")
