# 图集的制图与回放

Atlas 的 AppKit 和 UIKit 视图共用 Core Animation 底图、足迹、路线与地名图层。拖动和镜头回放时复用已有图层，新进入视野的细节瓦片由后台绘制，加载期间使用随包地形底图或已有瓦片。两套底图都由同一份真实地理边界生成。旅行坐标、备注、行程和已到访状态只来自用户的本地资料库。

## 投影与操作

- 世界地图使用 Patterson 圆柱投影。经度在水平方向连续，纬度经多项式投影，鼠标定位时通过单调二分反算。最低倍率随窗口高度变化，两极贴住上下边缘，此时只能水平平移。窄窗口可左右拖动浏览全球。[投影论文](https://doi.org/10.14714/CP78.1270)
- Mac 支持鼠标拖动、触控板双指平移和捏合，也可用滚轮或按住 ⌘ 滚动缩放。缩放锚点在 Mac 上取事件的指针位置，在 iPhone 上取双指中心。两端共用速度衰减、极区阻力、缩放回弹与限位计算。地图获得键盘焦点后，方向键平移，加减键缩放，数字零回到全图。放大时经纬网会随比例尺切换。
- 单击选择区域，双击聚焦。中国大陆进入区域比例尺后可直接选择地级行政区；较小行政区和岛国也能通过地点搜索聚焦。比例尺按当前中心纬度估算水平方向的实地距离。
- 没有旅行记录时呈现完整地形。已有足迹时，打开地图会定位到到访区域。城市聚焦会包住该行政区的所有多边形。国家聚焦取地名代表点附近的主要陆块，海外属地仍按来源图层的归属一同着色。
- 「定位所有足迹」采用环形最小经度包围框，处理日期线两侧的地点。搜索具体城市时，镜头移到该城市坐标，在地图上标注名称。

## 颜色与图层

| 图层 | 蓝色图纸 | 浅色图纸 |
| --- | --- | --- |
| 海洋 | #1B3442 | #D7E1DF |
| 陆地 | #6E8790 | #F0EAD7 |
| 国界 | #344E59 | #ABAA98 |
| 到访填色 | #D7AB68 | #B0763D |
| 到访边缘 | #F5D59C | #674422 |
| 选中描边 | #FFECC5 | #53421B |
| 经纬线母色 | #80A8B6，透明叠印 | #698788，透明叠印 |

海洋标签采用衬线斜体，陆地标签按比例尺从大陆名切换到国家名、中国行政区名。标签间做碰撞检测。海图指北针固定朝向正北。路线用细的彩色线芯与深色衬线，节点用小圆环，只承担到达点、出发点和播放进度的提示。区域填色独立于节点显示。图纸按钮独立保存配色，用户可在任何系统外观下选蓝色或纸色。

## 路线与动效

访问点转换为三维单位球向量，沿两点构成的大圆插值，每约三分之一度采样一次。近重合点和精确对跖点有确定的退化处理。连续经度序列连接前后两段，绘制时按视口经度复制所需片段，跨过 ±180° 时线条和镜头连续。在每段返回屏幕坐标前先在球面采样，地球表面的最短路径由此在二维投影上呈曲线。旅程代表停靠位置间的地理联系，实际交通线路可能不同。段长使用 Core Location 估算，Apple 的测地线语义也用于设计验证。[Apple MKGeodesicPolyline](https://developer.apple.com/documentation/mapkit/mkgeodesicpolyline)

每段 1.5–4.8 秒，绘制进度以平滑三次函数加速和减速，节点停留约 0.45 秒。镜头向当前绘制端平滑跟随，最后精确落到终点。出发和到达使用收放的薄光环和地点标签。用户可以即时停止或手动接管视口。首次显图、填色、选中、镜头移动各有单独过渡，只在需要时启动重绘时钟。系统「减少动态效果」和 Atlas 设置都能关闭动画。此时回放直接展示完整路线并定位终点。

## 来源、授权与导出

世界行政边界、灰阶地形以及 200 米、3,000 米等深线来自 Natural Earth 公有领域资料，允许加工和商业再分发。Atlas 将灰阶地形投影到图纸坐标，合并等深线的源数据分块，再对地形做低对比度印刷处理。下载页将灰阶地形标为 3.2.0，锁定的 SR_50M 压缩包内 VERSION 文件记录为 2.0.0，构建工具按压缩包 SHA-256 校验。[地形数据](https://www.naturalearthdata.com/downloads/50m-raster-data/50m-shaded-relief/) · [等深线](https://www.naturalearthdata.com/downloads/10m-physical-vectors/10m-bathymetry/) · [Natural Earth 使用条款](https://www.naturalearthdata.com/about/terms-of-use/)

中国大陆行政区来自 CTAmap v2，适用 CC BY 4.0。Mac 和 iPhone 共享两种独立的 PNG 画幅。「世界全图」包含一整圈经度与南北两极，成图为 2880 × 1690 像素。「中国全图」为 2400 × 1968 像素，覆盖大陆、港澳、台湾和南部岛屿所在海域，以随包地理数据绘制。两幅图均包含 48 像素的来源页脚。视图大小、缩放和拖动均不影响成图；已到访区域和所选旅行的完整路线按当前图纸配色绘制。图下缘写入简要署名，图像元数据包含数据作者、版本、DOI、许可链接和修改说明。用户分享 PNG 时应保留这些归属信息。地理覆盖、区划争议和稳定 ID 详见数据目录。[地理资料说明](Geography.md)

## 性能与核验

Mac 上的 Release 原生绘制探针在 940 × 474 pt、2× 像素密度的位图上下文中预热后连续绘制十帧。下表为该机器的一次中位数，不含窗口合成和显示器刷新时间。

| 探针 | 单帧中位数 |
| --- | ---: |
| 空白世界图 | 5.65 ms |
| 627 个到访区域的世界图 | 10.03 ms |
| 上海尺度，资料库含 627 个到访区域 | 18.29 ms |
| 627 个到访区域与 30 段三站式跨洲旅行 | 15.85 ms |

概览图将较大的稳定到访集合缓存为一次性透明印刷层，减少平移和回放时的重复填充。新增区域仍有独立的填色动画。中间比例尺在平移或镜头飞行时采用快速底图，镜头停稳后恢复精细矢量描边。在三处已访问国家、约 4.5× 缩放的单独探针中，运动阶段底图、经纬网和标签一帧约 9 毫秒。较深的缩放仍直接使用可见的精细路径。

另一个真实 AppKit 窗口探针播放「东京 → 旧金山 → 巴黎」，比对周期性抓取的地图帧和镜头中心。镜头通过连续经度跨越太平洋，约 11 秒后停在巴黎经度 2.35°、纬度 48.85°。重复提交同一次播放请求仅启动一次。Xcode 的 MapTests 对投影逆变换、跨日期线和对跖点、区域填色像素、PNG 归属元数据、真实时钟回放、终点与减少动态效果进行回归测试。[地图回归测试](../AtlasTests/MapTests.swift)

## 重新生成地形底图

正常编译无需下载数据。下列步骤仅用于修改视觉图层后重建资源。从 Atlas 工程根目录运行，准备 Python 3、Pillow 与 NumPy。三个下载文件的 SHA-256 固定在构建脚本中。脚本处理地理资源，不接触旅行资料库。

```sh
mkdir -p /tmp/atlas-physical
curl -fL https://naturalearth.s3.amazonaws.com/50m_raster/SR_50M.zip -o /tmp/atlas-physical/SR_50M.zip
curl -fL https://naturalearth.s3.amazonaws.com/10m_physical/ne_10m_bathymetry_K_200.zip -o /tmp/atlas-physical/K200.zip
curl -fL https://naturalearth.s3.amazonaws.com/10m_physical/ne_10m_bathymetry_H_3000.zip -o /tmp/atlas-physical/H3000.zip
python3 Tools/Cartography/make_relief.py /tmp/atlas-physical/SR_50M.zip /tmp/atlas-physical/K200.zip /tmp/atlas-physical/H3000.zip Atlas/Resources/AtlasRelief.png
swiftc -O -swift-version 6 Atlas/Geography/*.swift Atlas/Map/MapGeometry.swift Atlas/Map/MapInks.swift Atlas/Map/MapPlate.swift Tools/Cartography/make_overviews.swift -o /tmp/atlas-physical/build-plates
/tmp/atlas-physical/build-plates
```
