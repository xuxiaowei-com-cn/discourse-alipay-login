# frozen_string_literal: true

require "base64"
require "omniauth-oauth2"
require "json"
require "net/http"
require "openssl"
require "uri"

# 支付宝（Alipay）OAuth 2.0 网页登录策略。
#
# 流程：
#   1. 跳转授权页 https://openauth.alipay.com/oauth2/publicAppAuthorize.htm
#      ?app_id=<APPID>&scope=auth_user&redirect_uri=...&state=...
#   2. 回调拿到 **auth_code**（支付宝的参数名不是 code）
#   3. POST https://openapi.alipay.com/gateway.do
#      method=alipay.system.oauth.token 换取 access_token 和 user_id
#   4. POST gateway.do method=alipay.user.info.share（auth_token）拿昵称、头像
#   5. 用 user_id（或 open_id）建立/关联 Discourse 账号
#
# 支付宝网关的每一次调用都必须用应用私钥做 RSA2（SHA256withRSA）签名，
# 签名串是除 sign 外所有参数按 key 排序后 k=v&k=v 拼接。
#
# Docs:
#   https://opendocs.alipay.com/open/02aild
#   https://opendocs.alipay.com/open/02ailc
class OmniAuth::Strategies::Alipay < ::OmniAuth::Strategies::OAuth2
  option :name, "alipay"

  AUTHORIZE_URL = "https://openauth.alipay.com/oauth2/publicAppAuthorize.htm"
  GATEWAY_URL = "https://openapi.alipay.com/gateway.do"
  DEFAULT_SCOPE = "auth_user"

  def client
    ::OAuth2::Client.new(
      options.client_id,
      options.client_secret,
      site: "https://openapi.alipay.com",
      authorize_url: AUTHORIZE_URL,
      token_url: "/gateway.do",
    )
  end

  def request_phase
    # authorize_params 会生成并保存 state，只能调用一次
    params = authorize_params.dup
    params[:app_id] = options.client_id
    params[:redirect_uri] = callback_url
    params.delete(:client_id)

    query = URI.encode_www_form(params).gsub("+", "%20")
    redirect "#{AUTHORIZE_URL}?#{query}"
  end

  def authorize_params
    super.tap do |params|
      params[:app_id] = options.client_id
      params[:scope] = alipay_scope
    end
  end

  def build_access_token
    auth_code = request.params["auth_code"].presence || request.params["code"].presence
    if auth_code.blank?
      raise CallbackError.new(:missing_code, "Missing Alipay auth_code")
    end

    data =
      gateway_request(
        "alipay.system.oauth.token",
        grant_type: "authorization_code",
        code: auth_code,
      )
    payload = data["alipay_system_oauth_token_response"]

    unless payload.is_a?(Hash) && payload["access_token"].present?
      message = payload.is_a?(Hash) ? (payload["sub_msg"].presence || payload["msg"].presence) : nil
      message ||= "Alipay token request failed"
      log_warn("token request failed: #{message}")
      raise CallbackError.new(:alipay_token_error, message)
    end

    ::OAuth2::AccessToken.from_hash(
      client,
      access_token: payload["access_token"],
      refresh_token: payload["refresh_token"],
      expires_in: payload["expires_in"],
      user_id: payload["user_id"].to_s,
      open_id: payload["open_id"].to_s,
    )
  end

  uid do
    raw = raw_info
    access_token.params[:user_id].presence || raw["user_id"].to_s.presence ||
      raw["open_id"].to_s.presence
  end

  info do
    raw = raw_info

    {
      nickname: raw["nick_name"],
      name: raw["nick_name"],
      image: raw["avatar"],
      email: raw["email"].presence,
    }
  end

  extra do
    { "raw_info" => raw_info }
  end

  def raw_info
    return @raw_info if defined?(@raw_info)

    data = gateway_request("alipay.user.info.share", auth_token: access_token.token)
    payload = data["alipay_user_info_share_response"]

    if payload.is_a?(Hash) && payload["code"].to_s == "10000"
      @raw_info = payload
    else
      message =
        payload.is_a?(Hash) ? (payload["sub_msg"].presence || payload["msg"].presence) : nil
      message ||= "Alipay userinfo request failed"
      log_warn("userinfo failed: #{message}")
      raise CallbackError.new(:alipay_userinfo_error, message)
    end
  end

  def callback_url
    full_host + callback_path
  end

  private

  # 调用支付宝网关：公共参数 + 业务参数，RSA2 签名后以 form 提交
  def gateway_request(method, **extra)
    params = {
      "app_id" => options.client_id.to_s,
      "method" => method,
      "format" => "JSON",
      "charset" => "utf-8",
      "sign_type" => "RSA2",
      "timestamp" => alipay_timestamp,
      "version" => "1.0",
    }
    extra.each { |key, value| params[key.to_s] = value.to_s }
    params["sign"] = sign_params(params)

    response =
      http_post(
        GATEWAY_URL,
        headers: { "Content-Type" => "application/x-www-form-urlencoded;charset=utf-8" },
        body: URI.encode_www_form(params),
      )
    data = parse_json(response.body)

    error = data["error_response"]
    if error.is_a?(Hash)
      message =
        [error["sub_code"], error["sub_msg"], error["msg"]].compact.reject(&:blank?).join(" ")
      message = "Alipay gateway error" if message.blank?
      log_warn("#{method} failed: #{message}")
      raise CallbackError.new(:alipay_gateway_error, message)
    end

    data
  rescue FinalDestination::RequestError => e
    log_warn("gateway request error: #{e.class}: #{e.message}")
    raise CallbackError.new(:alipay_connection_error, e.message)
  end

  # RSA2 签名：除 sign 外的参数按 key 升序拼接 k=v&k=v，用应用私钥 SHA256 签名
  def sign_params(params)
    content =
      params.reject { |key, _| key == "sign" }.sort.map { |key, value| "#{key}=#{value}" }.join("&")
    Base64.strict_encode64(private_key.sign(OpenSSL::Digest.new("SHA256"), content))
  end

  # 兼容三种私钥写法：带 PEM 头、裸 base64（PKCS8）、裸 base64（PKCS1）
  def private_key
    @private_key ||= begin
      raw = options.client_secret.to_s
      candidates = [raw]

      if raw.exclude?("BEGIN")
        body = raw.gsub(/\s+/, "").scan(/.{1,64}/).join("\n")
        candidates << "-----BEGIN PRIVATE KEY-----\n#{body}\n-----END PRIVATE KEY-----\n"
        candidates << "-----BEGIN RSA PRIVATE KEY-----\n#{body}\n-----END RSA PRIVATE KEY-----\n"
      end

      key = nil
      candidates.each do |candidate|
        begin
          key = OpenSSL::PKey::RSA.new(candidate)
          break
        rescue OpenSSL::PKey::PKeyError
          next
        end
      end

      raise CallbackError.new(:alipay_key_error, "Invalid Alipay private key") if key.nil?

      key
    end
  end

  def alipay_timestamp
    Time.now.getlocal("+08:00").strftime("%Y-%m-%d %H:%M:%S")
  end

  # 最小权限：auth_user 才能拿到昵称和头像；auth_base 只能拿到 user_id
  def alipay_scope
    scope = SiteSetting.alipay_login_scope.to_s.strip
    scope.presence || DEFAULT_SCOPE
  end

  def http_post(url, headers:, body:)
    uri = URI(url)
    request = FinalDestination::HTTP::Post.new(uri)
    headers.each { |name, value| request[name] = value }
    request.body = body
    FinalDestination::HTTP.start(
      uri.hostname,
      uri.port,
      use_ssl: uri.scheme == "https",
      open_timeout: 5,
      read_timeout: 10,
      write_timeout: 10,
    ) { |http| http.request(request) }
  end

  def parse_json(body)
    JSON.parse(body.to_s)
  rescue JSON::ParserError
    {}
  end

  def log_warn(message)
    Rails.logger.warn("[alipay-login] #{message}")
  rescue StandardError
    nil
  end
end
