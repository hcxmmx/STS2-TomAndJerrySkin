# STS2-TomAndJerrySkin

《杀戮尖塔2》（*Slay the Spire 2*）**亡灵契约师**外观模组：将 **亡灵契约师** 替换为《猫和老鼠》手游的 **剑客杰瑞（无冕战神）**，将 **奥斯提** 替换为 **剑客汤姆（骑士精神）**。

A cosmetic skin mod for *Slay the Spire 2* that replaces **The Necrobinder** with **Fencer Jerry (Uncrowned War God)** and **Osty** with **Fencer Tom (Chivalry Spirit)** from *Tom and Jerry: Chase*. Purely visual & audio — no changes to cards, stats, RNG, or gameplay.

- **当前版本 / Version**: `v1.0.2`
- **已测试游戏版本 / Tested STS2 Builds**: `v0.111` – `v0.114`（含正式版与测试分支）
- **Mod ID**: `Hcxmmx_TomAndJerry_Skin` (`affects_gameplay: false`)
- **制作 / Author**: Hcxmmx（开发过程使用 AI 辅助进行资源研究、代码编写与问题排查 / *AI-assisted development*）

---

## 主要内容 / Features

- **3S 选人交互舞台**：独立重制宫殿大厅选人舞台，支持入场演出、点击舞台触发双人互动动作与原版语音，同步替换角色名、简介、选角图标、顶栏头像与地图标记。
- **战斗全动作与连招**：杰瑞「剑术华尔兹」三段连招与反击突刺、汤姆「骑士连斩」与护盾/格挡、施法、受击、低血量待机、倒地与复活演出，配套原版技能特效与音效。
- **3 种双人开场入场 & 胜利谢幕**：每场战斗随机触发双人协作入场，战斗结束触发胜利谢幕动作。
- **战斗质感微调**：轻量受击/格挡微物理反馈、高塔色调融合，以及待机状态的剑刃寒芒。
- **全场景陪伴**：覆盖休息处篝火互动、普通商店、假商人事件与多人读档界面。
- **多语言角色信息**：随游戏语言自动切换简体中文、繁体中文与英文角色名及简介。

---

## 下载与安装 / Download & Install

1. **Steam 创意工坊（推荐）**：[创意工坊条目 #3845211404](https://steamcommunity.com/sharedfiles/filedetails/?id=3845211404)（订阅后在游戏模组列表启用即可）。
2. **手动安装 / Manual Install**：从 [Releases](https://github.com/hcxmmx/STS2-TomAndJerrySkin/releases/latest) 下载最新的 `Hcxmmx_TomAndJerry_Skin-*.zip` 压缩包，退出游戏后解压，将整个 `Hcxmmx_TomAndJerry_Skin` 文件夹放入游戏目录下的 `mods/` 文件夹中并在游戏内启用。
   > 手动版与创意工坊版请只保留一种，避免同 ID 冲突。

---

## 源码与构建 / Source & Build

本仓库遵循“代码与第三方素材分离”的原则：
- 仅包含自有 C# Harmony 接入代码（`Mod/Scripts/`）、Godot 运行时脚本与演出配置（`Godot/`）及打包裁剪脚本（`tools/prune_pack_manifest.py`）。
- **不包含**第三方美术、骨骼纹理、特效贴图或音频文件本体；完整运行包请从 Releases 或 Steam 创意工坊获取。
- 自有代码与文档基于 [MIT](LICENSE) 开源；素材版权与致谢声明见 [ATTRIBUTION.md](ATTRIBUTION.md)。

如有本地提取/准备好的素材目录（包含 `FencerTom/Assets`、`FencerJerry/Assets`、`Shared/LoadingShowcase`、`Shared/UI`、`images`），可使用 `.NET 9 SDK` + `Godot 4.5.1`（Mono/Console）+ `Python 3` 本地构建：

```powershell
.\build.ps1 `
  -GameDir 'C:\Program Files (x86)\Steam\steamapps\common\Slay the Spire 2' `
  -Godot 'D:\Tools\Godot_v4.5.1-stable_mono_win64_console.exe' `
  -AssetRoot 'D:\Path\To\LocalGodotAssets'
```

输出位于 `dist/Hcxmmx_TomAndJerry_Skin/`（构建脚本启用了打包期零损资产图谱裁剪，`.pck` 约 `35.5 MB`）。

---

## 问题反馈 / Feedback

如遇游戏版本更新导致的异常或兼容问题，欢迎提交 Issue，并附上游戏版本号、模组版本号、复现步骤与游戏日志（Windows 路径：`%APPDATA%\SlayTheSpire2\logs\godot.log`）。
