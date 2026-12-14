# 个人纪要模板接口

调用约定见 [cli-access.md](cli-access.md)。使用短工具名调用，path 和 body 字段均作为同名 CLI 参数传入；POPO CLI 负责路径替换和请求体组装。以下 HTTP 路径是网关入口，响应示例为脱敏业务结构。

公共前缀：`/api/inner/ai/v1/meeting-summary/templates`。

## list：GET /templates

工具：`popo_meeting_template_list`，命令：`popo-cli popo meeting_template_list`

```bash
popo-cli popo meeting_template_list type=custom
popo-cli popo meeting_template_list type=system
```

唯一 query 参数 type，可选，默认 all；支持 custom/system/all，代码 trim 并转小写。custom 返回当前用户启用的自定义模板；system 返回系统模板；all 合并系统模板及本人启用模板。没有分页、名称搜索参数。

“我的模板”输入：

```json
{"type":"custom"}
```

HTTP：`GET /api/inner/ai/v1/meeting-summary/templates?type=custom`。

输出：

```json
{
  "status":1,
  "message":"成功",
  "data":[{
    "templateId":"tmpl_0123456789abcdef0123456789abcdef",
    "type":"custom",
    "name":"项目周会",
    "description":"用于每周项目同步",
    "prompt":"请按进展、风险、决议、行动项整理纪要。",
    "example":"## 决议\n列出明确达成一致的事项。",
    "sortOrder":10,
    "editable":true,
    "deletable":true,
    "createdAt":"2026-11-10T09:00:00",
    "updatedAt":"2026-11-10T09:00:00"
  }]
}
```

注意 data 是数组，不是分页对象或 data.list；空列表为 data=[]。列表已返回 prompt 等完整模板字段，若字段已知可复用，不强制再读详情。名称没有唯一约束，不能仅凭同名定位写操作。

## detail：GET /templates/{templateId}

工具：`popo_meeting_template_detail`，命令：`popo-cli popo meeting_template_detail`

```bash
popo-cli popo meeting_template_detail templateId=tmpl_example
```

templateId 放 path，无 query/body。输入：

```json
{"templateId":"tmpl_0123456789abcdef0123456789abcdef"}
```

HTTP：`GET /api/inner/ai/v1/meeting-summary/templates/tmpl_0123456789abcdef0123456789abcdef`。

输出：

```json
{
  "status":1,
  "message":"成功",
  "data":{
    "templateId":"tmpl_0123456789abcdef0123456789abcdef",
    "type":"custom",
    "name":"项目周会",
    "description":"用于每周项目同步",
    "prompt":"请按进展、风险、决议、行动项整理纪要。",
    "example":"## 决议\n列出明确达成一致的事项。",
    "editable":true,
    "deletable":true
  }
}
```

已删除或不存在返回 4004；读取别人自定义模板也返回 4004。列表只列启用模板，详情实现排除删除状态，不应推断详情一定与启用列表完全同集。

## create：POST /templates

工具：`popo_meeting_template_init`，命令：`popo-cli popo meeting_template_init`

```bash
popo-cli popo meeting_template_init name="项目周会" prompt="请按进展、风险、决议和行动项整理纪要。" description="用于每周项目同步" example="行动项包含负责人、事项和截止时间。"
```

多行或包含引号、反引号、美元符号的 prompt/example 使用 `@text:` 文件方式，见 [cli-access.md](cli-access.md#文本参数)。

所有可写字段在 JSON body，无 path ID；不传 ownerUid、type 或 templateId。

| 字段 | 类型 | 必填 | 限制 |
|---|---|---|---|
| name | string | 是 | NotBlank，最大 64 |
| prompt | string | 是 | NotBlank，最大 5000 |
| description | string/null | 否 | 最大 512 |
| example | string/null | 否 | 最大 5000 |

限制由 Java @Size 校验原始字符串；领域逻辑另校验 trim 后长度。长度按 Java 字符串计，不是 UTF-8 字节。保存时 name/prompt trim，description/example 空白归 null。创建方来自当前身份，业务 ID 服务端生成 tmpl_ + UUID；系统/图标/排序等由服务端处理。

输入 body：

```json
{
  "name":"项目周会",
  "description":"用于每周项目同步",
  "prompt":"请按进展、风险、决议、行动项整理纪要。",
  "example":"## 决议\n列出明确达成一致的事项。"
}
```

HTTP：`POST /api/inner/ai/v1/meeting-summary/templates`，Content-Type: application/json。

输出形态同详情，data 是新模板对象；例如：

```json
{"status":1,"message":"成功","data":{"templateId":"tmpl_0123456789abcdef0123456789abcdef","type":"custom","name":"项目周会","description":"用于每周项目同步","prompt":"请按进展、风险、决议、行动项整理纪要。","example":"## 决议\n列出明确达成一致的事项。","sortOrder":10,"editable":true,"deletable":true}}
```

POST 没有已确认的幂等键和名称唯一约束；网络超时不能直接重试创建。先按已授权范围核对列表或结果，不能仅因同名就认定是本次创建。

## update：PUT /templates/{templateId}

工具：`popo_meeting_template_edit`，命令：`popo-cli popo meeting_template_edit`

```bash
popo-cli popo meeting_template_edit templateId=tmpl_example name="项目复盘纪要" prompt="请按进展、风险、决议和行动项整理纪要。" description="用于每周项目同步" example="行动项包含负责人、事项和截止时间。"
```

示例不是仅修改名称的通用请求：其余字段须来自目标模板的当前内容或用户明确指定的新值。

templateId 放 path；body 与 create 完全相同。不是 PATCH，name/prompt 仍必填。省略 description/example 会让领域对象中的对应字段变为 null，不是明确的“保留原值”契约。持久层使用实体 update，没有针对这两个字段显式 set(null)；数据库是否清空依赖 ORM 更新策略，不能断言必定清空或必定保留。只有自己的自定义模板可以修改，系统模板只读。

“只改名”示例：原值已来自上述 list 或 detail。

工具业务输入示意（templateId 映射到 path，其余四字段映射到 body）：

```json
{
  "templateId":"tmpl_0123456789abcdef0123456789abcdef",
  "name":"项目复盘纪要",
  "description":"用于每周项目同步",
  "prompt":"请按进展、风险、决议、行动项整理纪要。",
  "example":"## 决议\n列出明确达成一致的事项。"
}
```

HTTP：`PUT /api/inner/ai/v1/meeting-summary/templates/tmpl_0123456789abcdef0123456789abcdef`。

输出：

```json
{"status":1,"message":"成功","data":{"templateId":"tmpl_0123456789abcdef0123456789abcdef","type":"custom","name":"项目复盘纪要","description":"用于每周项目同步","prompt":"请按进展、风险、决议、行动项整理纪要。","example":"## 决议\n列出明确达成一致的事项。","editable":true,"deletable":true,"updatedAt":"2026-11-10T10:00:00"}}
```

只提交四个允许字段，不把 editable、deletable、icon、type、sortOrder 等 VO 字段当成可写字段。用户明确要清空 description/example 时可提交 null，但要再读详情核验持久化结果；更新响应由领域对象组装，不等于数据库重新读取。仍未清空时报告接口实际返回结果，不用空格等值伪装清空。尚无版本号/If-Match 契约，不承诺并发编辑冲突检测；不要用过时快照覆盖用户已知的新修改。

## delete：DELETE /templates/{templateId}

工具：`popo_meeting_template_delete`，命令：`popo-cli popo meeting_template_delete`

```bash
popo-cli popo meeting_template_delete templateId=tmpl_example
```

templateId 放 path，无 body。输入：

```json
{"templateId":"tmpl_0123456789abcdef0123456789abcdef"}
```

HTTP：`DELETE /api/inner/ai/v1/meeting-summary/templates/tmpl_0123456789abcdef0123456789abcdef`。

正常业务响应：

```json
{"status":1,"message":"成功","data":null}
```

逻辑删除，状态写为 2；不可删除系统/他人模板。运行中任务占用时返回 4010；已删除后重复删除可能返回 4004，不承诺幂等成功。data=null 可能受序列化配置省略，不把无 data 当作失败，检查 status。

deletable 只是读取当时的能力提示，操作时服务端仍会重新校验。修改自身模板的逻辑没有相同的运行中删除锁校验，不应把删除限制扩写成所有编辑都被锁。

## TemplateVO 完整字段

templateId、type（字符串 system/custom，不是数据库数字枚举）、name、description、prompt、previewSchema、example、icon、bgColour、sortOrder、editable、deletable、createdAt、updatedAt。

icon/bgColour 是含 light/dark 的对象；previewSchema 是字符串，不假设是已解析对象。可写字段只包含 name/description/prompt/example。ownerUid、数据库 status 没有在这个 VO 中返回。

## 范围

模板管理使用上述五个操作，不在普通保存中自动执行模板排序或提示词改写。
