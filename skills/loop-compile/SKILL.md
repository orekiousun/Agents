---
name: loop-compile
description: Unreal Engine 项目循环编译与自动错误修复。当用户说"开始编译"、"循环编译"、"自动修复编译错误"、"编译UE项目"、"compile and fix"时触发。支持自动解析编译日志、定位错误代码、智能修复并重新编译直到成功。
---

# Loop Compile - UE 项目循环编译器

自动化编译 Unreal Engine 项目，解析错误，修复代码，循环直到编译成功。

---

## ⚠️ 核心规则

| 规则 | 说明 |
|------|------|
| **规则 0** | 编译期间禁止询问用户，实时显示编译输出 |
| **规则 1** | 编译失败时自动解析日志并修复错误 |
| **规则 2** | 循环最多 5 次，超过后询问用户是否继续 |

---

## 编译工作流

```
Step 0: 自动检测项目路径
    ↓
Step 1: 启动编译（实时显示输出，禁止用户输入）
    ↓
Step 2: 编译完成 → 解析日志
    ├─ 成功 → Step 4
    └─ 失败 → Step 3
    ↓
Step 3: 自动修复错误 → 返回 Step 1（循环最多 5 次）
    ↓
Step 4: 生成最终报告
```

---

## Step 0: 自动检测项目路径

从当前工作目录自动推导编译配置：

| 配置项 | 检测方法 |
|-------|---------|
| PROJECT_PATH | 向上搜索 `.uproject` 文件 |
| PROJECT_NAME | 从 `.uproject` 文件名提取（如 `Marvel`） |
| UE_ROOT | PROJECT_PATH 的父目录的父目录 |
| TARGET | `{PROJECT_NAME}Editor`（如 `MarvelEditor`） |

**检测命令：**
```bash
powershell -Command "Get-ChildItem -Path . -Recurse -Filter *.uproject | Select-Object -First 1 -ExpandProperty FullName"
```

**输出确认：**
```
### 📁 检测到的项目配置
- 项目路径：{PROJECT_PATH}
- UE 根目录：{UE_ROOT}
- 编译目标：{TARGET}
- 平台：Win64
- 配置：Development
```

---

## Step 1: 启动编译

**编译命令（同时保存日志）：**
```powershell
cd /d {UE_ROOT}\{PROJECT_NAME} && powershell -Command "& '{UE_ROOT}\Engine\Binaries\DotNET\UnrealBuildTool\UnrealBuildTool.exe' {TARGET} Win64 Development '-Project={PROJECT_PATH}' -WaitMutex -FromMsBuild 2>&1 | Tee-Object -FilePath '{SKILL_PATH}\temp\compile_output.log'"
```

**日志保存路径：**
```
{SKILL_PATH}\temp\compile_output.log
```

其中 `{SKILL_PATH}` = `C:\Users\{USERNAME}\.codemaker\skills\loop-compile`

**编译期间：**
- ⏳ 等待编译完成（命令执行期间会显示编译进度）
- 📝 编译日志自动保存到 `temp/compile_output.log`
- ❌ 禁止询问用户

> **注意**：编译输出在命令完成后一次性显示。用户可以观察到编译进度（如 `[1/103] Compiling xxx.cpp`）

---

## Step 2: 解析编译结果

**读取 UBT 日志：**
```bash
type {UE_ROOT}\Engine\Programs\UnrealBuildTool\Log.txt | findstr /i "error fatal succeeded"
```

**错误解析正则：**
```
([^(]+)\((\d+)\): error (C\d+): (.*)
```

| 捕获组 | 内容 |
|-------|------|
| 1 | 文件路径 |
| 2 | 行号 |
| 3 | 错误代码 |
| 4 | 错误描述 |

---

## Step 3: 自动修复错误

**常见错误修复策略：**

| 错误代码 | 说明 | 修复策略 |
|---------|------|---------|
| C1083 | 找不到头文件 | Grep 搜索正确路径，修改 include |
| C2065 | 未声明标识符 | 添加 include 或修正拼写 |
| C2838 | 非法限定名 | 检查枚举值名称（如 `NONE` 而非 `None`） |
| C2664 | 类型转换错误 | 读取函数声明获取正确类型 |
| C2039 | 不是成员 | 检查类定义，修正成员名称 |
| LNK2019 | 未解析符号 | 检查函数实现或添加模块依赖 |

**循环控制：**

| 循环次数 | 行为 |
|---------|------|
| 1-5 次 | 自动修复并重新编译 |
| 超过 5 次 | 询问用户是否继续 |

**超过 5 次时询问用户：**
```
## ⚠️ 编译仍有错误

编译已循环 **5 次**，仍有 **X 个错误** 未修复。

### 请选择：
1. 继续自动修复（再尝试 5 次）
2. 停止编译（生成错误报告）
3. 手动修复（显示详细错误信息）
```

---

## Step 4: 生成最终报告

**编译成功：**
```
## ✅ 编译成功报告

- 项目：{PROJECT_NAME}
- 循环次数：X 次
- 自动修复：X 个错误
```

**编译失败：**
```
## ❌ 编译失败报告

- 项目：{PROJECT_NAME}
- 循环次数：X 次
- 剩余错误：X 个

### 剩余错误列表：
1. xxx.cpp:123 - C2664: ...
2. xxx.cpp:456 - C2065: ...
```

