-- 前置条件：AutoTable 已为 sku 增加 item_code 列；本脚本仅执行存量 DML
-- 仅回填尚未设置顶层编码的 SKU，保留已有 item_code
UPDATE sku
SET item_code = JSON_UNQUOTE(JSON_EXTRACT(expand, '$.itemCode'))
WHERE (item_code IS NULL OR item_code = '')
  AND JSON_VALID(expand)
  AND JSON_CONTAINS_PATH(expand, 'ONE', '$.itemCode');

-- 字段提升完成后移除旧 JSON 键，不影响 channelType、unit、salesStatus 等其他属性
UPDATE sku
SET expand = JSON_REMOVE(expand, '$.itemCode')
WHERE JSON_VALID(expand)
  AND JSON_CONTAINS_PATH(expand, 'ONE', '$.itemCode');
