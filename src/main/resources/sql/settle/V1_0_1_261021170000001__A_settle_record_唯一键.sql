-- ============================================================================
-- 9402 尾项: settle_record 唯一键 (supplier_id, settle_date, record_type)
--
-- 说明: 裁决所称 settle_type 即结算单类型列; 本表列名为 record_type (0 正常 / 1 反向)。
-- 先清理历史重复单 (保留每组最小 ID, 明细归并到保留单), 再加唯一键。
-- ============================================================================

-- 1. 明细归并到保留单 (每组 supplier_id + settle_date + record_type 的最小 ID)
UPDATE `settle_record_item` i
JOIN (
  SELECT MIN(`id`) AS keep_id, `supplier_id`, `settle_date`, `record_type`
  FROM `settle_record`
  GROUP BY `supplier_id`, `settle_date`, `record_type`
  HAVING COUNT(*) > 1
) k ON k.`supplier_id` = (SELECT r.`supplier_id` FROM `settle_record` r WHERE r.`id` = i.`settle_record_id`)
   AND k.`settle_date` = (SELECT r.`settle_date` FROM `settle_record` r WHERE r.`id` = i.`settle_record_id`)
   AND k.`record_type` = (SELECT r.`record_type` FROM `settle_record` r WHERE r.`id` = i.`settle_record_id`)
SET i.`settle_record_id` = k.`keep_id`
WHERE i.`settle_record_id` <> k.`keep_id`;

-- 2. 删除重复单头
DELETE r FROM `settle_record` r
JOIN (
  SELECT MIN(`id`) AS keep_id, `supplier_id`, `settle_date`, `record_type`
  FROM `settle_record`
  GROUP BY `supplier_id`, `settle_date`, `record_type`
  HAVING COUNT(*) > 1
) k ON k.`supplier_id` = r.`supplier_id`
   AND k.`settle_date` = r.`settle_date`
   AND k.`record_type` = r.`record_type`
WHERE r.`id` <> k.`keep_id`;

-- 3. 唯一键
ALTER TABLE `settle_record`
  ADD UNIQUE KEY `uk_settle_record_day` (`supplier_id`,`settle_date`,`record_type`);

-- 回滚: ALTER TABLE settle_record DROP INDEX uk_settle_record_day;
