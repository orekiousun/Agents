# C++ Code Validator

验证和自动修复 C++ 代码中的常见编译错误，确保代码符合 Unreal Engine 编码规范并能成功编译。

---

## 工作流程

### 阶段 1：静态预检（无需编译）

快速检查常见问题，提前修复大部分错误：

| Step | 检查内容 | 自动修复 |
|------|---------|---------|
| **Step 1** | Include 头文件验证 | 搜索正确路径、补充缺失 include |
| **Step 2** | 函数签名验证 | 从基类读取正确签名、修正参数 |
| **Step 3** | UFUNCTION 限制检查 | 添加 `_Implementation` 后缀 |
| **Step 4** | 指针安全检查 | 添加判空检查 |

### 阶段 2：真实编译验证

执行 UnrealBuildTool 编译命令，将编译日志保存到 `f:\compile_output.log`

- 编译成功 → 生成报告，完成
- 编译失败 → 进入阶段 3

### 阶段 3：编译错误修复循环

1. 读取编译日志，提取错误信息（文件、行号、错误代码）
2. 匹配错误模式，定位错误代码
3. 自动修复代码并重新编译
4. 最多循环 5 次
5. 如果仍失败，生成错误报告

---

## Step 1: Include 头文件验证

### 检查内容

- Include 路径是否存在
- Include 路径格式是否正确（同模块/跨模块）
- 所有使用的类型是否有对应的 include 或前向声明
- 前向声明与 include 是否正确配对

### 路径格式规则

| 文件关系 | 正确格式 | 错误格式 |
|---------|---------|---------|
| 同模块文件 | `"Character/XXX.h"` | `"Hero_1067/Character/XXX.h"` |
| 跨模块文件 | `"Hero_1067/XXX.h"` | `"Character/XXX.h"` |

### UE 常用类型 Include 对照表

| 类型 | 需要的 Include |
|------|---------------|
| `FGameplayTag`, `FGameplayTagContainer` | `GameplayTagContainer.h` |
| `FGameplayAbilitySpec` | `Abilities/GameplayAbilitySpec.h` |
| `FGameplayEffectSpec` | `GameplayEffectTypes.h` |
| `FGameplayEventData` | `Abilities/GameplayAbilityTypes.h` |
| `UAbilitySystemComponent` | `AbilitySystemComponent.h` |

---

## Step 2: 函数签名验证

### 检查内容

- Override 函数签名与基类是否匹配（返回类型、参数类型、const、引用）
- 函数调用的参数类型、数量、顺序是否正确
- Super 调用的参数是否与父类匹配
- 委托回调签名是否与委托声明匹配

### 常见错误模式

| 错误模式 | 修复方法 |
|---------|---------|
| 参数顺序颠倒 | 重新排列参数顺序 |
| 缺少 const 修饰符 | 从基类复制完整参数修饰符 |
| 缺少参数 | 补充缺失的参数 |
| Super 调用参数不匹配 | 使用当前函数的参数传递给 Super |

---

## Step 3: UFUNCTION 限制检查

### UFUNCTION 类型规则

| 类型 | 规则 |
|------|------|
| `BlueprintImplementableEvent` | **不能**在 C++ 中提供实现 |
| `BlueprintNativeEvent` | C++ 实现**必须**使用 `_Implementation` 后缀 |
| `K2_*` 方法 | 不要直接重写，应重写对应的 Native 方法 |

### K2_ 与 Native 方法对照表

| K2_ 方法 | 对应的 Native 方法 |
|---------|-------------------|
| `K2_ActivateAbility` | `NativeActivateAbility` |
| `K2_EndAbility` | `NativeOnEndAbility` |
| `K2_CommitAbility` | `CommitAbility` |

---

## Step 4: 指针安全检查

### 检查内容

- 指针解引用前是否判空
- Cast 结果是否判空
- 返回指针的函数调用是否判空

### 必须检查的 GAS 函数

| 函数 | 可能为空的情况 |
|------|--------------|
| `GetAvatarActorFromActorInfo()` | ActorInfo 未初始化、Avatar 已销毁 |
| `GetOwningActorFromActorInfo()` | ActorInfo 未初始化 |
| `GetAbilitySystemComponentFromActorInfo()` | ActorInfo 未初始化、组件未添加 |

### 推荐模式：提前返回

```cpp
void UAbility::NativeActivateAbility()
{
    AActor* Avatar = GetAvatarActorFromActorInfo();
    if (!Avatar) return;

    UAbilitySystemComponent* ASC = GetAbilitySystemComponentFromActorInfo();
    if (!ASC) return;

    // 安全使用...
}
```

---

## Step 5: 编译错误解析与修复

### 常见编译错误模式

| 错误代码 | 含义 | 修复策略 |
|---------|------|---------|
| C2143 | 缺少分号 | 在错误位置添加分号 |
| C2065 | 未声明的标识符 | 添加缺失的 include |
| C2664 | 类型转换错误 | 添加显式类型转换 |
| C2248 | 无法访问私有成员 | 使用 getter 方法 |
| C4458 | 声明隐藏类成员 | 重命名局部变量 |
| C2440 | 无法转换类型 | 添加正确的 Cast |
| LNK2019 | 未解析的外部符号 | 检查函数实现或 include |

---

## 编译配置

```
编译目标：MarvelEditor
平台：Win64
配置：Development
日志路径：f:\compile_output.log
最大循环：5

编译命令：
UnrealBuildTool.exe MarvelEditor Win64 Development -Project="Marvel.uproject" -WaitMutex -FromMsBuild
```

---

## 修复优先级

| 优先级 | 错误类型 |
|-------|---------|
| 🔴 高 | Include 路径错误、函数签名不匹配、缺少分号 |
| 🟡 中 | 缺少 `_Implementation`、类型转换错误 |
| 🟢 低 | 指针未判空（仅警告） |

---

## 无法自动修复的情况

- 无法找到正确的 API
- 业务逻辑相关问题
- 复杂的架构问题
- 循环超限（修复5次后仍失败）
