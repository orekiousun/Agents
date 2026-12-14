# 历史纪要查询契约

通过 POPO CLI 按工具名调用，见 [cli-access.md](cli-access.md)。下文 HTTP 路径是网关入口，用于解释参数位置；无需直连 HTTP。JSON 输入示例是业务参数，响应示例是脱敏业务结构，完整 CLI 包装见接入参考。

公共路径前缀：`/api/inner/ai/v1/meeting-summary`。

## list：GET /list

工具：`popo_meeting_list`，命令：`popo-cli popo meeting_list`

```bash
popo-cli popo meeting_list tab=recent page=1 pageSize=20
popo-cli popo meeting_list tab=created page=1 pageSize=10
```

所有参数在 query，无 body。

| 参数 | 类型 | 必填 | 规则 |
|---|---|---|---|
| tab | string | 是 | recent / created / shared |
| page | integer | 否 | 默认 1；小于 1 归一为 1 |
| pageSize | integer | 否 | 默认 20；小于 1 用 20；大于 50 截为 50 |

recent 是本人创建与授权关系命中的并集，不是“最近几天”；created 仅本人创建；shared 排除本人创建。实际授权来源限制见 [cli-access.md](cli-access.md)。

按记录 created_at DESC 排序，无关键词、时间或排序入参。相同时间无显式第二排序键，分页不是稳定快照，汇总时可按 channelId 去重。

输入：

```json
{"tab":"recent","page":1,"pageSize":20}
```

对应 HTTP：`GET /api/inner/ai/v1/meeting-summary/list?tab=recent&page=1&pageSize=20`。

输出：

```json
{
  "status": 1,
  "message": "成功",
  "data": {
    "total": 1,
    "page": 1,
    "pageSize": 20,
    "hasMore": false,
    "list": [{
      "channelId": 123456,
      "title": "研发周例会",
      "status": 2,
      "statusText": "SUCCESS",
      "creator": {"uid":"zhangsan@example.test","name":"张三"},
      "isCreator": false,
      "meetingStartTime": "2026-11-06T14:00:00",
      "meetingEndTime": "2026-11-06T15:00:00",
      "durationSeconds": 3600,
      "createdAt": "2026-11-07T09:00:00",
      "unread": false
    }]
  }
}
```

外层 status=1 是调用成功；行内 status：1=RUNNING、2=SUCCESS、3=FAILED。重生成失败可以保留旧正文，状态不直接证明正文有无或新旧。

分页通过 page/pageSize、total/hasMore 判断，不根据“本页有内容”认定已经查全。并发数据变化可能导致重复或遗漏，不承诺快照一致性。

## search：GET /search

工具：`popo_search_title`，命令：`popo-cli popo search_title`

```bash
popo-cli popo search_title keyword=复盘 page=1 pageSize=20
popo-cli popo search_title keyword=项目 searchUid=zhangsan@example.test
popo-cli popo search_title startTime=2026-11-01T00:00:00 endTime=2026-11-07T23:59:59
```

多创建人使用结构化数组，见 [cli-access.md](cli-access.md#数组参数)。

所有参数在 query，无 body。

| 参数 | 类型 | 必填 | 真实语义 |
|---|---|---|---|
| keyword | string | 否 | trim 后 title 包含匹配，最多 64 个 Java 字符；服务端转义 %、_、反斜杠，不支持用户通配符、正则或正文语义检索 |
| startTime | ISO LocalDateTime | 否 | created_at >= startTime；**记录创建时间** |
| endTime | ISO LocalDateTime | 否 | created_at <= endTime；**记录创建时间，含边界** |
| searchUids | List<string> | 否 | 创建人 creator_uid IN，任一匹配，不含参会人 |
| searchUid | string | 否 | 兼容单值；与 searchUids 合并、trim、去空、去重，合计最多 50 个 |
| tab | string | 否 | 默认 recent；允许 recent / created / shared |
| page | integer | 否 | 同 list |
| pageSize | integer | 否 | 同 list |

keyword、startTime、endTime、归一后的创建人 UID 至少一个非空，否则 EMPTY_SEARCH。startTime > endTime 报错，相等允许。不同维度 AND，创建人集合内部 OR；排序 created_at DESC。tab/page/pageSize 不算搜索条件。

仅使用上表声明的搜索参数。搜索接口不支持按 meetingId、channelId、参会人或正文内容过滤，也不支持指定排序。未声明的参数可能被框架忽略，不能发送后假定筛选生效。

标题与创建人组合输入：

```json
{"keyword":"复盘","searchUids":["zhangsan@example.test"],"tab":"recent","page":1,"pageSize":20}
```

HTTP 映射示例：`GET /api/inner/ai/v1/meeting-summary/search?keyword=%E5%A4%8D%E7%9B%98&searchUids=zhangsan%40example.test&tab=recent&page=1&pageSize=20`。

输出：

```json
{
  "status": 1,
  "message": "成功",
  "data": {
    "total": 1,
    "page": 1,
    "pageSize": 20,
    "hasMore": false,
    "keyword": "复盘",
    "list": [{
      "channelId": 223456,
      "title": "发布复盘",
      "status": 2,
      "creator": {"uid":"zhangsan@example.test","name":"张三"},
      "createdAt": "2026-11-07T10:00:00"
    }]
  }
}
```

多创建人输入：

```json
{"searchUids":["zhangsan@example.test","lisi@example.test"],"pageSize":50}
```

CLI 使用结构化 JSON 数组，推荐写入 UTF-8 JSON 文件后 `searchUids="@file:<path>"`，而不是依赖 shell 内联 JSON 引号。

“11 月 7 日上午创建的纪要”输入（不是“上午开的会”）：

```json
{"startTime":"2026-11-07T08:00:00","endTime":"2026-11-07T12:00:00","page":1}
```

LocalDateTime 入参无时区字段。相对时间使用用户的当前日期/时区解释，再按已确认的服务时间语义传入。payload epoch 时间在代码中按 Asia/Shanghai 解析，而 created_at 使用服务本地时间生成，部署配置仍需一致；不能在时区未知时偷偷换算。

空结果：

```json
{"status":1,"message":"成功","data":{"total":0,"page":1,"pageSize":20,"hasMore":false,"list":[],"keyword":"复盘"}}
```

它只说明这组标题/创建时间/创建人条件未命中，不说明正文没有复盘。空条件错误的字段节选是 `{"status":4000,"data":null}`，message 以运行环境为准。

## detail：GET /{channelId}

工具：`popo_meeting_detail`，命令：`popo-cli popo meeting_detail`

```bash
popo-cli popo meeting_detail channelId=123456
```

示例 ID 应替换为已知的真实 channelId。

channelId 仅放 path，Java Long；不是表 id 或会议号 meetingId。无 query、无 body。

输入：

```json
{"channelId":123456}
```

对应 HTTP：`GET /api/inner/ai/v1/meeting-summary/123456`。

正常响应（同 list 中的会议，标题未含“复盘”但正文相关）：

```json
{
  "status": 1,
  "message": "成功",
  "data": {
    "channelId": 123456,
    "title": "研发周例会",
    "status": 2,
    "statusText": "SUCCESS",
    "creator": {"uid":"zhangsan@example.test","name":"张三"},
    "isCreator": false,
    "meetingStartTime": "2026-11-06T14:00:00",
    "meetingEndTime": "2026-11-06T15:00:00",
    "durationSeconds": 3600,
    "members": [
      {"uid":"zhangsan@example.test","nick":"张三","deviceNick":"张三的设备","docNick":"张三"},
      {"uid":"lisi@example.test","nick":"李四"}
    ],
    "summaryContent": "## 项目复盘\n本次讨论发布验证遗漏的问题。\n## 决议\n补齐验证后，计划于 2026-11-12 上线。\n## 行动项\n李四于 2026-11-10 前补充发布检查清单。",
    "docUrl": "https://example.test/doc/meeting-123456",
    "templateId": "tmpl_example",
    "templateContent": "按摘要、决议和行动项整理。"
  }
}
```

主表未命中或 summaryContent 为空时尝试历史会话，可能响应：

```json
{
  "status":1,
  "message":"成功",
  "data":{
    "channelId":323456,
    "dialogueId":"legacy-dialogue-example",
    "dialogueType":3,
    "unread":false,
    "legacyMessages":[]
  }
}
```

legacyMessages 可非空，但只取一页最多 20 条历史消息，无全文完成标记。空数组仍标识历史分支。此分支不保证有 title、members 或 summaryContent；可保留列表已知信息并注明来源。主表有记录但不可见会拒绝；历史反查未命中返回 NOT_FOUND，不据此探测其他用户数据。

## 返回字段总览

正常 list/search 和 detail 共用 VO，类级 NON_NULL，空值可省略。

| 分组 | 字段 |
|---|---|
| 公共基础 | channelId、title、status、statusText、creator、isCreator |
| 公共时间 | meetingStartTime、meetingEndTime、durationSeconds、meetingTimeText、meetingDurationText、createdAt、updatedAt、lastGeneratedAt |
| 公共其他 | docUrl、aiName、offline、generationCount、errorMessage、unread、dialogueId、dialogueType、summaryDialogueId、trimDialogueId |
| detail 正常分支额外 | summaryContent、docId、docName、attachmentId、templateId、templateContent、members |
| 历史分支 | channelId、legacyMessages、unread、dialogueId、dialogueType |

creator：uid/name/displayName/nickname/avatar。members 数组元素：uid/nick/docNick。durationSeconds 单位为秒。文本时间无法可靠替代精确时间字段。

响应不包含 meetingId、meetingName、原始转录或结构化行动项字段。会议时间和成员字段可能缺失，以实际响应为准；不能将字段缺失当成空集合或否定结论。

## creators：GET /creators

工具：`popo_meeting_list_creators`，命令：`popo-cli popo meeting_list_creators`

```bash
popo-cli popo meeting_list_creators
```

无参数、无分页、无关键词，返回当前用户可见纪要的去重创建人名片。不是完整员工/参会人查询。

输入：

```json
{}
```

对应 HTTP：`GET /api/inner/ai/v1/meeting-summary/creators`。

输出：

```json
{"status":1,"message":"成功","data":{"list":[{"uid":"zhangsan@example.test","name":"张三","displayName":"张三","nickname":"张三"}]}}
```

## 分析策略示例

标题和创建人可作候选线索；实际会议时间可在基础信息中判断；参会人和主题相关性通常需详情。可从任何已有线索开始。不将未经确认的创建人或标题猜测强制变成过滤条件而漏掉用户目标。主题检索可扩大候选或换关键词；查到足够依据后可停止，不设固定调用顺序或读取数。部分读取结果要说明范围。
