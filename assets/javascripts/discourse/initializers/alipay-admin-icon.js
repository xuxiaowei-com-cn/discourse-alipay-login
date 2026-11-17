import { withPluginApi } from "discourse/lib/plugin-api";

export default {
  name: "alipay-admin-icon",

  initialize() {
    withPluginApi((api) => {
      // 后台侧边栏中插件入口默认使用齿轮图标，这里改为插件注册的支付宝 SVG 图标
      api.setAdminPluginIcon("discourse-alipay-login", "alipay");
    });
  },
};
