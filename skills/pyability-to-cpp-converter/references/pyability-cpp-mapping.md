# PyAbility C++ Mapping

> 📖 **此文档提供 Python → C++ 的映射规则。转换 PyAbility 时必须严格遵循本文档。**

---

## 目录

1. [映射规则](#映射规则)
2. [类映射（Class Mapping）](#1-类映射class-mapping)
3. [方法映射（Method Mapping）](#2-方法映射method-mapping)

---

## 映射规则

### 类映射规则

将 Python 类转换为 C++ 类时，遵循以下步骤：

**Step 0：确定继承关系**
- 新实现的 C++ 类和 Python 类必须继承自**同一个父类**

**Step 1：区分函数类型**
- 查看 Python 类，区分哪些是**生命周期函数**，哪些是**非生命周期函数**

**Step 2：处理生命周期函数**

```
生命周期函数处理流程：

1. 检查映射表 → 如果存在映射，使用映射表中的 C++ 函数实现
                    ↓ 不存在
2. 检查是否可直接实现 → 如果是 BlueprintNativeEvent，直接用 _Implementation 实现
                    ↓ 不可直接实现（如 BlueprintImplementableEvent）
3. 查找等效函数 → 在基类中查找等效的 C++ 生命周期函数
                  例如：K2_ActivateAbility → NativeActivateAbility
                    ↓ 未找到
4. 询问用户 → 向用户询问应该如何映射
                    ↓
5. 更新映射表 → 基于 Step 2、Step 3、Step 4 找到的实现，**必须向用户确认后**才能更新到映射表
```

> ⚠️ **重要：任何映射关系的更新都必须经过用户确认，禁止自发更新映射表。**

**Step 3：处理非生命周期函数**
- 直接在 C++ 中实现即可，无需映射

---

### 方法映射规则

这里的"方法"指 Python 函数中调用的**基类接口**或**外部接口**：

| 接口类型 | 处理方式 |
|---------|---------|
| **基类接口** | 无需映射，直接使用同名函数 |
| **外部接口** | 查看外部接口实现，在 C++ 中等效实现 |

**外部接口处理流程：**
1. 查看 Python 外部接口的实现
2. 在 C++ 中实现等效功能
3. **必须向用户确认后**才能更新到映射表

> ⚠️ **重要：任何映射关系的更新都必须经过用户确认，禁止自发更新映射表。**

---

## 1. 类映射（Class Mapping）

> 定义 Python 类与 C++ 类的对应关系，包括类本身及其生命周期函数

### 1.1 UMarvelAbilityConfig

**类信息：**

| Python 基类 | C++ 基类 | 头文件路径 |
|------------|---------|-----------|
| | | |

**生命周期函数：**

| Python 方法 | C++ 方法 | 说明 |
|------------|---------|------|
| | | |

---

### 1.2 UMarvelGameplayAbility

**类信息：**

| Python 基类 | C++ 基类 | 头文件路径 |
|------------|---------|-----------|
| MarvelGameplayAbility | UMarvelGameplayAbility | AbilitySystem/MarvelGameplayAbility.h |
| Ability_108 | UAbility_108 | AbilitySystem/Ability/Template/Ability_108.h |

**生命周期函数：**

| Python 方法 | C++ 方法 | 说明 |
|------------|---------|------|
| BeginPlay | `BeginPlay_Implementation()` | BlueprintNativeEvent，初始化技能时调用 |
| K2_ActivateAbility | `NativeActivateAbility()` | 技能激活入口，C++ 中重写 NativeActivateAbility 而非 K2_ActivateAbility |
| K2_OnEndAbility | `NativeOnEndAbility(bool bIsCancelled)` | 技能结束时调用 |
| ReceiveTick | `ReceiveTick_Implementation(float DeltaTime)` | BlueprintNativeEvent，技能 Tick |
| PreMissileEventNotify | `PreMissileEventNotify_Implementation()` | BlueprintNativeEvent，Missile 事件前回调 |
| MissileEventNotify | `MissileEventNotify_Implementation()` | BlueprintNativeEvent，Missile 事件回调 |
| BreakEventNotify | `BreakEventNotify_Implementation()` | BlueprintNativeEvent，Break 事件回调 |
| EndPlay | `EndPlay_Implementation()` | BlueprintNativeEvent，技能销毁时调用 |

---

### 1.3 UMarvelAgentEffectiveComponent

**类信息：**

| Python 基类 | C++ 基类 | 头文件路径 |
|------------|---------|-----------|
| MarvelAgentEffectiveComponent | UMarvelAgentEffectiveComponent | AbilitySystem/Agent/MarvelAgentEffectiveComponent.h |

**生命周期函数：**

| Python 方法 | C++ 方法 | 说明 |
|------------|---------|------|
| K2_OnPostApplyContainer | `ApplyContainerSpec(UObject* TraceSource, TArray<FHitResult> HitResults, bool bCleanTargets = true)` | 先调用 `Super::ApplyContainerSpec`，再调用自定义逻辑。注意：重写此方法而非 ExecuteApplyBuffSpec，因为 BuffSpecs 可能为空导致后者不被调用 |
| K2_OnPostApplyDamage | `ExecuteApplyEffectSpec(UObject* TraceSource, const TArray<FHitResult>& HitResults)` | 先调用 `Super::ExecuteApplyEffectSpec`，再调用自定义逻辑 |

---

### 1.4 UMarvelAgentTraceComponent

**类信息：**

| Python 基类 | C++ 基类 | 头文件路径 |
|------------|---------|-----------|
| MarvelAgentTraceComponent | UMarvelAgentTraceComponent | AbilitySystem/Agent/MarvelAgentTraceComponent.h |

**生命周期函数：**

| Python 方法 | C++ 方法 | 说明 |
|------------|---------|------|
| K2_Finalize | Finalize() | |
| K2_OnGetTraceStart | GetTraceStart() | |
| K2_OnGetTraceRotator | GetTraceRotator() | |

---

### 1.5 AMarvelAbilityTargetActor_Projectile

**类信息：**

| Python 基类 | C++ 基类 | 头文件路径 |
|------------|---------|-----------|
| MarvelAbilityTargetActor_Projectile | AMarvelAbilityTargetActor_Projectile | AbilitySystem/Agent/MarvelAbilityTargetActor_Projectile.h |

**生命周期函数：**

| Python 方法 | C++ 方法 | 说明 |
|------------|---------|------|
| K2_OnProcessHit | OnProcessHit(const FHitResult& ImpactResult) | |

---

### 1.6 AMarvelAbilityTargetActor_Scope

**类信息：**

| Python 基类 | C++ 基类 | 头文件路径 |
|------------|---------|-----------|
| MarvelAbilityTargetActor_Scope | AMarvelAbilityTargetActor_Scope | AbilitySystem/Agent/MarvelAbilityTargetActor_Scope.h |

**生命周期函数：**

| Python 方法 | C++ 方法 | 说明 |
|------------|---------|------|
| TraceResultsTraceResults_Implementation(UObject* TraceSource, const TArray<FHitResult>& HitResults) |          | |

---

## 2. 方法映射（Method Mapping）

> 定义外部接口的 Python → C++ 映射（基类接口无需映射，直接使用同名函数）

### 2.1 技能工具函数

| Python 方法 | C++ 方法 | 所属类/头文件 | 说明 |
|------------|---------|--------------|------|
| `spawn_scope_task(ability, owner, scope_id, socket_info)` | `SpawnScopeTask(UGameplayAbility* OwnerAbility, AActor* SourceActor, int32 ScopeId, FMarvelAbilitySocketInfo SocketInfo, bool bShouldPredict = true)` | UMarvelAbilitySystemLibrary / AbilitySystem/MarvelAbilitySystemLibrary.h | 生成法术场任务 |

### 2.2 Buff/Effect 工具函数

| Python 方法 | C++ 方法 | 所属类/头文件 | 说明 |
|------------|---------|--------------|------|
| `apply_buff_to_target(buff_id, source, target)` | `ApplyGameplayBuffSpecToTarget(int32 BuffId, UAbilitySystemComponent* Source, UAbilitySystemComponent* Target, AActor* Causer = nullptr, UGameplayAbility* Ability = nullptr, ...)` | UMarvelAbilitySystemLibrary / AbilitySystem/MarvelAbilitySystemLibrary.h | 对目标应用 Buff |

### 2.3 其他全局函数

| Python 方法 | C++ 方法 | 所属类/头文件 | 说明 |
|------------|---------|--------------|------|
| `is_marvel_character_or_phantom(actor)` | `IsMarvelCharacterOrPhantom(const AActor* InActor)` | UMarvelAbilitySystemLibrary / AbilitySystem/MarvelAbilitySystemLibrary.h | 判断是否为玩家角色或幻影召唤物 |
| `is_summoned(actor)` | `IsSummoned(AActor* Actor)` | USummonedFunctionLibrary / FunctionLibrary/SummonedFunctionLibrary.h | 判断是否为召唤物 |
