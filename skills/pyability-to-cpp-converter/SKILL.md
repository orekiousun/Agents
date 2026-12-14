---
name: pyability-to-cpp-converter
description: 将 Unreal Engine 的 PyAbility Python 技能脚本转换为原生 C++ GAS 实现。
resources:
  - references/pyability-cpp-mapping.md
  - references/cpp-code-validator.md
---

# PyAbility to C++ Converter

将 Unreal Engine 基于 Python 的技能脚本（`PyAbility_*.py`）转换为原生 C++ 实现，以提升运行时性能。

---

## 目录

1. [核心规则](#️-核心规则必须遵守)
2. [参考文档](#-参考文档)
3. [转换工作流](#1-转换工作流)
4. [Python 结构分析](#2-python-结构分析)
5. [类型与方法映射](#3-类型与方法映射)
6. [编译安全规则](#4-编译安全规则)
7. [代码质量保证](#5-代码质量保证)
8. [错误处理](#6-错误处理)

---

## ⚠️ 核心规则（必须遵守）

> **最高优先级：生成的 C++ 代码必须保证零编译错误。**

| 规则 | 说明 |
|------|------|
| **规则 0** | [自动启动编译验证](#规则-0自动启动编译验证) |
| **规则 1** | [禁止调用不存在的接口](#规则-1禁止调用不存在的接口) |
| **规则 2** | [不确定时向用户确认](#规则-2不确定时向用户确认) |
| **规则 3** | [必须遵循映射规则](#规则-3必须遵循映射规则) |
| **规则 4** | [只允许修改对应文件](#规则-4只允许修改对应文件) |
| **规则 5** | [空实现不应声明和定义](#规则-5空实现不应声明和定义) |

---

### 规则 0：自动启动编译验证

**⚠️ 最高优先级规则：每次修改 C++ 代码后，必须自动启动编译验证。**

**触发时机：**
- ✅ 生成新代码后
- ✅ 修复编译错误后
- ✅ 任何对 `.h` 或 `.cpp` 文件的修改后

**执行流程：**

```
任何代码修改
    ↓
自动启动编译（禁止用户输入）
    ↓
编译完成后读取日志
    ├─ 编译成功 → 生成报告，完成 ✅
    └─ 编译失败 → 自动解析错误并修复
                     ↓
                 重新编译（循环最多 5 次）
```

**编译配置：**

| 配置项 | 值 |
|-------|-----|
| 编译目标 | MarvelEditor |
| 平台 | Win64 |
| 配置 | Development |
| 日志路径 | `.codemaker/skills/pyability-to-cpp-converter/temp/compile_output.log` |
| 最大循环 | 5 次 |

**编译命令：**

```bash
cd /d f:\ousun_marvel_main\UnrealEngine\Marvel && f:\ousun_marvel_main\UnrealEngine\Engine\Binaries\DotNET\UnrealBuildTool\UnrealBuildTool.exe MarvelEditor Win64 Development -Project="f:\ousun_marvel_main\UnrealEngine\Marvel\Marvel.uproject" -WaitMutex -FromMsBuild 2>&1 | tee f:\ousun_marvel_main\UnrealEngine\Marvel\Content\Marvel\Scripts\.codemaker\skills\pyability-to-cpp-converter\temp\compile_output.log
```

**禁止行为：**
- ❌ 修改代码后不启动编译
- ❌ 编译期间询问用户
- ❌ 忽略编译日志中的错误
- ❌ 超过 5 次循环后不询问用户直接继续

**正确流程：**
- ✅ 修改代码 → 自动编译 → 解析日志 → 自动修复 → 重新编译
- ✅ 循环 5 次后仍有错误时询问用户是否继续
- ✅ 编译成功后才交付用户

> **📖 详细的验证规则请参考：** `references/cpp-code-validator.md`

---

### 规则 1：禁止调用不存在的接口

**在 Step 0-2（代码生成阶段）必须遵守：**

- 使用任何 API 前，必须通过 Grep 或读取头文件验证其存在
- 不得假设某个方法存在，即使它"应该"存在
- 找不到调用示例时，必须先验证方法签名

> **注意：** 如果在代码生成时遗漏验证，Step 3 的代码验证会检测并修复。

---

### 规则 2：不确定时向用户确认

**需要确认的情况：**
- 找不到 Python 代码对应的 C++ 等效实现
- 存在多个可能的 API 选择
- 方法签名有多种重载版本
- 不确定某个 API 在当前继承链中是否可用

**处理策略：**
1. **在代码生成阶段（Step 0-2）：** 立即询问用户
2. **在验证阶段（Step 3）：** 自动修复或询问用户

---

### 规则 3：必须遵循映射规则

**⚠️ 强制规则：每次使用 C++ 重写 PyAbility 中的类时，必须严格遵循 `references/pyability-cpp-mapping.md` 中定义的映射关系。**

**核心要求：**

1. **基类选择** - 必须根据 Python 继承的基类选择正确的 C++ 基类
2. **生命周期函数** - 必须使用正确的 C++ 虚函数签名重写（不能直接重写 `K2_*` 方法）
3. **头文件引用** - 必须包含正确的头文件
4. **映射更新** - 新映射必须向用户确认后才能更新到映射表

**执行流程：**

```
转换前：
    ↓
1. 查阅 references/pyability-cpp-mapping.md
    ↓
2. 根据映射规则确定基类和生命周期函数
    ↓
3. 使用映射表中指定的 C++ 方法签名重写
    ↓
4. 如有新映射，向用户确认后更新
```

**禁止行为：**
- ❌ 不查阅映射文档直接编写 C++ 代码
- ❌ 使用与 Python 基类不匹配的 C++ 基类
- ❌ 直接重写 `K2_*` 方法（这些是 BlueprintImplementableEvent）
- ❌ 使用错误的生命周期函数签名
- ❌ 自发更新映射表（必须经过用户确认）

> **📖 完整映射规则请参考：** `references/pyability-cpp-mapping.md`

---

### 规则 4：只允许修改对应文件

| ✅ 允许 | ❌ 禁止 |
|--------|--------|
| 创建/修改 `Ability_XXXXXX.h/.cpp` | 修改基类头文件 |
| 创建/修改对应的 Config/Component 类 | 修改其他 Ability 文件 |

如果需要修改其他文件才能完成转换，**停止并向用户报告**。

---

### 规则 5：空实现不应声明和定义

如果构造函数或 override 的函数是空实现或无效实现，**不要在 `.h` 中声明，也不要在 `.cpp` 中定义**。

**空实现的定义：**
- 函数体为空（仅包含 `{}` 或仅调用 `Super::xxx()`）
- 函数仅包含 `pass` 语句（Python）
- 函数内的逻辑完全无效

**例外情况：**
- 构造函数需要设置默认值时，必须保留
- 需要修改父类行为时，必须保留
- 需要作为委托/回调绑定目标时，必须保留

---

## 📚 参考文档

| 文档 | 用途 | 何时使用 |
|------|------|---------|
| `references/cpp-code-validator.md` | C++ 代码验证和修复规则 | Step 3 代码审查、编译错误修复 |
| `references/pyability-cpp-mapping.md` | Python → C++ API 映射规则 | 转换前必须查阅，确定基类和生命周期函数 |

---

## 1. 转换工作流

```
Step 0: 扫描参考代码
    ↓
Step 1: 分析 Python 源码
    ↓
Step 2: 生成 C++ 代码（结合映射规则，新映射需确认后更新）
    ↓
Step 3: 自动编译验证（禁止用户输入）
    ↓
Step 4: 编译错误自动修复（循环最多 5 次）
    ↓
Step 5: 生成最终报告
```

---

### Step 0: 扫描参考代码

**目标：** 建立代码库的 API 使用模式数据库，并找到最相似的参考实现

**执行内容：**

1. **搜索相似的 Ability 实现**
   - 搜索同基类的其他 Ability（如其他继承 `UAbility_108` 的类）
   - 优先选择功能相似的实现（如同样使用 Scope、同样有 EffectiveComponent）
   - 读取 2-3 个参考文件，作为代码生成的蓝本

2. **提取代码模式**
   - Include 头文件路径和顺序
   - 类继承关系和 API 宏使用
   - UFUNCTION/UPROPERTY 声明模式
   - 生命周期方法的实现模式
   - API 调用模式和参数顺序
   - 委托绑定和回调函数签名
   - 指针判空和错误处理模式

**搜索策略：**

```bash
# 1. 搜索同基类的 Ability
Grep: pattern="class.*:\s*public UAbility_108" path="Source/MarvelHeros/"

# 2. 读取找到的参考文件（选择 2-3 个）
Read: file_path="[参考文件路径]"

# 3. 如果 Python 代码中有特定功能，搜索相关实现
# 例如：有 SpawnScope → 搜索其他使用 SpawnScope 的 Ability
Grep: pattern="SpawnScope" path="Source/MarvelHeros/" output_mode="content"
```

**输出：** 参考代码列表及其代码模式摘要

**优势：**
- ✅ 参考真实的、已编译通过的代码
- ✅ 继承现有的代码风格和模式
- ✅ 减少编译错误（直接复制验证过的模式）
- ✅ 包含完整的上下文（include、类型、错误处理）

---

### Step 1: 分析 Python 源码

**目标：** 完整提取 Python 代码结构

**提取内容：**
- 类名和继承层级
- 成员变量及其类型
- 生命周期方法（`K2_ActivateAbility`, `BeginPlay` 等）
- RPC 函数及其装饰器
- 外部依赖（工具函数、其他类）

**输出：** Python 代码结构清单

---

### Step 2: 生成 C++ 代码（使用映射规则）

**目标：** 根据 `references/pyability-cpp-mapping.md` 的映射规则生成 C++ 代码

> **⚠️ 必须先查阅 `references/pyability-cpp-mapping.md`**

**执行流程：**

```
1. 查阅映射文档
    ↓
2. 根据 Python 基类确定 C++ 基类
    ↓
3. 根据映射规则转换生命周期函数
    ├─ 查映射表 → 使用已有映射
    └─ 无映射 → 按映射规则流程处理（询问用户）
    ↓
4. 转换非生命周期函数（直接实现）
    ↓
5. 生成 .h 和 .cpp 文件
```

**生成策略（按优先级）：**

1. **使用映射规则**
   - 类映射：确定正确的 C++ 基类和头文件
   - 生命周期函数映射：使用正确的 C++ override 方法
   - 方法映射：外部接口的 C++ 等效实现

2. **参考 Step 0 找到的相似实现**
   - 复制参考代码的结构和模式
   - 保持相同的 Include 顺序和路径格式
   - 使用相同的 UFUNCTION/UPROPERTY 声明方式

3. **遇到未知映射时**
   - 按映射规则流程处理
   - 必须向用户确认后才能使用

**生成原则：**

```
✅ 必须做到：
- 严格遵循映射规则
- 复制参考代码的代码模式（已验证无编译错误）
- 新映射必须向用户确认

❌ 绝对禁止：
- 直接重写 K2_* 方法
- 使用与映射表不一致的基类或方法签名
- 自发更新映射表（必须经过用户确认）
```

**生成内容：**
- `.h` 文件：类声明、前向声明、函数声明
- `.cpp` 文件：Include、函数实现

> **📖 映射规则详情请参考：** `references/pyability-cpp-mapping.md`

---

### Step 3: 自动编译验证

**⚠️ 关键步骤：代码生成后立即启动编译，编译期间禁止用户输入**

**执行流程：**

```
代码生成完成
    ↓
自动启动 UnrealBuildTool 编译
    ↓
⏳ 编译进行中（禁止用户输入）
    ↓
编译完成，读取日志
    ├─ 编译成功 → 进入 Step 5（生成报告）
    └─ 编译失败 → 进入 Step 4（自动修复）
```

**编译命令：**

```bash
cd /d f:\ousun_marvel_main\UnrealEngine\Marvel && f:\ousun_marvel_main\UnrealEngine\Engine\Binaries\DotNET\UnrealBuildTool\UnrealBuildTool.exe MarvelEditor Win64 Development -Project="f:\ousun_marvel_main\UnrealEngine\Marvel\Marvel.uproject" -WaitMutex -FromMsBuild 2>&1 | tee f:\ousun_marvel_main\UnrealEngine\Marvel\Content\Marvel\Scripts\.codemaker\skills\pyability-to-cpp-converter\temp\compile_output.log
```

**编译期间行为：**

| 行为 | 说明 |
|-----|------|
| ⏳ 等待编译完成 | 不询问用户任何问题 |
| 📝 实时显示进度 | 可以显示"编译中..."状态 |
| ❌ 禁止用户输入 | 编译完成前不接受用户指令 |
| 📋 自动读取日志 | 编译完成后立即分析日志 |

**编译结果处理：**

| 结果 | 处理 |
|-----|------|
| ✅ 编译成功 | 直接进入 Step 5 生成报告 |
| ❌ 编译失败 | 进入 Step 4 自动修复循环 |
| ⚠️ Live Coding 冲突 | 提示用户关闭 Live Coding 后重试 |

---

### Step 4: 编译错误自动修复（循环）

**目标：** 根据编译日志自动分析并修复错误，循环直到编译成功或达到最大次数

**⚠️ 关键步骤：全自动修复，无需用户介入**

**执行流程：**

```
编译失败
    ↓
读取编译日志
    ↓
解析编译错误（文件、行号、错误代码）
    ↓
匹配错误模式
    ├─ C2143: 缺少分号 → 自动添加
    ├─ C2065: 未声明标识符 → 搜索正确 API
    ├─ C2664: 类型转换错误 → 读取函数声明修复
    ├─ C4458: 变量名遮蔽 → 重命名变量
    ├─ C2248: 访问权限错误 → 使用 getter 或修改访问级别
    └─ 其他错误 → 尝试智能修复
    ↓
修复代码
    ↓
重新编译（返回 Step 3）
    ↓
循环计数 +1（最多 5 次）
```

**错误解析规则：**

使用正则表达式从编译日志中提取错误信息：
```
([^(]+)\((\d+)\): error (C\d+): (.*)
```
- 捕获组 1: 文件路径
- 捕获组 2: 行号
- 捕获组 3: 错误代码
- 捕获组 4: 错误描述

**常见错误修复策略：**

| 错误代码 | 错误描述 | 修复策略 |
|---------|---------|---------|
| C2143 | 缺少分号 | 在指定位置添加分号 |
| C2065 | 未声明的标识符 | Grep 搜索正确的 API 或添加 include |
| C2664 | 类型转换错误 | 读取函数声明获取正确类型 |
| C4458 | 变量名遮蔽类成员 | 重命名局部变量（如 `OwnerAbility` → `OwningAbility`） |
| C2248 | 访问权限不足 | 使用 getter 方法或修改访问级别 |
| C2440 | 类型转换失败 | 添加显式 Cast 或使用正确的基类指针 |
| C2955 | 模板参数错误 | 检查模板参数类型 |
| LNK2019 | 未解析的外部符号 | 检查函数实现或添加缺失的 cpp |

**循环控制：**

| 循环次数 | 行为 |
|---------|------|
| 1-4 次 | 自动修复并重新编译 |
| 第 5 次 | 最后一次自动尝试 |
| 超过 5 次 | 询问用户是否继续循环 |

**修复失败处理（循环 5 次后）：**

如果循环 5 次后仍有错误，**必须询问用户是否继续**：

```
编译循环 5 次后仍有错误
    ↓
生成当前错误摘要
    ↓
询问用户："编译已循环 5 次仍有 X 个错误，是否继续尝试修复？"
    ├─ 用户选择"继续" → 重置循环计数，继续自动修复（再循环最多 5 次）
    ├─ 用户选择"停止" → 生成错误报告，结束转换
    └─ 用户选择"手动修复" → 显示详细错误信息，等待用户指示
```

**询问用户时显示的信息：**

```markdown
## ⚠️ 编译仍有错误

编译已循环 **5 次**，仍有 **X 个错误** 未修复。

### 剩余错误：
1. 文件: xxx.cpp:123 - 错误 C2664: ...
2. 文件: xxx.cpp:456 - 错误 C2065: ...

### 已尝试的修复：
- 第 1 次：修复了 3 个错误
- 第 2 次：修复了 2 个错误
- ...

### 请选择：
1. **继续自动修复** - 再尝试 5 次自动修复循环
2. **停止转换** - 生成错误报告，结束转换
3. **手动修复** - 显示详细错误信息，等待您的修复指示
```

**用户选择处理：**

| 用户选择 | 处理 |
|---------|------|
| 继续自动修复 | 重置循环计数为 0，继续 Step 4 自动修复流程 |
| 停止转换 | 生成最终错误报告，结束 skill 执行 |
| 手动修复 | 显示详细错误信息和代码上下文，等待用户提供修复指示 |

**最终失败报告（用户选择停止时）：**

```markdown
## ❌ 编译失败报告

用户选择停止自动修复。

### 最终状态：
- 总循环次数：X 次
- 剩余错误数：X 个

### 剩余错误：
1. 文件: xxx.cpp:123 - 错误 C2664: ...
2. 文件: xxx.cpp:456 - 错误 C2065: ...

### 建议：
请检查以上错误，可能需要：
1. 检查基类 API 是否存在
2. 验证函数签名是否正确
3. 手动修复复杂的类型转换问题
```

---

### Step 5: 生成最终报告

**目标：** 编译成功后输出详细报告

**报告内容：**

```markdown
## ✅ 转换完成报告

### 📊 编译结果
- 状态：✅ 编译成功
- 循环次数：X 次
- 总耗时：约 X 分钟

### 📁 生成的文件
- `Ability_XXXXXX.h`
- `Ability_XXXXXX.cpp`

### � 自动修复历史
本次转换共自动修复 X 个编译错误：
1. 第 1 次编译：修复 C4458（变量遮蔽）- 重命名 OwnerAbility → OwningAbility
2. 第 2 次编译：修复 C2248（访问权限）- 添加 public 访问级别
3. ...

### 📝 代码质量
- [✓] 所有 include 路径正确
- [✓] 所有函数签名匹配
- [✓] 指针判空检查完整
```

---

## 2. Python 结构分析

### 2.1 典型文件结构

```python
import utils                                    # → C++ Include
from unreal_engine.classes import Ability_108

class EApplyType_XXXXXX(UPythonEnum):           # → UENUM
    PlayerOnly = 0

class PyConfig_XXXXXX(MarvelAbilityConfig):     # → UConfig_XXXXXX
    BuffId: int = ue.uproperty(...)

class PyAbility_XXXXXX(Ability_108):            # → UAbility_XXXXXX
    def __init__(self): self.asset = None
    def K2_ActivateAbility(self): ...

class PyEffectiveComponent_XXXXXX(...):         # → UEffectiveComponent_XXXXXX
    def K2_OnPostApplyContainer(self, HitResults): ...
```

### 2.2 转换规则

| Python 元素 | C++ 对应 |
|------------|----------|
| `class PyAbility_XXXXXX(Base)` | `class UAbility_XXXXXX : public UBase` |
| `class PyConfig_XXXXXX(...)` | `class UConfig_XXXXXX : public ...` |
| `class PyEffectiveComponent_XXXXXX(...)` | `class UEffectiveComponent_XXXXXX : public ...` |
| `class EXxxxx(UPythonEnum)` | `enum class EXxxxx : uint8` |
| `ue.uproperty(...)` | `UPROPERTY(...)` |

---

## 3. 类型与方法映射

> **⚠️ 所有映射规则统一由 `references/pyability-cpp-mapping.md` 管理，本章节仅提供基础类型参考。**

### 3.1 基础类型

| Python | C++ |
|--------|-----|
| `int` | `int32` |
| `float` | `float` |
| `bool` | `bool` |
| `str` | `FString` |
| `list[T]` | `TArray<T>` |
| `dict[K,V]` | `TMap<K,V>` |
| `Optional[T]` | `T*` 或 `TObjectPtr<T>` |

### 3.2 类与方法映射

**类映射和生命周期方法映射由映射文档统一管理：**

- **类映射** - Python 基类 → C++ 基类 + 头文件路径
- **生命周期函数映射** - Python 生命周期方法 → C++ override 方法
- **方法映射** - 外部接口的 Python → C++ 等效实现

**使用流程：**

```
转换时查阅映射文档
    ↓
查询映射表获取正确的 C++ 实现
    ↓
如果映射不存在，按规则流程处理并向用户确认
    ↓
确认后更新映射表
```

> **📖 完整映射规则和映射表请参考：** `references/pyability-cpp-mapping.md`

---

## 4. 编译安全规则

### 4.1 指针安全 - 提前返回模式

```cpp
void UAbility_XXX::NativeActivateAbility()
{
    AActor* Avatar = GetAvatarActorFromActorInfo();
    if (!Avatar) return;
    
    UAbilitySystemComponent* ASC = GetAbilitySystemComponentFromActorInfo();
    if (!ASC) return;
    
    // 安全使用...
}
```

### 4.2 UPROPERTY/UFUNCTION 规范

| 情况 | 宏 |
|------|-----|
| UObject 指针（防 GC） | `UPROPERTY()` |
| 网络复制变量 | `UPROPERTY(Replicated)` |
| RPC 方法 | `UFUNCTION(Server/Client/NetMulticast, Reliable)` |
| Timer/委托回调 | `UFUNCTION()` |

### 4.3 模块 API 宏

```cpp
// ✅ 正确：使用英雄模块 API 宏
class HERO_1067_API UAbility_106721 : public UAbility_108

// ❌ 错误：使用公共模块 API 宏
class MARVELHEROS_API UAbility_106721 : public UAbility_108
```

### 4.4 Include 规范

> **由代码验证负责检查**

| 位置 | 策略 |
|------|------|
| `.h` 文件 | 优先使用前向声明 |
| `.cpp` 文件 | Include 完整头文件 |
| 同模块文件 | 使用相对路径 |
| 跨模块文件 | 使用完整模块路径 |

---

## 5. 代码质量保证

> **⚠️ 本 skill 通过自动编译验证来确保代码质量和编译正确性。**

### 5.1 自动编译验证（Step 3）

**执行流程：**
1. 代码生成完成后立即启动编译
2. 编译期间禁止用户输入
3. 编译完成后自动读取日志

**编译配置：**
- 编译目标：MarvelEditor Win64 Development
- 日志路径：`.codemaker/skills/pyability-to-cpp-converter/temp/compile_output.log`
- 最大循环：5 次

### 5.2 编译错误自动修复（Step 4）

**如果编译出错，执行自动修复流程：**

```
编译失败
    ↓
读取编译日志
    ↓
解析错误信息
    ↓
匹配错误模式
    ↓
自动修复代码
    ↓
重新编译（循环）
```

### 5.3 质量保证流程

```
Step 2: 生成代码
    ↓
Step 3: 自动编译验证（禁止用户输入）
    ├─ 编译成功 → Step 5: 生成报告 ✅
    └─ 编译失败 → Step 4: 自动修复
                     ↓
                 重新编译
                     ↓
                 循环直到成功（最多 5 次）
```

**与旧流程对比：**

| 旧流程 | 新流程 |
|-------|-------|
| 生成代码 → 等待用户编译 | 生成代码 → 自动编译 |
| 用户报告错误 → 修复 | 自动解析日志 → 自动修复 |
| 需要用户多次介入 | 全程自动，无需用户介入 |
| 依赖用户提供行号 | 自动从日志提取行号 |

**优势：**
- ✅ 减少用户等待和操作
- ✅ 更快速的错误修复循环
- ✅ 更准确的错误定位（来自编译器）
- ✅ 完整的修复历史记录

---

## 6. 错误处理

### 严重错误（停止转换）

| 情况 | 处理 |
|------|------|
| 基类不存在 | 停止并报告 |
| 无法确定头文件 | 停止并报告 |
| RPC 签名无法映射 | 停止并报告 |
| 需要修改其他文件 | 停止并报告 |

### 不确定代码处理

``` cpp
// [MANUAL] Manual implementation required
// Python original: ability_utils.apply_buff_to_target(...)
// No verified C++ pattern found.
```