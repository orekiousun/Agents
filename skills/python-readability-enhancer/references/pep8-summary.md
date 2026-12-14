# PEP 8 Quick Reference

## Indentation

- 4 spaces per level (no tabs)
- Continuation lines: align with opening delimiter or use hanging indent

```python
# Aligned with opening delimiter
foo = long_function_name(var_one, var_two,
                         var_three, var_four)

# Hanging indent
foo = long_function_name(
    var_one, var_two,
    var_three, var_four)
```

## Line Length

- Max 79 characters for code
- Max 72 characters for comments and docstrings
- Use parentheses for implicit line continuation

```python
# Implicit continuation with parentheses
result = (first_variable
          + second_variable
          - third_variable)
```

## Blank Lines

- 2 blank lines before/after top-level function/class definitions
- 1 blank line between method definitions inside a class
- Use sparingly inside functions to separate logical sections

## Imports

```python
# Correct: separate lines
import os
import sys

# Wrong: same line
import os, sys

# Correct order:
# 1. Standard library
# 2. Related third party
# 3. Local application/library
```

## Whitespace

**Avoid extra whitespace:**
```python
# Yes
spam(ham[1], {eggs: 2})
x = 1

# No
spam( ham[ 1 ], { eggs: 2 } )
x             = 1
```

**Around operators:**
```python
# Yes
i = i + 1
submitted += 1
x = x*2 - 1

# No
i=i+1
submitted +=1
```

## Naming Conventions

| Type | Convention | Example |
|------|------------|---------|
| Package | lowercase | `mypackage` |
| Module | lowercase_underscore | `my_module` |
| Class | CapitalizedWords | `MyClass` |
| Exception | CapitalizedWords + Error | `MyError` |
| Function | lowercase_underscore | `my_function` |
| Method | lowercase_underscore | `my_method` |
| Variable | lowercase_underscore | `my_var` |
| Constant | UPPER_UNDERSCORE | `MY_CONSTANT` |
| Private | _leading_underscore | `_private` |
| "Magic" | __double_underscore__ | `__init__` |

## Comments

```python
# Block comment explaining something complex
# can span multiple lines like this

x = x + 1  # Inline comment (2 spaces before #)
```

## Docstrings

```python
def complex_function(arg1, arg2):
    """Short description on first line.

    Longer description if needed, separated by blank line.

    Args:
        arg1: Description of arg1.
        arg2: Description of arg2.

    Returns:
        Description of return value.

    Raises:
        ValueError: When something is wrong.
    """
    pass
```

## String Quotes

- Use single quotes for identifiers: `'key'`
- Use double quotes for human-readable strings: `"Hello, World!"`
- Use triple double quotes for docstrings: `"""Docstring"""`
- Be consistent within a project

## Programming Recommendations

```python
# Use `is` for None comparison
if foo is None:

# Use `not in` for membership
if x not in container:

# Use isinstance() for type checking
if isinstance(obj, int):

# Use startswith/endswith
if foo.startswith('bar'):

# Compare booleans with `is`
if greeting is True:
```
