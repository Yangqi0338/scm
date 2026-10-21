-- ============================================================================
-- 9402 结算表重构: settle_order_wait → settle_order (明细落 settle_order_item JSON 列)
--   settle_record 总览 / settle_record_item 按"结算类型×SPU" 汇总 (去 JSON)
--
-- 本文件: 结构变更 + 历史数据回填 (旧表留档 settle_order_wait_bak, 下一版再 DROP)
-- 依赖: 先生成列/表, 再回填; 全部金额单位=分 (bigint)
-- 回滚见文件末尾。
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. 旧表留档 / 新表
-- ---------------------------------------------------------------------------
RENAME TABLE `settle_order_wait` TO `settle_order_wait_bak`;

CREATE TABLE `settle_order` (
  `id` bigint NOT NULL COMMENT '主键(沿用旧表最小ID, 便于回填对账)',
  `supplier_id` bigint NOT NULL COMMENT '供应商ID',
  `order_no` varchar(64) NOT NULL COMMENT '交易单号',
  `settle_date` date NULL COMMENT '归属结算日(到期日)',
  `settle_scene` tinyint NOT NULL DEFAULT 0 COMMENT '0 正向待结算 1 售后反向',
  `reverse_ref` bigint NOT NULL DEFAULT 0 COMMENT '反向=售后单ID; 正向=0',
  `settle_type` tinyint NULL COMMENT '结算类型快照: 0 完成即结 1 收货即结 2 完成后N天',
  `trigger_node` tinyint NULL COMMENT '最后驱动节点: 0下单 1支付 2发货 3收货 4完成 5取消 6售后',
  `settle_state` tinyint NOT NULL DEFAULT 0 COMMENT '0 待结算 1 已结算 2 已撤销',
  `settle_record_id` bigint NULL COMMENT '所属结算单ID',
  `source_settle_record_id` bigint NULL COMMENT '反向行: 原结算单ID',
  `refund_id` bigint NULL COMMENT '售后单ID(反向行)',
  `refund_state` tinyint NULL COMMENT '售后状态',
  `goods_amount` bigint NULL DEFAULT 0 COMMENT '货款合计(分)',
  `freight_amount` bigint NULL DEFAULT 0 COMMENT '运费合计(分)',
  `refund_amount` bigint NULL DEFAULT 0 COMMENT '退款/冲正合计(分)',
  `settle_money` bigint NULL DEFAULT 0 COMMENT '应结合计(分)',
  `sku_count` int NULL DEFAULT 0 COMMENT '件数合计',
  `settle_time` datetime NULL COMMENT '结算时间',
  `remark` varchar(255) NULL COMMENT '撤销/作废原因',
  `settle_order_item` json NULL COMMENT '订单明细JSON(商品/运费/冲正, 替代原 settle_order_item 表)',
  `executor` json NULL COMMENT '操作人',
  `creator_id` bigint NULL COMMENT '创建人',
  `create_time` datetime NULL COMMENT '创建时间',
  `update_time` datetime NULL COMMENT '更新时间',
  `del_flag` int NULL DEFAULT 0 COMMENT '逻辑删除: 0 正常 NULL 删除',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_settle_order_scene` (`order_no`,`settle_scene`,`reverse_ref`),
  KEY `idx_settle_order_due` (`settle_state`,`settle_date`),
  KEY `idx_settle_order_supplier` (`supplier_id`,`settle_state`,`settle_date`),
  KEY `idx_settle_order_record` (`settle_record_id`),
  KEY `idx_settle_order_reverse_of` (`source_settle_record_id`)
) COMMENT='待结算订单(订单级)';


-- ---------------------------------------------------------------------------
-- 2. 历史数据回填: 旧 wait 行(一SKU一行) → settle_order(一订单一行)
--    映射: type 0/1 → scene=0, reverse_ref=0; type 2 → scene=1, reverse_ref=refund_id
--    settle_order.id = 该组旧行最小 ID; 明细统一走 settle_order.settle_order_item JSON (旧明细表不迁移)
-- ---------------------------------------------------------------------------
INSERT INTO `settle_order`
  (`id`,`supplier_id`,`order_no`,`settle_date`,`settle_scene`,`reverse_ref`,`settle_type`,`trigger_node`,
   `settle_state`,`settle_record_id`,`source_settle_record_id`,`refund_id`,`refund_state`,
   `goods_amount`,`freight_amount`,`refund_amount`,`settle_money`,`sku_count`,`settle_time`,
   `create_time`,`update_time`,`del_flag`)
SELECT
  MIN(w.`id`) AS id,
  MAX(w.`supplier_id`),
  w.`order_no`,
  -- 旧表无归属日期: 已结算行按结算时间归日; 未结算按创建日归日 (仅历史兼容, 新数据由节点计算)
  COALESCE(DATE(w.`settle_time`), DATE(w.`create_time`)) AS settle_date,
  CASE WHEN w.`type` = 2 THEN 1 ELSE 0 END AS settle_scene,
  CASE WHEN w.`type` = 2 THEN COALESCE(w.`refund_id`,0) ELSE 0 END AS reverse_ref,
  NULL AS settle_type,
  NULL AS trigger_node,
  CASE WHEN MAX(w.`settle_state`) = 1 THEN 1 ELSE 0 END AS settle_state,
  MAX(w.`settle_record_id`),
  MAX(w.`source_settle_record_id`),
  MAX(CASE WHEN w.`type` = 2 THEN w.`refund_id` ELSE NULL END),
  MAX(w.`refund_state`),
  SUM(CASE WHEN w.`type` = 0 THEN COALESCE(w.`order_money`,0) ELSE 0 END),
  SUM(CASE WHEN w.`type` = 1 THEN COALESCE(w.`order_money`,0) ELSE 0 END),
  SUM(CASE WHEN w.`type` = 2 THEN COALESCE(w.`order_money`,0) ELSE 0 END),
  SUM(CASE WHEN w.`type` = 2 THEN -COALESCE(w.`order_money`,0) ELSE COALESCE(w.`order_money`,0) END),
  SUM(COALESCE(w.`sku_count`,0)),
  MAX(w.`settle_time`),
  MIN(w.`create_time`),
  NOW(),
  0
FROM `settle_order_wait_bak` w
WHERE w.`del_flag` = 0
GROUP BY w.`order_no`,
         CASE WHEN w.`type` = 2 THEN 1 ELSE 0 END,
         CASE WHEN w.`type` = 2 THEN COALESCE(w.`refund_id`,0) ELSE 0 END;

-- 明细改为 settle_order.settle_order_item JSON 列, 旧表仅保留兼容后 DROP
DROP TABLE IF EXISTS `settle_order_item`;


-- ---------------------------------------------------------------------------
-- 3. settle_record: 归属日期 (一天一供应商一单) + 结算单明细去 JSON
-- ---------------------------------------------------------------------------
ALTER TABLE `settle_record`
  ADD COLUMN `settle_date` date NULL COMMENT '归属结算日期' AFTER `supplier_id`,
  ADD INDEX `idx_settle_record_supplier_date` (`supplier_id`,`settle_date`,`record_type`);

UPDATE `settle_record`
SET `settle_date` = COALESCE(DATE(`settle_time`), DATE(`create_time`))
WHERE `settle_date` IS NULL;

ALTER TABLE `settle_record_item`
  ADD COLUMN `settle_source` tinyint NOT NULL DEFAULT 0 COMMENT '0商品 1运费 2售后冲正' AFTER `spu_img`,
  ADD COLUMN `goods_num` int NULL DEFAULT 0 COMMENT '件数' AFTER `settle_source`,
  ADD COLUMN `goods_amount` bigint NULL DEFAULT 0 COMMENT '货款(分)' AFTER `goods_num`,
  ADD COLUMN `freight_amount` bigint NULL DEFAULT 0 COMMENT '运费(分)' AFTER `goods_amount`,
  ADD COLUMN `refund_amount` bigint NULL DEFAULT 0 COMMENT '退款/冲正(分)' AFTER `freight_amount`,
  ADD INDEX `idx_settle_record_item_source` (`settle_record_id`,`settle_source`,`spu_id`);

-- 正向单明细: 货款=旧 settle_money, 运费=旧 spu_freight
UPDATE `settle_record_item` i
JOIN `settle_record` r ON r.`id` = i.`settle_record_id`
SET i.`settle_source` = 0,
    i.`goods_num` = COALESCE(i.`settle_goods_num`,0),
    i.`goods_amount` = COALESCE(i.`settle_money`,0),
    i.`freight_amount` = COALESCE(i.`spu_freight`,0),
    i.`refund_amount` = 0,
    i.`settle_money` = COALESCE(i.`settle_money`,0) + COALESCE(i.`spu_freight`,0)
WHERE r.`record_type` = 0;

-- 反向单明细: 旧值为负应结 → source=2, 退款额取绝对值
UPDATE `settle_record_item` i
JOIN `settle_record` r ON r.`id` = i.`settle_record_id`
SET i.`settle_source` = 2,
    i.`goods_num` = 0,
    i.`goods_amount` = 0,
    i.`freight_amount` = 0,
    i.`refund_amount` = ABS(COALESCE(i.`settle_money`,0)),
    i.`settle_money` = COALESCE(i.`settle_money`,0)
WHERE r.`record_type` = 1;

-- 历史 JSON 明细: 仅金额/件数可回填 (JSON 无 orderNo/skuId, 无法落到新 JSON 明细),
-- 旧 settle_order_item 表不迁移, 直接 DROP; 新旧数据口径见 94/11-settle-order-impl.md。
ALTER TABLE `settle_record_item` DROP COLUMN `sku_settle_detail`;

-- ---------------------------------------------------------------------------
-- 4. settle_goods 下线 (9402: 删除商品结算计划)
-- ---------------------------------------------------------------------------
RENAME TABLE `settle_goods` TO `settle_goods_bak`;
-- 下一版: DROP TABLE settle_goods_bak;

-- ---------------------------------------------------------------------------
-- 回滚 (按逆序):
--   RENAME TABLE settle_goods_bak TO settle_goods;
--   ALTER TABLE settle_record_item
--     ADD COLUMN sku_settle_detail mediumtext NULL,
--     DROP INDEX idx_settle_record_item_source,
--     DROP COLUMN refund_amount, DROP COLUMN freight_amount,
--     DROP COLUMN goods_amount, DROP COLUMN goods_num, DROP COLUMN settle_source;
--   ALTER TABLE settle_record DROP INDEX idx_settle_record_supplier_date, DROP COLUMN settle_date;
--   ALTER TABLE settle_order DROP COLUMN settle_order_item;
--   DROP TABLE settle_order;
--   RENAME TABLE settle_order_wait_bak TO settle_order_wait;
-- ---------------------------------------------------------------------------

