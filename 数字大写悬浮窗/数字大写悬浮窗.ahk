#Requires AutoHotkey v2.0
#SingleInstance Force
; ==========================================================
;  复制数字 -> 悬浮窗（三段式显示）
;    ① 数字行: 按「万进」分组, 每 4 位一个逗号, 如 9,8765,4321.123
;       逗号上方用金色小字标出该位段的单位(亿 / 万 / 万亿 ...),
;       最高一组上方标出它的实际量级, 如 1234567890 -> 12亿
;    ② 大写行: 中文金额大写, 元 / 角 / 分 / 厘, 用「元」不用「圆」
;  场景：报销 / 合同 / 发票核对时, 快速确认金额大写是否正确
;  依赖：AutoHotkey v2.0 以上 (v1 不适用)
;
;  用法：双击运行 -> 复制纯数字 -> 浮窗显示
;        只认「整段都是数字」: 除数字外仅允许 空白 / 中英文逗号句点顿号 /
;        各类中英文括号 ()（）[]【】{}「」《》 / 货币符号 ¥￥$ / 结尾的 元圆块整%
;        夹了任何字母、汉字、斜杠、竖线等 -> 不弹窗(避免给序列号、命令、路径瞎认数)
;        Ctrl+Alt+N  手动转换当前剪贴板内容
;        Ctrl+Alt+M  暂停 / 恢复自动监听
;        鼠标左键点浮窗任意位置  关闭（点下去不会穿透到下面的窗口）
;        Esc                     关闭
; ==========================================================

; anchor: auto = 光标优先, 其次鼠标(同屏时), 最后前台窗口; 也可固定 "mouse"
; 注意: 对象字面量内部不能写行尾 ; 注释, 否则解析报 Illegal character
CFG := {
    fontUnit  : 10,
    fontNum   : 20,
    fontMoney : 17,
    padX      : 20,
    topPad    : 10,
    unitRowH  : 19,
    numH      : 36,
    monH      : 32,
    gap       : 2,
    bottomPad : 8,
    autoHideMs: 8000,
    offX      : 16,
    offY      : 20,
    anchor    : "auto",
    showMoney : true,
    bgColor   : "22262E",
    fgColor   : "FFFFFF",
    moneyColor: "F0B429",
    unitColor : "F0B429"
}

CAP_DIGITS := ["零", "壹", "贰", "叁", "肆", "伍", "陆", "柒", "捌", "玖"]
CAP_UNITS  := ["仟", "佰", "拾", ""]
CAP_BIG    := ["", "万", "亿", "万亿", "亿亿"]
WAN_UNITS  := ["", "万", "亿", "万亿", "亿亿"]

SCALE := A_ScreenDPI / 96          ; 逻辑像素 -> 物理像素的倍率

listenerOn := true
TEST_ANCHOR := ""        ; 仅自测用: 数组 [x, y] 时替代真实鼠标位置, 避免测试抢鼠标
gPop := 0
cNum := 0
cMoney := 0
lblCtrls := []
DEBUG_LOG := ""          ; 非空时把关键步骤写日志, 供 --live 自检使用

Dbg(msg) {
    global DEBUG_LOG
    if (DEBUG_LOG != "")
        try FileAppend(msg . "`n", DEBUG_LOG, "UTF-8")
}

; 控件文字宽度: MeasureText 拿到的是物理像素, Gui 坐标是逻辑像素, 必须换算
LogW(ctrl, text) {
    global SCALE
    return Round(MeasureText(ctrl, text) / SCALE)
}

; ==========================================================
;  数字转换
; ==========================================================

; 4 位一组转大写, 如 1001 -> 壹仟零壹
CapGroup(v) {
    global CAP_DIGITS, CAP_UNITS
    s := Format("{:04}", v)
    out := ""
    zeroPending := false
    loop 4 {
        d := Integer(SubStr(s, A_Index, 1))
        if (d = 0) {
            if (out != "")
                zeroPending := true
        } else {
            if (zeroPending) {
                out .= "零"
                zeroPending := false
            }
            out .= CAP_DIGITS[d + 1] . CAP_UNITS[A_Index]
        }
    }
    return out
}

; 整数转大写, 如 123456789 -> 壹亿贰仟叁佰肆拾伍万陆仟柒佰捌拾玖
CapInt(n) {
    global CAP_BIG
    n := Integer(n)
    if (n = 0)
        return "零"
    groups := []
    while (n > 0) {
        groups.Push(Mod(n, 10000))
        n := n // 10000
    }
    out := ""
    needZero := false
    i := groups.Length
    while (i >= 1) {
        v := groups[i]
        if (v = 0) {
            if (out != "")
                needZero := true
            i -= 1
            continue
        }
        if (out != "" && (needZero || v < 1000))
            out .= "零"
        out .= CapGroup(v) . CAP_BIG[i]
        needZero := false
        i -= 1
    }
    return out
}

; 万进单位: 0->"", 1->万, 2->亿, 3->万亿 ...
UnitOf(k) {
    global WAN_UNITS
    return (k < WAN_UNITS.Length) ? WAN_UNITS[k + 1] : "亿亿"
}

; 整数部分按 4 位分组(万进), 并给出逗号上方的单位标注
;   返回 {text: "9,8765,4321", marks: [{off:0, txt:"9亿", mode:"left"}, {off:6, txt:"万", mode:"mid"}]}
;   off = 从分组串首数起的字符数, 标注落在该位置那一列(即逗号处); mode=left 表示贴左对齐
WanGroup(intPart) {
    n := StrLen(intPart)
    gl := []
    gk := []
    i := n
    k := 0
    while (i > 0) {
        st := Max(1, i - 3)
        gl.InsertAt(1, SubStr(intPart, st, i - st + 1))
        gk.InsertAt(1, k)
        k += 1
        i := st - 1
    }

    text := ""
    commaOff := []
    loop gl.Length {
        idx := A_Index
        if (idx > 1) {
            commaOff.Push(StrLen(text))
            text .= ","
        }
        text .= gl[idx]
    }

    marks := []
    if (gl.Length > 1) {
        ; 最高一组: 组数字 + 单位, 贴左, 例如 12亿
        marks.Push({off: 0, txt: gl[1] . UnitOf(gk[1]), mode: "left"})
        ; 其余逗号: 标左组的单位(万 / 亿 / 万亿 ...)
        loop gl.Length - 1 {
            j := A_Index
            if (j < 2)
                continue
            marks.Push({off: commaOff[j], txt: UnitOf(gk[j]), mode: "mid"})
        }
    }
    return {text: text, marks: marks}
}

; 中文金额大写: 元 / 角 / 分 / 厘, 第 4 位小数四舍五入到厘
ToMoney(intPart, decPart) {
    global CAP_DIGITS
    yuan := Integer(intPart)
    d := SubStr(decPart . "0000", 1, 4)
    milli := Integer(SubStr(d, 1, 3))
    if (Integer(SubStr(d, 4, 1)) >= 5)
        milli += 1
    if (milli >= 1000) {
        milli -= 1000
        yuan += 1
    }
    if (milli = 0)
        return (yuan = 0) ? "零元整" : CapInt(yuan) . "元整"

    jiao := milli // 100
    fen := Mod(milli // 10, 10)
    li := Mod(milli, 10)
    s := (yuan > 0) ? CapInt(yuan) . "元" : ""
    if (jiao > 0)
        s .= CAP_DIGITS[jiao + 1] . "角"
    else if (yuan > 0)
        s .= "零"
    if (fen > 0)
        s .= CAP_DIGITS[fen + 1] . "分"
    else if (jiao > 0 && li > 0)
        s .= "零"
    if (li > 0)
        s .= CAP_DIGITS[li + 1] . "厘"
    return s
}

; 主入口: 归一化后的纯数字串 -> {text: 万进数字, marks: 单位标注, sub: 金额大写, sign: 有无负号}
FormatNumber(s, allowMoney := true) {
    global CFG
    neg := false
    if (SubStr(s, 1, 1) = "-") {
        neg := true
        s := SubStr(s, 2)
    } else if (SubStr(s, 1, 1) = "+") {
        s := SubStr(s, 2)
    }
    if !RegExMatch(s, "^(\d+)(?:\.(\d+))?$", &m)
        return {text: "", marks: [], sub: "", sign: 0}

    intPart := m[1]
    decPart := m[2]
    w := WanGroup(intPart)
    text := (neg ? "-" : "") . w.text . ((decPart != "") ? "." . decPart : "")

    sub := ""
    ; 前导零(编号而非数量)、超长整数、负数 都不适合当金额读
    if (CFG.showMoney && allowMoney && !neg && StrLen(intPart) <= 16
        && (StrLen(intPart) = 1 || SubStr(intPart, 1, 1) != "0"))
        sub := ToMoney(intPart, decPart)

    return {text: text, marks: w.marks, sub: sub, sign: neg ? 1 : 0}
}

; 全角转半角 + 去货币符号, 保留空格与千分位
ToHalf(raw) {
    static FW := "０１２３４５６７８９"
    t := raw
    loop 10
        t := StrReplace(t, SubStr(FW, A_Index, 1), String(A_Index - 1))
    t := StrReplace(t, "，", ",")
    t := StrReplace(t, "．", ".")
    t := StrReplace(t, "＋", "+")
    t := StrReplace(t, "－", "-")
    t := StrReplace(t, "`r", " ")
    t := StrReplace(t, "`n", " ")
    t := StrReplace(t, "¥", "")
    t := StrReplace(t, "￥", "")
    t := StrReplace(t, "$", "")
    return t
}

; 清洗剪贴板文本。
; 硬性规则: 全文只允许「数字 / 空白 / 中英文逗号句点顿号 / 各类中英文括号 / 货币符号」,
; 正负号只允许出现在开头, 货币单位(元圆块整%)只允许出现在结尾。
; 出现任何其它字符(字母、汉字、斜杠、竖线、井号、下划线、星号...)一律返回 "", 不弹窗。
;   "zcat /var/rdma/log/journal.log-20241124.gz 2>/dev/null | head -20" -> ""
;   "SN:1234-5678" / "2026-11-25" / "订单号 A1234" -> ""
;   "（1,234.56 元）" -> "1234.56"
Normalize(raw) {
    static PUNCT := " .,，、。．()（）[]【】{}｛｝「」『』《》〈〉<>〔〕¥￥$"
    static WS := " `t`r`n"
    t := Trim(ToHalf(raw), WS)
    ; 反复剥掉外层括号与结尾货币单位: "（1,234.56 元）" -> "1,234.56"
    loop 3 {
        prev := t
        t := Trim(StripWrap(t), WS)
        t := Trim(RegExReplace(t, "(元|圆|块|整|%|％)+$", ""), WS)
        if (t = prev)
            break
    }
    if (t = "")
        return ""
    n := StrLen(t)
    loop n {
        i := A_Index
        ch := SubStr(t, i, 1)
        if InStr("0123456789", ch)
            continue
        if InStr(PUNCT, ch)
            continue
        if ((ch = "-" || ch = "+") && i = 1)
            continue
        return ""
    }
    ; 去掉分隔符与货币符号, 剩下必须是单个数字
    t := RegExReplace(t, "[\s,，、¥￥$]", "")
    t := StripWrap(t)
    t := RegExReplace(t, "。+$", "")
    if !RegExMatch(t, "^[+-]?\d+(\.\d+)?$")
        return ""
    return t
}

; 去掉包裹在最外层的成对括号, 支持嵌套
StripWrap(t) {
    static PAIRS := [["(", ")"], ["（", "）"], ["[", "]"], ["【", "】"], ["{", "}"]
        , ["｛", "｝"], ["「", "」"], ["『", "』"], ["《", "》"], ["〈", "〉"], ["<", ">"], ["〔", "〕"]]
    loop {
        changed := false
        len := StrLen(t)
        if (len < 2)
            break
        for p in PAIRS {
            if (SubStr(t, 1, 1) = p[1] && SubStr(t, len, 1) = p[2]) {
                t := SubStr(t, 2, len - 2)
                changed := true
                break
            }
        }
        if !changed
            break
    }
    return t
}

; ==========================================================
;  浮窗
; ==========================================================

BuildPopup() {
    global CFG
    global gPop, cNum, cMoney, lblCtrls
    g := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000000", "数字大写")
    g.BackColor := CFG.bgColor
    g.MarginX := 0
    g.MarginY := 0
    ; +0x200 = SS_CENTERIMAGE, 文字在固定高度里垂直居中, 版面好控
    cNum := g.AddText("x0 y0 Left +0x200", "")
    cNum.SetFont("s" . CFG.fontNum . " bold c" . CFG.fgColor, "Microsoft YaHei UI")
    cMoney := g.AddText("x0 y0 Left +0x200", "")
    cMoney.SetFont("s" . CFG.fontMoney . " c" . CFG.moneyColor, "Microsoft YaHei UI")
    ; 单位标注控件预先建好反复复用(这个版本的 GuiCtrl 没有 Destroy, 反复新建会漏)
    lblCtrls := []
    loop 8 {
        c := g.AddText("x0 y0 w20 h" . CFG.unitRowH . " Left +0x200", "")
        c.SetFont("s" . CFG.fontUnit . " bold c" . CFG.unitColor, "Microsoft YaHei UI")
        c.Visible := false
        lblCtrls.Push(c)
    }
    ; 整窗点击统一由 OnLButtonUp 处理(见文件末尾), 控件不单独绑 Click
    gPop := g
    ; 系统投影, 深色卡片压在白底页面上也不会糊成一片
    try {
        style := DllCall("GetClassLongPtrW", "ptr", g.Hwnd, "int", -26, "uptr")
        DllCall("SetClassLongPtrW", "ptr", g.Hwnd, "int", -26, "uptr", style | 0x00020000)
    }
}

; 用控件自身的字体实测文字像素宽度, 避免长数字被截断
MeasureText(ctrl, text) {
    if (text = "")
        return 0
    hdc := DllCall("GetDC", "ptr", ctrl.Hwnd, "ptr")
    if !hdc
        return 0
    hfont := SendMessage(0x0031, 0, 0, ctrl)      ; WM_GETFONT
    if !hfont
        hfont := DllCall("GetStockObject", "int", 17, "ptr")   ; DEFAULT_GUI_FONT
    old := DllCall("SelectObject", "ptr", hdc, "ptr", hfont, "ptr")
    len := StrLen(text)
    buf := Buffer((len + 2) * 2, 0)
    StrPut(text, buf, "UTF-16")
    sz := Buffer(8, 0)
    DllCall("GetTextExtentPoint32W", "ptr", hdc, "ptr", buf, "int", len, "ptr", sz)
    tw := NumGet(sz, 0, "int")
    DllCall("SelectObject", "ptr", hdc, "ptr", old)
    DllCall("ReleaseDC", "ptr", ctrl.Hwnd, "ptr", hdc)
    return tw
}

; ---------- 屏幕 / 显示器：全部用 Win32 物理像素, 不碰 CoordMode ----------
; 之前用 MouseGetPos 取坐标踩了坑: 它的默认基准是「活动窗口客户区」而不是屏幕,
; 拿这种坐标去和 MonitorGet 的屏幕坐标比较, 结果永远落在主屏范围内,
; 于是浮窗被钳死主屏。这里统一走 GetCursorPos / MonitorFromPoint, 语义无歧义。

; 实际锚点坐标: 生产环境取鼠标, 自测时用注入值
GetAnchorCursor(&x, &y) {
    global TEST_ANCHOR
    if IsObject(TEST_ANCHOR) {
        x := TEST_ANCHOR[1]
        y := TEST_ANCHOR[2]
        return
    }
    CursorPosPx(&x, &y)
}

CursorPosPx(&x, &y) {
    static pt := Buffer(8, 0)
    DllCall("GetCursorPos", "ptr", pt)
    x := NumGet(pt, 0, "int")
    y := NumGet(pt, 4, "int")
}

; POINT 是 8 字节按值传递, x64 上正好一个寄存器
MonFromPoint(x, y) {
    v := (y << 32) | (x & 0xFFFFFFFF)
    return DllCall("MonitorFromPoint", "int64", v, "uint", 2, "ptr")   ; 2 = NEAREST
}

MonFromWindow(hwnd) {
    return hwnd ? DllCall("MonitorFromWindow", "ptr", hwnd, "uint", 2, "ptr") : 0
}

; 显示器工作区(扣掉任务栏), 物理像素
WorkArea(hmon, &l, &t, &r, &b) {
    l := 0
    t := 0
    r := A_ScreenWidth
    b := A_ScreenHeight
    if !hmon
        return false
    mi := Buffer(40, 0)
    NumPut("uint", 40, mi, 0)
    if !DllCall("GetMonitorInfoW", "ptr", hmon, "ptr", mi)
        return false
    l := NumGet(mi, 20, "int")      ; rcWork
    t := NumGet(mi, 24, "int")
    r := NumGet(mi, 28, "int")
    b := NumGet(mi, 32, "int")
    return true
}

WindowRectPx(hwnd, &l, &t, &r, &b) {
    wr := Buffer(16, 0)
    if !DllCall("GetWindowRect", "ptr", hwnd, "ptr", wr)
        return false
    l := NumGet(wr, 0, "int")
    t := NumGet(wr, 4, "int")
    r := NumGet(wr, 8, "int")
    b := NumGet(wr, 12, "int")
    return true
}

; 前台窗口里输入光标的位置(屏幕物理像素)。取不到就返回 false。
; 键盘复制时鼠标可能停在别的屏, 这时以光标为准才符合"看着哪儿弹哪儿"。
CaretScreenPos(&x, &y) {
    fg := DllCall("GetForegroundWindow", "ptr")
    if !fg
        return false
    tid := DllCall("GetWindowThreadProcessId", "ptr", fg, "ptr", 0, "uint")
    if !tid
        return false
    gti := Buffer(72, 0)
    NumPut("uint", 72, gti, 0)
    if !DllCall("GetGUIThreadInfo", "uint", tid, "ptr", gti, "ptr")
        return false
    hCaret := NumGet(gti, 48, "ptr")
    if !hCaret
        return false
    cl := NumGet(gti, 56, "int")
    ct := NumGet(gti, 60, "int")
    cr := NumGet(gti, 64, "int")
    cb := NumGet(gti, 68, "int")
    ; 尺寸离谱的多半是"没有光标"留下的脏值
    if (cr - cl > 200 || cb - ct > 200 || (cl = 0 && ct = 0))
        return false
    pt := Buffer(8, 0)
    NumPut("int", cl, pt, 0)
    NumPut("int", cb, pt, 4)
    if !DllCall("ClientToScreen", "ptr", hCaret, "ptr", pt)
        return false
    x := NumGet(pt, 0, "int")
    y := NumGet(pt, 4, "int")
    if (x = 0 && y = 0)
        return false
    return true
}

; 决定浮窗锚点, 同时给出该显示器的工作区(用于夹取)
AnchorPos(&ax, &ay, &ml, &mt, &mr, &mb) {
    global CFG, gPop, TEST_ANCHOR
    fg := DllCall("GetForegroundWindow", "ptr")
    GetAnchorCursor(&dbgx, &dbgy)
    Dbg("  AnchorPos mode=" . CFG.anchor . " fg=" . fg . " cursor=" . dbgx . "," . dbgy)
    ; 浮窗自己是 NoActivate, 正常情况下不会成为前台窗口, 但不排除
    if (fg = gPop.Hwnd)
        fg := 0
    hMonFg := MonFromWindow(fg)

    if (!IsObject(TEST_ANCHOR) && (CFG.anchor = "auto" || CFG.anchor = "caret")) {
        if CaretScreenPos(&cx, &cy) {
            if (MonFromPoint(cx, cy) = hMonFg) {
                WorkArea(hMonFg, &ml, &mt, &mr, &mb)
                ax := cx
                ay := cy
                Dbg("  -> 用光标 " . ax . "," . ay)
                return
            }
        }
    }

    GetAnchorCursor(&mx, &my)
    hMonCur := MonFromPoint(mx, my)
    if (CFG.anchor = "mouse" || !hMonFg || hMonCur = hMonFg) {
        WorkArea(hMonCur, &ml, &mt, &mr, &mb)
        ax := mx
        ay := my
        Dbg("  -> 用鼠标 " . ax . "," . ay . " mon=" . ml . "," . mr)
        return
    }

    ; 键盘复制, 鼠标停在了另一块屏: 贴到前台窗口右上角
    if WindowRectPx(fg, &wl, &wt, &wr, &wb) {
        WorkArea(hMonFg, &ml, &mt, &mr, &mb)
        ax := Min(wr - 24, mr - 40)
        ay := wt + 72
        if (ay < mt + 8)
            ay := mt + 8
        return
    }

    WorkArea(hMonCur, &ml, &mt, &mr, &mb)
    ax := mx
    ay := my
}

ClipChanged(dataType) {
    global listenerOn
    Dbg("ClipChanged dataType=" . dataType)
    if (!listenerOn || dataType != 1)
        return
    Sleep(30)
    Dbg("clip=[" . A_Clipboard . "]")
    HandleText(A_Clipboard)
}

; 立即处理指定文本
HandleText(raw) {
    t := Normalize(raw)
    if (t = "") {
        Dbg("HandleText 跳过(非纯数字) raw=[" . raw . "]")
        return false
    }
    Dbg("HandleText raw=[" . raw . "] use=[" . t . "]")
    ; 百分数不是金额, 不显示人民币行
    allowMoney := !RegExMatch(raw, "[%％]")
    r := FormatNumber(t, allowMoney)
    if (r.text = "")
        return false
    ShowPopup(r)
    return true
}

ShowPopup(res) {
    global gPop, cNum, cMoney, lblCtrls, SCALE, CFG
    if !IsObject(gPop)
        BuildPopup()

    ; 上一轮的标注先隐掉, 下面按需重新摆放
    for c in lblCtrls
        c.Visible := false

    cNum.Text := res.text
    cMoney.Text := res.sub
    hasMoney := (res.sub != "")
    cMoney.Visible := hasMoney

    hasMarks := (res.marks.Length > 0)
    unitH := hasMarks ? CFG.unitRowH : 0
    numY := CFG.topPad + unitH
    monY := numY + CFG.numH + CFG.gap
    winH := hasMoney ? monY + CFG.monH + CFG.bottomPad : numY + CFG.numH + CFG.bottomPad

    numW := LogW(cNum, res.text)
    monW := hasMoney ? LogW(cMoney, res.sub) : 0
    contentW := Max(numW, monW, 150)

    cNum.Move(CFG.padX, numY, contentW, CFG.numH)
    cMoney.Move(CFG.padX, monY, contentW, CFG.monH)

    ; 单位标注: 按数字字体实测前缀宽度定位到对应逗号上方
    mi := 0
    for mk in res.marks {
        mi += 1
        if (mi > lblCtrls.Length)
            break
        c := lblCtrls[mi]
        c.Text := mk.txt
        lw := LogW(c, mk.txt)
        if (mk.mode = "left") {
            x := CFG.padX
        } else {
            pre := SubStr(res.text, 1, res.sign + mk.off)
            x := CFG.padX + LogW(cNum, pre) + Round(2 * SCALE) - lw // 2
        }
        c.Move(x, CFG.topPad, lw + 4, CFG.unitRowH)
        c.Visible := true
    }

    winW := contentW + CFG.padX * 2

    AnchorPos(&ax, &ay, &ml, &mt, &mr, &mb)

    ; 太窄的屏(或超长数字)兜底: 缩内容宽度, 别让窗口比工作区还宽
    maxW := mr - ml - 16
    if (Round(winW * SCALE) > maxW) {
        contentW := Max(80, contentW - Round((Round(winW * SCALE) - maxW) / SCALE))
        winW := contentW + CFG.padX * 2
        cNum.Move(, , contentW)
        cMoney.Move(, , contentW)
    }
    wPx := Round(winW * SCALE)
    hPx := Round(winH * SCALE)

    ; 默认落在锚点右下方, 放不下就翻到左/上, 最后再夹进工作区
    px := ax + CFG.offX
    py := ay + CFG.offY
    if (px + wPx > mr - 8)
        px := ax - wPx - CFG.offX
    if (py + hPx > mb - 8)
        py := ay - hPx - CFG.offY
    px := Max(ml + 8, Min(px, mr - 8 - wPx))
    py := Max(mt + 8, Min(py, mb - 8 - hPx))

    ; Show 的 x/y 是物理像素, w/h 是逻辑像素(会按 DPI 缩放), 两者不能混用
    gPop.Show("x" . px . " y" . py . " w" . winW . " h" . winH . " NoActivate")
    if WindowRectPx(gPop.Hwnd, &gl, &gt, &gr, &gb)
        RoundCorner(gPop.Hwnd, gr - gl, gb - gt, Round(14 * SCALE))
    SetTimer(HidePopup, -CFG.autoHideMs)
    Dbg("ShowPopup text=" . res.text . " money=[" . res.sub . "] win=" . winW . "x" . winH . " px=" . winW * SCALE . "x" . winH * SCALE . " anchor=" . ax . "," . ay . " pos=" . px . "," . py)
}

HidePopup(*) {
    global gPop
    Dbg("  HidePopup 调用")
    SetTimer(HidePopup, 0)          ; 关掉挂起的自动隐藏, 免得它去关下一个浮窗
    if IsObject(gPop)
        gPop.Hide()
}

; 点击浮窗任意位置关闭。用 WM_LBUTTONUP 而不是 DOWN:
; 按下就隐藏的话, 抬起会落到下面那个窗口上, 等于顺手点了一下别人的界面。
OnLButtonUp(wParam, lParam, msg, hwnd) {
    global gPop
    if !IsObject(gPop)
        return
    if (hwnd = gPop.Hwnd || DllCall("GetParent", "ptr", hwnd, "ptr") = gPop.Hwnd)
        HidePopup()
}

VisibleMarks() {
    global lblCtrls
    n := 0
    for c in lblCtrls
        if c.Visible
            n += 1
    return n
}

IsPopupVisible(*) {
    global gPop
    return IsObject(gPop) && DllCall("IsWindowVisible", "ptr", gPop.Hwnd)
}

RoundCorner(hwnd, w, h, r) {
    hRgn := DllCall("CreateRoundRectRgn", "int", 0, "int", 0, "int", w + 1, "int", h + 1, "int", r, "int", r, "ptr")
    DllCall("SetWindowRgn", "ptr", hwnd, "ptr", hRgn, "int", true)
}

; ==========================================================
;  快捷键
; ==========================================================

OnClipboardChange(ClipChanged)
OnMessage(0x0202, OnLButtonUp)   ; WM_LBUTTONUP: 点在浮窗任意位置就关掉

^!n::HandleText(A_Clipboard)

^!m:: {
    global listenerOn
    listenerOn := !listenerOn
    TrayTip(listenerOn ? "已恢复监听" : "已暂停监听", "数字大写")
}

#HotIf IsPopupVisible()
~Esc::HidePopup()
#HotIf

TrayTip("复制纯数字即可显示万进分组与中文金额大写`n夹了字母/汉字的文本不会弹窗`nCtrl+Alt+N 手动转换 / Ctrl+Alt+M 暂停", "数字大写")

; ---------- 自测模式: AutoHotkey64.exe 本文件 --test [gui|mon] ----------
if (A_Args.Length && A_Args[1] = "--test") {
    outFile := A_ScriptDir . "\_test_result.txt"
    txt := RunTests()
    if (A_Args.Length >= 2 && A_Args[2] = "gui")
        txt .= "`n" . RunGuiCheck()
    if (A_Args.Length >= 2 && A_Args[2] = "mon")
        txt .= "`n" . RunMonitorCheck()
    try FileDelete(outFile)
    FileAppend(txt, outFile, "UTF-8")
    ExitApp
}

; ---------- 实况自检: 走真实的剪贴板事件链路 ----------
if (A_Args.Length && A_Args[1] = "--live") {
    logFile := A_ScriptDir . "\_test_live.txt"
    try FileDelete(logFile)
    DEBUG_LOG := logFile
    Dbg("startup OK, listener=" . listenerOn)
    A_Clipboard := "987654321.123"
    Sleep(1000)
    Dbg("clipboard now=[" . A_Clipboard . "]")
    if IsObject(gPop) {
        WindowRectPx(gPop.Hwnd, &gl, &gt, &gr, &gb)
        Dbg("gui hwnd=" . gPop.Hwnd . " visible=" . DllCall("IsWindowVisible", "ptr", gPop.Hwnd))
        Dbg("gui rect=" . gl . "," . gt . "," . gr . "," . gb)
        Dbg("num=[" . cNum.Text . "] money=[" . cMoney.Text . "] marks=" . VisibleMarks())
        ClickPopupForTest()
        Sleep(250)
        Dbg("点击后 visible=" . DllCall("IsWindowVisible", "ptr", gPop.Hwnd))
    } else
        Dbg("gui 未创建")
    ExitApp
}

; ---------- 截图自测: 固定在 (400,300) 弹一个样例, 停留 6 秒 ----------
if (A_Args.Length && A_Args[1] = "--shot") {
    sample := (A_Args.Length >= 2) ? A_Args[2] : "987654321.123"
    ; 只在 2 号屏上折腾, 别打扰正在用的主屏
    monIdx := (MonitorGetCount() >= 2) ? 2 : 1
    MonitorGet(monIdx, &ml, &mt, &mr, &mb)
    CFG.anchor := "mouse"
    TEST_ANCHOR := [ml + 260, mt + 180]
    ; 铺一块浅色底板再弹浮窗, 截图不带桌面壁纸/浏览器
    bg := Gui("-Caption +ToolWindow +AlwaysOnTop +E0x08000000", "bg")
    bg.BackColor := "F1F3F7"
    bg.Show("x" . ml . " y" . mt . " w" . Round((mr - ml) / SCALE) . " h" . Round((mb - mt) / SCALE) . " NoActivate")
    HandleText(sample)
    Sleep(300)
    FileAppend(ml . "," . mt . "," . mr . "," . mb . "`n", A_ScriptDir . "\_shot.txt", "UTF-8")
    Sleep(6000)
    ExitApp
}

; ==========================================================
;  自测
; ==========================================================

RunTests() {
    log := "---- 万进分组 + 单位标注 ----"
    fail := 0
    cases := [
        ["0", "0", ""],
        ["1234", "1234", ""],
        ["12345", "1,2345", "1万"],
        ["987654321.123", "9,8765,4321.123", "9亿|6:万"],
        ["1234567890", "12,3456,7890", "12亿|7:万"],
        ["12345678", "1234,5678", "1234万"],
        ["123456789012345678", "12,3456,7890,1234,5678", "12亿亿|7:万亿|12:亿|17:万"],
        ["-1234567", "-123,4567", "123万"],
        ["0.5", "0.5", ""]
    ]
    for c in cases {
        n := Normalize(c[1])
        r := FormatNumber(n)
        got := r.text
        mk := []
        for m in r.marks
            mk.Push(m.mode = "left" ? m.txt : (m.off . ":" . m.txt))
        gotMk := ""
        for i, s in mk
            gotMk .= (i > 1 ? "|" : "") . s
        ok := (got = c[2] && gotMk = c[3])
        if !ok
            fail += 1
        log .= "`n" . (ok ? "PASS " : "FAIL ") . c[1] . " => [" . got . "] [" . gotMk . "]"
        if !ok
            log .= "   期望 [" . c[2] . "] [" . c[3] . "]"
    }

    log .= "`n`n---- 金额大写 ----"
    money := [
        ["0", "零元整"],
        ["1234", "壹仟贰佰叁拾肆元整"],
        ["1234.56", "壹仟贰佰叁拾肆元伍角陆分"],
        ["0.05", "伍分"],
        ["0.5", "伍角"],
        ["0.005", "伍厘"],
        ["1000.05", "壹仟元零伍分"],
        ["1000.005", "壹仟元零伍厘"],
        ["10000", "壹万元整"],
        ["39.135", "叁拾玖元壹角叁分伍厘"],
        ["117.21729", "壹佰壹拾柒元贰角壹分柒厘"],
        ["1234.105", "壹仟贰佰叁拾肆元壹角零伍厘"],
        ["100000000", "壹亿元整"],
        ["20000000000", "贰佰亿元整"],
        ["1850000000123.45", "壹万亿捌仟伍佰亿零壹佰贰拾叁元肆角伍分"]
    ]
    for c in money {
        got := FormatNumber(Normalize(c[1])).sub
        ok := (got = c[2])
        if !ok
            fail += 1
        log .= "`n" . (ok ? "PASS " : "FAIL ") . c[1] . " => " . got . (ok ? "" : "   期望 " . c[2])
    }

    log .= "`n`n---- 全文白名单校验(非纯数字一律不弹) ----"
    extra := [
        ["（1,234.56 元）", "1234.56", "壹仟贰佰叁拾肆元伍角陆分"],
        ["【1,234.56】", "1234.56", "壹仟贰佰叁拾肆元伍角陆分"],
        ["(1234)", "1234", "壹仟贰佰叁拾肆元整"],
        ["￥1,234.56元", "1234.56", "壹仟贰佰叁拾肆元伍角陆分"],
        ["007", "007", ""],
        ["金额：1,234.56 元", "", ""],
        ["订单号 A1234", "", ""],
        ["1400535309`n+86 158****1915", "", ""],
        ["2026-11-25", "", ""],
        ["1234-5678", "", ""],
        ["SN:1234-5678", "", ""],
        ["共 1234", "", ""],
        ["zcat /var/rdma/log/journal.log-20241124.gz 2>/dev/null | head -20", "", ""],
        ["git log --oneline -20", "", ""],
        ["C:\Users\szjm\Desktop\report2024.xlsx", "", ""],
        ["abc123", "", ""],
        ["1234.56.78", "", ""],
        ["12(a)34", "", ""]
    ]
    for c in extra {
        v := Normalize(c[1])
        am := !RegExMatch(c[1], "[%％]")
        r := (v = "") ? {text: "", sub: ""} : FormatNumber(v, am)
        ok := (r.text = c[2] && r.sub = c[3])
        if !ok
            fail += 1
        log .= "`n" . (ok ? "PASS " : "FAIL ") . StrReplace(c[1], "`n", "\\n") . " => [" . r.text . "] [" . r.sub . "]"
        if !ok
            log .= "   期望 [" . c[2] . "] [" . c[3] . "]"
    }
    log .= "`n`n总失败数: " . fail . "`n"
    return log
}

; 浮窗渲染自检: 只在本进程内读回控件内容与窗口几何
RunGuiCheck() {
    global gPop, cNum, cMoney, lblCtrls, SCALE
    out := "`n---- 浮窗自检 (dpi=" . A_ScreenDPI . " scale=" . SCALE . ") ----"
    r := FormatNumber("987654321.123")
    ShowPopup(r)
    Sleep(200)
    hwnd := gPop.Hwnd
    WindowRectPx(hwnd, &gl, &gt, &gr, &gb)
    out .= "`nvisible=" . DllCall("IsWindowVisible", "ptr", hwnd)
    out .= "`nwin_phys=" . gl . "," . gt . " " . (gr - gl) . "x" . (gb - gt)
    out .= "`nnum=[" . cNum.Text . "] money=[" . cMoney.Text . "]"
    cNum.GetPos(&nx, &ny, &nw, &nh)
    out .= "`nnum_pos=" . nx . "," . ny . " " . nw . "x" . nh
    i := 0
    for c in lblCtrls {
        if !c.Visible
            continue
        i += 1
        c.GetPos(&lx, &ly, &lw, &lh)
        mk := r.marks[i]
        pre := SubStr(r.text, 1, r.sign + mk.off)
        out .= "`nlabel [" . c.Text . "] x=" . lx . " w=" . lw . " 逗号x=" . (CFG.padX + LogW(cNum, pre)) . " 中心差=" . (lx + lw // 2 - (CFG.padX + LogW(cNum, pre)))
    }
    needPx := MeasureText(cNum, cNum.Text)
    availPx := (gr - gl) - Round(40 * SCALE)
    out .= "`n数字宽 need_px=" . needPx . " avail_px=" . availPx . ((availPx >= needPx) ? "  PASS" : "  FAIL 截断")
    needM := MeasureText(cMoney, cMoney.Text)
    out .= "`n大写宽 need_px=" . needM . " avail_px=" . availPx . ((availPx >= needM) ? "  PASS" : "  FAIL 截断")

    ShowPopup(FormatNumber("10000"))
    Sleep(150)
    WindowRectPx(hwnd, &gl, &gt, &gr, &gb)
    out .= "`n短数字(无标注) " . (gr - gl) . "x" . (gb - gt) . " labels=" . VisibleMarks()

    HidePopup()
    out .= "`nhidden_after_hide=" . (DllCall("IsWindowVisible", "ptr", hwnd) = 0 ? "PASS" : "FAIL") . "`n"
    return out
}

; 多显示器 + 点击关闭自检: 真的投递点击消息
RunMonitorCheck() {
    global CFG, gPop, DEBUG_LOG, TEST_ANCHOR
    DEBUG_LOG := A_ScriptDir . "\_test_mon.txt"
    try FileDelete(DEBUG_LOG)
    Dbg("== RunMonitorCheck 开始 ==")
    out := "`n---- 多显示器定位 ----`n"
    oldAnchor := CFG.anchor

    ; 用注入锚点验证落点, 不去抢真实鼠标(否则你动一下鼠标测试就不准了)
    loop MonitorGetCount() {
        MonitorGetWorkArea(A_Index, &l, &t, &r, &b)
        cx := l + (r - l) // 2
        cy := t + (b - t) // 2
        TEST_ANCHOR := [cx, cy]
        CFG.anchor := "mouse"
        ShowPopup(FormatNumber("987654321.123"))
        Sleep(180)
        WindowRectPx(gPop.Hwnd, &gl, &gt, &gr, &gb)
        inside := (gl >= l - 2 && gt >= t - 2 && gr <= r + 2 && gb <= b + 2)
        out .= "M" . A_Index . " 锚点(" . cx . "," . cy . ") 工作区(" . l . "," . t . "," . r . "," . b . ") -> 浮窗(" . gl . "," . gt . "," . gr . "," . gb . ")  " . (inside ? "PASS" : "FAIL 越界") . "`n"

        ClickPopupForTest()
        Sleep(200)
        vis := DllCall("IsWindowVisible", "ptr", gPop.Hwnd)
        out .= "    点击关闭 visible=" . vis . "  " . (vis = 0 ? "PASS" : "FAIL") . "`n"
    }

    ; 键盘复制的典型场景: 光标停在 1 号屏, 前台窗口在 2 号屏
    if (MonitorGetCount() >= 2) {
        MonitorGetWorkArea(2, &l2, &t2, &r2, &b2)
        MonitorGetWorkArea(1, &l1, &t1, &r1, &b1)
        dummy := Gui("-Caption +AlwaysOnTop", "锚点测试")
        dummy.BackColor := "101418"
        dummy.Show("x" . (l2 + 200) . " y" . (t2 + 200) . " w360 h220")
        WinActivate("ahk_id " . dummy.Hwnd)
        Sleep(300)
        TEST_ANCHOR := [l1 + 400, t1 + 300]
        CFG.anchor := "auto"
        ShowPopup(FormatNumber("10000"))
        Sleep(200)
        WindowRectPx(gPop.Hwnd, &gl, &gt, &gr, &gb)
        inM2 := (gl >= l2 && gr <= r2 && gt >= t2 && gb <= b2)
        out .= "`n键盘复制(光标在 M1, 前台窗口在 M2) -> 浮窗(" . gl . "," . gt . "," . gr . "," . gb . ")  " . (inM2 ? "PASS 落到 M2" : "FAIL 跑回主屏") . "`n"
        ClickPopupForTest()
        Sleep(150)
        dummy.Destroy()
    }

    ; 收尾: 恢复真实鼠标锚点
    TEST_ANCHOR := ""
    CFG.anchor := oldAnchor
    HidePopup()
    return out
}

; 测试用: 直接投递 WM_LBUTTONUP 到浮窗(PostMessage 的 Control 参数留空会被当成找控件)
ClickPopupForTest() {
    global gPop
    return DllCall("PostMessageW", "ptr", gPop.Hwnd, "uint", 0x0202, "uptr", 0, "uptr", 0)
}
