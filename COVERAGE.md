# JieFlow 0.5 · Surge Mac 功能核对

原 Flowbar 0.4 的验收记录保留为历史基线，不能当作本版系统级测试通过。0.5 新增的独立配置及回环测试见下文。

本机测试采用合成数据、两个回环节点和独立的 Edge 临时配置。以下以 [Surge 官方手册](https://manual.nssurge.com/) 作为功能分类依据，不代表两者完整兼容。

| 功能 | 本机验证 | 仍有差距 |
|---|---|---|
| WebRTC 与浏览器 DNS | Edge 159.0.4402.72 桌面测试，两个隔离环境的回环 STUN 包分别为 4 和 0。模拟 SOCKS 收到两个测试域名，代理失败时请求失败 | 专用 Edge 的隔离配置已做公网对照。普通 Edge 只用 SOCKS 时曾暴露直连 IP，专用窗口首次启动也有一次异常。 |
| 系统接管 | HTTP 和 SOCKS5 转发通过。系统代理冲突及恢复使用模拟测试 | 0.3 实测了 TUN 的 IPv4 路由、WebRTC 及还原。0.4 的临时 DNS 与断线阻断尚需管理员授权后整机复测。IPv6 未验证。 |
| [配置](https://manual.nssurge.com/profile/format.html) | 测试了 SS、HTTP、Base64 SS、内联规则和 FINAL | 仅部分协议与参数，没有完整的托管策略、外部引用、定时更新 |
| [模块](https://manual.nssurge.com/profile/module.html) | 已验证打开模块后的规则与 Hosts 覆盖。支持本地和 HTTPS 文本导入 | 不执行远程脚本或证书配置，无参数表，其他分节仅提示 |
| [策略组](https://manual.nssurge.com/policy-groups/overview.html) | 实测嵌套 select、实时切换和重启恢复。自动组已通过内核配置检查 | 未实现按网络切换、Smart 学习、策略外部引用 |
| [规则集](https://manual.nssurge.com/rules/ruleset.html) | 内联集合、域名、端口、进程规则。可查看运行时规则计数 | 缺少完整逻辑组合、外部列表与脚本规则 |
| DNS | 支持 DoH 与精确 Hosts 映射。已验证配置加载 | 0.4 新增临时解析器。隔离测试验证了 UDP、TCP 虚拟地址及加密查询经本机代理，故障时未返回 TXT 内容。 |
| HTTPS 与脚本 | 本机 HTTP 和 HTTPS、同源改写、拒绝规则、请求和响应 JS 通过 | 限授权单目标调试，不接管浏览器全局 HTTPS。无完整脚本 API、定时脚本和 Map Local |
| 连接与自动化 | 实测连接统计。界面可查看最近结束连接，每秒采样，最多 300 条 | 短连接可能遗漏。无完整日志、远程 Dashboard、CLI 或自动化 API |
| 网关与跨设备 | 暂无 | DHCP、网关、端口转发、Ponte、内置服务端均未实现 |

## 复测

在项目目录运行 ./test.sh 进行本地代理、配置、脚本和 TLS 检查。python3 Tests/edge_ice.py --desktop 使用全新的临时 Edge 桌面实例。python3 Tests/edge_dns.py 仅在临时测试环境运行本地 SOCKS5 和本机站点。它们都不测试实际外部网站，也不代表出口匿名。

## 0.5.0 本次构建验收（2026-12-28）

使用 Apple Silicon Mac 的本地独立源码副本，先构建再执行；未接管真实网络设置。

| 检查 | 实际结果 |
|---|---|
| `./build.sh` | 通过，独立 macOS App 临时签名并校验成功 |
| `./test.sh` | 通过：规则解析、代理冲突与恢复模型、订阅及策略组、HTTP/SOCKS5、故障模拟、TUN 配置语法、UDP/TCP 假地址 DNS 桥、授权单目标 HTTPS/JS 调试及新 DNS 规则检查 |
| `python3 Tests/edge_dns.py --desktop` | 通过：两条测试域名都进入 SOCKS，浏览器 DNS 日志中两者本地解析事件为 0，代理失败的请求被阻断 |
| `python3 Tests/edge_ice.py --desktop` | 通过：同一回环 STUN 夹具，未防护 4 个请求，独立防护配置 0 个请求 |
| 真机增强模式、物理接口抓包、IPv6、系统退出/切网/睡眠 | 未执行（需要专用网络和管理员权限），因此仍是技术预览 |
