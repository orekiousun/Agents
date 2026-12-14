---
name: python-readability-enhancer
description: Optimize Python file readability by formatting code, refactoring structure, and following PEP 8 conventions. Use when the user wants to improve code quality, clean up messy Python code, refactor long functions, or make Python files more maintainable.
---

# Python Readability Enhancer

Optimize Python files for better readability through formatting, refactoring, and PEP 8 compliance.

## Critical Constraint

**DO NOT modify the original logic.** Only improve code readability. The optimized code must produce exactly the same behavior as the original.

**Allowed changes:**
- Formatting (indentation, spacing, line breaks)
- Adding type hints and comments
- Reorganizing imports
- Extracting helper functions (logic must remain identical)

**Forbidden changes:**
- Renaming any variables, functions, classes, or parameters
- Changing algorithms or logic flow
- Modifying conditional expressions' behavior
- Altering return values or side effects
- Adding/removing functionality
- Changing API signatures (parameter order, defaults, etc.)
- **Adding imports for modules/classes that don't exist in the codebase**

**Before making any refactor, verify:**
1. All function calls produce the same results
2. All side effects occur in the same order
3. Exception handling behavior is unchanged
4. Variable scope and lifetime are preserved

## Workflow

1. **Read the target Python file** specified by user
2. **Ask user preference** for output: overwrite original or create new file (e.g., `xxx_optimized.py`)
3. **Analyze the code** - understand the logic before making changes
4. **Optimize readability only** - follow guidelines below, preserve all logic
5. **Apply changes** using the appropriate file edit tool

## Optimization Guidelines

### 1. Formatting (PEP 8)

- Use 4-space indentation
- Limit lines to 79 characters (code) / 72 characters (comments/docstrings)
- Use blank lines: 2 before top-level definitions, 1 between methods
- Remove trailing whitespace
- Use consistent quote style (prefer single quotes for strings unless docstrings)

### 2. Imports Organization

```python
# Standard library
import os
import sys

# Third-party
import numpy as np

# Local
from mymodule import helper
```

- Sort alphabetically within each group
- Remove unused imports
- Avoid `from xxx import *`

### 3. Function Organization

Organize functions by their purpose with clear visual separation:

**Function categories (use blank lines and comments to separate):**

```python
class MyComponent:
    """Component description."""
    
    # ============================================================
    # Lifecycle Methods
    # ============================================================
    
    def __init__(self, name: str) -> None:
        """Initialize the component."""
        self._name = name
        self._initialized = False
    
    def on_start(self) -> None:
        """Called when component starts."""
        self._initialized = True
    
    def on_update(self, delta_time: float) -> None:
        """Called every frame."""
        pass
    
    def on_destroy(self) -> None:
        """Called when component is destroyed."""
        self._cleanup()
    
    # ============================================================
    # Public Methods (External API)
    # ============================================================
    
    def get_name(self) -> str:
        """Get the component name."""
        return self._name
    
    def set_enabled(self, enabled: bool) -> None:
        """Enable or disable the component."""
        self._enabled = enabled
    
    # ============================================================
    # Private/Internal Methods
    # ============================================================
    
    def _cleanup(self) -> None:
        """Internal cleanup logic."""
        pass
    
    def _validate_state(self) -> bool:
        """Internal state validation."""
        return self._initialized
```

**For module-level functions:**

```python
# ============================================================
# Public API
# ============================================================

def create_instance(config: dict) -> Instance:
    """Create a new instance with the given config."""
    return _build_instance(config)


def process_data(data: list) -> Result:
    """Process data and return result."""
    validated = _validate_data(data)
    return _transform(validated)


# ============================================================
# Internal Helpers
# ============================================================

def _build_instance(config: dict) -> Instance:
    """Internal: Build instance from config."""
    pass


def _validate_data(data: list) -> list:
    """Internal: Validate input data."""
    pass


def _transform(data: list) -> Result:
    """Internal: Transform validated data."""
    pass
```

**Common lifecycle method names to recognize:**
- `__init__`, `__new__`, `__del__`
- `on_start`, `on_stop`, `on_enable`, `on_disable`
- `on_update`, `on_fixed_update`, `on_late_update`
- `on_enter`, `on_exit`, `on_pause`, `on_resume`
- `setup`, `teardown`, `initialize`, `cleanup`
- `begin_play`, `end_play`, `tick`
- `BeginPlay`, `EndPlay`, `K2_ActivateAbility`, `K2_OnEndAbility`
- `CanActivate`, `PreMissileEventNotify`, `MissileEventNotify`, `BreakEventNotify`
- `NativeOnMontageEvent`, `K2_Initialize`, `K2_OnPostApplyContainer`, `K2_OnPostApplyDamage`

### 4. Code Structure Refactoring

**Split long functions (>50 lines):**
```python
# Before
def process_data(data):
    # 100 lines of mixed logic...

# After
def process_data(data):
    validated = _validate_input(data)
    transformed = _transform_data(validated)
    return _format_output(transformed)

def _validate_input(data): ...
def _transform_data(data): ...
def _format_output(data): ...
```

**Extract repeated logic:**
```python
# Before
if condition_a:
    result = x * 2 + 1
    print(f"Result: {result}")
if condition_b:
    result = y * 2 + 1
    print(f"Result: {result}")

# After
def _compute_and_print(value):
    result = value * 2 + 1
    print(f"Result: {result}")
    return result

if condition_a:
    _compute_and_print(x)
if condition_b:
    _compute_and_print(y)
```

**Simplify complex conditionals:**
```python
# Before
if user is not None and user.is_active and user.role == 'admin':

# After
def _is_active_admin(user):
    return user is not None and user.is_active and user.role == 'admin'

if _is_active_admin(user):
```

### 5. IDE Error Resolution (Critical)

**Eliminate all IDE warnings and errors. Common issues to fix:**

#### Missing Imports
```python
# BAD - IDE shows "undefined name" error
result = json.loads(data)  # json not imported

# GOOD
import json
result = json.loads(data)
```

#### Type Mismatch Errors
```python
# BAD - IDE shows type mismatch
def process(items: list[str]) -> None:
    items.append(123)  # Error: int incompatible with str

# GOOD - Fix type or value
def process(items: list[str]) -> None:
    items.append(str(123))
```

#### Optional/None Handling
```python
# BAD - IDE shows "possibly None" error
def get_user(id: int) -> Optional[User]:
    return db.get(id)

user = get_user(1)
print(user.name)  # Error: user might be None

# GOOD - Add None check
user = get_user(1)
if user is not None:
    print(user.name)

# Or use assertion if certain
user = get_user(1)
assert user is not None
print(user.name)
```

#### Unbound Variables
```python
# BAD - IDE shows "possibly unbound" error
if condition:
    result = compute()
print(result)  # Error: result might not be defined

# GOOD - Initialize before conditional
result = None
if condition:
    result = compute()
if result is not None:
    print(result)
```

#### Attribute Access Errors
```python
# BAD - IDE shows "has no attribute" error
def process(data: dict) -> None:
    print(data.items)  # Error: accessing as attribute, not method

# GOOD
def process(data: dict) -> None:
    print(data.items())  # Call the method
```

#### Incompatible Return Types
```python
# BAD - IDE shows return type mismatch
def get_count() -> int:
    return None  # Error: None incompatible with int

# GOOD - Fix return type annotation
def get_count() -> Optional[int]:
    return None

# Or ensure non-None return
def get_count() -> int:
    return 0
```

#### Unused Variables/Imports
```python
# BAD - IDE shows "unused" warning
import os  # Warning: unused import
def process(data):
    temp = data[0]  # Warning: unused variable
    return data[1]

# GOOD - Remove or use underscore prefix
def process(data):
    _temp = data[0]  # Intentionally unused
    return data[1]
```

#### Type Narrowing for Union Types
```python
# BAD - IDE shows error on union type
def process(value: str | int) -> None:
    print(value.upper())  # Error: int has no upper()

# GOOD - Type guard
def process(value: str | int) -> None:
    if isinstance(value, str):
        print(value.upper())
    else:
        print(value)
```

**Ensure all symbols are navigable (Go to Definition works):**

- Use explicit imports instead of dynamic imports
- Avoid `getattr()`, `eval()`, `exec()` for calling functions/methods
- Avoid string-based references to classes or functions
- Add complete type annotations for better static analysis

```python
# BAD - IDE cannot navigate
func_name = 'process_data'
result = getattr(module, func_name)()

handler = handlers.get(event_type)  # dict lookup, no type info
handler()

# GOOD - IDE can navigate
from module import process_data
result = process_data()

if event_type == 'click':
    handle_click()
elif event_type == 'submit':
    handle_submit()
```

**Type annotations for better navigation:**

```python
# BAD - IDE doesn't know the return type
def get_user(id):
    return db.query(User).get(id)

# GOOD - IDE can navigate to User class
def get_user(id: int) -> User:
    return db.query(User).get(id)

# BAD - IDE doesn't know list contents
def get_items():
    return [Item(1), Item(2)]

# GOOD - IDE knows it's List[Item]
def get_items() -> list[Item]:
    return [Item(1), Item(2)]
```

**Avoid forward references as strings when possible:**

```python
# Acceptable but less navigable
def create() -> 'MyClass':
    ...

# Better - use __future__ annotations
from __future__ import annotations

def create() -> MyClass:
    ...
```

### 6. Type Hints Best Practices

**CRITICAL: Only use types that already exist in the codebase or standard library.**

When adding type hints:
- Use types already imported in the file
- Use Python built-in types (`str`, `int`, `list`, `dict`, etc.)
- Use `typing` module types (`Optional`, `List`, `Dict`, `Callable`, etc.)
- Use `utils.cast()` to cast return values to known types (eliminates IDE errors)
- **NEVER invent or guess class names for type hints**
- **NEVER use `Any` - if type is unknown, DO NOT add type annotation**

```python
# BAD - IDE shows type error because GetMarvelAbilityConfig() returns unknown type
self.config: Optional[PyConfig_106746] = self.GetMarvelAbilityConfig()

# GOOD - Use utils.cast() to specify the expected type
self.config: Optional[PyConfig_106746] = utils.cast(
    PyConfig_106746, self.GetMarvelAbilityConfig()
)

# BAD - IDE shows type error because GetAbilityOwner() returns generic type
self.owner = self.GetAbilityOwner()
print(self.owner.IsAlive())  # Error: IsAlive() not found on generic type

# GOOD - Cast to specific type for proper IDE support
self.owner = utils.cast(MarvelBaseCharacter, self.GetAbilityOwner())
print(self.owner.IsAlive())  # IDE can navigate to IsAlive()

# BAD - Accessing attribute with generic type causes IDE errors
hit_actor = hit_result.actor  # actor is generic Actor type
hit_actor.IsAlive()  # Error: IsAlive() not found on Actor

# GOOD - Cast attribute access to expected type
hit_actor = utils.cast(MarvelBaseCharacter, hit_result.actor)
hit_actor.IsAlive()  # IDE recognizes IsAlive() method

# BAD - Inventing types that don't exist
def get_owner(self) -> MarvelCharacter:  # MarvelCharacter might not exist!
    return self.GetAbilityOwner()

# BAD - Using Any is not allowed
def get_owner(self) -> Any:
    return self.GetAbilityOwner()

# GOOD - If type is unknown and cannot use utils.cast(), don't add annotation
def get_owner(self):
    return self.GetAbilityOwner()

# GOOD - Only add type hints when type is clearly known
def get_config(self) -> Optional[PyConfig_106746]:
    return self.config
```

**When to use `utils.cast()`:**
- Method calls that return generic/base types (e.g., `GetAbilityOwner()`, `GetMarvelAbilityConfig()`)
- Attribute accesses that return generic types (e.g., `hit_result.actor`, `event.target`)
- Any expression where IDE cannot infer the specific type but you know it

**Pattern:**
```python
variable = utils.cast(ExpectedType, expression_with_generic_return)
```

**Always add type hints for:**
- Function parameters and return values
- Class attributes
- Variables with non-obvious types

```python
# Function signatures
def process_items(items: list[str], count: int = 10) -> dict[str, int]:
    ...

# Class attributes
class User:
    name: str
    age: int
    tags: list[str]
    
    def __init__(self, name: str, age: int) -> None:
        self.name = name
        self.age = age
        self.tags = []

# Variables with non-obvious types
result: dict[str, list[int]] = {}
callback: Callable[[str], None] = default_handler
```

**Common type patterns:**

```python
from typing import Optional, Callable, TypeVar, Generic
from collections.abc import Iterable, Mapping

# Optional (can be None)
def find_user(id: int) -> Optional[User]:
    ...

# Union types (Python 3.10+)
def parse(value: str | int) -> str:
    ...

# Callable
def register(callback: Callable[[str, int], bool]) -> None:
    ...

# Collections
def process(
    items: list[str],
    mapping: dict[str, int],
    keys: set[str],
    sequence: tuple[int, str, float],
) -> None:
    ...

# Iterables (more flexible than list)
def sum_all(numbers: Iterable[int]) -> int:
    ...
```

**Use TypeAlias for complex types:**

```python
from typing import TypeAlias

# Define aliases for readability
UserId: TypeAlias = int
UserData: TypeAlias = dict[str, str | int | None]
EventHandler: TypeAlias = Callable[[str, dict], None]

def get_user(user_id: UserId) -> UserData:
    ...

def on_event(handler: EventHandler) -> None:
    ...
```

**Avoid over-annotating obvious cases:**

```python
# Unnecessary - type is obvious
name: str = "hello"
count: int = 0

# Just write
name = "hello"
count = 0

# DO annotate when not obvious
config: dict[str, Any] = load_config()
items: list[User] = []
```

### 7. Code Clarity Improvements

- Replace magic numbers with named constants
- Use f-strings instead of `.format()` or `%` formatting
- Prefer list comprehensions for simple transformations
- Use early returns to reduce nesting

```python
# Before
def get_status(code):
    if code == 1:
        return "active"
    else:
        if code == 2:
            return "pending"
        else:
            return "unknown"

# After
STATUS_ACTIVE = 1
STATUS_PENDING = 2

def get_status(code: int) -> str:
    if code == STATUS_ACTIVE:
        return "active"
    if code == STATUS_PENDING:
        return "pending"
    return "unknown"
```

## Output Format

When presenting optimized code:
1. Show a brief summary of changes made
2. Apply changes using file edit tool
3. If creating new file, inform user of the new filename

## Reference

For detailed PEP 8 rules, see [references/pep8-summary.md](references/pep8-summary.md).
