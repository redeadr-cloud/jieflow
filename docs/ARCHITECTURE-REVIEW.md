# 界流：竞品、架构及发布评审

目标：保留顺手的 Surge 式代理、配置、策略组和诊断能力。主要差异化是可验证的 DNS / WebRTC 隐私防护，而非将更多工具堆在同一界面。

## 一手材料与复核范围

- 原 Flowbar 0.4 的 README、COVERAGE、Engine、Tunnel、Model、Privacy、SystemProxy 和回环/浏览器测试。
- [Pax Connect](https://github.com/Moore-developers/pax-connect-app/tree/26018e07ca718b6405aa83883da70ead0766dafc)，仅读公开架构文档、DNS 策略和防绕过代码及其单元测试；未安装或实测其产品。
- [Clash Verge Rev](https://github.com/clash-verge-rev/clash-verge-rev)：配置生命周期、节点/规则可视化、Mihomo 生态。不是独立的隐私保障。
- [Mihomo DNS](https://wiki.metacubex.one/en/config/dns/)、[TUN](https://wiki.metacubex.one/en/config/inbound/tun/) 和 [API](https://wiki.metacubex.one/en/api/)；[Apple Network Extension 路由](https://developer.apple.com/documentation/networkextension/routing-your-vpn-network-traffic)，[WWDC25](https://developer.apple.com/videos/play/wwdc2025/234/)，[Microsoft Edge WebRTC 策略](https://learn.microsoft.com/en-us/deployedge/microsoft-edge-policies/WebRtcLocalhostIpHandling)。

## 第一轮：三条路线

| 选择 | 优点 | 风险 | 结论 |
|---|---|---|---|
| 继续 SwiftUI + Mihomo | 已有配置、规则、测试和本地 HTTP 调试，复用成本最低 | 双内核 SOCKS 桥导致原应用身份/UDP 支持受限；DNS 及异常退出不完备 | 0.5 保留并加强可观测性 |
| 从 Pax fork | 单引擎和故障切断、隐私诊断可借鉴 | 大量额外 AI 统计等模块，切换核心导致兼容重测；上游 GPL、补丁和 macOS 15+ 维护成本 | 不复制实现；只做架构参考 |
| 受支持的 Network Extension + 成熟核心 | 系统级生命周期与路由边界更清晰 | 需适当签名/权限计划、路由及 IPv6 对照实验，不能一夜宣称完成 | 下一版先作隔离原型，成功再迁移 |

## 第二轮：角色反向评审

- 架构负责人：不重复编写代理协议。明确让 UI、规则编译和网络核心分层。引擎必须单一事实源，不能用 UI 的开关冒充有效保护；待验证单引擎能否保留进程身份。
- 安全负责人：Pax 实作中 pf 的 root TCP/UDP 放行范围较宽，而且合并/重载主规则可能干扰其他应用；本项目的普通用户核心也不能照搬 root 例外。Apple 更推荐 Network Extension。保持实验性增强模式，禁止未经授权改动当前机器防火墙。上线前要有真实包级证据、保护失败时明确降级、对普通浏览器和 IPv6 分别验证。
- 产品负责人：保留现有节点/订阅/规则/授权调试；不加入无关 AI 功能。独立 Edge 防护只是浏览器范围，用户不该被要求仅靠切换浏览器来获得系统级结论。
- 维护/发布负责人：使用固定 Mihomo 版本及压缩包和解压二进制摘要；隔离源代码副本，独立数据目录，不迁移任何用户订阅；GPL 许可、公开源码、运行测试；本地应用是临时签名而非公证分发。

结论：先发布诚实的 0.5 技术预览，不能称为已经完全替代 Surge。优先修正防护可观测性，同时选择受支持的系统级架构做下一阶段可行性试验。不直接复制 Pax 的 PF 代码。

## 0.5 已改动

- 全局代理模式的目标解析 DNS 出口跟随配置的策略组，避免原先始终指向手选节点。
- 增强模式运行中检查 macOS 默认 DNS 解析器是否仍指向回环地址。失去接管时在概览中显示降级；此信号不证明公网 DNS、IPv6、WebRTC 安全。
- 独立 Edge 的扩展徽标随着相关设置变动重新读取。
- 缓存内核摘要校验；断线用例只有路由仍接管、HTTPS 请求失败、DNS TXT 不成功时才通过。
- 保留独立本地 HTTPS 调试、不安装全局证书；新应用与旧应用数据路径分离。

## 正式发布前的验收门

用专用测试环境而非用户办公网络，不依赖第三方网站的单个绿灯。在断开/连接前后保留一组已知直连 IP 与测试出口的对照证据，使用受控 DNS 权威服务器、STUN/TURN 服务器和物理网卡抓包。

1. 浏览器：Edge（原配置/独立配置）、Safari、其他 Chromium，在非代理 UDP、TCP/TLS 及 WebRTC ICE 候选上分别比较。确认公网代理分支不暴露底层公网 IP，记录局域网和应用特性例外；通话成功或明确受限。
2. DNS：UDP/TCP 53、DoT/DoQ 853、应用自带 DoH、IPv4/IPv6、路由器 DNS 和局域网例外。代理域名的 DNS 不得未经允许从物理口发送；解析失败不能默默降级至明文。
3. 生命周期：冷启动、切换节点、核心崩溃、TUN 消失、UI 强退、网络切换、睡眠恢复。严格模式不允许未授权公网流量在防护未就绪或掉线窗口通过。结束后恢复第三方先前的设置，不清除其他软件规则。
4. 兼容：合成订阅可进出、策略组/模块导入规则、代理冲突、明确授权的 HTTPS 调试；跟原版本同一夹具回归。
5. 发布：不含用户节点、日志、账号、私钥、构建缓存；固定源代码提交、构建及测试报告，准确标注为预览直至系统级验收通过。

0.5 的运行测试与源代码复核是完成部分，不代表管理员权限下的整机测试完成。
