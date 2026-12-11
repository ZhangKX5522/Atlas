# 断网验收

**通过。** 2026-12-08 在 Apple Silicon Mac、macOS 27.2.1、Swift 6.4.2 上，测试进程在禁止发起 IP 连接的情况下完成了地点查询、边界命中、地图绘制、旅行记录、路线取样、导出及恢复。

## 复现

在项目目录执行下列命令。第一个参数指定待检验的 Atlas.app，第二个可选参数指定保存测试地图的位置。

```sh
./Tools/test-offline.sh Delivery/Atlas.app /tmp/Atlas-Offline-Footprints.png
```

脚本将交付工程中的 Geography、Map、Library、JournalIndex 及设计系统源码编译为一个独立测试进程，并直接读取所选发布版应用包内的地图资源。数据库和恢复目标都位于独立临时目录，运行结束后自动清理。脚本仅对测试进程应用以下 macOS 沙盒策略。

```scheme
(version 1)
(allow default)
(deny network-outbound (remote ip))
```

运行开头会实际调用 `connect(2)` 尝试连接本机 `127.0.0.1:9`。验证要求内核返回 `EPERM`，如果连接成功或仅收到端口拒绝则退出并报告失败。全程无需向互联网发送请求，系统网络设置保持原样。AppKit 在本机额外输出了一行临时测试应用的沙盒扩展签发被拒；所有下列业务检查均独立断言通过。

## 实测输出

```text
PASS IPv4 loopback connect denied: EPERM (1)
PASS release geography: 258 country/region polygons, 369 mainland units; point hits CN-310000, JPN
PASS SQLite + route: 2 stops, 1 journey, 49 path vertices, 1770.4 km; midpoint frame sampled
PASS native footprint + route PNG: 1920 × 1080, 537520 bytes
PASS archive/export/restore/reopen: 2 identical visits, 1 identical journey
```

从本地目录查找上海和东京，用上海城区与东京的实地点位查询多边形。记录归属为上海地级单元和日本。统计包含一座中国大陆城市；路线按到访先后连接两站，地理长度为 1770.4 公里。程序还验证了路线动画中间时刻、解码了原生画布输出的 PNG，并从备份恢复到另一个目录，重新打开 SQLite，逐字段比较两次到访和整段旅行。

[本次离线导出的原始地图](Evidence/OfflineFootprints.png) 显示上海市与日本的填充边界，以及上海至东京的路线。该图来自一次性测试资料库。PNG 的 SHA-256 为 `a8505cd2f1259d22782871a06fa153a06e7eb73e46f04c1b78a2d0ab6391e334`。

此项验证针对签入工程的业务代码及所选发布包资源。交付应用的完整窗口操作、浅色与深色外观、编辑交互另见项目验收记录。
