-- 适用环境为 MySQL 8.4 和 InnoDB。请在空数据库上执行一次。
-- 应用写入时间前应将数据库连接的会话时区设置为 +00:00。

CREATE DATABASE IF NOT EXISTS lab_equipment_reservation
    CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE lab_equipment_reservation;
SET SESSION time_zone = '+00:00';

CREATE TABLE roles (
    role_id SMALLINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '角色编号',
    role_code VARCHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT '唯一角色代码',
    role_name VARCHAR(64) NOT NULL COMMENT '角色显示名称',
    PRIMARY KEY (role_id),
    CONSTRAINT uq_roles_code UNIQUE (role_code)
) ENGINE=InnoDB COMMENT='校园账号可以分配的角色';

CREATE TABLE permissions (
    permission_id SMALLINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '权限编号',
    permission_code VARCHAR(48) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT '唯一操作权限代码',
    description VARCHAR(160) NOT NULL COMMENT '权限所覆盖的操作范围',
    PRIMARY KEY (permission_id),
    CONSTRAINT uq_permissions_code UNIQUE (permission_code)
) ENGINE=InnoDB COMMENT='后端校验的操作权限';

CREATE TABLE role_permissions (
    role_id SMALLINT UNSIGNED NOT NULL COMMENT '接收授权的角色编号',
    permission_id SMALLINT UNSIGNED NOT NULL COMMENT '授予角色的权限编号',
    granted_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) COMMENT '授权创建时间，统一使用协调世界时',
    PRIMARY KEY (role_id, permission_id),
    KEY ix_role_permissions_permission (permission_id, role_id),
    CONSTRAINT fk_role_permissions_role FOREIGN KEY (role_id) REFERENCES roles (role_id),
    CONSTRAINT fk_role_permissions_permission FOREIGN KEY (permission_id) REFERENCES permissions (permission_id)
) ENGINE=InnoDB COMMENT='角色和权限的多对多关联';

CREATE TABLE app_users (
    user_id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '用户编号',
    campus_no VARCHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT '规范化的校园账号编号',
    display_name VARCHAR(80) NOT NULL COMMENT '账号的显示姓名',
    password_hash VARCHAR(255) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT '编码后的密码哈希',
    role_id SMALLINT UNSIGNED NOT NULL COMMENT '账号当前的角色编号',
    is_enabled TINYINT UNSIGNED NOT NULL DEFAULT 1 COMMENT '启用为一，禁用为零',
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) COMMENT '用户创建时间，统一使用协调世界时',
    PRIMARY KEY (user_id),
    CONSTRAINT uq_app_users_campus_no UNIQUE (campus_no),
    KEY ix_app_users_role (role_id),
    CONSTRAINT fk_app_users_role FOREIGN KEY (role_id) REFERENCES roles (role_id),
    CONSTRAINT ck_app_users_enabled CHECK (is_enabled IN (0, 1))
) ENGINE=InnoDB COMMENT='每个账号只分配一个当前角色';

CREATE TABLE equipment_categories (
    category_id INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '设备分类编号',
    category_code VARCHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT '唯一分类代码',
    category_name VARCHAR(80) NOT NULL COMMENT '设备分类显示名称',
    PRIMARY KEY (category_id),
    CONSTRAINT uq_equipment_categories_code UNIQUE (category_code),
    CONSTRAINT uq_equipment_categories_name UNIQUE (category_name)
) ENGINE=InnoDB COMMENT='设备分类目录';

CREATE TABLE equipment (
    equipment_id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '设备编号，也是预约操作的加锁依据',
    asset_tag VARCHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT '设备上的唯一资产标签',
    category_id INT UNSIGNED NOT NULL COMMENT '设备所属的分类编号',
    equipment_name VARCHAR(100) NOT NULL COMMENT '设备显示名称',
    location VARCHAR(120) NOT NULL COMMENT '设备所在的房间或工位',
    status VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL DEFAULT 'ACTIVE' COMMENT '设备当前运行状态',
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) COMMENT '设备登记时间，统一使用协调世界时',
    PRIMARY KEY (equipment_id),
    CONSTRAINT uq_equipment_asset_tag UNIQUE (asset_tag),
    KEY ix_equipment_category (category_id, equipment_id),
    CONSTRAINT fk_equipment_category FOREIGN KEY (category_id) REFERENCES equipment_categories (category_id),
    CONSTRAINT ck_equipment_status CHECK (status IN ('ACTIVE', 'OUT_OF_SERVICE'))
) ENGINE=InnoDB COMMENT='可预约的实验室设备台账';

CREATE TABLE equipment_unavailable_periods (
    period_id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '停用时段编号',
    equipment_id BIGINT UNSIGNED NOT NULL COMMENT '停用时段关联的设备编号',
    created_by_user_id BIGINT UNSIGNED NOT NULL COMMENT '登记停用的用户编号',
    start_at DATETIME(6) NOT NULL COMMENT '含起点的停用开始时间',
    end_at DATETIME(6) NOT NULL COMMENT '不含端点的停用结束时间',
    reason VARCHAR(500) NOT NULL COMMENT '维护或其他停用原因',
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) COMMENT '停用登记时间，统一使用协调世界时',
    PRIMARY KEY (period_id),
    KEY ix_downtime_equipment_range (equipment_id, start_at, end_at),
    KEY ix_downtime_creator (created_by_user_id),
    CONSTRAINT fk_downtime_equipment FOREIGN KEY (equipment_id) REFERENCES equipment (equipment_id),
    CONSTRAINT fk_downtime_creator FOREIGN KEY (created_by_user_id) REFERENCES app_users (user_id),
    CONSTRAINT ck_downtime_interval CHECK (end_at > start_at)
) ENGINE=InnoDB COMMENT='设备计划停用时段';

CREATE TABLE reservations (
    reservation_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT '接口使用的规范化预约标识',
    equipment_id BIGINT UNSIGNED NOT NULL COMMENT '预约对应的设备编号',
    user_id BIGINT UNSIGNED NOT NULL COMMENT '预约所属的用户编号',
    start_at DATETIME(6) NOT NULL COMMENT '含起点的预约开始时间',
    end_at DATETIME(6) NOT NULL COMMENT '不含端点的预约结束时间',
    status VARCHAR(10) CHARACTER SET ascii COLLATE ascii_bin NOT NULL DEFAULT 'CONFIRMED' COMMENT '预约当前状态',
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) COMMENT '预约创建时间，统一使用协调世界时',
    cancelled_by_user_id BIGINT UNSIGNED NULL COMMENT '执行取消的用户编号',
    cancelled_at DATETIME(6) NULL COMMENT '取消时间，统一使用协调世界时',
    cancel_reason VARCHAR(500) NULL COMMENT '操作者填写的取消原因',
    PRIMARY KEY (reservation_id),
    KEY ix_reservations_equipment_conflict (equipment_id, status, start_at, end_at),
    KEY ix_reservations_user_history (user_id, start_at),
    KEY ix_reservations_cancel_actor (cancelled_by_user_id),
    CONSTRAINT fk_reservations_equipment FOREIGN KEY (equipment_id) REFERENCES equipment (equipment_id),
    CONSTRAINT fk_reservations_owner FOREIGN KEY (user_id) REFERENCES app_users (user_id),
    CONSTRAINT fk_reservations_cancel_actor FOREIGN KEY (cancelled_by_user_id) REFERENCES app_users (user_id),
    CONSTRAINT ck_reservations_interval CHECK (end_at > start_at),
    CONSTRAINT ck_reservations_status CHECK (status IN ('CONFIRMED', 'CANCELLED')),
    CONSTRAINT ck_reservations_cancel_fields CHECK (
        (status = 'CONFIRMED' AND cancelled_by_user_id IS NULL AND cancelled_at IS NULL AND cancel_reason IS NULL)
        OR
        (status = 'CANCELLED' AND cancelled_by_user_id IS NOT NULL AND cancelled_at IS NOT NULL
            AND cancelled_at >= created_at AND cancelled_at < start_at
            AND cancel_reason IS NOT NULL AND CHAR_LENGTH(TRIM(cancel_reason)) > 0)
    )
) ENGINE=InnoDB COMMENT='保留取消历史的设备预约记录';
