#!/usr/bin/env bash
################################################使用说明#############################################
# 注释规范:
# 1. 函数上方连续注释块使用'#:', 以保证help子命令能够正常打印帮助
# 2. 其他地方注释使用'#'

# shell脚本规范
# 1. 内部函数名以'_'为前缀, help不列出
# 2. 函数间传参只能用参数/标准输出/返回值, 不得用全局变量(PROJ_*只读常量除外)
# 3. 函数说明用'#:'写在函数正上方, 仅首行进help; 其它地方只用'#'
# 4. 格式化统一用./entry.sh pretty(shfmt)
# 5. 静态检查必须0告警(shellcheck, 同样由./entry.sh pretty执行)
# 6. 语法须兼容bash 3.x.y, 不得使用bash 4及以上特性
# 7. 函数不得与系统命令(含内建命令)同名(help除外); 封装系统命令的函数名加_w(wrap)后缀, 如: wget ==> wget_w
# 8. 不允许在脚本当中让用户确认操作，用户既然执行了某个函数，就已经隐含确认操作
# 9. 禁止在函数的入参当中使用默认值

# 打印规范
# 1. 本规范仅适用给用户阅读提示的信息，函数返回值打印不在此列
# 2. 优先使用printf，少使用甚至不使用echo
# 3. 打印信息格式：<description>, <attr0.Name>: <attr0.Value>, <attr1.Name>: <attr1.Value> ....
####################################################################################################
PROJ_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
PROJ_CUR_SCRIPT="${PROJ_ROOT}/${BASH_SOURCE[0]##*/}"
PROJ_VENDOR="${PROJ_ROOT}/../vendor"

PROJ_SHFMT="${PROJ_VENDOR}/shfmt-3.14.1/shfmt"
PROJ_SHELLCHECK="${PROJ_VENDOR}/shellcheck-0.11.0/shellcheck"

#: 格式化并静态检查代码
function pretty() {
    local rc=0
    _pretty_shell || rc=1
    return "${rc}"
}

#: 递归格式化并静态检查所有shell脚本
function _pretty_shell() {
    local file rc=0 total=0 fail=0

    local -a blacklist=(
        -path "${PROJ_VENDOR}"
        -o -name '.*'
    )

    local -a suffixes=(
        -name '*.sh'
        -o -name '*.bash'
    )

    local -a find_args=(
        "${PROJ_ROOT}"
        \(
        "${blacklist[@]}"
        \) -prune -o
        \(
        "${suffixes[@]}"
        \)
        -type f
        -print
    )

    while IFS= read -r file; do
        [[ -n ${file} ]] || continue
        total=$((total + 1))
        printf '==> [pretty] %s\n' "${file}"
        if ! _format_shell_file "${file}" ||
            ! _check_shell_file "${file}"; then
            fail=$((fail + 1))
            rc=1
        fi
    done < <(find "${find_args[@]}" || true)

    printf '==> [pretty] total=%d fail=%d\n' "${total}" "${fail}"
    return "${rc}"
}

#: 格式化单个shell文件
function _format_shell_file() {
    local file="$1"
    "${PROJ_SHFMT}" --indent 4 \
              --case-indent \
              --keep-padding \
              --space-redirects \
        --language-dialect auto --write "${file}"
}

#: shellcheck检查单个shell文件
function _check_shell_file() {
    local file="$1"
    "${PROJ_SHELLCHECK}" --check-sourced \
                         --color=auto \
                         --extended-analysis=true \
                         --format=tty \
                         --enable=all \
                         --source-path='SCRIPTDIR' \
                         --shell=bash \
                         --severity=style \
                         --wiki-link-count=0 \
                         --external-sources "${file}"
}

#: 打印命令及功能说明
#: '#:' => 首行进帮助
#: 后续行仅作源码注释
function help() {
    printf 'Usage: %s <command> [args...]\n\n' "${PROJ_CUR_SCRIPT}"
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
    ' "${PROJ_CUR_SCRIPT}"
}

function _main() {
    local funcName="${1-}"
    (($#))   && shift

    if [[ -z ${funcName} ]]; then
        help
        return 0
    fi
    if ! declare -F "${funcName}" > /dev/null 2>&1; then
        printf 'Unknown command: %s, try: %s help\n' "${funcName}" "${PROJ_CUR_SCRIPT}" >&2
        return 127
    fi
    "${funcName}" "$@"
}
_main "$@"
