# frozen_string_literal: true

module AlipayLogin
  class Authenticator < ::Auth::ManagedAuthenticator
    def name
      "alipay"
    end

    def display_name
      I18n.t("alipay_login.name", default: "支付宝")
    end

    def provider_url
      "https://www.alipay.com"
    end

    def enabled?
      SiteSetting.alipay_login_enabled? &&
        SiteSetting.alipay_login_app_id.present? &&
        SiteSetting.alipay_login_private_key.present?
    end

    def register_middleware(omniauth)
      omniauth.provider :alipay,
                        setup: lambda { |env|
                          strategy = env["omniauth.strategy"]
                          strategy.options[:client_id] = SiteSetting.alipay_login_app_id
                          strategy.options[:client_secret] =
                            SiteSetting.alipay_login_private_key
                        }
    end

    # 支付宝不返回邮箱，注册时需要用户自行填写并验证。
    def primary_email_verified?(auth_token)
      false
    end
  end
end
