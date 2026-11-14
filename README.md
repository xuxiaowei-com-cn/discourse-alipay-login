# Discourse 支付宝登录插件

这个插件允许用户使用支付宝（Alipay）OAuth 2.0 登录 Discourse。

- 登录入口：`/auth/alipay`
- 回调地址：`https://你的论坛域名/auth/alipay/callback`
- 身份标识：`user_id`，没有时回退 `open_id`
- 用户资料：昵称、头像；支付宝不返回邮箱

## 安装

```shell
cd /var/www/discourse/plugins
git clone https://cnb.cool/xuxiaowei.com.cn/discourse-alipay-login.git
```

重启容器：

```shell
docker restart discourse-web-1
```

## 支付宝开放平台配置

### 1. 创建应用

1. 登录 [支付宝开放平台](https://open.alipay.com/)；
2. 创建网页/移动应用，填写应用信息并提交审核；
3. 在「开发设置 → 开发信息」里获取 **APPID**。

### 2. 配置密钥

1. 用支付宝密钥工具生成 **应用私钥** 和 **应用公钥**（RSA2）；
2. 应用私钥填到站点设置 `alipay_login_private_key`（带不带 PEM 头都行）；
3. 应用公钥上传到开放平台「开发设置 → 接口加签方式 → 公钥」。

### 3. 配置授权回调地址

应用详情 → 开发设置 → 授权回调地址，填写：

```text
https://你的论坛域名/auth/alipay/callback
```

支付宝只校验域名，但 Discourse 的回调路径必须与插件一致。

### 4. 签约「获取会员信息」

在「产品绑定」里签约 **获取会员信息**（`alipay.user.info.share`），否则只能拿到 `user_id`，拿不到昵称和头像。

## Discourse 设置

后台 → 插件 → 支付宝登录 → 设置（或 后台 → 设置 → 登录与认证）：

| 设置 | 说明 |
|---|---|
| `alipay_login_enabled` | 总开关 |
| `alipay_login_app_id` | 支付宝应用 APPID |
| `alipay_login_private_key` | 应用私钥（RSA2），支持带 PEM 头或裸 base64 |
| `alipay_login_scope` | 授权 scope，默认 `auth_user` |
| `alipay_login_button_title` | 登录按钮文字，默认「支付宝登录」 |

- 总开关打开，并且 APPID / 应用私钥都已填写，登录按钮才会出现。

## 登录流程

```text
点击「支付宝登录」
  → https://openauth.alipay.com/oauth2/publicAppAuthorize.htm
      ?app_id=<APPID>
      &scope=auth_user
      &redirect_uri=.../auth/alipay/callback
      &state=...
  → 回调 /auth/alipay/callback?auth_code=...          # 参数名是 auth_code
  → POST https://openapi.alipay.com/gateway.do
      method=alipay.system.oauth.token&grant_type=authorization_code&code=<auth_code>
      → alipay_system_oauth_token_response {access_token, user_id, ...}
  → POST https://openapi.alipay.com/gateway.do
      method=alipay.user.info.share&auth_token=<access_token>
      → alipay_user_info_share_response {code:"10000", nick_name, avatar, user_id/open_id}
  → 用 user_id（或 open_id）建立/关联 Discourse 账号
```

支付宝网关的特点，插件里都处理了：

- 回调参数是 **`auth_code`**，不是标准 OAuth 的 `code`（插件两者都接受）；
- 每一次网关调用都要用应用私钥做 **RSA2（SHA256withRSA）签名**：除 `sign` 外所有参数按 key 升序拼 `k=v&k=v`，签名后 base64；
- 私钥可以是带 PEM 头的，也可以是密钥工具导出的裸 base64（PKCS8/PKCS1 都会尝试）；
- 网关错误在 `error_response`（`code`/`msg`/`sub_code`/`sub_msg`），用户信息接口错误在响应体内的 `code`（成功为 `"10000"`）。

## 账号与邮箱

- 使用 `user_id` 作为唯一标识，没有时回退 `open_id`。
- 支付宝不返回邮箱，用户首次登录会进入注册页填写并验证邮箱。
- 插件不把支付宝资料当作已验证邮箱（`primary_email_verified?` 返回 `false`）。

## 常见问题

**登录按钮不显示？**
确认总开关已打开，且 APPID、应用私钥都已填写。

**`invalid-signature` / 签名错误？**
上传到开放平台的应用公钥必须和这里填的应用私钥是同一对；注意不要填成「支付宝公钥」。

**`isv.code-invalid` / auth_code 无效？**
`auth_code` 只能用一次且很快过期，重新发起登录。

**能登录但没有昵称/头像？**
没有签约「获取会员信息」，或 `alipay_login_scope` 被改成了 `auth_base`。

**`redirect_uri` 不匹配？**
开放平台配置的授权回调地址域名要和实际回调域名一致。

**日志排查**
搜索 `[alipay-login]`，插件会记录网关调用失败的原因（含 `sub_code`、`sub_msg`）。

## 文档

- [网站支付宝登录](https://opendocs.alipay.com/open/02aild)
- [换取授权访问令牌 alipay.system.oauth.token](https://opendocs.alipay.com/open/02ailc)
- [支付宝会员授权信息查询 alipay.user.info.share](https://opendocs.alipay.com/open/02ailb)

## License

[Apache License 2.0](LICENSE)
