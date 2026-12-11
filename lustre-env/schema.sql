
PRAGMA foreign_keys = ON;

-- 主机表: ssh信息
CREATE TABLE IF NOT EXISTS `tbl_host` (
    `id`       INTEGER PRIMARY KEY,           -- 行主键
    `ip`       TEXT NOT NULL UNIQUE,          -- ssh登录地址
    `port`     INTEGER NOT NULL DEFAULT 22,   -- ssh端口
    `user`     TEXT NOT NULL DEFAULT 'root',  -- ssh登录用户名
    `password` TEXT NOT NULL DEFAULT '',      -- ssh登录密码, 空串=走免密
    `note`     TEXT NOT NULL DEFAULT ''       -- 备注
);

-- 文件系统表: 记录服务端拓扑入口
CREATE TABLE IF NOT EXISTS `tbl_fs` (
    `id`      INTEGER PRIMARY KEY,            -- 行主键
    `fsname`  TEXT NOT NULL UNIQUE,           -- lustre文件系统名, 全库唯一, 如 benchfs
    `mgsnode` TEXT NOT NULL,                  -- MGS的lnet地址, 客户端挂载使用, 如 100.100.236.45@o2ib
    `note`    TEXT NOT NULL DEFAULT ''        -- 备注
);

-- 磁盘表
CREATE TABLE IF NOT EXISTS `tbl_disk` (
    `id`      INTEGER PRIMARY KEY,            -- 行主键
    `host_id` INTEGER NOT NULL REFERENCES `tbl_host` (`id`),  -- 盘所在主机, 引tbl_host.id
    `fs_id`   INTEGER NOT NULL REFERENCES `tbl_fs` (`id`),    -- 盘所属文件系统, 引tbl_fs.id
    `byid`    TEXT NOT NULL,                  -- 盘的/dev/disk/by-id/scsi-XXXX路径, 主机内唯一
    `mnt`     TEXT NOT NULL CHECK (`mnt` != ''), -- 服务端挂载点, 必填: lustre服务端OST/MGT/MDT盘都必须挂载
    `idx`     INTEGER NOT NULL,               -- 目标序号: mgt/mdt/ost各自从0编
    `role`    TEXT NOT NULL CHECK (`role` IN ('mgt', 'mdt', 'ost', 'mgt_mdt')), -- 目标角色
    UNIQUE (`host_id`, `byid`),               -- 同一个盘在一台主机只能记录一次
    UNIQUE (`fs_id`, `role`, `idx`)           -- 同一个fs+role+idx唯一
);

-- 客户端挂载表
CREATE TABLE IF NOT EXISTS `tbl_client_mount` (
    `id`      INTEGER PRIMARY KEY,            -- 行主键
    `fs_id`   INTEGER NOT NULL REFERENCES `tbl_fs` (`id`),    -- 挂的是哪个fs, 引tbl_fs.id
    `host_id` INTEGER NOT NULL REFERENCES `tbl_host` (`id`),  -- 挂在哪台客户端, 引tbl_host.id
    `mnt`     TEXT NOT NULL,                  -- 该客户端上的挂载点, 如 /mnt/bc23
    UNIQUE (`host_id`, `mnt`),                -- 一台客户端同一个挂载只能属于一个fs
    UNIQUE (`fs_id`, `host_id`)               -- 同一fs在同一台客户端只登记一次
);

-- 客户端和服务端机器,能够远程
INSERT INTO `tbl_host` (`ip`, `port`, `user`, `password`, `note`) VALUES ('127.0.0.1', 22, 'root', 'password', 'A');
INSERT INTO `tbl_host` (`ip`, `port`, `user`, `password`, `note`) VALUES ('127.0.0.2', 22, 'root', 'password', 'B');
INSERT INTO `tbl_host` (`ip`, `port`, `user`, `password`, `note`) VALUES ('127.0.0.3', 22, 'root', 'password', 'C');

-- 文件系统访问地址
INSERT INTO `tbl_fs` (`fsname`, `mgsnode`, `note`) VALUES ('benchfs', '100.100.236.45@o2ib', 'haha');

-- 客户端挂载点
INSERT INTO `tbl_client_mount` (`fs_id`, `host_id`, `mnt`) SELECT `tbl_fs`.`id`, `tbl_host`.`id`, '/mnt/bc23' FROM `tbl_fs` JOIN `tbl_host` ON `tbl_host`.`ip` = '172.0.37.87' WHERE `tbl_fs`.`fsname` = 'benchfs';

-- 磁盘
INSERT INTO `tbl_disk` (`host_id`, `fs_id`, `byid`, `mnt`, `idx`, `role`) SELECT `tbl_host`.`id`, `tbl_fs`.`id`, '/dev/disk/by-id/scsi-3600b342cce03af86a168dea533000069', '/mnt/benchfs/mdt1', 1, 'mdt' FROM `tbl_host` JOIN `tbl_fs` ON `tbl_fs`.`fsname` = 'benchfs' WHERE `tbl_host`.`ip` = '172.0.37.88';
INSERT INTO `tbl_disk` (`host_id`, `fs_id`, `byid`, `mnt`, `idx`, `role`) SELECT `tbl_host`.`id`, `tbl_fs`.`id`, '/dev/disk/by-id/scsi-3600b342cce03af86a168deaf7000006a', '/mnt/benchfs/ost0', 0, 'ost' FROM `tbl_host` JOIN `tbl_fs` ON `tbl_fs`.`fsname` = 'benchfs' WHERE `tbl_host`.`ip` = '172.0.37.88';
INSERT INTO `tbl_disk` (`host_id`, `fs_id`, `byid`, `mnt`, `idx`, `role`) SELECT `tbl_host`.`id`, `tbl_fs`.`id`, '/dev/disk/by-id/scsi-3600b342cce03af86a168dea05500006c', '/mnt/benchfs/ost1', 1, 'ost' FROM `tbl_host` JOIN `tbl_fs` ON `tbl_fs`.`fsname` = 'benchfs' WHERE `tbl_host`.`ip` = '172.0.37.88';
INSERT INTO `tbl_disk` (`host_id`, `fs_id`, `byid`, `mnt`, `idx`, `role`) SELECT `tbl_host`.`id`, `tbl_fs`.`id`, '/dev/disk/by-id/scsi-3600b342cce03af86a168de948a000068', '/mnt/benchfs/mdt', 0, 'mgt_mdt' FROM `tbl_host` JOIN `tbl_fs` ON `tbl_fs`.`fsname` = 'benchfs' WHERE `tbl_host`.`ip` = '172.0.37.89';
INSERT INTO `tbl_disk` (`host_id`, `fs_id`, `byid`, `mnt`, `idx`, `role`) SELECT `tbl_host`.`id`, `tbl_fs`.`id`, '/dev/disk/by-id/scsi-3600b342cce03af86a168de9041000065', '/mnt/benchfs/ost2', 2, 'ost' FROM `tbl_host` JOIN `tbl_fs` ON `tbl_fs`.`fsname` = 'benchfs' WHERE `tbl_host`.`ip` = '172.0.37.89';
INSERT INTO `tbl_disk` (`host_id`, `fs_id`, `byid`, `mnt`, `idx`, `role`) SELECT `tbl_host`.`id`, `tbl_fs`.`id`, '/dev/disk/by-id/scsi-3600b342cce03af86a168de9fff000066', '/mnt/benchfs/ost3', 3, 'ost' FROM `tbl_host` JOIN `tbl_fs` ON `tbl_fs`.`fsname` = 'benchfs' WHERE `tbl_host`.`ip` = '172.0.37.89';
