-- Target: MySQL 8.4, InnoDB. Apply once to an empty schema.
-- Application sessions must set time_zone to +00:00 before writing timestamps.

CREATE DATABASE IF NOT EXISTS lab_equipment_reservation
    CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE lab_equipment_reservation;
SET SESSION time_zone = '+00:00';

CREATE TABLE roles (
    role_id SMALLINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT 'Role identifier',
    role_code VARCHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT 'Stable role code',
    role_name VARCHAR(64) NOT NULL COMMENT 'Human-readable role name',
    PRIMARY KEY (role_id),
    CONSTRAINT uq_roles_code UNIQUE (role_code)
) ENGINE=InnoDB COMMENT='Roles assigned to campus accounts';

CREATE TABLE permissions (
    permission_id SMALLINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT 'Permission identifier',
    permission_code VARCHAR(48) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT 'Stable action permission code',
    description VARCHAR(160) NOT NULL COMMENT 'Scope of the permitted action',
    PRIMARY KEY (permission_id),
    CONSTRAINT uq_permissions_code UNIQUE (permission_code)
) ENGINE=InnoDB COMMENT='Action permissions checked by the backend';

CREATE TABLE role_permissions (
    role_id SMALLINT UNSIGNED NOT NULL COMMENT 'Role receiving the permission',
    permission_id SMALLINT UNSIGNED NOT NULL COMMENT 'Action permission granted to the role',
    granted_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) COMMENT 'Grant creation time in UTC',
    PRIMARY KEY (role_id, permission_id),
    KEY ix_role_permissions_permission (permission_id, role_id),
    CONSTRAINT fk_role_permissions_role FOREIGN KEY (role_id) REFERENCES roles (role_id),
    CONSTRAINT fk_role_permissions_permission FOREIGN KEY (permission_id) REFERENCES permissions (permission_id)
) ENGINE=InnoDB COMMENT='Many-to-many mapping of roles to permissions';

CREATE TABLE app_users (
    user_id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT 'Campus account identifier',
    campus_no VARCHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT 'Canonical campus account number',
    display_name VARCHAR(80) NOT NULL COMMENT 'Name displayed in the application',
    password_hash VARCHAR(255) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT 'Encoded password hash',
    role_id SMALLINT UNSIGNED NOT NULL COMMENT 'Current role of the account',
    is_enabled TINYINT UNSIGNED NOT NULL DEFAULT 1 COMMENT '1 for enabled and 0 for disabled',
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) COMMENT 'Account creation time in UTC',
    PRIMARY KEY (user_id),
    CONSTRAINT uq_app_users_campus_no UNIQUE (campus_no),
    KEY ix_app_users_role (role_id),
    CONSTRAINT fk_app_users_role FOREIGN KEY (role_id) REFERENCES roles (role_id),
    CONSTRAINT ck_app_users_enabled CHECK (is_enabled IN (0, 1))
) ENGINE=InnoDB COMMENT='Campus accounts with one current role each';

CREATE TABLE equipment_categories (
    category_id INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT 'Equipment category identifier',
    category_code VARCHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT 'Stable category code',
    category_name VARCHAR(80) NOT NULL COMMENT 'Display name of the category',
    PRIMARY KEY (category_id),
    CONSTRAINT uq_equipment_categories_code UNIQUE (category_code),
    CONSTRAINT uq_equipment_categories_name UNIQUE (category_name)
) ENGINE=InnoDB COMMENT='Equipment category catalog';

CREATE TABLE equipment (
    equipment_id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT 'Equipment identifier and booking lock anchor',
    asset_tag VARCHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT 'Unique asset label on the equipment',
    category_id INT UNSIGNED NOT NULL COMMENT 'Category of this equipment',
    equipment_name VARCHAR(100) NOT NULL COMMENT 'Equipment display name',
    location VARCHAR(120) NOT NULL COMMENT 'Human-readable room or bench location',
    status VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL DEFAULT 'ACTIVE' COMMENT 'Current operational state',
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) COMMENT 'Registration time in UTC',
    PRIMARY KEY (equipment_id),
    CONSTRAINT uq_equipment_asset_tag UNIQUE (asset_tag),
    KEY ix_equipment_category (category_id, equipment_id),
    CONSTRAINT fk_equipment_category FOREIGN KEY (category_id) REFERENCES equipment_categories (category_id),
    CONSTRAINT ck_equipment_status CHECK (status IN ('ACTIVE', 'OUT_OF_SERVICE'))
) ENGINE=InnoDB COMMENT='Bookable lab equipment inventory';

CREATE TABLE equipment_unavailable_periods (
    period_id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT 'Scheduled downtime identifier',
    equipment_id BIGINT UNSIGNED NOT NULL COMMENT 'Equipment affected by the downtime',
    created_by_user_id BIGINT UNSIGNED NOT NULL COMMENT 'Account that scheduled the downtime',
    start_at DATETIME(6) NOT NULL COMMENT 'Inclusive downtime start in UTC',
    end_at DATETIME(6) NOT NULL COMMENT 'Exclusive downtime end in UTC',
    reason VARCHAR(500) NOT NULL COMMENT 'Maintenance or other downtime reason',
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) COMMENT 'Downtime creation time in UTC',
    PRIMARY KEY (period_id),
    KEY ix_downtime_equipment_range (equipment_id, start_at, end_at),
    KEY ix_downtime_creator (created_by_user_id),
    CONSTRAINT fk_downtime_equipment FOREIGN KEY (equipment_id) REFERENCES equipment (equipment_id),
    CONSTRAINT fk_downtime_creator FOREIGN KEY (created_by_user_id) REFERENCES app_users (user_id),
    CONSTRAINT ck_downtime_interval CHECK (end_at > start_at)
) ENGINE=InnoDB COMMENT='Scheduled downtime intervals';

CREATE TABLE reservations (
    reservation_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT 'Canonical reservation UUID exposed by the API',
    equipment_id BIGINT UNSIGNED NOT NULL COMMENT 'Equipment booked by this reservation',
    user_id BIGINT UNSIGNED NOT NULL COMMENT 'Campus account owning the reservation',
    start_at DATETIME(6) NOT NULL COMMENT 'Inclusive reservation start in UTC',
    end_at DATETIME(6) NOT NULL COMMENT 'Exclusive reservation end in UTC',
    status VARCHAR(10) CHARACTER SET ascii COLLATE ascii_bin NOT NULL DEFAULT 'CONFIRMED' COMMENT 'Current reservation state',
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) COMMENT 'Reservation creation time in UTC',
    cancelled_by_user_id BIGINT UNSIGNED NULL COMMENT 'Account that performed cancellation',
    cancelled_at DATETIME(6) NULL COMMENT 'Cancellation time in UTC',
    cancel_reason VARCHAR(500) NULL COMMENT 'Cancellation reason supplied by the actor',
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
) ENGINE=InnoDB COMMENT='Reservations with retained cancellation records';
