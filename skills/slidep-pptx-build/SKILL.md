---
name: slidep-pptx-build
description: 用 slidep / SlideDSL 批量生成「原生可编辑」的 .pptx 演示文稿，包含多页连续构建、lint 门禁、图片容器比例对齐，以及本机环境坑（bash 全坏、PowerShell stdout 被吞、删除被 safe-delete 拦截、slidep screenshot 不可用）的绕过做法。当用户要求生成/重做 pptx、把网页版 PPT 改成可编排的原生 PPT、批量构建 20+ 页幻灯片时使用。
agent_created: true
---

# slidep 原生 pptx 批量构建

## 何时用

- 用户要 **真正的 .pptx 文件**（可选中改字、可拖拽），而不是"整页位图拼装"的假 pptx。
- 页数较多（15–30 页），需要逐页稳定推进、失败即停。
- 走 `tencent-pptx` 技能的 SlideDSL 路线（不是 ppt-implement 的网页 PPT 路线）。

**先判路线**：网页版 PPT（HTML 渲染 + 整页截图拼 pptx）文字**永远不可编辑**。用户说"可编排/可编辑/能改字"就必须换到本路线，别试图转换。

## 目录约定

```
<项目>/
  STORY.md            25 页叙事大纲（意图对齐 / 布局骨架 / 逐页大纲 / Checklist）
  DESIGN.md           设计宪法（母版、色彩池、字号阶梯、密度门禁、页面映射表）
  assets/             素材图（用户源文档截图优先，不用 ImageGen）
  slides/01.slide ... SlideDSL 源码
  <名称>.pptx         构建产物
```

先写 STORY.md + DESIGN.md 再落笔，否则 20+ 页必然跑偏且版式重复。

## 硬规则

1. **必须直连 node 调用 slidep**。slidep 的 bash 包装脚本在本机会崩（缺 `dirname/sed/uname`）：
   ```
   node "$NODE_MODULES/@tencent/slidep/dist/index.js" <create|lint|upsert-dsl|screenshot> <pptx> --dsl-file slides/NN.slide
   ```
   `NODE_MODULES` = `~/.workbuddy/binaries/node/versions/<ver>/node_modules`。
2. **cwd 必须是项目目录**。否则 `assets/xxx.png` 解析失败，lint 报"文件不存在"。
3. **每页必须先 `lint` 再 `upsert-dsl`**。lint 的 `diagnostics` 里 `child-containment`（子元素超出父容器）是主要杀手——卡片高度留够 12–20px 余量。
4. **判定成功用正则 `/"ok"\s*:\s*true/`**，不要 JSON 逐行 parse。DeprecationWarning 会污染最后一行，导致把成功的 upsert 误判成失败，进而重复插页、页码错乱。
5. **`upsert-dsl` 默认是「追加」，不是「替换」**。要原地改某一页必须带 `--page-index <N>`（**0-based**）：
   ```
   node .../slidep/dist/index.js upsert-dsl deck.pptx --dsl-file slides/09.slide --page-index 8
   ```
   漏掉 `--page-index` 会把新页追加到末尾 → 页数变多、出现重复页，而且**没有删页命令**，只能整份重建。
   - 改 1–2 页 → 用 `node tooling/build-slides.mjs --replace 09 16`（脚本内部带上 page-index）。
   - 改版式模板 / 页序变了 → `create` 重建整份，再 `build-slides.mjs 1-25` 顺序跑完。
6. **禁用内联 `<svg>`**。slidep 会把它导成只有一个 `asvg:svgBlip`、**没有 PNG 回退**且命名空间未声明的图片，
   PowerPoint 一律报「无法加载图片」（WPS 有时能容忍，PowerPoint 不行）。
   结构化图形（流程图 / 时间轴 / 关系网）一律用 **`Box` + `Text` + `border`/`borderRadius`/`#DBEAFE` 底色** 拼；
   连接线用 `→` / `↓` 文本加居中的 caption（`display:flex; justifyContent:center` 的容器包一层，别依赖 `textAlign`）。
7. 末表达式必须是 `<Slide>`；只支持 `display:flex`，**没有 grid**；不支持 `calc()`。
8. `upsert-dsl` 偶发 `SlideEditor::SaveKeyframe: presentation is not open`（本地编辑会话瞬时断开）——
   **直接重试一次即可**，不用改文件。

## 工作流

1. 读源材料，写 STORY.md（含"目录 N 章 ↔ 恰好 N 个 section 扉页"契约、Hero 页 20–30% 配额、rhythm 曲线、版式预算）。
2. 写 DESIGN.md（母版三区 A 20–120 / B 120–660 / C 660–700；色彩池 ≤4 hex；字号阶梯；密度门禁；25 行页面映射表）。
3. `create` 建空 pptx。
4. 把 `scripts/build-slides.mjs` 复制进 `tooling/`，改 `PROJ` / `PPTX` 常量。
5. 分批构建，每批 ≤6 页：`node tooling/build-slides.mjs 01-06`。**看到 BUILD_STOPPED 就停下来修那一页**。
6. 收尾校验（见下）。

## 图片容器尺寸（最容易踩）

`objectFit:'contain'` 时容器宽高比不匹配 → 大面积留白，页面显得空。
**把容器宽高比设成素材真实比例**（截图为深色编辑器界面，统一外套 `#F8FAFC` + `1px #E2E8F0` + `borderRadius 8`）：

| 素材类型 | 比例 | 容器示例 |
| :--- | :--- | :--- |
| 三图并排实拍 | 2.80 | 通栏满宽 → 高 = 宽/2.8 |
| 状态流转图 | 2.02 | 1152 → 570 |
| UE 组件树（近正方） | 1.21 | 520×430 |
| Buff 引用图 | 2.76 | 1152 → 417 |
| DataTable 面板 | 2.05 | 680×332 |
| 曲线/蓝图/动画编辑器 | 1.86–1.92 | 720×387 / 640×344 |

**尺寸自检**：`h = w / ratio`。差 1–2px 无所谓，差 30px 以上一定会留白。

## 收尾校验（本机唯一可靠的手段）

像素级渲染不可用，只能做结构校验：

```powershell
Copy-Item "<deck>.pptx" "$tmp\deck.zip"; Expand-Archive "$tmp\deck.zip" "$tmp\x"
# 1) 页数：Get-ChildItem "$tmp\x\ppt\slides" -Filter "slide*.xml"  → 必须等于设计页数
# 2) 每页 <a:t> 数量 → 必须 >0，证明是原生文本而非位图
# 3) 每页 <p:pic> 数量 → 只应等于该页真实配图数；出现"1 张图占满全页"就是失败的整图版
# 4) 全部 slide*.xml 里 <svgBlip> 计数 → 必须为 0；且包内不得存在 *.svg 媒体
# 5) 媒体体积：图片应嵌在 ppt/slides/media/ 下
```

页码连续性：`grep "\d{2} / N"` 应覆盖除封面 / 章节扉页 / 结束页外的全部页。

## 本机环境坑（务必照做）

- **bash 全坏**：`dirname` / `ls` / `unzip` / `grep` 全部 `command not found`。文件枚举用 Glob，其余走 PowerShell / Read / Write / Edit。
- **PowerShell 工具 stdout 被吞**：回显恒为空，`$LASTEXITCODE` 也读不到。解法：命令末尾 `*> file.log`，再
  `Get-Content -Raw -Encoding Unicode file.log | Set-Content -Encoding utf8 out.txt`，然后 Read `out.txt`。
  （直接 Read `*>` 落盘的 log 会报 "Cannot display content of binary file"——它是 UTF-16。）
- **删除被拦**：`Remove-Item` 走 safe-delete → trash，报 `SAFE_DELETE_FAIL_CLOSED / trash-failed`。临时产物用 **Move-Item 挪进子目录**代替删除。
- **`slidep screenshot` 本机不可用**：报 `file:///workspace/node_modules/...` SDK 路径 bug。本机也无 Office / LibreOffice / playwright / puppeteer，**不要承诺像素级视觉校验**，只跑 lint。
- 无思源黑体，中文锁 **Microsoft YaHei**，代码/编号锁 **Consolas**。

## 参考

- `scripts/build-slides.mjs` —— 批量构建脚本模板（区间展开 + lint 门禁 + okOut 正则）。
- 大段 C++ 源码用原生 `CodeBlock` 贴文本，**不要贴代码截图**——截图缩小后不可读，且与"可编排"目标冲突。
