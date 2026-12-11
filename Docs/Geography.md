# 离线地图与数据许可

Atlas 的世界版图包含 258 个 Natural Earth 国家和地区绘图单元。中国大陆的行政区来自 2026 年 1 月 1 日的同一幅快照。国家、特别行政区、属地及部分争议地带沿用 Natural Earth 默认分组，因此覆盖率以这些绘图单元为分母。[世界图层定义](https://www.naturalearthdata.com/downloads/10m-cultural-vectors/10m-admin-0-countries/) · [争议界线说明](https://www.naturalearthdata.com/about/disputed-boundaries-policy/)

## 数据与授权

| 内容 | 数据版本 | 商用和再分发条件 |
| --- | --- | --- |
| 国家和地区多边形 | Natural Earth Admin 0 – Countries，1:10m，v5.1.1 | 公有领域，允许修改及商业分发。[使用条款](https://www.naturalearthdata.com/about/terms-of-use/) |
| 城镇坐标、多语言地名 | Natural Earth Populated Places，1:10m，v5.1.2 | 公有领域。[地名图层](https://www.naturalearthdata.com/downloads/10m-cultural-vectors/10m-populated-places/) |
| 中国大陆地级及省直管单元多边形 | Cheng, R., Xiao, C., Wang, Y. & Hu, Y. (2026), *CTAmap: A continuous vector dataset of Chinese administrative divisions from 2000 to 2026*, v2。T2026_prefecture，WGS 84 | CC BY 4.0 允许经署名、保留许可证链接并指明修改的商业使用及再分发。[数据 DOI](https://doi.org/10.5281/zenodo.22179207) · [作者说明](https://www.shengshixian.com/pages/9f2c41/) · [许可](https://creativecommons.org/licenses/by/4.0/) |

应用内保留署名、来源链接和改动说明。安装包包含英文署名文件与 CC BY 4.0 全文。Atlas 对 CTAmap 作了筛选、按父级陆地裁切、制图简化、坐标量化和索引。原始数据的发布者保留其署名。本版本尚无中国大陆地图审图号。面向中国大陆公开发行还需按具体发行方式完成适用的地图审核。[《地图管理条例》第十五、十六条](https://xzfg.moj.gov.cn/front/law/detail?LawID=421&Query=)

## 覆盖口径

| 中国大陆单元 | 数量 | 处理方式 |
| --- | ---: | --- |
| 地级市 | 293 | 包括三沙等多岛屿单元 |
| 自治州 | 30 | 保留行政全称及独立多边形 |
| 地区 | 7 | 同名县级驻地与行政区使用明确的父级关联 |
| 盟 | 3 | 保留盟级轮廓 |
| 直辖市 | 4 | 北京、天津、上海、重庆分别作为一个单元 |
| 省直管单元 | 32 | 收入济源、神农架、新疆自治区直辖县级市及海南省直管市县等 |
| 合计 | **369** | 港、澳、台分别使用世界数据的地区多边形 |

中国大陆源图层的 372 条中去掉港、澳、台 3 条后得到上述 369 条。为避免两套底图在中印边境、沿海和南海等处绘出互相覆盖的高亮，中国单元与世界底图的中国父级陆地多边形求交。因此三沙显示的是交集中被两份资料共同覆盖的岛屿，沿海行政海域和海上界线不在点亮范围。地理渲染选择的是旅行纪念地图所需的陆地范围。

国家 ID 优先使用 ISO 3166-1 alpha-3。缺失 ISO 编码时保留 Natural Earth 的 ADM0_A3，如 KOS。大陆 ID 采用源快照的六位区划码，如上海 CN-310000。地名点采用 NE_ID，如东京 NE-1159151609。行政区、国家与城镇使用独立标识符。国际图层按归属保留多部件和孔洞，例如法国的圭亚那、美国的夏威夷和南非境内的莱索托。

## 地名确认与行政区变更

- 搜索库含 **7,097 个独立城镇点**，另有 627 个区域候选。输入国家或省州可缩小重名城市范围，例如“Springfield Illinois”。展示名称、上级地区和坐标供确认。英文、来源提供的中文、本地名、带声调拼音与旧名均参与匹配。
- 大陆城市驻地同时校验名称与坐标。符合条件的 241 个地名点合并进对应行政区，同时保留驻地点坐标。缺少可靠驻地时，选取主要陆地多边形内部的代表点。用户可调整访问坐标。
- 源地名海口的点落在简化海岸外，索引保留“海口市”行政区和其内部代表点。Mucusso、Baykonur、Nicosia 三个来源地名的原始坐标和所属区域判定冲突，因此未自动加入地名点库。用户可选定区域并记录自定义地点。
- 自然地理分洲时，将 Natural Earth 的公海组按地理区域归类，包括塞舌尔、马尔代夫等。政治实体可横跨多洲，本版随其主图层统计一个洲。
- 输入历史城市名称只作候选检索。各年代的旅行均映射到本版本固定地理快照。今后更换图层应提交旧码到新码的迁移表，拆分、合并及身份不明的旧记录需要单独复核修订。备份中的地名、坐标和稳定 ID 可用于这种复核。

## 几何和性能

编译使用 EPSG:4326 WGS 84。运行期坐标以经度、纬度成对保存，不依赖在线地图服务。输入以带版本的 JSON 元数据和只读二进制几何缓存一起交付。前者持有名称、中心及索引，后者按相同稳定 ID 排序，包含多边形的外环与内孔。

总览使用 63,683 个顶点，详细层为 768,883 个顶点。总览剔除低于显示阈值的次级极小岛屿，详细层保留原始部件。每个世界区域在两套层级中均至少保留一个真实多边形。共享边简化使用 Visvalingam–Whyatt；详细尺度的面积平方根容差为世界 0.0025 度、大陆 0.004 度。坐标量化粒度为十万分之一度。这个存储精度不代表地图实测误差。海岸、边境及填海新地受数据年份与制图比例尺约束。

命中测试用 5 度经纬网将每个多边形部件索引到相关网格，先剔除包围盒，再进行精确环包含和内孔排除。系统不按最近城市猜测水域。资源解码逐项检查版本、ID、坐标范围、环闭合、字节长度及资源间的引用关系。主要几何和索引文件合计 8.31 MiB。

本机 Apple Silicon Release 探针上，一轮 30,000 个均匀全球坐标的命中查询耗时约 60 毫秒，包含大陆城市和海洋返回空值。此数值记录单次本机 CPU 查询，不是界面帧率。627 个区域锚点全部可以反查到各自详细多边形。

## 地点索引的区域轮廓

macOS 和 iPhone 的地点列表与详情共用 `RegionImprint`。每个图标单独取景，沿用精细多边形的外环与内孔，主体附近的岛屿统一投影。散布很远的离岛以主体附近的岛群为图标取景范围。香港保留 4 个部件、361 个外环顶点，澳门保留 2 个部件、55 个外环顶点。世界总览使用的简化层适用于整幅地图，放大作为独立图标时曾有 66 个地区退化成单一三角形。[双端共用组件的修复前后实绘对照](Verification/1.6/Region-Imprints.png)

另有 5 个地区在精细层中仅存一个三角形。巴霍努埃沃浅滩（BJN）、黄岩岛（SCR）和梵蒂冈（VAT）用同一版 Natural Earth Admin 0 的未简化外环绘制图标。构建脚本将这些经纬度量化到十万分之一度，存入 765 字节的 `AtlasImprintRings.json`。该资源仅供图标加载。珊瑚海群岛（CSI）和塞拉尼拉浅滩（SER）在原始供应数据中也只有三个顶点，图标统一使用单色地球符号。

逐个检查全部 627 个地区时，625 个使用地理轮廓，2 个显示地球符号。区域判定、统计、底图和地图导出继续使用原地理索引。可运行 `swift test --filter RegionImprintTests` 复核港澳主体与全部图标。

## 重建

正常编译和运行直接使用仓库内资源。仅重制地图时需要 Python、Shapely、pyshp 及 curl，两项 Python 包都只用于构建时的几何转换，安装后的应用没有 Python 依赖。脚本核对上游发行文件 SHA-256，CTAmap 源文件另核对过 Zenodo 发布元数据的 MD5（2c935849e66db951eeb7cc368cbb563c）。

从工程根目录执行以下命令。

```sh
python3 -m venv /tmp/atlas-geography-tools
/tmp/atlas-geography-tools/bin/python -m pip install -r Tools/Geography/requirements.txt
/tmp/atlas-geography-tools/bin/python Tools/Geography/build_catalog.py --cache /tmp/atlas-map-sources
```

Xcode 的 AtlasTests 包含 7 项地理回归测试，覆盖全图取景、全部锚点、直辖市、自治州、省直管单元、澳门半岛、跨换日线岛屿、海外领地、微型国家、重名地点和损坏文件。复现时可限定为 `-only-testing:AtlasTests/GeographyTests`。
