# 工程架构

Atlas 采用 SwiftUI，两份 Xcode 工程分别面向 macOS 14 和 iOS 17 及以上版本。Mac 采用单窗口与 AppKit 画布，iPhone 采用 UIKit 画布。两端随包提供地图、地名和测试资源。

| 模块 | 职责 |
| --- | --- |
| App | 窗口、快捷键、侧边栏导航、设置、搜索、一次性地图命令 |
| DesignSystem | 纸面与深色墨色、罗盘徽记、衬线排版、动效时长、玻璃材质后备、控件与空状态 |
| Geography | 校验和解码地图快照、空间索引、行政区层级、城镇地名与消歧 |
| Map | 投影、视口和交互、地形与多边形、测地线路线、镜头及 PNG 输出 |
| Library | Swift 值类型、输入校验、原生 SQLite 事务、照片与归档 |
| Editor | 明确选择地图归属、地点和旅行的增改、键盘与月历日期输入、照片与坐标确认 |
| Journal | 时间线、地点列表、到访和行程详情、GeoJSON 输出、统计索引 |
| Statistics | 年度累计足迹、旅行次数、分洲和回访统计 |
| AtlasTests / AtlasUITests | 真实地理、几何、持久化与迁移、窗口渲染、原生控件及跨进程界面流程 |

## 保存模型

`Journey` 用 UUID 标识一次旅行。每项 `Visit` 用 `journeyID` 和可选的 `additionalJourneyIDs` 表达多本手记对同一到访的收录。每项到访单独保存 UUID、地名、国家与地区的稳定 ID、城市名、经纬度、公历到访日和可选离开日、手记、标签、所属旅行、照片及时间戳。照片按原始字节的 SHA-256 索引，同一原件可以由多条记录引用。详情有对应的事务与删除规则。[存储说明](Storage.md)

`JournalIndex` 按已提交的到访刷新。地图拿到一组去重的区域 ID；每个旅行拿到一组按自然日和创建顺序排列的坐标。国家或地区统计按 countryID 去重，包括中国大陆地级记录归属的中国。中国境内的城市计数按行政单元，目录内的海外城市使用稳定地名 ID；调整到访坐标仍归入同一城市。旧备份缺少城市 ID 时，只在名称、国家与坐标同时一致时关联。手工创建的目录外地点按国家、城市名与坐标区分重名，手填同城不同坐标可能分别计数。

## 线程与渲染

不可变的地理目录可跨并发域读取。初次解码、搜索和照片重处理可离开主线程。SwiftUI 窗口与地图镜头在主 actor 更新。地图的细节瓦片由独立的 `MapTileRenderer` actor 生成。底图、区域填色、文字与预计算的路线由两端共用的 Core Animation 图层管理，导出 PNG 时按固定画幅绘制。

Mac 的 `MacMapInteraction` 把鼠标和触控板的增量事件转换为位移、缩放和速度，iPhone 由 UIKit 手势识别器提供这些值。两端使用 `Atlas/Map` 中同一套 `MapPanMotion`、`MapPinchMotion`、`MapCameraLimits` 和 `MapInks`。Mac 忽略系统追加的滚动惯性事件，以免松手后重复加速。两份测试目标也共用运动与边界测试。

## 版本与异常

资料库版本、地图快照和可执行文件版本分别管理。加载失败会显示错误并保留文件。归档恢复校验模型、关系和照片，避免半导入。地图包损坏可以重新安装应用，用户档案继续保存在独立目录中。地名输入产生候选；用户需要明确选择。历史行政区代码继续随访问记录保留，可以通过编辑重选现有区域。[地理说明](Geography.md)

## 运行时框架与资源

SwiftUI、AppKit、Foundation、CoreGraphics、CoreLocation、QuartzCore、Charts、ImageIO、CryptoKit、UniformTypeIdentifiers 和系统 SQLite。地形、底图、边界与地名遵循单独的数据许可。罗盘应用图标由仓库中的原创绘图脚本生成；图标已经编入资源，无需在构建时重新绘制。
