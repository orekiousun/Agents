# POPO CLI 接入与响应

## 调用方式

所有调用使用 `popo-cli popo <短工具名> key=value`。完整工具名为 `popo_<短工具名>`，工具映射见 [tools.json](tools.json)。

```bash
popo-cli popo meeting_list tab=recent page=1 pageSize=20
popo-cli popo search_title keyword=复盘
popo-cli popo meeting_detail channelId=123456
popo-cli popo meeting_template_list type=custom
```

CLI 负责 query 编码、路径参数替换及 JSON body 组装，不传额外的 `body={...}` 包装。`templateId` 和编辑的四个可写字段作为同级 CLI 参数传入。

参数不清楚或环境行为不一致时，可查询 `popo-cli popo <短工具名> /help` 或 `popo-cli help-tool --tool popo_<短工具名>`；同一会话复用已确认的信息，不要求每次调用前查询帮助。

`/help` 是维护者注册的说明文本，不是自动校验参数的 schema。参考中的 HTTP 路径用于解释参数位置，正常调用使用工具名。路径占位符使用 `{channelId}`、`{templateId}`。

不把工具串成必经流程；已知 ID 可直接读取，已有正文或模板字段可复用。不猜测工具名，也不使用转录工具冒充纪要查询。怀疑工具不存在时用 `popo-cli help-tool` 验证一次；返回 `FABRIC_TOOL_NOT_FOUND` 即确认不存在，不要换名连试。

## 参数传递

简单值使用 `key=value`，含空格或中文用双引号。不要把用户文本拼成可执行 shell 源码。长整数 ID 保留十进制精度，不能经过不安全的浮点数转换。

### 文本参数

多行文本，或含引号、反引号、美元符号、JSON 文本的 prompt/example，使用 UTF-8 无 BOM 文件及 `key="@text:<path>"` 原样传递。`@text:` 表示字符串，不将内容解析成对象。

PowerShell 示例（仅在用户授权创建模板时执行；内容为示例）：

```powershell
$promptText = "请按摘要、决议和行动项整理纪要。`n未知负责人和截止时间标为未明确。"
$promptFile = Join-Path $env:TEMP ("meeting-prompt-" + [guid]::NewGuid().ToString('N') + ".txt")
try {
    [System.IO.File]::WriteAllText($promptFile, $promptText, [System.Text.UTF8Encoding]::new($false))
    popo-cli popo meeting_template_init name="项目周会" "prompt=@text:$promptFile"
} finally {
    Remove-Item -LiteralPath $promptFile -ErrorAction SilentlyContinue
}
```

example、description 可采用相同方式，文件路径作为一个完整 argv 参数传入。用户内容写入文件前也需保持原样，不能通过未经引用的 shell 插值生成。多行字符串不用 `prompt="@file:...` 代替 `@text:`。

### 数组参数

`searchUids` 使用 JSON 数组。写 UTF-8 无 BOM 的 JSON 文件后，用 `key="@file:<path>"` 传入（`@file:` 把文件内容解析为 JSON）；内联时用双引号包裹并以 `\"` 转义。生成 JSON 文件不要用 PowerShell `ConvertTo-Json`（中文弯引号会被规范化成坏 JSON），改用 node `JSON.stringify`。

单个创建人也可直接传 `searchUid=...`。

## 登录与身份

身份由 `popo-cli` 托管的 Fabric 登录态提供，不在 Skill 或命令中保存 Basic 凭证、访问令牌或手动指定调用者 uid。`searchUid`/`searchUids` 仅是筛选条件。

需要检查登录时执行 `popo-cli auth status`；未登录时执行 `popo-cli auth login`。登录身份仅用于当前用户语义，不从纪要正文中的邮箱选择调用者。需要用户操作的登录或 POPO 授权等待真实完成后再继续。

| 错误 | 处理 |
|---|---|
| `FABRIC_NOT_AUTHENTICATED` / `FABRIC_AUTH_LOGIN_REQUIRED` | 引导执行 `popo-cli auth login`，不把失败当成空数据 |
| `FABRIC_UNAUTHORIZED` 且提示已发授权卡片 | 通知用户在 POPO 的 Fabric 机器人确认，确认后再调用 |
| `FABRIC_PENDING` | 等待用户确认，不自动轮询或反复重试 |
| `FABRIC_EXPIRED` | 按提示刷新登录（如 `popo-cli auth refresh`）；若进入授权等待，停止重试 |
| `FABRIC_APP_UNAVAILABLE` | 报告应用状态，由应用管理方处理 |
| `FABRIC_TOOL_NOT_FOUND` | 核对工具名与可见性，不猜替代工具 |
| `FABRIC_DOWNSTREAM_BAD_REQUEST` | 核对参数、路径模板及错误信息，不重复相同请求硬试 |
| `FABRIC_DOWNSTREAM_ERROR` / `FABRIC_DOWNSTREAM_UNAVAILABLE` | 读取可有限重试；写操作先核对是否已有副作用 |

## 响应

默认 CLI 输出包含多层 Fabric 包装。成功响应的脱敏结构如下，其他字段可能省略：

```json
{
  "ok": true,
  "code": "FABRIC_OK",
  "data": {
    "code": "FABRIC_OK",
    "data": {
      "code": "FABRIC_OK",
      "downstream_http_status": 200,
      "trace_id": "example-trace-id",
      "data": {
        "status": 1,
        "message": "Success",
        "data": {"total": 0, "page": 1, "pageSize": 20, "hasMore": false, "list": []}
      }
    }
  },
  "request_id": "example-request-id"
}
```

先检查根对象 `ok` 和各层 Fabric code，再检查 `data.data.downstream_http_status`。后端业务响应为 `data.data.data`，其中 `status=1` 才是业务成功，业务数据位于该响应的 `data` 字段。

失败请求可能没有上述嵌套对象。`ok=false` 时优先读取顶层 `code`/`message`/`hint`/`request_id`，不把缺少的 data 当空列表。进程退出码 0 也不保证调用成功。

HTTP 200 和 `FABRIC_OK` 不保证业务成功。例如已删除模板的详情可返回 HTTP 200，但业务 `status=4004`。纪要条目另有生成状态 status，不与外层业务状态混淆。

不要递归剥离所有 data：分页对象、模板数组、详情对象各有业务含义。CLI 版本或输出选项改变包装时，先识别实际结构。本技能示例使用默认输出，不使用 `--direct-raw`；后端响应节选见对应接口参考。

| 后端业务 status | 含义 |
|---|---|
| 1 | 成功 |
| 0 | 系统错误 |
| 4000 | 参数错误 |
| 4003 | 拒绝，例如无会议权限、系统模板只读、非模板所有者 |
| 4004 | 不存在或不可访问 |
| 4005 | 数据变更失败 |
| 4010 | 状态不允许，例如模板被运行任务占用 |
| 4012 | 系统忙等 |

message 会国际化，不作为成功判断键。`EMPTY_SEARCH`、`FORBIDDEN`、`meeting-summary-template.locked` 等标记不是独立 errorCode 字段，具体 message/debugMessage 以响应为准。排障保留 `request_id` 和 `trace_id`，不记录认证凭据。

## 可见性和结果边界

列表、搜索和正常详情以当前用户为创建人或位于服务端授权关系中来判断可见性；shared 排除本人创建。历史详情按当前用户的历史会话反查。授权关系可能来自分享接收人或参会人，不能将可见性绝对解释为“明确分享给我”。

空列表表示当前身份和当前条件没有匹配数据，读取失败不等于没有数据。模板写操作超时可能已经成功，先核对结果，不盲目重试。会议时间字段和文本时间若不一致，保留差异并核对时区或数据来源，不自行加减固定时差。
