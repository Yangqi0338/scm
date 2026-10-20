-- ============================================================================
-- 反向结算单 (2026-10-20 签字口径 A7/A8: 复用 settle_order_wait.type=2 + 次日生效)
--
-- 用途:
--   1) settle_record 增 record_type / reverse_of_record_id:
--      反向结算单金额为负 (settle_money = -Σ冲正额), reverse_of_record_id 指向被冲正的原单,
--      原单 + 反向单净额 = 实际应结额 (对账口径)。
--   2) settle_order_wait 增 source_settle_record_id:
--      type=2 冲正行记录被冲正的原结算单, 结算 job 生成反向单时回填 reverse_of_record_id。
--   3) settle_order_wait 增 refund_id 索引: 反向行按 (refund_id + sku_id) 幂等查重。
--
-- 幂等/回滚:
--   - 列均为可空或带默认值, 对存量行无破坏; 存量 record_type 置 0 (正常结算单)。
--   - 回滚见文件末尾注释。
-- ============================================================================

ALTER TABLE
  `settle_record`
ADD
  COLUMN `record_type` int NOT NULL DEFAULT 0 COMMENT '结算单类型: 0 正常 1 反向(售后冲正,金额为负)' AFTER `label`,
ADD
  COLUMN `reverse_of_record_id` bigint NULL COMMENT '反向结算单关联的原结算单ID' AFTER `record_type`,
ADD
  INDEX `idx_settle_record_reverse_of` (`reverse_of_record_id`);

ALTER TABLE
  `settle_order_wait`
ADD
  COLUMN `source_settle_record_id` bigint NULL COMMENT '原结算单ID(仅type=2售后冲正行使用)' AFTER `settle_record_id`,
ADD
  INDEX `idx_settle_wait_source_record` (`source_settle_record_id`),
ADD
  INDEX `idx_settle_wait_refund_id` (`refund_id`);

-- 说明: 反向行幂等由代码层保证 (SettleDomainImpl#createReverseSettle 在 @Transactional 内按
-- refund_id + sku_id + type=2 先查后插), 此处仅建普通索引。
-- 如后续确认存量迁移数据无同 (refund_id, sku_id) 多行, 可再启用唯一键 (先跑校验):
--   SELECT refund_id, sku_id, COUNT(*) FROM settle_order_wait
--    WHERE refund_id IS NOT NULL GROUP BY refund_id, sku_id HAVING COUNT(*) > 1;
--   ALTER TABLE settle_order_wait
--     ADD UNIQUE INDEX uk_settle_wait_refund_sku_del (refund_id, sku_id, del_flag);

-- ----------------------------------------------------------------------------
-- 回滚:
--   ALTER TABLE settle_order_wait
--     DROP INDEX idx_settle_wait_refund_id,
--     DROP INDEX idx_settle_wait_source_record,
--     DROP COLUMN source_settle_record_id;
--   ALTER TABLE settle_record
--     DROP INDEX idx_settle_record_reverse_of,
--     DROP COLUMN reverse_of_record_id,
--     DROP COLUMN record_type;
-- ----------------------------------------------------------------------------
