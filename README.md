# Aurelia Shaders v1.0.0

**Aurelia Shaders** 是一款从零独立开发的原创 Minecraft Java Edition 次世代写实沉浸式光影包，面向 **Minecraft 26.4.1 + Fabric + Iris Shaders 1.12.5 + Sodium 0.9.4**（支持 Vulkan 1.4 与 OpenGL 4.3+ 后端）与原版材质设计。

核心设计理念：**物理写实、电影级视觉表现、沉浸式多维度环境，同时保留 Minecraft 方块世界本身的清晰美感与实际可玩性。**

## 目录结构

- [Aurelia-v1.0.0.zip](https://github.com/WYJ0904/aurelia-shaders/releases/download/v1.0.0/Aurelia-v1.0.0.zip) — 可直接放入 `shaderpacks` 文件夹安装启用的最终光影包。
- `shaders/` — 完整原创 GLSL 源码与配置（`shaders.properties`、`block.properties`、`item.properties`、`entity.properties`、中英双语菜单、`lib/` 核心图形库、`program/` 渲染管线及 `world0` / `world-1` / `world1` 三维度独立封装）。
- `docs/INSTALL_AND_USAGE.md` — 安装指南、PCL2 配置与菜单使用说明。
- `docs/PRESETS.md` — 低 / 中 / 高 / 极致四档画质预设与独立开关说明。
- `docs/ARCHITECTURE.md` — 渲染管线架构、RGBA16F G-Buffer、3D 体素彩色光照、PBR、水体与后期技术说明。
- `docs/FEATURE_CHECKLIST.md` — 核心功能与图形学技术完成清单。
- `docs/TEST_REPORT.md` — 真实 Minecraft 26.4.1 + Iris 1.12.5 + RTX 3070 Ti 环境下的 12 场景实测报告与四档帧率数据。
- `docs/KNOWN_ISSUES.md` — 已知问题、技术局限与透明说明。

## 重建与验证

在仓库根目录执行 python package.py（Python 3.10+）。将 ZIP 放入独立测试实例的 shaderpacks，在 Iris 中选择并逐维度检查编译。测试报告记录原版 v1.0.0 的实测环境和局限。无需服务器、数据库或密钥。


## 许可与贡献

Original software by WYJ0904 — [https://www.thewyj.uk](https://www.thewyj.uk)

Copyright © 2026 WYJ0904. 原创软件采用 [AGPL-3.0-only](LICENSE)，允许个人使用、商用、修改与分发，无额外授权费。保留作者与版权声明，不歪曲来源。在适用的法律声明中保留一处可点击的署名。分发和通过网络提供修改版服务时，请按许可证提供对应源码。详见 [NOTICE](NOTICE) 与[署名示例](ATTRIBUTION.md)。

[第三方声明](THIRD_PARTY_NOTICES.md) · [贡献](CONTRIBUTING.md) · [私下报告漏洞](SECURITY.md)
