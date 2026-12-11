# 软件依赖与资源许可

可安装的 Atlas.app 仅链接系统提供的框架和 SQLite。Xcode 工程和 Swift Package 测试入口没有远程包依赖。使用者无需单独安装地理处理软件。Apple 系统字体和 SF Symbols 通过系统 API 绘制。

| 用途 | 来源及条件 |
| --- | --- |
| 世界边界、城镇点、晕渲地形和海底等深线 | Natural Earth 将矢量和栅格数据置于公有领域，可修改和商用。[使用条款](https://www.naturalearthdata.com/about/terms-of-use/) |
| 中国大陆行政区边界 | CTAmap v2 按 CC BY 4.0 发行。应用设置、包内文件及导出地图保留适用署名，另附作者、版本、修改和完整许可证。[数据记录](https://zenodo.org/records/22179207) · [许可](https://creativecommons.org/licenses/by/4.0/) |
| 本地存储 | 使用 macOS 自带的 SQLite3 动态库。SQLite 核心源码属于公有领域。[SQLite Copyright](https://sqlite.org/copyright.html) |
| 罗盘应用图标 | Tools/make_icon.py 生成的项目原创图形，源稿与各尺寸图标随工程提供。 |

地理数据原始版本、下载来源、SHA-256 与导出范围见[地理清单](Geography.md)和[制图说明](Cartography.md)。

## 离线资源重建工具

这些工具用于开发者重新生成资源。安装包只包含生成后的地理数据、预渲染底图和图标。

- Shapely 2.1.2 与 pyshp 2.3.1 用于转换和简化行政区。固定版本和上游文件校验值能复现本次数据构建。Shapely 采用 BSD 3-Clause，底层 GEOS 有其独立许可；pyshp 使用 MIT。[Shapely](https://github.com/shapely/shapely/blob/main/LICENSE.txt) · [GEOS](https://libgeos.org/) · [pyshp](https://github.com/GeospatialPython/pyshp/blob/master/LICENSE.TXT)
- Pillow 与 NumPy 分别负责栅格读写和数值重投影。常规重编译无需运行资源处理脚本。升级处理工具时应重新比较几何回归测试、像素与制图效果。[Pillow 许可](https://pillow.readthedocs.io/en/stable/about.html#license) · [NumPy 许可](https://numpy.org/doc/stable/license.html)
