#!/usr/bin/env bash
################################################使用说明#############################################
# 注释规范:
# 1. 函数上方连续注释块使用'#:', 以保证help子命令能够正常打印帮助
# 2. 其他地方注释使用'#'

# shell脚本规范
# 1. 内部函数名以'_'为前缀, help不列出
# 2. 函数间传参只能用参数/标准输出/返回值, 不得用全局变量(PROJ_*只读常量除外)
# 3. 函数说明用'#:'写在函数正上方, 仅首行进help; 其它地方只用'#'
# 4. 格式化统一用make pretty
# 5. 静态检查必须0告警(shellcheck, 同样由make pretty执行)
# 6. 语法须兼容bash 3.x.y, 不得使用bash 4及以上特性
# 7. 函数不得与系统命令(含内建命令)同名(help除外); 封装系统命令的函数名加_w(wrap)后缀, 如: wget ==> wget_w
# 8. 不允许在脚本当中让用户确认操作，用户既然执行了某个函数，就已经隐含确认操作
# 9. 禁止在函数的入参当中使用默认值

# 打印规范
# 1. 本规范仅适用给用户阅读提示的信息，函数返回值打印不在此列
# 2. 优先使用printf，少使用甚至不使用echo
# 3. 打印信息格式：<description>, <attr0.Name>: <attr0.Value>, <attr1.Name>: <attr1.Value> ....

# SQL规范
# 1. 匹配规则，若无必要，不使用模糊匹配
####################################################################################################

ART_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
ART_THIS="${ART_ROOT}/${BASH_SOURCE[0]##*/}"
ART_DB_SEP=$'\t'
ART_SQLITE=$(command -v sqlite3 2> /dev/null)

#: 调试
function dbg() {
    echo "${ART_ROOT}"
    echo "${ART_DB_SEP}"
    echo "${ART_SQLITE}"
}

#: 打印命令及功能说明
#: '#:' => 首行进帮助
function help() {
    printf 'Usage: %s <command> [args...]\n\n' "${ART_THIS}"
    awk '
        /^#: / && desc == "" {
            sub(/^#: */, "")
            desc = $0
        }
        /^function / {
            name = $2
            sub(/\(\)/, "", name)
            if (name !~ /^_/) {
                n++
                names[n] = name
                descs[n] = desc
                if (length(name) > maxlen) maxlen = length(name)
            }
            desc = ""
        }
        END {
            for (i = 1; i <= n; i++)
                printf "  %-*s %s\n", maxlen, names[i], descs[i]
        }
    ' "${ART_THIS}"
}

function _main() {
    local funcName="${1-}"
    (($#))   && shift

    if [[ -z ${funcName} ]]; then
        help
        return 0
    fi
    if ! declare -F "${funcName}" > /dev/null 2>&1; then
        printf 'Unknown command: %s, try: %s help\n' "${funcName}" "${ART_THIS}" >&2
        return 127
    fi
    "${funcName}" "$@"
}
_main "$@"
