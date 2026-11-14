# frozen_string_literal: true

# name: discourse-alipay-login
# about: 允许用户使用支付宝（Alipay）OAuth 2.0 登录到您的 Discourse 论坛。
# version: 0.1.0
# authors: 徐晓伟<xuxiaowei@xuxiaowei.com.cn>
# url: https://cnb.cool/xuxiaowei.com.cn/discourse-alipay-login

require_relative "lib/alipay_login/authenticator"
require_relative "lib/omniauth/strategies/alipay"

register_svg_icon "alipay" if respond_to?(:register_svg_icon)

enabled_site_setting :alipay_login_enabled

auth_provider title_setting: "alipay_login_button_title",
              icon: "alipay",
              authenticator: AlipayLogin::Authenticator.new
