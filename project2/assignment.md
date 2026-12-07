# 项目二正式作业：架构风格选型与数据库架构设计

**选题 · 实验室设备在线预约系统**

This design continues Project 1. Students can find lab equipment, check availability, make bookings, and cancel their own reservations before the start time. Lab administrators manage the equipment catalog, downtime, and reservations. The initial operating assumption is one campus and one team deploying the backend.

## 一、架构风格选型论证

### 候选架构风格

| Candidate | Core characteristic | Advantage for this system | Cost or limitation | Suitable scenario |
| --- | --- | --- | --- | --- |
| Layered modular monolith | One backend deployable. The interface, business logic, and data access follow layer boundaries. The business layer contains accounts, equipment, and reservations. | Reservation and downtime changes can use a single InnoDB transaction. Java module boundaries provide a place for each rule. | Releases and backend capacity are shared. Poorly enforced package boundaries can lead to cross-module coupling. | A small team with common release cycles and business rules spanning several modules. |
| Event-driven architecture | Producers publish events such as `ReservationConfirmed`. Consumers subscribe and process events asynchronously. | Independent consumers can handle high-latency side effects such as notifications without blocking the booking response. A queue can absorb bursts of consumer work. | Retries, duplicate delivery, and out-of-order events require explicit handling. Consumers can see different states while events are in flight. | Systems with several asynchronous consumers and a clear way to tolerate delayed updates. |
| Microservices | Accounts, equipment, and reservations run as independently deployable services with explicit APIs and data ownership. | A reservation service can scale separately from account management. Service boundaries permit separate release schedules. | Booking still depends on equipment status and downtime. Splitting write ownership introduces cross-service failure handling and requires a way to preserve the scheduling invariant. | Several teams, proven differences in scaling needs, or a requirement to isolate releases and failures. |

### 质量属性对比矩阵

| Quality attribute | Layered modular monolith | Event-driven architecture | Microservices |
| --- | --- | --- | --- |
| Consistency | Lock the equipment row, read current reservations and downtime, and write in one transaction. | Assign booking and downtime decisions to one authoritative writer. Publish the result after commit through a transactional outbox. Consumers may process it later. | Keep equipment occupancy and reservation confirmation under one service owner, or introduce a cross-service coordination protocol and a pending booking state. |
| Performance | Filter lookups by equipment and time range, paginate the catalog, and keep the write transaction short. One device can become a lock bottleneck. | Move notification and reporting work to consumers. Queue delay is visible to clients if the main reservation decision is asynchronous. | Deploy more reservation workers for application bottlenecks. Remote calls to equipment or account services add round-trip time to synchronous requests. |
| Maintainability | Change lead-time rules in `ReservationPolicy`. Keep SQL inside repositories and test service behavior through repository ports. | Add a notification consumer through a versioned event contract. Support for duplicate and replayed messages adds tests and operational runbooks. | Define team-owned service APIs and data models. A change to booking and downtime rules requires coordination if those rules span services. |
| Scalability | Scale the complete Java backend when its workers saturate. Replicas share the same database and device locks. | Scale consumers separately and partition occupancy events by equipment ID if order matters. Demand for one device still concentrates in one partition. | Scale reservation services separately from account services. Each popular device still needs a single consistent schedule. |
| Security | Derive identity from the session and check permissions and reservation ownership on the server. Give database access only to the backend. | Apply broker permissions per producer and consumer and send only necessary identifiers. Each consumer validates the events it handles. | Use authenticated service calls, scoped identities, and authorization checks at the service that owns the resource. Manage credentials and policies in multiple services. |
| Deployability | Deploy one backend artifact and run versioned database migrations. A module change travels with the shared backend release. | Deploy producers and consumers independently when event versions are compatible. Operate the broker, retry policy, and dead-letter handling. | Deploy each service separately with compatible APIs, health checks, tracing, and separate rollback plans. |

### 选型决策与权衡

Use a layered modular monolith. The design gives first priority to preventing overlapping bookings and enforcing access control. Booking and downtime both affect the same equipment schedule, so a single transaction can check both before it returns a successful result. Shared releases are acceptable for one campus and a single team.

Defer an event-driven booking path. A student needs an immediate confirmation or conflict result, and the current scope has no independent notification consumers. Defer microservices because splitting the reservation and equipment write paths would add coordination to the most sensitive transaction. This choice accepts whole-backend releases and limits throughput on a single popular device. Measure application queueing, database connection use, and equipment lock waits before choosing an optimization. Consider isolating a module when independent scaling or release needs persist and its transaction boundary is clear.

Cloud-native deployment can follow the same design. External configuration and a health endpoint would support container packaging of one backend. The first release needs a single application deployment and a private MySQL connection.

## 二、架构风格落地建模

**图 1 · 分层架构落地图**展示浏览器、单体后端三层和 MySQL 的运行时单向调用，见附件 `图1_分层架构.png`。

### 分层职责与核心机制

| Layer | Responsibilities in this system |
| --- | --- |
| Presentation | Collect equipment filters and time ranges, show free intervals and booking status, and refresh availability after a conflict. |
| Interface | Parse HTTP/JSON, resolve the logged-in account from the session, verify the cross-site request forgery (CSRF) token for cookie-authenticated writes, and map business outcomes to HTTP responses. |
| Business | The accounts module enforces role-based access control (RBAC) and record ownership. Equipment manages categories, status, and downtime. The reservation module validates lead time and duration, checks conflicts, and coordinates creation and cancellation. |
| Data access | Implement the core's repository ports using parameterized SQL. Use the same transaction connection for the equipment lock, current reads, and writes. |
| Data store | InnoDB provides row locks, atomic commits, referential checks, and indexes. |

The browser calls the HTTP layer, the HTTP layer calls business use cases, and business use cases call repository ports. The Java application entry point injects MySQL implementations of those ports. Project 1's `ReservationPolicy` remains responsible for the lead-time and duration rules. Standard equipment requires at least 30 minutes of lead time and allows a booking of up to two hours. The adapter can replace the in-memory repository through the `saveIfAvailable` contract, with SQL contained in the data access layer.

A booking validates the user and the requested time, obtains the equipment's row lock, then checks the equipment state, scheduled downtime, and confirmed reservations. It commits before returning `201 Created`. A conflicting interval returns `409 Conflict`. The equipment module takes the same lock when it changes operational status or adds or removes downtime. Cancellation takes the equipment lock and then rechecks the reservation and actor. A new downtime interval that overlaps a confirmed reservation is rejected until the relevant booking has been handled.

### 架构决策记录（ADR）

| ADR | Decision | Alternatives | Choice | Rationale and trade-off |
| --- | --- | --- | --- | --- |
| ADR-01 | Backend deployment boundary | Layered monolith, event-driven core, independently deployed microservices | Layered modular monolith | A shared transaction covers equipment and reservation writes. All backend modules share a release and initial capacity plan. |
| ADR-02 | Enforce non-overlapping equipment bookings | Fixed slot claims, locking only matched reservations, locking the equipment row | Variable-length intervals with a per-equipment row lock | The device row exists even when its schedule is empty. Requests on different devices can proceed independently. Competing writes for the same device wait or time out. |
| ADR-03 | Model account permissions | Hard-coded role checks, multiple current roles per user, one current role with permission mapping | One current role per user, many-to-many role and permission grants | Project 1 replaces a user's role as a single operation. Shared permissions can be maintained centrally, while reservation ownership is still checked for each resource. |

## 三、数据库架构设计

**图 2 · ER 图**展示 8 个实体的属性、主外键及关系基数，见附件 `图2_ER图.png`。Editable Graphviz source is in `project2/diagrams/er-model.dot`.

### 基数与建模说明

| Relationship | Cardinality and design |
| --- | --- |
| Role and account | A role has zero or more accounts. Each account has one current role through `app_users.role_id`. An administrator replaces that role as a single action. |
| Role and permission | A role can grant many permissions, and a permission can be shared by many roles. `role_permissions` implements both sides as one-to-many relationships. Its composite primary key prevents duplicate grants. |
| Equipment category and equipment | One category can contain many items. Every equipment item belongs to one category. The asset tag is unique even if several items have the same equipment name. |
| Equipment and schedule | One equipment item can have many reservations and many downtime intervals. Every reservation and downtime interval points to one item. |
| Account and schedule | Each reservation has one owner. A cancelled reservation has one cancellation actor, which can be the owner or an authorized administrator. A confirmed reservation has no cancellation actor. Each scheduled downtime record has one creating account. |

### 第三范式与保留的冗余

Third normal form (3NF) keeps attributes dependent on a key of their own table and avoids transitive dependencies through unrelated attributes. User display names are stored with accounts, role names with roles, and category names with categories. Booking rows store identifiers and booking facts. The grant timestamp belongs to the complete `(role_id, permission_id)` key. Location is a textual property of the equipment in this scope. A dedicated room entity would be warranted if rooms acquire their own managed attributes.

The `reservations.status` column is an intentional redundancy. In this two-state model, it is derivable from the cancellation fields. Keeping the column enables an equality filter on `(equipment_id, status)` before the index scans by `start_at`. A `CHECK` constraint ties the state to the presence of the cancellation actor, time, and reason. A valid cancellation updates those fields in the same transaction. Availability is derived from equipment state, downtime, and confirmed reservations at query time.

### 时间区间与一致性

Store all date-time values in UTC. The client sends an offset, the application normalizes the time, and connections use UTC for database-generated timestamps. Both bookings and downtime use half-open intervals `[start_at, end_at)`. An existing interval overlaps a new one when `existing.start_at < new_end` and `existing.end_at > new_start`. A booking ending at 11:00 and a booking starting at 11:00 may therefore share that boundary.

Every schedule writer first locks the equipment row by primary key with `SELECT ... FOR UPDATE` in the transaction. It then reads the necessary current rows, applies the rule, and commits or rolls back. Cancellation preserves the reservation UUID and records the actor, time, and reason. A retry with the same cancellation returns the existing result after rechecking access. This discipline belongs to every write entry point because a row-level `CHECK` can validate the time order inside one row, while overlap is a condition between rows. [MySQL locking reads](https://dev.mysql.com/doc/refman/8.4/en/innodb-locking-reads.html) · [MySQL CHECK constraints](https://dev.mysql.com/doc/refman/8.4/en/create-table-check-constraints.html)

## 四、DDL 工程化交付

### 建表脚本

Apply this one-time schema to an empty MySQL 8.4 database. `roles`, `permissions`, and `equipment_categories` are parent catalogs referenced by their dependent tables. The relationship tables and business entities enforce the foreign keys shown in the ER diagram. The InnoDB default foreign-key action restricts deletion while dependent rows exist. Disable an account that must remain in booking history. [MySQL foreign-key constraints](https://dev.mysql.com/doc/refman/8.4/en/constraint-foreign-key.html)

```sql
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
```

### MySQL 实际执行与结果

The MySQL 8.4.11 command-line client applied the schema to an isolated local instance and returned exit code `0`. `SHOW TABLES` returned all 8 tables and the catalog reported 8 InnoDB tables, 8 primary keys, 9 foreign keys, 6 unique constraints, and 6 check constraints. The 43 columns had comments. Figure 3 is a screenshot of the captured command-line results rendered for readability. The test script and raw transcript are in `project2/verification/`.

| Check | Observed result |
| --- | --- |
| Duplicate role grant and orphan permission | MySQL rejected both writes. |
| Empty downtime interval and incomplete cancellation | MySQL rejected both rows through their `CHECK` constraints. |
| Two writers on the same device | A second connection could not acquire the locked device with `NOWAIT`. A different device remained lockable. A new current read found the first writer's committed overlap. |
| Adjacent booking and maintenance interval | The boundary at 11:00 caused no booking overlap. An interval intersecting scheduled maintenance was detected. |
| Valid cancellation | The history row remained and its interval stopped counting toward active occupancy. |

These checks exercise the SQL schema and the per-equipment transaction protocol using MySQL CLI sessions. End-to-end HTTP behavior and peak-load capacity remain outside the scope of this database test.

### Git 仓库与提交记录

工程分支保留 ER 图源文件、DDL、MySQL 验证记录和作业正文。 [GitHub 项目 2 工程目录](https://github.com/Wu-wei-tian/lab-equipment-reservation/tree/project-2-database-architecture/project2)

`git log --oneline` 中记录建模、建表、实测的提交如下。

```text
83818da test: verify MySQL constraints and per-device booking locks
4d0ccfc feat: add MySQL schema for access, inventory, and reservations
5442906 docs: model lab equipment reservation architecture and entities
```

### 图片清单

- 图 1 · 分层架构落地图，展示后端层次、模块职责与单向调用。附件 `图1_分层架构.png`。
- 图 2 · ER 图，展示用户权限和设备预约的数据模型。附件 `图2_ER图.png`。
- 图 3 · MySQL 命令行建表与查询结果，展示版本、表清单和约束计数。附件 `图3_MySQL建表验证.png`。

---

## 五、深度学习要求（201–202 班）

### 第一步　对比反思表

AI 初案按「固定 30 分钟时段、预约确认事件、空闲缓存」生成。表中「你的方案」指本作答稿的 AI 辅助设计。学生独立选型及定稿依据待本人核对后补充。

| 对比维度 | AI 生成的方案 | 你的方案 | 你最终采纳了什么 / 为什么 |
| --- | --- | --- | --- |
| 候选风格列举 | 以分层单体、事件驱动和微服务为候选，重点比较预约确认事件如何传播。 | 保留三个候选，按账号与权限、设备台账、预约管理的实际职责评估。把设备停用和预约写入的依赖作为比较起点。 | 保留三种候选。设备停用常和预约争用同一台设备，是否能共用事务比事件传播方式更先影响选型。 |
| 质量属性权衡 | 30 分钟固定时段配唯一占用键，以短时缓存和异步通知降低读压力。 | 优先保证不重叠和访问权限。保留起止时间，按设备和时间范围查空闲，提交时锁设备并重查。 | 采纳按设备缩小并发范围的思路。允许 45 分钟预约和相邻预约，因此保留可变区间。缓存可用时只作为查询加速，确认仍取决于事务中的当前状态。 |
| 最终选型与理由 | 分层单体加事务发件箱，预约确认后发布事件供未来订阅者消费。 | 单独采用模块化分层单体。预约确认直接返回提交结果，停用和预约共用 MySQL 事务。 | 采纳模块化分层。当前的确认结果由网页和预约记录提供，接受后端整体发布，把精力放在设备锁和权限规则上。 |

### 第二步　逆向工程解释

| AI 的设计点 | 它这样设计的原因 | 成立的前提 | 你的系统是否满足；若不满足怎么改 |
| --- | --- | --- | --- |
| 以 `role_permissions(role_id, permission_id)` 消解多对多 | 一个角色可以有多项权限，同一权限也可以授给多个角色。联合主键同时确定授权记录和拦截重复授权。 | 权限有稳定代码，同样的角色与权限组合只保留一条当前授权。 | 满足。学生和管理员都可读预约，读取范围由资源归属检查进一步决定。同一种读操作可共用一个权限代码。 |
| 初案用 `slot_claims(equipment_id, slot_start)` 的唯一键防重叠 | 固定槽位下，两笔重叠预约必定争抢至少一个相同键，数据库能拒绝重复写入。 | 所有预约和停用都按同一时间网格取整并声明占用，多个槽位的占用在同一事务里完成。 | 当前需要保留 45 分钟等可变区间。改用明确的起止时间，预约和停用先锁同一设备行，再用严格不等式判交叠。 |
| 预约、停用分别指向同一设备主键 | 两种时间记录生命周期不同，外键能防止出现没有设备的记录，并给事务提供共同的锁定对象。 | 每条记录只影响一台已登记设备，设备主键在记录存续期间稳定。 | 满足。设备停用保留设备行。查空闲时同时扣除停用和有效预约，写入时二者都沿同一路径锁设备。 |
| 保留 `reservations.status` 并给取消字段加 `CHECK` | 检索可先用设备和状态缩小范围。检查约束让状态、取消人、取消时间和原因同时满足规则。 | 当前只有已确认和已取消两种持久化状态，状态与取消信息一起更新。 | 满足。未来如果增加审批，应重新定义状态迁移与约束。当前取消后保留记录和原 UUID，该时段退出有效占用计算。 |

### 第三步　苏格拉底式对话日志

以下是六轮 AI 评审演练。追问和推演答复用于检查作答稿，学生本人参与的对话文本待据实补入。

1. **AI 追问**　预约确认和管理员停用同时到达时，拆成两个服务后由谁决定先后？如果加一个进程内锁会怎样？

   **方案推演**　两个服务或两个应用实例看不到彼此的进程内锁。先将预约和设备的写操作放在同一后端，由 MySQL 的设备行确定先后。把预约创建、取消、设备状态变更、停用增删纳入同一个锁定约定。

2. **AI 追问**　如果只锁住查到的预约记录，某台设备的第一笔预约会锁到什么？两个账户看到空结果时怎么处理？

   **方案推演**　预约表为空时仍有设备主键。写入者先锁这条设备记录，第二个写入者拿到锁后重新读取。实测中同一设备的第二个连接拿不到锁，另一台设备仍能独立加锁。

3. **AI 追问**　有一笔 10:00–11:00 的预约，11:00 开始算重叠吗？如果停用从 11:15 开始，11:00–11:30 又该怎样？

   **方案推演**　结束时间不占用。11:00 到 11:30 与上一笔预约相邻，却与 11:15 开始的停用相交。统一使用半开区间，并分别检测有效预约和停用。数据库实测覆盖了相邻边界及停用命中。

4. **AI 追问**　学生知道了另一个预约的 UUID，哪些检查能阻止他取消？为什么给学生一个取消权限还不够？

   **方案推演**　权限控制能否进入取消用例，归属检查控制能否操作这条记录。用登录会话确定操作者，在设备锁内重读预约并检查归属。管理员走明确授权路径，取消操作者单独用外键记录。

5. **AI 追问**　如果已取消记录要保留，如何让释放出来的时段再次可约？状态和取消原因不一致会发生什么？

   **方案推演**　冲突查询只看已确认预约。取消事务保留原记录并写状态、操作者、时间和原因，`CHECK` 拒绝字段缺失。实测确认历史仍可查询，已取消区间已经从冲突结果中消失。

6. **AI 追问**　热门设备的请求翻倍后，什么指标决定应该扩应用实例，还是先缩短事务？

   **方案推演**　对比热门设备的锁等待、其他设备的耗时以及应用线程和数据库连接排队。如果瓶颈集中在设备行，先缩短事务和改善索引。若主要是应用线程不足且数据库有容量，应用层扩实例可以改善吞吐。这个判断需要负载测量。

### 第四步　白纸默画

图 4 · 白纸默画的分层架构草图和 ER 草图。附件 `第四步_默画.jpg` 及与定稿对照的一句话，待本人独立默画后据实补录。

The repository stores copies of the three submission images. [Architecture diagram](diagrams/layered-architecture.png) · [ER diagram](diagrams/er-model.png) · [MySQL verification](verification/mysql-verification.png)
