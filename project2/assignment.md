# 项目二正式作业：架构风格选型与数据库架构设计

**选题 · 实验室设备在线预约系统**

本作业沿用项目一。学生可以查找设备、查看空闲时段、提交预约，并在使用开始前取消自己的预约。实验室管理员负责分类管理、设备维护、停用时段和预约处理。首期按一个校区、一个开发团队、统一发布的规模设计。

## 一、架构风格选型论证

### 候选架构风格

| 候选风格 | 核心特征 | 在本系统中的优点 | 在本系统中的缺点 | 适用场景 |
| --- | --- | --- | --- | --- |
| 模块化分层单体 | 后端作为一个应用部署。接口、业务、数据访问各有职责，业务层再按账号与权限、设备台账、预约管理拆分。 | 预约和设备停用共享一套事务规则。权限、预约策略和存取逻辑都有明确归属，便于定位改动。 | 模块随整个后端一起发布。模块之间一旦跨界访问表或内部对象，耦合会逐渐增加。 | 团队较小、业务规则跨模块、各模块发布节奏接近。 |
| 事件驱动架构 | 生产者发布预约确认等事件，订阅者通过消息通道异步处理后续工作。 | 通知、统计等耗时操作可以在预约确认之后处理，消息队列可以吸收下游的短时流量高峰。 | 消费方可能延迟收到事件。消息重试、重复和乱序需要单独处理。 | 有多个异步订阅方，并允许部分业务状态延迟更新。 |
| 微服务架构 | 账号、设备、预约拆成独立部署的服务。各服务拥有自己的数据，通过约定的接口通信。 | 预约服务可以单独扩容或发布，服务边界便于多个团队各自维护。 | 预约确认依赖设备状态和停用信息。拆分写入职责后，要额外处理跨服务超时、重试和一致性。 | 多个团队独立开发，或已有明确的独立扩容、发布和故障隔离需求。 |

### 质量属性对比矩阵

| 质量属性 | 模块化分层单体 | 事件驱动架构 | 微服务架构 |
| --- | --- | --- | --- |
| 数据一致性 | 在同一事务内锁定设备行，重查有效预约和停用时段，再决定写入。 | 将占用判断集中给一个写入方。事件先和业务数据一起写入事务发件箱，提交后再投递，订阅方随后更新。 | 让同一服务管理设备占用和预约确认。若两者由不同服务负责，需要定义协调流程和预约待确认状态。 |
| 性能 | 设备列表分页，空闲查询限定设备和时间范围。缩短写事务能减少热门设备的锁等待。 | 通知和统计可以由后台消费者处理。若预约本身也走异步队列，排队时间会影响学生何时得到结果。 | 预约服务可以独立增加工作实例，同步查询账号或设备时会增加网络往返。 |
| 可维护性 | 把提前量和时长写进预约策略，以仓储组件封装数据库访问。换规则或换仓储可以单独验证。 | 可以通过添加订阅者扩展功能。事件契约变更、消息回放和重复处理需要配套维护。 | 各团队维护自己的服务接口和数据模型。涉及设备状态与预约的规则仍需多方协调。 |
| 可扩展性 | 后端实例可整体横向扩容并共享数据库。同一热门设备仍受该设备行的锁约束。 | 可以分别扩展各类消费者。需要保持顺序时，按设备编号分区，同一热门设备的事件仍集中在一个分区。 | 预约服务可以独立增加实例。单台设备的时间表仍需要统一决策。 |
| 安全性 | 后端从会话取得身份，核验角色权限和预约归属。数据库只接受后端访问。 | 控制谁可以发布和订阅事件，消息只携带必要标识。消费者要检查收到的事件是否符合约定。 | 服务间使用认证和最小权限。资源所属服务负责授权，并分别维护服务身份和访问策略。 |
| 可部署性 | 发布一个后端制品，并按版本执行数据库迁移。任一模块的变更随整个后端上线。 | 在事件格式兼容时，可以分别部署生产者和消费者，同时需要运维消息通道和失败重试。 | 每个服务都能独立部署，但要分别维护接口兼容、健康检查、故障追踪和回滚方案。 |

### 选型决策与权衡

选择**模块化分层单体**。本系统首先要满足两个条件，同一台设备的有效预约不能重叠，且学生只可操作自己有权限的记录。新增预约和管理员设置停用都会改变同一台设备的时间表，放在一个数据库事务里可以复用同一把设备行锁。首期由一个团队开发，整体发布的成本可以接受。

首期暂缓采用事件驱动作为预约主流程。学生确认提交后，需要立即知道预约成功还是时段冲突。当前也没有必须独立处理的通知订阅方。微服务暂缓采用，因为账号、设备和预约还没有需要分别发布或扩容的实际压力，拆出设备与预约服务会增加写入协调。

选用单体后，模块会共享发布周期，最热门设备的写入仍要排队。可以用外部配置和健康检查为后端容器化做准备。后续若经测量确认应用线程长期饱和，优先扩展后端实例。若延迟主要来自单台设备的行锁，先缩短事务并优化范围查询。

## 二、架构风格落地建模

**图 1 · 分层架构落地图**展示浏览器、单体后端各层和数据库的单向调用，见附件 `图1_分层架构.png`。

### 各层职责与核心机制

| 层次 | 本系统中的职责 |
| --- | --- |
| 表现层 | 提供设备检索、空闲时段、预约记录和管理员页面。预约冲突后保留学生已填内容，并刷新空闲时段。 |
| 接口层 | 解析请求，读取登录会话，检查输入。由会话认证的写请求需要校验防跨站请求伪造令牌。把业务结果转换成对应的响应状态。 |
| 业务层 | 账号与权限模块检查角色权限及预约归属。设备台账模块维护分类、设备状态和停用时段。预约模块执行时段查询、预约规则、冲突判断及取消流程。 |
| 数据访问层 | 实现业务层定义的仓储接口，使用参数化查询完成数据读写。锁定设备、重查时段和写入共用同一个事务连接。 |
| 数据存储 | 使用 MySQL 的 InnoDB 存储引擎提供行锁、原子提交、外键和索引。 |

单向调用顺序为「表现层 → 接口层 → 业务层 → 数据访问层 → 数据存储」。预约规则集中在项目一定义的 `ReservationPolicy`。普通设备需至少提前 30 分钟预约，单次最长 2 小时。后端应用装配时注入数据库仓储实现，接口层只需要调用既定的业务操作。将项目一的内存仓储换成 MySQL 仓储时，仍由 `saveIfAvailable` 保持查重与写入的一致性。

提交预约时，先确认登录身份、操作权限和时间参数，再在事务里锁定对应设备行，重新检查设备状态、停用时段及有效预约。通过校验并提交事务后返回 `201`，时段冲突返回 `409`。设备状态变更和停用时段增删也先锁设备行。取消时先锁设备，再复核预约状态、操作者权限和归属。管理员设置停用时段若遇到已确认的预约，须先处理相关预约。

### 架构决策记录

| 编号 | 决策点 | 备选方案 | 选择结果 | 理由与代价 |
| --- | --- | --- | --- | --- |
| 决策 01 | 后端如何部署 | 分层单体、事件驱动、微服务 | 模块化分层单体 | 设备与预约共享事务，开发和排查路径较短。各模块共享一套发布节奏和后端容量。 |
| 决策 02 | 如何防止重复占用设备 | 固定槽位占用、只锁匹配的预约行、锁设备主记录 | 使用可变长度区间，写入前锁定设备主记录 | 设备即使还没有预约，也有一行可以加锁。不同设备可独立写入，同一台设备的竞争写入需要等待。 |
| 决策 03 | 怎样分配用户权限 | 写死角色判断、一个用户持有多个角色、一个当前角色对应多项权限 | 一个用户保留一个当前角色，角色与权限通过中间表关联 | 符合项目一的角色替换操作。相同权限可以复用，具体预约仍要检查归属。 |

## 三、数据库架构设计

**图 2 · 实体关系图**展示 8 个实体的 43 个字段、主外键和联系基数，见附件 `图2_实体关系图.png`。可编辑图源使用 Graphviz 绘制，工程文件为 `project2/diagrams/er-model.dot`。

### 联系基数与建模选择

| 实体 | 基数与设计 |
| --- | --- |
| 角色（`roles`）与用户（`app_users`） | 一个角色可分配给零个或多个用户，每个用户有且只有一个当前角色。角色替换时更新用户记录里的角色编号。 |
| 角色、权限（`permissions`）与角色权限（`role_permissions`） | 角色和权限是多对多。一种角色可拥有多项权限，同一项权限可分配给多个角色。用中间表将其拆成两条一对多联系，以角色编号和权限编号组成联合主键，防止同一份授权被重复登记。 |
| 设备分类（`equipment_categories`）与设备（`equipment`） | 一种分类可包含零台或多台设备，每台设备归属一种分类。同名设备通过唯一资产标签区分。 |
| 设备、预约（`reservations`）与停用时段（`equipment_unavailable_periods`） | 一台设备可有零条或多条预约及停用记录。每条预约和停用记录只对应一台设备。 |
| 用户与预约、停用记录 | 每条预约只属于一个用户。已取消的预约有一名取消人，可以是预约本人或有权处理的管理员。已确认预约的取消人为空。每条停用记录有一名登记人。 |

### 第三范式与受控冗余

第三范式的基本要求是避免非键字段对候选键产生传递依赖。用户姓名保存在用户表，角色名称保存在角色表，设备分类名称保存在分类表。预约只保存用户与设备编号及预约本身的事实。授权时间同时依赖角色、权限这两个主键字段。当前设备位置只是设备的一个描述字段，若后续房间需要单独维护容量或负责人，届时可增加房间实体。

预约状态 `status` 是有意保留的冗余。在已确认、已取消两种状态下，可以通过取消字段是否有值推导状态。独立保存状态后，冲突查询可以先按设备编号和预约状态过滤，再按开始时间扫描。检查约束将预约状态和取消人、取消时间、取消原因绑定，取消事务同时更新这些字段。可用时段由设备状态、停用记录和有效预约即时计算。

### 时间区间与并发规则

数据库时间统一按协调世界时保存。客户端传入带时区偏移的时间，后端转换后再存储，数据库连接的会话时区也使用零时区。预约和停用采用左闭右开区间，计入开始时间，排除结束时间。两段时间同时满足「已有开始时间早于新结束时间」和「已有结束时间晚于新开始时间」时判为重叠。例如上午 10 点至 11 点和 11 点至 12 点可以相邻。

各写入入口在同一个事务里按设备主键执行 `SELECT ... FOR UPDATE`，拿到行锁后读取当前有效记录，再决定提交或回滚。预约取消保留原预约编号，并登记取消人、时间和理由。相同取消请求再次到达时，先重新检查访问权限，再返回已登记的结果。单行检查约束负责校验同一条记录的起止时间及状态，跨行的时间冲突靠设备锁和事务内查询控制。 [MySQL 锁定读说明](https://dev.mysql.com/doc/refman/8.4/en/innodb-locking-reads.html) · [MySQL 检查约束说明](https://dev.mysql.com/doc/refman/8.4/en/create-table-check-constraints.html)

## 四、建表脚本与工程交付

### 建表脚本

以下脚本用于在空的 MySQL 8.4 数据库上首次建表。角色、权限和设备分类是供其他表引用的基础表。用户、设备、授权关系、停用时段和预约按图 2 设置外键。InnoDB 的默认外键动作会阻止删除仍被引用的记录，账号停用时可以改启用标记以保留既有预约历史。 [MySQL 外键约束说明](https://dev.mysql.com/doc/refman/8.4/en/constraint-foreign-key.html)

```sql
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
```

### 建表执行与验证

使用 MySQL 8.4.11 命令行在隔离的本地实例中执行建表脚本，退出码为 `0`。`SHOW TABLES` 返回了 8 张表。数据库元数据确认 8 张表均使用 InnoDB，43 个字段均有中文注释，实际存在 8 个主键、9 个外键、6 个唯一约束和 6 个检查约束。图 3 展示了实际命令输出，运行记录和验证代码收录在工程的 `project2/verification/` 目录。

| 验证项目 | 实际结果 |
| --- | --- |
| 重复授权和无效外键 | 重复添加同一条角色授权、给授权记录写入不存在的权限编号，均被数据库拒绝。 |
| 不合法的停用与取消记录 | 开始和结束时间相等的停用时段，以及缺少取消信息的已取消预约，均被检查约束拒绝。 |
| 同一设备与不同设备的加锁 | 第一个连接持有设备行锁时，第二个连接使用 `NOWAIT` 加锁失败。另一台设备仍能独立加锁。第一个连接提交后，重查能发现已提交的重叠预约。 |
| 相邻预约与设备停用 | 上一笔结束时恰好开始的预约不判为重叠。与维护时段相交的区间可以被停用查询检出。 |
| 取消后保留历史并释放时段 | 完整取消后仍查到原预约记录，该区间退出有效占用计算。 |

### Git 仓库与提交记录

工程分支收录实体关系图源文件、建表脚本、数据库验证记录和作业正文。 [GitHub 项目 2 工程目录](https://github.com/Wu-wei-tian/lab-equipment-reservation/tree/project-2-database-architecture/project2)

以下是 `git log --oneline` 中对应图纸、建表脚本和数据库验证的三条提交。

```text
8112213 验证：复测建表约束与设备行锁并保存中文结果
4bb5673 建表：将表和字段注释全部改为中文
ccd8b41 图纸：将分层架构与实体关系图改用中文标注
```

### 图片清单

- 图 1 · 分层架构落地图，说明各层职责和单向调用。附件 `图1_分层架构.png`。
- 图 2 · 实体关系图，说明账号与权限、设备及预约之间的数据联系。附件 `图2_实体关系图.png`。
- 图 3 · MySQL 建表验证，展示实际命令输出、表清单及约束检查结果。附件 `图3_MySQL建表验证.png`。

---

## 五、深度学习要求（201–202 班）

### 第一步　对比反思表

AI 初案强调固定时段、短时缓存和预约确认事件。定稿把预约冲突、设备停用和用户权限放在同一条写入流程里检查，优先解决校内场景中的实际冲突。

| 对比维度 | AI 生成的方案 | 本作答稿的方案 | 最终采纳内容及理由 |
| --- | --- | --- | --- |
| 候选风格列举 | 列出分层单体、事件驱动和微服务，主要比较通知模块能否独立订阅预约确认事件。 | 比较同样三种风格，重点分析设备停用与学生预约能否复用写入规则，以及团队能否承担额外运维。 | 保留三种候选。评估时优先看设备状态、停用和预约之间的事务边界，因为这三项会直接影响学生能否预约成功。 |
| 质量属性权衡 | 将时间划成固定 30 分钟槽位，建立唯一占用键，并对空闲信息做短时缓存，减轻查询压力。 | 保留任意合法开始、结束时间，设备和时段范围查询后，在写事务中锁设备重查，同时校验会话身份及记录归属。 | 采纳按设备缩小并发范围的思路。可变区间支持 45 分钟预约，也能准确处理首尾相接的时间。空闲查询即使做缓存，最终确认仍取决于事务内的当前数据。 |
| 最终选型与理由 | 建议分层单体配合事务发件箱，在预约确认后发布消息供通知与报表订阅。 | 采用模块化分层单体，保留账号与权限、设备台账、预约管理三个模块。在事务提交后直接把结果返回页面。 | 采纳分层和模块划分。当前靠预约页面和记录即可说明结果，增加消息通道会带来重复投递和积压处理。接受后端统一发布，优先做好设备锁和授权检查。 |

### 第二步　逆向工程解释

| AI 的设计点 | 这样设计的原因 | 成立的前提 | 本系统是否满足及如何调整 |
| --- | --- | --- | --- |
| 用角色权限表连接角色和权限 | 一个角色可有多项权限，一个权限也能分给多个角色。由两个外键组成的联合主键可以拦截重复授权。 | 一个角色和一项权限的组合只需保存一份当前授权，权限代码具有明确含义。 | 满足。学生和管理员可以共用查看预约的权限，具体能查看哪些记录，由预约模块结合记录归属判断。 |
| 初案用设备编号与槽位起点组成唯一占用键 | 固定网格下，两笔重叠预约会占到至少一个相同槽位，唯一键可以拒绝第二次占用。 | 预约和停用都按同样的固定网格记录，多个槽位必须在同一事务里写入。 | 项目一允许 45 分钟等可变长度预约。定稿保存准确的起止时刻，通过设备锁及半开区间重查规则判断冲突。 |
| 预约表和停用时段表分别引用设备主键 | 两类记录的使用目的和生命周期不同。外键防止出现找不到设备的记录，也能依据同一个设备编号确定加锁对象。 | 每条预约或停用记录只影响一台设备，设备编号在这些记录存续期间保持稳定。 | 满足。设备停用保留设备行，查空闲时同时扣除有效预约和停用区间，两类写入在同一个设备行上排队。 |
| 预约表保存状态并约束取消字段 | 用设备编号和状态作为复合索引的前导字段，可缩小冲突查询范围。检查约束可拦下只有取消状态、没有取消原因的记录。 | 预约当前只有已确认、已取消两种持久状态，并在一个事务中更新状态和取消信息。 | 满足。定稿保留原预约编号和取消历史，取消人、取消时间和原因须同时齐全。已取消记录不再参加占用判断。 |

### 第三步　苏格拉底式对话日志

以下六轮问答由 AI 代拟，回答依据本作答稿的架构决策、数据库设计和实测结果。

1. **AI 追问**　学生提交预约和管理员登记停用同时到达，如果由两个服务各自判断，谁负责保证最后只有一个写入生效？

   **作答回应**　两边都能读取同一时段的旧数据，各自检查后写入会发生竞争。把两个写入放进同一个后端，规定它们先锁同一台设备，再重新检查有效预约和停用时段。这样后拿到锁的请求会看到先提交的结果，冲突时返回 `409`。

2. **AI 追问**　某台设备从未有人预约。两个人同时提交第一笔预约，只锁已经存在的预约记录会锁到什么？

   **作答回应**　此时预约结果集可能为空，缺少一条双方都会锁住的已存在预约行。设备台账里始终有对应设备的主记录，因此改为先锁设备行。数据库双连接实测确认，同一设备的第二个写入连接不能同时取得锁，另一台设备可以独立加锁。

3. **AI 追问**　上一笔预约 11 点结束，新预约 11 点开始，又遇到 11 点 15 分起的设备停用。这笔新预约能成立吗？

   **作答回应**　能不能成立要分别查预约与停用。半开区间允许新预约从 11 点开始。如果新预约持续到 11 点半，就与 11 点 15 分开始的停用时段交叠，应拒绝提交。两类冲突查询使用同一组严格不等式，避免首页空闲查询和提交前校验产生不同判断。

4. **AI 追问**　学生已经有取消预约权限，并取得了别人的预约编号，为什么还要查询预约归属？

   **作答回应**　取消权限说明该账号具备执行这一操作的资格，归属检查决定它能操作哪一条记录。后端从会话取得用户编号，在锁内重读预约并核对归属，管理员通过专门授权路径执行取消。取消人和预约人分别记录，管理员代取消时也能找到实际操作者。

5. **AI 追问**　取消后还需要保留预约记录，怎样保证该时段能重新使用，并避免出现已取消但缺少原因的数据？

   **作答回应**　冲突查询只选择已确认预约。取消时在同一事务更新预约状态、取消人、时间和理由，检查约束会拒绝不完整的数据。实测显示合法取消后仍可查到原预约记录，原区间已经退出有效占用计算。

6. **AI 追问**　热门设备的预约请求量翻倍。什么时候增加后端实例会有效，什么时候应先处理数据库事务？

   **作答回应**　先观察热门设备的锁等待、其他设备的响应时间，以及应用线程和数据库连接是否排队。如果延迟集中在同一设备的行锁，优先缩短事务和优化索引。如果应用线程普遍饱和、数据库仍有余量，增加后端实例才可能提高吞吐。这个判断由运行数据决定。

### 第四步　白纸默画

默画时我漏掉了______，因为______。

图 4 · 白纸默画的分层架构草图和实体关系草图。附件 `第四步_默画.jpg` 待本人完成。

工程仓库提供三张图片。 [分层架构落地图](diagrams/layered-architecture.png) · [实体关系图](diagrams/er-model.png) · [数据库建表验证](verification/mysql-verification.png)
