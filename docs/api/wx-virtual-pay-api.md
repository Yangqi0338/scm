# 微信虚拟支付充值 — 小程序对接契约

> 后端已完成（Base/biz-finance，scm 入口装配）。金额只信后端档位配置，前端不传金额。
> 上线前须在微信后台完成：虚拟支付开通、档位虚拟商品配置、发货推送回调地址配置，并在 Nacos scm.yml 填入 `platform.fi.xpay` 凭证后 `enabled: true`。

## 1. 查询充值档位

```
GET /xpay/goods
```

**响应** `PlatformResult<List<VirtualGoodsRes>>`

| 字段 | 类型 | 说明 |
|---|---|---|
| goodsId | string | 虚拟商品 ID，下单原样传回 |
| name | string | 档位名称 |
| amount | string | 面额（元字符串，如 `"1000"` = 1000 元） |

未开启虚拟支付时返回空列表（前端据此隐藏充值入口）。

## 2. 创建充值单

```
POST /xpay/order
Content-Type: application/json
```

**请求** `VirtualRechargeOrderReq`

| 字段 | 必填 | 说明 |
|---|---|---|
| goodsId | 是 | 档位虚拟商品 ID（来自 /xpay/goods） |
| jsCode | 是 | 本次下单新取的 `wx.login` 临时凭证（后端换 session_key 签名，用后即弃；复用旧 code 会报 session_key 过期） |
| bizNo | 是 | 前端生成的充值操作单号（幂等键，同一充值意图重复提交落同键） |

**响应** `PlatformResult<VirtualPayParamsRes>`，各字段**原样**传给 `wx.requestVirtualPayment`：

```js
wx.requestVirtualPayment({
  signData: res.data.signData,   // string, 整体传入, 不得解析重组 (mode/env 等都包含在内)
  paySig: res.data.paySig,
  signature: res.data.signature,
  mode: 'short_series_goods',    // 官方示例顶层也传 mode
  success: () => { /* 只刷 UI, 入账以后端回调为准 */ },
  fail: (err) => { /* -2 用户取消; -15007 重新 wx.login 取 jsCode 重试 */ },
})
```

注意：`signData` 是后端签好的整体字符串，不要自行解析拼 JSON；`mode` 按官方示例顶层再传一次。

## 3. 常见错误

| 场景 | 表现 |
|---|---|
| 虚拟支付未开启 / 配置未填 | /xpay/order 返回「虚拟支付未开通」「虚拟支付配置未填写」 |
| 档位 ID 不存在 | 「充值档位不存在」 |
| jsCode 无效/过期 | 「微信授权失败」（前端重新 wx.login 后重试） |

## 4. 入账语义（前端无需处理，仅说明）

- 真正入账由微信「道具发货推送」触发后端完成，幂等：重复通知不会重复加余额。
- 前端 `success` 回调可能丢失（微信异常退出），以余额查询结果为准。
- 订单号（outTradeNo）由后端生成（VP 前缀），对账/客服报单时提供。

## 5. 后端运维配置（Nacos scm.yml）

```yaml
platform:
  fi:
    xpay:
      enabled: true
      offer-id: <微信后台虚拟支付 offerId>
      app-key: <现网 AppKey>
      sandbox-app-key: <沙箱 AppKey>
      token: <消息推送 Token, 如需 URL 验证>
      aes-key: <消息推送 AESKey>
      env: 0            # 1 为沙箱联调
      goods:
        - goods-id: <微信后台虚拟商品ID>
          name: '10元充值包'
          amount-fen: 1000   # 分, 必须与微信后台商品配置价一致
```

微信后台「消息推送 URL」填：`https://<scm域名>/xpay/deliverNotify`。
