# 微信虚拟支付充值 — 小程序对接契约

> 后端已完成（Base/biz-finance，scm 入口装配）。此链路仅支撑小程序虚拟支付上架审核，**不做账务入账**。
> 前端传价格匹配配置档位，实付金额以配置为准。上线前须在微信后台完成：虚拟支付开通、档位虚拟商品配置、发货推送回调地址配置，并在 Nacos scm.yml 填入 `platform.fi.xpay` 凭证后 `enabled: true`。

## 1. 创建充值单

```
POST /xpay/order
Content-Type: application/json
```

**请求** `VirtualRechargeOrderReq`

| 字段 | 必填 | 说明 |
|---|---|---|
| price | 是 | 充值价格，单位分；与配置 `platform.fi.xpay.goods[].amount-fen` 一一对应，匹配不到档位时下单拒绝 |
| jsCode | 是 | 本次下单新取的 `wx.login` 临时凭证（后端换 session_key 签名，用后即弃；复用旧 code 会报 session_key 过期） |
| bizNo | 是 | 前端生成的充值操作单号（幂等键，同一充值意图重复提交落同键） |

**响应** `PlatformResult<VirtualPayParamsRes>`，各字段**原样**传给 `wx.requestVirtualPayment`：

```js
wx.requestVirtualPayment({
  signData: res.data.signData,   // string, 整体传入, 不得解析重组 (mode/env 等都包含在内)
  paySig: res.data.paySig,
  signature: res.data.signature,
  mode: 'short_series_goods',    // 官方示例顶层也传 mode
  success: () => { /* 只刷 UI */ },
  fail: (err) => { /* -2 用户取消; -15007 重新 wx.login 取 jsCode 重试 */ },
})
```

注意：`signData` 是后端签好的整体字符串，不要自行解析拼 JSON；`mode` 按官方示例顶层再传一次。

## 2. 常见错误

| 场景 | 表现 |
|---|---|
| 虚拟支付未开启 / 配置未填 | /xpay/order 返回「虚拟支付未开通」「虚拟支付配置未填写」 |
| 价格无对应档位 | 「充值档位不存在」 |
| jsCode 无效/过期 | 「微信授权失败」（前端重新 wx.login 后重试） |

## 3. 回调语义（前端无需处理，仅说明）

- 微信「道具发货推送」到达后端后仅做支付真伪反查核验与防重标记，**不进行任何账务入账**。
- 订单号（outTradeNo）由后端生成（VP 前缀），对账时提供。

## 4. 后端运维配置（Nacos scm.yml）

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
          amount-fen: 1000   # 分, 必须与微信后台商品配置价一致; 前端按此价格匹配
```

微信后台「消息推送 URL」填：`https://<scm域名>/xpay/deliverNotify`。
