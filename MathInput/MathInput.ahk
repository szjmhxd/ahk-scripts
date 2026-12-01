#Requires AutoHotkey v2.0
#SingleInstance Force

; ==================================================================
; MathInput —— 全局「输入算式，按 = 出结果」（AutoHotkey v2.0）
;
; 用法：
;   在任意输入框里敲算式，例如 12*(3+4)，光标旁实时显示 = 84；
;   一按 = 键，答案直接补在等号后面，变成 12*(3+4)=84，不删你写的算式。
;   前面有别的字也没关系：「总共 100+2=」照样只算 100+2。
;   连续计算：110+2=112 之后再敲 +99= ，得到 110+2=112+99=211。
;   想让结果替换掉算式，把下面 Cfg.Mode 改成 "replace"。
;   选中一段文字按 Win+H，直接替换成计算结果。
;
; 支持四则运算：+ - * / 、括号、负号、小数、百分号(15% = 0.15)、乘方 ^
;   函数：sqrt abs round floor ceil sin cos tan asin acos atan
;         log(以10为底) ln exp min max mod
;   常量：pi  e
;   全角字符自动归一：＋ － ＊ ／ （ ） ％ ＝ ０-９ 都能认
;
; 只在「算式合法」时才替换，其它情况 = 就是普通等号，不会被吃掉。
; ==================================================================

; ---------------- 可配置项 ----------------
class Cfg {
    static CommitKey  := "="      ; 触发键
    static SelectKey  := "#h"     ; Win+H：对选中内容求值（可能与系统语音输入冲突）
    static ShowTip    := true     ; 输入时是否浮动显示结果
    static Mode       := "append" ; "append"=在 = 后面补答案（默认）；"replace"=用答案替换算式
    static IdleReset  := 6000     ; 毫秒；停手这么久就丢弃缓冲
    static CommitDelay := 45      ; 毫秒；按 = 之后等它落进输入框再补答案
    static ReadCaret  := true     ; 按 = 时读光标前的真实文本，而不是靠字符流拼
}
; ------------------------------------------

App.Start()


; ==================================================================
; 输入跟踪与替换
; ==================================================================
class App {
    static buf := ""      ; 归一化后的算式（可含空格，交给解析器跳过）
    static typed := ""    ; 真正进入输入框的原始字符，用来精确回删
    static last := ""     ; 最近一次算出的结果
    static seed := ""     ; 上一次的结果，供连续计算当起点（110+2=112，再敲 +99= 就是 211）
    static hook := 0
    static dirty := false   ; 字符流不可信时置位，别拿它算提示
    static idleFn := 0

    static Start() {
        CoordMode("Caret", "Screen")
        CoordMode("ToolTip", "Screen")

        A_IconTip := "MathInput：输入算式按 = 出结果，右键托盘退出"
        A_TrayMenu.Delete()
        A_TrayMenu.Add("计算选中内容`t" . Cfg.SelectKey, (*) => App.CalcSelection())
        A_TrayMenu.Add()
        A_TrayMenu.Add("重载脚本", (*) => Reload())
        A_TrayMenu.Add("退出", (*) => ExitApp())

        try Hotkey(Cfg.SelectKey, (*) => App.CalcSelection())
        catch as e
            Tip("热键 " . Cfg.SelectKey . " 注册失败：" . e.Message)

        ; 鼠标点击会移动光标，此时旧的字符计数不再可信，直接丢弃
        try Hotkey("~LButton", (*) => App.ResetBuf())

        ih := InputHook()
        ih.VisibleText := true        ; 字符照常进入当前窗口，只旁听不拦截
        ih.VisibleNonText := true     ; 回车/退格等功能键照常生效
        ih.NotifyNonText := false
        ih.OnChar := (h, ch) => App.HandleChar(ch)
        ih.OnKeyDown := (h, vk, sc) => App.HandleKey(vk)
        ih.KeyOpt("{Backspace}{Enter}{Escape}{Tab}{Delete}{Left}{Right}{Up}{Down}{Home}{End}", "N")
        ih.Start()
        this.hook := ih
    }

    ; ---------------- 字符流 ----------------
    static HandleChar(ch) {
        for c in StrSplit(ch, "") {
            this.typed .= c                       ; 这个字符已经进到输入框里了
            m := Nz(c)
            if (m = "") {                         ; 中文、表情等非数学字符：放弃本次跟踪
                this.ResetBuf()
                return
            }
            if (m = Cfg.CommitKey) {
                ; OnChar 是在字符真正落进输入框之前触发的，
                ; 这里立刻 SendText 会把答案插到 = 前面（1+1= 变成 1+12=）。
                ; 所以只记快照，等 = 落进去之后再补答案。
                this.QueueCommit()
                return
            }
            ; 连续计算：前面紧接一个运算符，就拿上一次的结果当起点
            if (this.buf = "" && this.seed != "" && m ~= "^[+\-*/^%]$")
                this.buf := this.seed
            if (this.buf = "" && !RegExMatch(m, "[0-9a-zA-Z.(+\-]")) {
                this.dirty := true                ; 以运算符开头，字符流拼不出可信算式
                continue                          ; 算式开头必须是数字/字母/括号/正负号
            }
            this.buf .= m
        }
        this.ResetIdle()
        this.Refresh()
    }

    static HandleKey(vk) {
        switch vk {
            case 0x08:                            ; Backspace：同步缩短
                if (this.typed != "")
                    this.typed := SubStr(this.typed, 1, -1)
                if (this.buf != "")
                    this.buf := SubStr(this.buf, 1, -1)
                this.ResetIdle()
                this.Refresh()
            case 0x0D, 0x1B:                      ; Enter / Esc
                this.ResetBuf()
            case 0x09, 0x2E, 0x24, 0x23, 0x25, 0x26, 0x27, 0x28:
                this.ResetBuf()                   ; Tab Delete Home End 方向键
        }
    }

    ; ---------------- 提示 ----------------
    static Refresh() {
        if (this.dirty || Trim(this.buf) = "") {
            ToolTip()
            return
        }
        hit := this.EvalBuf()
        if (hit.res = "") {
            this.last := ""
            ToolTip()
            return
        }
        this.last := hit.res
        if (Cfg.ShowTip) {
            if !CaretGetPos(&x, &y)
                MouseGetPos(&x, &y)
            ToolTip(hit.expr . "  =  " . hit.res, x + 8, y + 24)
        }
    }

    ; 缓冲里可能混进了别的东西（中文输入法的拼音、前面的普通文字），
    ; 整体算不出来时，从后往前找能算的尾段。
    static EvalBuf() {
        full := Trim(this.buf)
        if (full = "")
            return { expr: "", res: "" }
        r := this.TryEval(full)
        if (r != "")
            return { expr: full, res: r }
        n := StrLen(full)
        i := 1
        while (i <= n) {
            cand := Trim(SubStr(full, i))
            if (cand != "" && cand ~= "^[0-9.(a-zA-Z+\-]") {
                r := this.TryEval(cand)
                if (r != "")
                    return { expr: cand, res: r }
            }
            i++
        }
        return { expr: "", res: "" }
    }

    ; ---------------- 替换 ----------------
    static QueueCommit() {
        res   := this.last
        typed := this.typed
        hwnd  := WinExist("A")
        this.buf := ""
        this.typed := ""
        this.last := ""
        ToolTip()
        if (res != "")
            this.seed := res                      ; 留着当连续计算的起点
        SetTimer(() => App.DoCommit(res, typed, hwnd), -Cfg.CommitDelay)
    }

    static DoCommit(res, typed, hwnd) {
        if (WinExist("A") != hwnd)                ; 已经切窗口了，别乱打字
            return

        ; 先读输入框里光标左边的真实文本。字符流只按输入先后拼算式，
        ; 用户一旦用方向键回填（先打 () 再进去填内容、再移出来补尾巴），
        ; 字符流就和实际内容对不上了，必须直接读。
        if (Cfg.ReadCaret) {
            line := this.ReadLineBeforeCaret()
            if (line != "") {
                if (SubStr(line, -1) = "=" || SubStr(line, -1) = "＝")
                    line := SubStr(line, 1, -1)   ; 去掉刚敲下的等号
                r := this.TryEvalTail(line)
                if (r != "") {
                    if (Cfg.Mode = "replace")
                        Send("{Backspace " . (StrLen(line) + 1) . "}")
                    SendText(r)
                    return
                }
            }
        }

        ; 兜底：读不到就退回字符流
        if (res = "")
            return
        if (Cfg.Mode = "append") {
            SendText(res)
        } else {
            Send("{Backspace " . StrLen(typed) . "}")
            SendText(res)
        }
    }

    ; 读光标左边到行首的文本。
    ; 先走控件原生路线（EM_GETSEL + 全文），不碰剪贴板就不会惊动别的监听脚本；
    ; 读不到再退回「Shift+Home 选中 → 复制」。
    static ReadLineBeforeCaret() {
        try {
            cls := ControlGetFocus("A")
            if (cls != "") {
                h := ControlGetHwnd(cls, "A")
                txt := ControlGetText(cls, "A")
                if (h && txt != "") {
                    buf := Buffer(8, 0)
                    SendMessage(0x00B0, buf.Ptr, 0, h)      ; EM_GETSEL
                    start := NumGet(buf, 0, "uint")
                    if (start > 0 && start <= StrLen(txt)) {
                        line := SubStr(txt, 1, start)
                        if (SubStr(line, -1) = "`n")
                            line := SubStr(line, 1, -1)
                        if (SubStr(line, -1) = "`r")
                            line := SubStr(line, 1, -1)
                        return line
                    }
                }
            }
        }

        saved := ClipboardAll()
        A_Clipboard := ""
        Send("+{Home}")
        Sleep(60)
        Send("^c")
        ok := ClipWait(0.4)
        txt := ok ? A_Clipboard : ""
        A_Clipboard := saved
        Send("{Right}")                           ; 取消选中，光标回到原位置
        if (!ok)
            Send("{Left}")                        ; 选择没生效时 Right 会多走一格
        return txt
    }

    ; 整体算不出来时从后往前找能算的尾段
    static TryEvalTail(text) {
        full := Trim(text)
        if (full = "")
            return ""
        r := this.TryEval(full)
        if (r != "")
            return r
        n := StrLen(full)
        i := 1
        while (i <= n) {
            cand := Trim(SubStr(full, i))
            if (cand != "" && cand ~= "^[0-9.(a-zA-Z+\-]") {
                r := this.TryEval(cand)
                if (r != "")
                    return r
            }
            i++
        }
        return ""
    }

    static ResetBuf() {
        this.buf := ""
        this.typed := ""
        this.last := ""
        this.seed := ""
        this.dirty := false
        ToolTip()
    }

    static ResetIdle() {
        if (!this.idleFn)
            this.idleFn := (*) => App.ResetBuf()
        SetTimer(this.idleFn, -Cfg.IdleReset)
    }

    ; ---------------- 选中内容求值 ----------------
    static CalcSelection() {
        saved := ClipboardAll()
        A_Clipboard := ""
        Send("^c")
        if !ClipWait(0.6) {
            A_Clipboard := saved
            return
        }
        txt := Trim(A_Clipboard)
        A_Clipboard := saved
        res := this.TryEval(txt)
        if (res != "")
            SendText(res)
        else
            Tip("无法计算：" . txt)
    }

    static TryEval(expr) {
        try {
            return FmtNumber(MathEval(expr).Value())
        } catch {
            return ""
        }
    }
}


; ==================================================================
; 全角/数学符号归一化：返回 ASCII 等价字符，非数学字符返回 ""
; ==================================================================
Nz(c) {
    ; 注意：变量不能叫 map —— 变量名不分大小写，会遮住内置类 Map
    static tbl := Map(
        "＋", "+", "－", "-", "＊", "*", "／", "/", "＝", "=",
        "（", "(", "）", ")", "％", "%", "×", "*", "÷", "/",
        "−", "-", "–", "-", "。", ".")
    if tbl.Has(c)
        return tbl[c]
    code := Ord(c)
    if (code = 0x3000 || code = 0x00A0)               ; 全角空格 / 不断行空格
        return " "
    if (code >= 0xFF01 && code <= 0xFF5E)             ; 全角 ASCII 区
        return Chr(code - 0xFEE0)
    if (code > 0x7E)
        return ""
    return c
}


; ==================================================================
; 表达式求值：递归下降
;   expr    := term (('+' | '-') term)*
;   term    := unary (('*' | '/') unary)*
;   unary   := ('+' | '-') unary | power
;   power   := postfix ('^' unary)?        右结合
;   postfix := primary '%'*
;   primary := number | name ['(' args ')'] | '(' expr ')'
; ==================================================================
class MathEval {
    __New(src) {
        this.s := src
        this.i := 1
        this.n := StrLen(src)
    }

    Value() {
        v := this.Expr()
        this.Ws()
        if (this.i <= this.n)
            throw Error("多余字符：" . SubStr(this.s, this.i))
        return v
    }

    Ws() {
        while (this.i <= this.n && SubStr(this.s, this.i, 1) = " ")
            this.i++
    }

    Cur() {
        return this.i <= this.n ? SubStr(this.s, this.i, 1) : ""
    }

    Expr() {
        v := this.Term()
        loop {
            this.Ws()
            c := this.Cur()
            if (c = "+") {
                this.i++
                v += this.Term()
            } else if (c = "-") {
                this.i++
                v -= this.Term()
            } else
                return v
        }
    }

    Term() {
        v := this.Unary()
        loop {
            this.Ws()
            c := this.Cur()
            if (c = "*") {
                this.i++
                v *= this.Unary()
            } else if (c = "/") {
                this.i++
                d := this.Unary()
                if (d = 0)
                    throw Error("除以零")
                v /= d
            } else
                return v
        }
    }

    Unary() {
        this.Ws()
        c := this.Cur()
        if (c = "-") {
            this.i++
            return -this.Unary()
        }
        if (c = "+") {
            this.i++
            return this.Unary()
        }
        return this.Power()
    }

    Power() {
        base := this.Postfix()
        this.Ws()
        if (this.Cur() = "^") {
            this.i++
            return base ** this.Unary()
        }
        return base
    }

    Postfix() {
        v := this.Primary()
        loop {
            this.Ws()
            if (this.Cur() = "%") {
                this.i++
                v := v / 100
            } else
                return v
        }
    }

    Primary() {
        this.Ws()
        c := this.Cur()
        if (c = "(") {
            this.i++
            v := this.Expr()
            this.Ws()
            if (this.Cur() != ")")
                throw Error("缺少右括号")
            this.i++
            return v
        }
        if (c ~= "[0-9.]") {
            start := this.i
            while (this.i <= this.n && SubStr(this.s, this.i, 1) ~= "[0-9.]")
                this.i++
            txt := SubStr(this.s, start, this.i - start)
            if !IsNumber(txt)
                throw Error("非法数字：" . txt)
            return Number(txt) * 1.0     ; 强制浮点：整数运算下 2^100 会溢出成 0
        }
        if (c ~= "[a-zA-Z]") {
            start := this.i
            while (this.i <= this.n && SubStr(this.s, this.i, 1) ~= "[a-zA-Z0-9_]")
                this.i++
            name := StrLower(SubStr(this.s, start, this.i - start))
            if (name = "pi")
                return 3.141592653589793
            if (name = "e")
                return 2.718281828459045
            this.Ws()
            if (this.Cur() != "(")
                throw Error("未知名称：" . name)
            this.i++
            return CallFn(name, this.Args())
        }
        throw Error("无法解析：" . (c = "" ? "表达式不完整" : c))
    }

    Args() {
        args := []
        this.Ws()
        if (this.Cur() = ")") {
            this.i++
            return args
        }
        loop {
            args.Push(this.Expr())
            this.Ws()
            c := this.Cur()
            if (c = ",") {
                this.i++
                continue
            }
            if (c = ")") {
                this.i++
                return args
            }
            throw Error("参数列表有误")
        }
    }
}

CallFn(name, a) {
    switch name {
        case "sqrt", "abs", "round", "floor", "ceil", "sin", "cos", "tan",
             "asin", "acos", "atan", "log", "ln", "exp":
            Need(name, a, 1)
            switch name {
                case "sqrt":  return Sqrt(a[1])
                case "abs":   return Abs(a[1])
                case "round": return Round(a[1])
                case "floor": return Floor(a[1])
                case "ceil":  return Ceil(a[1])
                case "sin":   return Sin(a[1])
                case "cos":   return Cos(a[1])
                case "tan":   return Tan(a[1])
                case "asin":  return ASin(a[1])
                case "acos":  return ACos(a[1])
                case "atan":  return ATan(a[1])
                case "log":   return Log(a[1])      ; 以 10 为底
                case "ln":    return Ln(a[1])
                case "exp":   return Exp(a[1])
            }
        case "min", "max":
            Need(name, a, 1)
            v := a[1]
            for i, x in a {
                if (i = 1)
                    continue
                v := (name = "min") ? Min(v, x) : Max(v, x)
            }
            return v
        case "mod":
            Need(name, a, 2)
            return Mod(a[1], a[2])
    }
    throw Error("未知函数：" . name)
}

Need(name, a, cnt) {
    if (a.Length < cnt)
        throw Error(name . "() 参数不足")
}

FmtNumber(v) {
    if (v = 0)
        return "0"
    if (Abs(v) >= 1e15 || Abs(v) < 1e-9)
        return Format("{:.10e}", v)            ; 极大/极小走科学计数法
    if (v = Round(v))
        return String(Round(v))
    s := Format("{:.10f}", v)
    s := RTrim(s, "0")
    return RTrim(s, ".")
}

Tip(msg) {
    ToolTip(msg)
    SetTimer(() => ToolTip(), -2000)
}
