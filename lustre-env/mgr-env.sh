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

# SQL规范
# 1. 匹配规则，若无必要，不使用模糊匹配

# 解析规范
# 1. SQL行解析变量名: [弃用_]<表缩写>_<列名>, 表缩写: f=fs, h=host, d=disk, cm=clientmount
# 2. 弃用列(查询键复读/用不到)加'_'前缀, 同时豁免shellcheck SC2034, 如: _h_id, _cm_fs_id
# 3. 同函数嵌套解析多行且存在同名列时, 活列带表缩写消歧, 如: d_host_id, h_ip
# 4. 函数级键及直接供函数逻辑消费的活列用裸名, 如: fs_id, host_id, mount_path

# 功能规范
# 1. 除非调试函数,否则禁止使用JOIN查询,JOIN会带来逻辑稍微不清晰,而且在脚本当中很难看
# 2. 以代码清晰度优先,数据量较少,即使遍历也不会有严重的性能问题
####################################################################################################
PROJ_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
PROJ_CUR_SCRIPT="${PROJ_ROOT}/${BASH_SOURCE[0]##*/}"

PROJ_DB_SEP=$'\t'
PROJ_SQLITE=$(command -v sqlite3 2> /dev/null)

PROJ_RUN_DIR="${PROJ_ROOT}/run"
PROJ_SCHEMA="${PROJ_ROOT}/schema.sql"
PROJ_DB="${PROJ_RUN_DIR}/lustre-env.db"

PROJ_FSNAME="benchfs"

#: 重置单个ost: 清挂载→校验标签→强制格式化
#: 用法: ./mgr_env.sh reset_ost <disk_id>
#: <disk_id>: tbl_disk.id
function reset_ost() {
    local disk_id="$1"
    local row
    local _d_id _d_host_id d_fs_id _d_byid _d_mnt _d_idx _d_role

    # 获取磁盘预规划的信息
    if ! row=$(find_disk_by_id "${disk_id}") || [[ -z ${row} ]]; then
        printf 'Failed to get disk by id, disk_id: %s\n' "${disk_id}" >&2
        return 1
    fi
    IFS="${PROJ_DB_SEP}" read -r _d_id _d_host_id d_fs_id _d_byid _d_mnt _d_idx _d_role <<< "${row}"

    # 步骤1: 清挂载(有挂载则umount, 无挂载则跳过)
    if ! clear_target_mount "${disk_id}"; then
        return 1
    fi

    # 步骤2: 校验盘上lustre标签(有标签且不符仅提示, 不中断)
    if ! check_target_label "${d_fs_id}" "${disk_id}"; then
        return 1
    fi

    # 步骤3: 强制格式化
    if ! format_target "${d_fs_id}" "${disk_id}"; then
        return 1
    fi

    printf 'Succeed to reset ost, disk_id: %s\n' "${disk_id}"
    return 0
}

#: 重置当前fs(PROJ_FSNAME)全部ost盘
#: 用法: ./mgr_env.sh reset_current_all_ost
function reset_current_all_ost() {
    local fs_id disk_row
    local -a disk_ids=()
    local disk_id

    # fs_id(失败根因已由get_current_fsid打印)
    if ! fs_id=$(get_current_fsid); then
        return 1
    fi

    # 查当前fs全部ost盘, 列序: id, host_id, fs_id, byid, mnt, idx, role
    if ! disk_row=$(find_disk_by_fsid_role "${fs_id}" "ost"); then
        printf 'Failed to get disk, fs_id: %s, role: ost\n' "${fs_id}" >&2
        return 1
    fi
    if [[ -z ${disk_row} ]]; then
        printf 'No ost disk found, fs_id: %s\n' "${fs_id}" >&2
        return 1
    fi

    # 收集disk_id(全列弃用, 只取id)
    while IFS="${PROJ_DB_SEP}" read -r disk_id _ _ _ _ _ _; do
        [[ -n ${disk_id} ]] || continue
        disk_ids+=("${disk_id}")
    done <<< "${disk_row}"

    # 同步重置: 逐盘执行, 失败即停止(失败根因由reset_ost自报)
    for disk_id in "${disk_ids[@]}"; do
        if ! reset_ost "${disk_id}"; then
            printf 'Failed to reset ost, disk_id: %s\n' "${disk_id}" >&2
            return 1
        fi
    done

    printf 'Succeed to reset all ost, disk_ids: %s\n' "${disk_ids[*]}"
    return 0
}

#: 格式化单个target
#: 用法: ./mgr_env.sh format_target <fs_id> <disk_id>
function format_target() {
    local fs_id="$1"
    local disk_id="$2"
    local row fs_row
    local _d_id d_host_id _d_fs_id d_byid _d_mnt d_idx d_role
    local _f_id fsname mgsnode _f_note
    local cmd

    # 获取磁盘预规划的信息
    if ! row=$(find_disk_by_id "${disk_id}") || [[ -z ${row} ]]; then
        printf 'Failed to get disk by id, disk_id: %s\n' "${disk_id}" >&2
        return 1
    fi
    IFS="${PROJ_DB_SEP}" read -r _d_id d_host_id _d_fs_id d_byid _d_mnt d_idx d_role <<< "${row}"

    # 查询fsname/mgsnode等信息
    if ! fs_row=$(find_fs_by_id "${fs_id}") || [[ -z ${fs_row} ]]; then
        printf 'Failed to get fs by id, fs_id: %s\n' "${fs_id}" >&2
        return 1
    fi
    IFS="${PROJ_DB_SEP}" read -r _f_id fsname mgsnode _f_note <<< "${fs_row}"

    case "${d_role}" in
        ost)
            cmd="mkfs.lustre --fsname=${fsname} --mgsnode=${mgsnode} --ost --index=${d_idx} --force '${d_byid}'"
            ;;
        mdt)
            cmd="mkfs.lustre --fsname=${fsname} --mgsnode=${mgsnode} --mdt --index=${d_idx} --force '${d_byid}'"
            ;;
        mgt)
            cmd="mkfs.lustre --fsname=${fsname} --mgt --force '${d_byid}'"
            ;;
        mgt_mdt)
            cmd="mkfs.lustre --fsname=${fsname} --mdt --mgs --index=${d_idx} --force '${d_byid}'"
            ;;
        *)
            printf 'Failed to format disk, reason: unknown role, role: %s\n' "${d_role}" >&2
            return 1
            ;;
    esac

    if ! exec_on_host "${d_host_id}" "${cmd}"; then
        printf 'Failed to format %s, host_id: %s, byid: %s\n' "${d_role}" "${d_host_id}" "${d_byid}" >&2
        return 1
    fi

    printf 'Succeed to format %s, disk_id: %s, byid: %s, fs_id: %s\n' "${d_role}" "${disk_id}" "${d_byid}" "${fs_id}"
    return 0
}

#: 清除指定主机挂载点: 有挂载则umount, 无挂载则跳过
#: 用法: ./mgr_env.sh clear_mount <host_id> <mnt>
function clear_mount() {
    local host_id="$1"
    local mnt="$2"
    local out
    local cmd

    # findmnt按挂载点查挂载, 无输出且rc=0即未挂载
    if ! out=$(exec_on_host "${host_id}" "findmnt -rn -T '${mnt}'"); then
        printf 'Failed to check mount status, host_id: %s, mnt: %s\n' "${host_id}" "${mnt}" >&2
        return 1
    fi
    if [[ -z ${out} ]]; then
        printf 'Not mounted, skip umount, host_id: %s, mnt: %s\n' "${host_id}" "${mnt}"
        return 0
    fi

    cmd="umount '${mnt}'"
    if ! exec_on_host "${host_id}" "${cmd}"; then
        printf 'Failed to umount, host_id: %s, mnt: %s\n' "${host_id}" "${mnt}" >&2
        return 1
    fi

    printf 'Succeed to clear mount, host_id: %s, mnt: %s\n' "${host_id}" "${mnt}"
    return 0
}

#: 清除目标盘挂载: 有挂载则umount, 无挂载则跳过
#: 用法: ./mgr_env.sh clear_target_mount <disk_id>
function clear_target_mount() {
    local disk_id="$1"
    local row
    local _d_id d_host_id _d_fs_id _d_byid d_mnt _d_idx _d_role

    # 获取磁盘预规划的信息
    if ! row=$(find_disk_by_id "${disk_id}") || [[ -z ${row} ]]; then
        printf 'Failed to get disk by id, disk_id: %s\n' "${disk_id}" >&2
        return 1
    fi
    IFS="${PROJ_DB_SEP}" read -r _d_id d_host_id _d_fs_id _d_byid d_mnt _d_idx _d_role <<< "${row}"

    if ! clear_mount "${d_host_id}" "${d_mnt}"; then
        return 1
    fi

    printf 'Succeed to clear target mount, disk_id: %s, mnt: %s\n' "${disk_id}" "${d_mnt}"
    return 0
}

#: umount单个target
#: 用法: ./mgr_env.sh umount_target <disk_id>
function umount_target() {
    local disk_id="$1"
    local row
    local _d_id d_host_id _d_fs_id _d_byid d_mnt _d_idx _d_role
    local cmd

    # 获取磁盘预规划的信息
    if ! row=$(find_disk_by_id "${disk_id}") || [[ -z ${row} ]]; then
        printf 'Failed to get disk by id, disk_id: %s\n' "${disk_id}" >&2
        return 1
    fi
    IFS="${PROJ_DB_SEP}" read -r _d_id d_host_id _d_fs_id _d_byid d_mnt _d_idx _d_role <<< "${row}"

    cmd="umount '${d_mnt}'"
    if ! exec_on_host "${d_host_id}" "${cmd}"; then
        printf 'Failed to umount target, host_id: %s, mnt: %s\n' "${d_host_id}" "${d_mnt}" >&2
        return 1
    fi

    printf 'Succeed to umount target, disk_id: %s, mnt: %s\n' "${disk_id}" "${d_mnt}"
    return 0
}

#: mount单个target
#: 用法: ./mgr_env.sh mount_target <disk_id>
function mount_target() {
    local disk_id="$1"
    local row
    local _d_id d_host_id _d_fs_id d_byid d_mnt _d_idx _d_role
    local cmd

    # 获取磁盘预规划的信息
    if ! row=$(find_disk_by_id "${disk_id}") || [[ -z ${row} ]]; then
        printf 'Failed to get disk by id, disk_id: %s\n' "${disk_id}" >&2
        return 1
    fi
    IFS="${PROJ_DB_SEP}" read -r _d_id d_host_id _d_fs_id d_byid d_mnt _d_idx _d_role <<< "${row}"

    cmd="mount -t lustre '${d_byid}' '${d_mnt}'"
    if ! exec_on_host "${d_host_id}" "${cmd}"; then
        printf 'Failed to mount target, host_id: %s, byid: %s, mnt: %s\n' "${d_host_id}" "${d_byid}" "${d_mnt}" >&2
        return 1
    fi

    printf 'Succeed to mount target, disk_id: %s, byid: %s, mnt: %s\n' "${disk_id}" "${d_byid}" "${d_mnt}"
    return 0
}

#: 校验target盘上lustre标签与库登记是否一致: 有标签且不符仅提示, 不中断
#: 用法: ./mgr_env.sh check_target_label <fs_id> <disk_id>
function check_target_label() {
    local fs_id="$1"
    local disk_id="$2"
    local row fs_row
    local _d_id d_host_id _d_fs_id d_byid _d_mnt d_idx d_role
    local _f_id fsname _f_mgsnode _f_note
    local expected label

    # 获取磁盘预规划的信息
    if ! row=$(find_disk_by_id "${disk_id}") || [[ -z ${row} ]]; then
        printf 'Failed to get disk by id, disk_id: %s\n' "${disk_id}" >&2
        return 1
    fi
    IFS="${PROJ_DB_SEP}" read -r _d_id d_host_id _d_fs_id d_byid _d_mnt d_idx d_role <<< "${row}"

    # 查询fsname(期望标签前缀来源)
    if ! fs_row=$(find_fs_by_id "${fs_id}") || [[ -z ${fs_row} ]]; then
        printf 'Failed to get fs by id, fs_id: %s\n' "${fs_id}" >&2
        return 1
    fi
    IFS="${PROJ_DB_SEP}" read -r _f_id fsname _f_mgsnode _f_note <<< "${fs_row}"

    case "${d_role}" in
        ost)
            expected="${fsname}-OST$(printf '%04d' "${d_idx}")"
            ;;
        mdt)
            expected="${fsname}-MDT$(printf '%04d' "${d_idx}")"
            ;;
        mgt)
            expected="MGS"
            ;;
        mgt_mdt)
            # 组合盘标签仅体现mdt侧
            expected="${fsname}-MDT$(printf '%04d' "${d_idx}")"
            ;;
        *)
            printf 'Failed to check target label, reason: unknown role, role: %s\n' "${d_role}" >&2
            return 1
            ;;
    esac

    # blkid -s LABEL -o value 直接输出裸标签值
    if ! label=$(exec_on_host "${d_host_id}" "blkid -s LABEL -o value '${d_byid}'"); then
        printf 'Failed to read label, host_id: %s, byid: %s\n' "${d_host_id}" "${d_byid}" >&2
        return 1
    fi

    # 无标签(新盘/上次未格式化)静默跳过; 校验目的是防拿错盘, 不符仅提示不中断
    if [[ -n ${label} && ${label} != "${expected}" ]]; then
        printf 'Label mismatch, host_id: %s, byid: %s, label: %s, expected: %s\n' \
            "${d_host_id}" "${d_byid}" "${label}" "${expected}"
    fi

    printf 'Succeed to check target label, disk_id: %s, expected: %s\n' "${disk_id}" "${expected}"
    return 0
}

#: 获取${PROJ_FSNAME}的fs_id
#: 用法: ./mgr_env.sh get_current_fsid
function get_current_fsid() {
    local row
    if ! row=$(find_fs_by_name "${PROJ_FSNAME}") || [[ -z ${row} ]]; then
        printf 'Failed to get fs by name, name: %s\n' "${PROJ_FSNAME}" >&2
        return 1
    fi
    printf '%s\n' "${row}" | cut -f 1
    return 0
}

#: 在指定主机上执行命令
#: 用法: ./mgr_env.sh exec_on_host <host_id> <cmd>
function exec_on_host() {
    local host_id="$1"
    local cmd="$2"

    local row
    if ! row=$(find_host_by_id "${host_id}") || [[ -z ${row} ]]; then
        printf 'Failed to get host by id, host_id: %s\n' "${host_id}" >&2
        return 1
    fi

    local _h_id _h_note
    local ip port user password
    IFS="${PROJ_DB_SEP}" read -r _h_id ip port user password _h_note <<< "${row}"

    if [[ -z ${password} ]]; then
        ssh -o StrictHostKeyChecking=no -p "${port}" "${user}@${ip}" "${cmd}"
    else
        sshpass -p "${password}" ssh -o StrictHostKeyChecking=no -p "${port}" "${user}@${ip}" "${cmd}"
    fi
    return $?
}

#: 初始化数据库
#: 用法: ./mgr_env.sh db_init
function db_init() {
    local out
    rm -f "${PROJ_DB}"
    mkdir -p "${PROJ_RUN_DIR}"
    if ! out=$("${PROJ_SQLITE}" -batch "${PROJ_DB}" < "${PROJ_SCHEMA}" 2>&1); then
        printf 'Failed to init db, db: %s, error: %s\n' "${PROJ_DB}" "${out}"
        return 1
    fi
    printf 'Succeed to init db, db: %s\n' "${PROJ_DB}"
    return 0
}

#: 执行SQL
#: 用法: ./mgr_env.sh _db_sql <sql>
function _db_sql() {
    local sql="$1" out
    if [[ ! -s ${PROJ_DB} ]]; then
        printf 'Failed to exec sql, db: %s, error: db not found, run first: %s db_init\n' "${PROJ_DB}" "${PROJ_CUR_SCRIPT}" >&2
        return 1
    fi
    if ! out=$("${PROJ_SQLITE}" -batch -readonly -separator "${PROJ_DB_SEP}" "${PROJ_DB}" "${sql}" 2>&1); then
        printf 'Failed to exec sql, db: %s, error: %s\n' "${PROJ_DB}" "${out}" >&2
        return 1
    fi
    printf '%s\n' "${out}"
}

#: 用sqlite自带的表格模式输出
#: 用法: ./mgr_env.sh _db_sql_box <sql>
function _db_sql_box() {
    local sql="$1" out
    if [[ ! -s ${PROJ_DB} ]]; then
        printf 'Failed to exec sql, db: %s, error: db not found, run first: %s db_init\n' "${PROJ_DB}" "${PROJ_CUR_SCRIPT}" >&2
        return 1
    fi
    if ! out=$("${PROJ_SQLITE}" -batch -readonly -column -header "${PROJ_DB}" "${sql}" 2>&1); then
        printf 'Failed to exec sql, db: %s, error: %s\n' "${PROJ_DB}" "${out}" >&2
        return 1
    fi
    printf '%s\n' "${out}"
}

#: 通过fsId查找fs信息
#: 用法: ./mgr_env.sh find_fs_by_id <fs_id>
function find_fs_by_id() {
    local fs_id="$1"
    local sql
    sql="SELECT tbl_fs.id, tbl_fs.fsname, tbl_fs.mgsnode, tbl_fs.note FROM tbl_fs WHERE tbl_fs.id='${fs_id}'"
    _db_sql "${sql}"
}

#: 通过fsname查找fs信息
#: 用法: ./mgr_env.sh find_fs_by_name <fs_name>
function find_fs_by_name() {
    local fsname="$1"
    local sql
    sql="SELECT tbl_fs.id, tbl_fs.fsname, tbl_fs.mgsnode, tbl_fs.note FROM tbl_fs WHERE tbl_fs.fsname='${fsname}'"
    _db_sql "${sql}"
}

#: 通过host_id查找host信息
#: 用法: ./mgr_env.sh find_host_by_id <host_id>
function find_host_by_id() {
    local host_id="$1"
    local sql
    sql="SELECT tbl_host.id, 
                tbl_host.ip, 
                tbl_host.port, 
                tbl_host.user, 
                tbl_host.password, 
                tbl_host.note 
        FROM tbl_host 
        WHERE tbl_host.id='${host_id}'"
    _db_sql "${sql}"
}

#: 通过ip查找host
#: 用法: ./mgr_env.sh find_host_by_ip <ip>
function find_host_by_ip() {
    local ip="$1"
    local sql

    sql="SELECT tbl_host.id, 
                tbl_host.ip, 
                tbl_host.port, 
                tbl_host.user, 
                tbl_host.password, 
                tbl_host.note
        FROM tbl_host
        WHERE tbl_host.ip = '${ip}'"
    _db_sql "${sql}"
}

#: 通过disk_id查找磁盘
#: 用法: ./mgr_env.sh find_disk_by_id <disk_id>
function find_disk_by_id() {
    local disk_id="$1"
    local sql
    sql="SELECT tbl_disk.id,
                tbl_disk.host_id,
                tbl_disk.fs_id,
                tbl_disk.byid,
                tbl_disk.mnt,
                tbl_disk.idx,
                tbl_disk.role
        FROM tbl_disk
        WHERE tbl_disk.id = '${disk_id}'"

    _db_sql "${sql}"
}

#: 通过fs_id查找磁盘
#: 用法: ./mgr_env.sh find_disk_by_fsid <fs_id>
function find_disk_by_fsid() {
    local fs_id="$1"
    local sql
    sql="SELECT tbl_disk.id,
                tbl_disk.host_id,
                tbl_disk.fs_id,
                tbl_disk.byid,
                tbl_disk.mnt,
                tbl_disk.idx,
                tbl_disk.role
        FROM tbl_disk
        WHERE tbl_disk.fs_id = '${fs_id}'"

    _db_sql "${sql}"
}

#: 通过fs_id + role查找磁盘
#: 用法: ./mgr_env.sh find_disk_by_fsid_role <fs_id> <role>
function find_disk_by_fsid_role() {
    local fs_id="$1"
    local role="$2"
    local sql
    sql="SELECT tbl_disk.id,
                tbl_disk.host_id,
                tbl_disk.fs_id,
                tbl_disk.byid,
                tbl_disk.mnt,
                tbl_disk.idx,
                tbl_disk.role
        FROM tbl_disk
        WHERE tbl_disk.fs_id = '${fs_id}' AND tbl_disk.role = '${role}'"

    _db_sql "${sql}"
}

#: 通过host_id查找在该host上所有磁盘
#: 用法: ./mgr_env.sh find_disk_by_hostid <host_id>
function find_disk_by_hostid() {
    local host_id="$1"
    local sql
    sql="SELECT tbl_disk.id,
                tbl_disk.host_id,
                tbl_disk.fs_id,
                tbl_disk.byid,
                tbl_disk.mnt,
                tbl_disk.idx,
                tbl_disk.role
        FROM tbl_disk
        WHERE tbl_disk.host_id = '${host_id}'"

    _db_sql "${sql}"
}

#: 通过client_mount_id查找客户端挂载信息
#: 用法: ./mgr_env.sh find_clientmount_by_id <client_mount_id>
function find_clientmount_by_id() {
    local id="$1"
    local sql
    sql="SELECT tbl_client_mount.id,
                tbl_client_mount.fs_id,
                tbl_client_mount.host_id,
                tbl_client_mount.mnt
        FROM tbl_client_mount
        WHERE tbl_client_mount.id = '${id}'"

    _db_sql "${sql}"
}

#: 通过fs_id+host_id查找客户端挂载信息
#: 用法: ./mgr_env.sh find_clientmount_by_fsid_hostid <fs_id> <host_id>
function find_clientmount_by_fsid_hostid() {
    local fs_id="$1"
    local host_id="$2"
    local sql
    sql="SELECT tbl_client_mount.id,
                tbl_client_mount.fs_id,
                tbl_client_mount.host_id,
                tbl_client_mount.mnt
        FROM tbl_client_mount
        WHERE tbl_client_mount.fs_id = '${fs_id}' AND tbl_client_mount.host_id = '${host_id}'"

    _db_sql "${sql}"
}

#: 使用sqlite自带表格模式展示全部数据
#: 用法: ./mgr_env.sh db_show
function db_show() {
    local sql
    # tbl_host
    sql="SELECT id,
               ip,
               port,
               user,
               password,
               note
        FROM tbl_host"
    printf '### tbl_host\n'
    _db_sql_box "${sql}"

    # tbl_fs
    sql="SELECT id,
               fsname,
               mgsnode,
               note
        FROM tbl_fs"
    printf '\n### tbl_fs\n'
    _db_sql_box "${sql}"
    # tbl_client_mount: fs/host翻译成名字展示
    sql="SELECT tbl_client_mount.id,
               tbl_fs.fsname,
               tbl_host.ip,
               tbl_client_mount.mnt
        FROM tbl_client_mount
        JOIN tbl_fs ON tbl_fs.id = tbl_client_mount.fs_id
        JOIN tbl_host ON tbl_host.id = tbl_client_mount.host_id"
    printf '\n### tbl_client_mount\n'
    _db_sql_box "${sql}"

    # tbl_disk: fs/host翻译成名字展示
    sql="SELECT tbl_disk.id,
               tbl_fs.fsname,
               tbl_host.ip,
               tbl_disk.byid,
               tbl_disk.mnt,
               tbl_disk.role,
               tbl_disk.idx
        FROM tbl_disk
        JOIN tbl_fs ON tbl_fs.id = tbl_disk.fs_id
        JOIN tbl_host ON tbl_host.id = tbl_disk.host_id"
    printf '\n### tbl_disk\n'
    _db_sql_box "${sql}"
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
