# UnicomSignApp iOS

联通日常任务助手 iOS 工程。原生 Swift 引擎 + WKWebView 玻璃界面。

- 登录：HAR 导入 / token_online 直填 / 短信验证码 RSA 登录
- 功能：余量查询、6 宫格签到、任务中心、月签有礼、话费红包、天天抽奖
- 凭证仅写入设备沙盒，仓库内 bootstrap.json 保持脱敏
- 构建：workflow_dispatch，产出 unsigned IPA
