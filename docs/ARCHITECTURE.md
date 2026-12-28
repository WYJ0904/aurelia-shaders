# 渲染架构与关键图形学技术说明

## 1. 全链路 HDR 延迟 + 半透明混合渲染管线

Aurelia Shaders 采用基于 **全 16-bit 浮点 HDR 帧缓冲（`colortex0`–`colortex7` 全部通过 GLSL `const int colortexNFormat = RGBA16F` 显式声明）** 的多阶段现代管线，并通过 `world0/`（主世界）、`world-1/`（下界）、`world1/`（末地）与根回退目录实现三维度彻底解耦与无缝切换。

```
[1] shadow.vsh/fsh
    ├─ 失真阴影映射 (distortShadowPos，近处 4× 阴影密度) + 同步植被摆动
    ├─ 半透明染色阴影 (shadowtex0/1 + shadowcolor0)
    └─ 360° 3D 体素块数据写入 (imageAtomicMax -> voxelBlockImg 96×64×96 R32UI)
        │
[2] Opaque G-Buffers (terrain / entities / block / hand / textured / sky / basic)
    ├─ colortex0 (RGBA16F): 线性反照率 RGB + 几何标记
    ├─ colortex1 (RGBA16F): 八面体编码微法线 RG + 几何平法线 BA
    ├─ colortex2 (RGBA16F): 光照贴图 (Block/Sky) + 紧凑材质 ID + 原版顶点 AO
    ├─ colortex3 (RGBA16F): PBR (Roughness, Metallic, Emission, F0)
    └─ 实体光源注入 (末地水晶 / 烈焰人 -> imageAtomicMax 写入 voxelBlockImg)
        │
[3] Compute Pass 0 & 1 (deferred.csh -> deferred1.csh, 430 core)
    ├─ 96×64×96 3D 体素彩色光源 6 邻域洪泛传播（每帧 2 次迭代，随相机整数位无损平移）
    ├─ 真实实心方块 3D 墙体遮挡（不穿墙漏光）+ 染色玻璃透光染色
    └─ 1-Bounce GI 间接漫反射色彩反弹 (VOXEL_GI_QUALITY == 2)
        │
[4] deferred.fsh -> colortex5.r
    └─ 多方向水平角环境光遮蔽 (GTAO)
        │
[5] deferred1.fsh -> colortex0 (Lit HDR), colortex4 (Opaque Snapshot), colortex6 (SSR Hint)
    ├─ 程序化天空与 3D 体积云 / 下界群系大气 / 末地黑洞日蚀与星云
    ├─ Cook-Torrance GGX PBR 直接光 + PCSS 软阴影 + 染色玻璃阴影 + 树叶/冰雪 SSS
    ├─ 降雨渐进湿润、多孔材质变暗、地面积水与实时雨滴涟漪法线
    ├─ 3D 体素彩色方块光 + 1-Bounce GI + 双持（主/副手）动态点光源（含屏幕空间遮挡）
    └─ 环境 IBL 镜面反射与水下水底动态焦散
        │
[6] Translucent Pass (gbuffers_water / weather / beaconbeam / glow_overlay)
    ├─ 读取 colortex4 (不透明快照) + depthtex1 (不透明深度)，零读写冲突
    ├─ 水面：多方向 Gerstner+FBM 波浪、雨滴涟漪、水体折射、Beer-Lambert 深度吸收、
    │         水底焦散、菲涅耳视角透明度、SSR 反射、太阳 GGX 高光与岸边微泡沫
    └─ 玻璃/冰/传送门：普通玻璃与染色玻璃区分、菲涅耳反射、SSR、微折射与透射滤波
        │
[7] composite.fsh -> colortex0
    ├─ 不透明金属 / 晶体 / 抛光石材 / 雨天积水 SSR 反射（带 3–6 步二分细化）
    ├─ 水下温和折射扭曲 + 水下体积光（丁达尔光束）与水深色彩衰减
    ├─ 主世界森林/云层体积光束 + 大气透视远景雾
    ├─ 下界分层热浪体积雾 + 高温空气扭曲
    └─ 末地深渊空间体积雾
        │
[8] composite1.fsh -> composite2.fsh -> composite3.fsh -> final.fsh
    ├─ 软膝盖 HDR 泛光提取 + 双尺度可分离高斯/宽光晕 Bloom
    ├─ Karis 色调加权 YCoCg 方差裁剪 TAA（持久历史 colortex7Clear = false）
    ├─ 5×5 中心加权自适应自然曝光追踪（维度独立钳位，防止夜晚/末地/下界过曝）
    └─ 单次伽马 AgX / ACES 电影级色调映射 + 后置无黑边 CAS 锐化（或 FXAA）+ 蓝噪点防色带抖动
```

## 2. 关键图形学技术解析

### 2.1 原版材质驱动的物理材质系统 (Vanilla PBR)
- 通过 `block.properties` 将 Minecraft 26.4.1 原版方块细分为 **金属（铁、金、纯铜、斑驳/风化铜、氧化铜、下界合金）**、**高折射晶体（钻石 IOR≈2.42 / F0=0.17、绿宝石 F0=0.14、紫水晶/石英/海晶石）**、**抛光石材/黑曜石**、**哑光木质**、**多孔粗糙石材**、**有机土壤/草地/沙/羊毛**、**冰雪** 等物理族群。
- 对斑驳/风化铜块，着色器实时依据原版纹理像素色相区分金属铜面与哑光铜绿锈斑；对矿石与岩浆块/灯笼/火把进行像素级发光遮罩，仅让真正发光的火焰、灯芯与熔岩裂缝自发光。
- 微法线凹凸采用 **Alpha 安全的切线空间邻域 Sobel 采样**（遇到透明像素自动退回平法线并保证 `dot(N, V) > 0.12`），彻底避免传统 `dFdx/dFdy` 方案在草叶、火焰和金属接缝处产生的 1px 黑边与法线翻转。

### 2.2 3D 体素彩色动态光源与真实遮挡 (Compute Voxel Lighting + GI)
- 依托 Iris 1.12.5 原生 `CUSTOM_IMAGES` 与 `COMPUTE_SHADERS`，构建以玩家为中心的 `96×64×96` 3D 体素网格（`voxelBlockImg` `R32UI` + Ping-Pong `voxelLightImgA/B` `RGBA16F`）。
- 阴影顶点阶段 360° 注入周围所有发光方块、透明染色方块和实心遮挡方块（高位字节编码优先级，通过 `imageAtomicMax` 零竞争写入）；实体阶段额外将**末地水晶**与**烈焰人**实时注入体素网格。
- 支持超过 25 类独立光谱颜色的方块/实体光源（火把暖橙、灵魂火把冰青、岩浆炽红橙、荧石暖金、红石灯钨丝琥珀、海晶灯水蓝青、灯笼暖金、末地烛珍珠薰衣草白、末地水晶紫红等），并借助实体块阻挡实现真实的墙体遮挡与 1-Bounce 色彩反弹。

### 2.3 双持手持动态光源
- 通过 `item.properties` 同时识别主手 (`heldItemId`) 与副手 (`heldItemId2`) 持有的 13 大类发光物品（并兼容任意原版/模组 `heldBlockLightValue` 回退），在相机左右手实际偏移位置计算带平方反比衰减、GGX 镜面高光及 5 步屏幕空间阴影遮挡的实时点光源。

### 2.4 降雨渐进湿润、积水与雨停消退
- 结合 Iris 平滑湿润状态变量 `wetness`（`wetnessHalfLife = 8.0`，`drynessHalfLife = 18.0`）与 `skyLight` 遮蔽检测（屋檐与洞穴下保持干燥）。
- 按材质孔隙率差异化变暗（木材深润吸湿但不大面积镜面化；石砖/圆石/路径在平坦低洼处随雨势汇聚积水；积雪不形成泥水积水），积水内部叠加双层同心圆雨滴涟漪法线，并反射天空、建筑与周围光源。

### 2.5 独立下界与末地渲染体系
- **下界 (`world-1`)**：绝非全屏红色滤镜。通过解析原版平滑过渡的 `fogColor` 色度，自动无跳变适配下界荒地、绯红森林、诡异森林、灵魂沙峡谷与玄武岩三角洲 5 大群系；结合熔岩海高度感知的底部炽热漫反射、分层上升的热浪体积雾与距离/高度调制的高温空气扭曲。
- **末地 (`world1`)**：完全独立的深邃虚空美学。程序化渲染深靛蓝星空、旋转紫青星云与高空“虚空日蚀”黑洞日冕主光源，配以冷青轮廓逆光、深黑高光黑曜石柱、自发光并照亮环境的末地水晶以及向下加深的空间虚空雾。
