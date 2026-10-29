-- ============================================================
-- pid_list 层级链回填 (account + spu_category)
--
-- 口径:
--   根节点 (pid IS NULL OR pid = 0): '0,'
--   子节点: 父.pid_list + 父.id + ','
--   例: 根 -> '0,'; 二级 -> '0,根id,'; 三级 -> '0,根id,父id,'
--
-- 背景:
--   旧代码取 insert 前的自身 id 拼链, ASSIGN_ID 此刻为 null, 落库成 'null,' / 'null,null,'。
--   本脚本按 pid 关系重算全表, 覆盖 literal 'null' 及其它脏链。
--
-- 幂等: 仅更新与目标值不同的行, 可重复执行。
-- 顺序: 先发布修复后的代码, 再执行本脚本。
-- 不改列: pid / level 保持原值。
-- 孤立节点 (父不存在) 不猜路径, 保留原值。
-- ============================================================

-- ---------------- account (复合主键 id + client) ----------------
DROP TEMPORARY TABLE IF EXISTS `tmp_account_pid_path`;
CREATE TEMPORARY TABLE `tmp_account_pid_path` (
  `id` BIGINT NOT NULL,
  `client` VARCHAR(11) NOT NULL,
  `pid_list` VARCHAR(255) NOT NULL,
  PRIMARY KEY (`id`, `client`)
) ENGINE = InnoDB;

INSERT INTO `tmp_account_pid_path` (`id`, `client`, `pid_list`)
WITH RECURSIVE `account_path` AS (
  SELECT
    `id`,
    `client`,
    CAST('0,' AS CHAR(255)) AS `pid_list`,
    1 AS `lvl`
  FROM `account`
  WHERE `pid` IS NULL OR `pid` = 0
  UNION ALL
  SELECT
    c.`id`,
    c.`client`,
    CONCAT(p.`pid_list`, c.`pid`, ','),
    p.`lvl` + 1
  FROM `account` c
  JOIN `account_path` p ON c.`pid` = p.`id` AND c.`client` = p.`client`
  WHERE p.`lvl` < 100
)
SELECT `id`, `client`, `pid_list` FROM `account_path`;

UPDATE `account` a
JOIN `tmp_account_pid_path` t ON a.`id` = t.`id` AND a.`client` = t.`client`
SET a.`pid_list` = t.`pid_list`
WHERE a.`pid_list` IS NULL OR a.`pid_list` <> t.`pid_list`;

DROP TEMPORARY TABLE IF EXISTS `tmp_account_pid_path`;

-- ---------------- spu_category ----------------
DROP TEMPORARY TABLE IF EXISTS `tmp_category_pid_path`;
CREATE TEMPORARY TABLE `tmp_category_pid_path` (
  `id` BIGINT NOT NULL,
  `pid_list` VARCHAR(255) NOT NULL,
  PRIMARY KEY (`id`)
) ENGINE = InnoDB;

INSERT INTO `tmp_category_pid_path` (`id`, `pid_list`)
WITH RECURSIVE `category_path` AS (
  SELECT
    `id`,
    CAST('0,' AS CHAR(255)) AS `pid_list`,
    1 AS `lvl`
  FROM `spu_category`
  WHERE `pid` IS NULL OR `pid` = 0
  UNION ALL
  SELECT
    c.`id`,
    CONCAT(p.`pid_list`, c.`pid`, ','),
    p.`lvl` + 1
  FROM `spu_category` c
  JOIN `category_path` p ON c.`pid` = p.`id`
  WHERE p.`lvl` < 100
)
SELECT `id`, `pid_list` FROM `category_path`;

UPDATE `spu_category` c
JOIN `tmp_category_pid_path` t ON c.`id` = t.`id`
SET c.`pid_list` = t.`pid_list`
WHERE c.`pid_list` IS NULL OR c.`pid_list` <> t.`pid_list`;

DROP TEMPORARY TABLE IF EXISTS `tmp_category_pid_path`;

-- 校验 (可选):
-- SELECT COUNT(*) total,
--        SUM(`pid_list` IS NULL) is_null,
--        SUM(`pid_list` LIKE '%null%') has_null,
--        SUM(`pid_list` NOT LIKE '0,%') no_root
-- FROM `account`;
-- SELECT COUNT(*) total,
--        SUM(`pid_list` IS NULL) is_null,
--        SUM(`pid_list` LIKE '%null%') has_null,
--        SUM(`pid_list` NOT LIKE '0,%') no_root
-- FROM `spu_category`;
