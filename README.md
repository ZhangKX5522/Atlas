# Atlas · 个人旅行图集

*Every place leaves a trace.*

Atlas 是一款离线优先的原生 Mac 旅行手记。点击地图上的国家或中国大陆行政区，留下日期、照片和文字。沿同一段旅行记录的地点会连成可回放的地理路线。

iPhone 版的真机安装、使用和跨设备备份步骤见 [iPhone 使用指南](Docs/iPhone.md)。

## 安装

打开 `Delivery/Atlas-2.0.dmg`，把 Atlas 拖到「应用程序」，或直接打开 `Delivery/Atlas.app`。从仓库获取源码后，可运行 `./Tools/package.sh` 生成这两项。第一次打开时资料库为空。地图、地名和所有核心功能均随包安装。

本地构建使用 ad-hoc 签名。当前构建在本机 macOS 27.2.1、Apple Silicon 上验证。二进制同时包含 arm64 和 x86_64，工程部署目标为 macOS 14.0。其他系统版本、Intel 实机、Developer ID 公证和 App Store 分发尚未验证。来自互联网的重新下载副本可能受 Gatekeeper 限制；可以用完整 Xcode 工程在自己的 Mac 上编译。

## 2.0 图集

窗口左上角的「目录」打开整页索引。按 Esc 收回，⌘1–5 仍可直达对应章节。手记页可以左右滑动、点箭头翻阅，或用「全部手记」快速找回旧旅行。优先使用沿途照片，缺少照片时用地理图版。山峰按钮可以临时预览富士山插画。

「年度回望」按年展示足迹。点击年份切换，拖动地球调整视角，点按或拖动月份查看当年截至该月的足迹。金色圆点表示当月有到访。「回看这一年」顺序播放有记录的月份。原有图表、排名和统计仍在「详细统计」里。

## 第一次使用

1. 按 **⌘N** 记录到访。在地名索引输入「上海」「Tokyo」或地名代码，核对所属地区并点选候选。
2. 点「停留日期」中的到访日弹出月历，也可直接输入完整日期。需要记录停留区间时点离开日旁的「添加日期」。手记可直接写在日期下方，标签、照片和坐标收在「旅行与附件」中。资料库只在按下「保存」时提交本次编辑。对已保存的记录重新编辑，既有照片与区域归属会保留。
3. 按 **⇧⌘N** 新建旅行，在旅行详情中逐站添加到访，或点「从已有记录导入」一次选取多站。旅行详情的「整理到访」可以增减收录的记录。同一条记录可以出现在多本手记中，时间线和足迹统计只计一次。同一天的站点按录入先后回放。
4. 首页地图只显示足迹。打开具体旅行手记后，详情地图依次点亮各站。两站及以上的旅行还可以在详情点「播放路线」。地图左下角会显示当前一段的起点、终点及抵达状态。拖动地图即可接管镜头。用触控板双指平移、捏合，或用鼠标拖动、滚轮缩放。轻点滑行中的地图可让它停住。地图右侧可以切换海图蓝与纸本色。
5. 从「时间线」按年份和关键词浏览，从「地点索引」按国家或城市回看同一地点的所有记录。「足迹统计」提供累计增长、年度旅行次数和大洲分布。
6. 按 **⌘,** 查看外观、动画和备份选项。地图左上角的「个人足迹」浮层可打开指定旅行手记、查看来源，或从「世界全图」「中国全图」中选择一幅导出 PNG。

| 快捷键 | 操作 |
| --- | --- |
| ⌘K | 搜索世界地名索引并查看或记录 |
| ⌘N / ⇧⌘N | 记录到访 / 新建旅行 |
| ⌘1–5 | 地图、旅行、时间线、地点、统计 |
| ⌘, | 设置与资料库 |
| 地图获得焦点后使用方向键、加减键、0 | 平移、缩放、回到全图 |

## 保存、导出与恢复

默认资料库位于 `~/Library/Containers/studio.atlasjournal.Atlas/Data/Library/Application Support/Atlas/`。无需注册。应用使用 App Sandbox，签名权限仅包含沙盒与用户选择的文件读写。地图运行时无需下载瓦片。应用不会上传照片、位置或记录。

「导出完整备份」生成 `.atlasarchive`，包含照片原始字节、旅行与全部到访。「从备份恢复」会要求确认，成功后替换当前资料库；可读取的旧库会先生成恢复前备份。归档使用明文 SQLite，可通过标准工具读取。单独导出 `.geojson` 时，每次到访输出为一个带地名、日期、标签和手记的 WGS 84 点。详情见[存储说明](Docs/Storage.md)。

## 工程与验证

双击 [Atlas.xcodeproj](Atlas.xcodeproj)，选择 **Atlas → My Mac**，按 **⌘R**。工程使用 Swift 6 和 macOS 14+ SDK API，本机使用 Xcode 27.2。项目不依赖外部 Swift 包、网络密钥或 Python 运行环境。

```sh
xcodebuild -project Atlas.xcodeproj -scheme Atlas -configuration Release -derivedDataPath .build/release build
swift test  # 地理、持久化、地图、编辑和原生窗口测试
# 含跨进程 XCUITest；首次运行由 macOS 管理自动化授权
xcodebuild -project Atlas.xcodeproj -scheme Atlas -destination 'platform=macOS' -parallel-testing-enabled NO test
./Tools/package.sh
```

- [2.0 设计、交付与验证](Docs/Verification/2.0/验收.md)
- [1.6 后台到访提醒、按钮可读性、手记动效与地区图标](Docs/Verification/1.6/验收.md)
- [1.5 地图渐变、批量整理手记与 iPhone 到访提醒验收](Docs/Verification/1.5/验收.md)
- [Mac 与 iPhone 地图手势、镜头回放与性能验证](Docs/Verification/MapMotion/验收.md)
- [地图缩放限位、固定导出画幅及真机样图](Docs/Verification/MapExport/验收.md)
- [1.2 设计、实拍与无障碍验证](Docs/Design-1.2.md)
- [1.1 界面、动效与更新验证](Docs/Interaction-1.1.md)
- [1.0 逐项验收与实测结果](Docs/Acceptance.md)
- [工程架构与模型](Docs/Architecture.md)
- [设计与产品研究](Docs/Design.md)
- [制图与路线动画](Docs/Cartography.md)
- [地理来源、许可证、快照日期与覆盖范围](Docs/Geography.md)
- [备份格式、迁移、照片与异常恢复](Docs/Storage.md)

## 发布范围

地图数据允许按所列许可商业使用。世界数据中的 258 个单元包括国家、地区和属地，覆盖率采用这一制图口径。大陆图层使用 2026 年 1 月 1 日快照。首次发布暂未办理中国大陆公开地图审图；地区发行审核和软件商店审核需另行完成。资料库当前保存在本机，设备间可通过完整备份迁移。

有关运行时框架、地理素材以及仅在资源重建时需要的 Python 工具，见[依赖与许可清单](Docs/Dependencies.md)。
