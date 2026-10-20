-- ============================================================================
-- refund 新增渠道商应返毛利列 (2026-10-20 签字口径 A3: 渠道商返还"销售价 − 采购价", 服务费不退)
--
-- 用途: 售后单落库渠道商应返毛利金额(分), 供售后打款 (PayProvider.sellAfterRefund)
--       与对账/BI 读取; 供应商反向金额复用现有 goods_amount, 不新增列。
-- 兼容: 存量行 NULL, PayProvider 侧 marginAmount 为 null 时回退旧口径 (退款额+服务费)。
-- ============================================================================

ALTER TABLE
  `refund`
ADD
  COLUMN `channel_margin_amount` bigint NULL COMMENT '渠道商应返毛利(分)=Σ(销售价-采购价)×退款比例' AFTER `store_amount`;

-- 回滚 (手工执行, 上线后如需回退):
-- ALTER TABLE `refund` DROP COLUMN `channel_margin_amount`;
