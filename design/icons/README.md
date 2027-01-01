# ClashBar 图标设计与素材

## 当前定稿

应用图标采用 [搭爪](peek-cat/app.svg)，深蓝猫从斜边后探出。这个 SVG 保存当前启用的配色。AppKit 使用 `BrandAppIcon`，Xcode 使用 `AppIcon.appiconset`，打包流程从同一张 1024 px 主图生成 [ClashBar.icns](ClashBar.icns)。[Iconset](ClashBar.iconset/) 保存各尺寸 PNG。

菜单栏使用透明单色模板，系统按外观着色。图标高度 18 pt，普通槽宽 24 pt，TUN 槽宽 28 pt。弹出面板左上角的 40 pt 图标与菜单栏共用状态和轮廓。

| 状态 | 设计 | 面板颜色 |
| --- | --- | --- |
| [休眠](peek-cat/sleep.svg) | 趴下的完整猫脸、闭眼和 Z | 系统前景色 |
| [运行](peek-cat/run.svg) | 歪头的完整猫脸，双眼镂空 | 翡翠绿 |
| [TUN](peek-cat/tun.svg) | 右下角闪电 | 翡翠绿 |
| [异常](peek-cat/warning.svg) | 右下角警告三角 | 琥珀黄 |

## 应用图标配色

| 配色母稿 | 切换参数 | 上方底色 | 斜边底色 |
| --- | --- | --- | --- |
| [原版 · 橙红](peek-cat/palettes/orange.svg) | `orange` | `#FF712E` | `#F94722` |
| [A · 蜜杏](peek-cat/palettes/apricot.svg) | `apricot` | `#FFBC79` | `#FF8044` |
| [B · 珊瑚](peek-cat/palettes/coral.svg) | `coral` | `#FF8F78` | `#F54850` |
| [C · 山茶粉](peek-cat/palettes/camellia.svg) | `camellia` | `#FFB1C6` | `#ED5B87` |
| [D · 薄荷](peek-cat/palettes/mint.svg) | `mint` | `#86E6CD` | `#22B6A3` |
| [E · 晴空](peek-cat/palettes/sky.svg) | `sky` | `#82CDFF` | `#4281F4` |
| [F · 藤紫](peek-cat/palettes/wisteria.svg) | `wisteria` | `#C6B6FF` | `#8B72F2` |

在仓库根目录运行以下命令即可应用晴空。把 `sky` 换成表中的参数即可切换，脚本会更新当前主稿并重新生成应用图标资源。

```bash
bash design/icons/build-app-icon-assets.sh sky
```

## 导出

在仓库根目录运行 `bash design/icons/build-app-icon-assets.sh`，从当前 [SVG 母稿](peek-cat/) 生成应用、菜单栏和面板资源。脚本自动调用 `build-header-assets.swift`。同一套资源用于 Xcode 和 SwiftPM。单独验证打包图标时可运行 `PREPARE_MIHOMO_BINARY=0 Scripts/preprocess.sh`。

## 历史方案

旧版应用图标、[G 版菜单栏](monochrome-g/)、[面板配色探索](color-studies-2026-11-11/preview.html) 和 [探头构图草案](peek-reimagined/) 保留供对照。旧版 Pencil 导出脚本会写入对应的旧版资源。

根目录的 `mb-*.png`、`final-sheet.png`，以及 `upper-body-*`、`pencil-*` 和 `production/` 目录，保留先前的整猫、半身、文字徽章和盾牌探索版本，供对照。`applied-four-states/` 保留调整前的 22pt 代码渲染结果，`menu-bar-balanced/` 与 `applied-balanced-states/` 保留 18pt 灰蓝版本，`menu-bar-emerald/` 与 `applied-emerald-states/` 保留翡翠绿菜单栏版本。
