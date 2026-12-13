# 榜单维护

英文、简体中文、日语、韩语和德语 README 的首屏榜单徽章与「榜单记录」都由 [`scripts/readme-badges.mjs`](../scripts/readme-badges.mjs) 根据 [`rankings.json`](rankings.json) 生成。不要直接改 README 里 `<!-- rankings:… -->` 标记之间的内容，下次生成会被覆盖。

```sh
node scripts/readme-badges.mjs           # 按 rankings.json 重新生成卡片、按钮和各语言 README
node scripts/readme-badges.mjs refresh   # 先查 GitHub 主题榜和 GitHub Trending，再生成
node scripts/readme-badges.mjs import /path/to/readme-rankings.json  # 合并监控导出，再生成
node scripts/readme-badges.mjs --check   # 只检查是否需要重新生成（CI 会跑）
```

`refresh` 读取公开榜页和 GitHub 仓库元数据。匿名额度用完时，可以为元数据请求配置 `GITHUB_TOKEN`。

## 首屏放什么

首屏先展示趋势榜徽章，再逐一展示 GitHub 主题榜徽章。榜单记录表提供历史最佳名次和核验链接。

| 位置 | 显示规则 |
|---|---|
| 第一行 · 趋势榜 | 填了 `trendshift.repositoryId` 时，显示由 Trendshift 更新的 TypeScript 日榜官方徽章。没填时从 `trending` 选择名次最好的成绩展示。名次相同时，依次优先展示月榜、周榜、日榜，再按全语言优先、日期从新到旧排序。某一条加上 `"featured": true` 就固定显示它。 |
| 第二行 · 主题榜摘要 | 汇总当前已核验为第 1 名的 GitHub 主题数量并链接到下方榜单记录表，完整金牌徽章在「榜单记录」表中集中展示，避免首屏徽章过长遮挡产品演示。 |
| 榜单记录表 | TypeScript 日榜 #1 官方成就置顶，展示官方日期和徽章。其余记录依次按名次、全站榜优先、获得时间从新到旧排序。全站榜指全语言趋势榜，各语言榜和 GitHub 主题榜分别统计。 |

榜单记录表的徽章由脚本生成在 `docs/assets/badges/rankings/`。第 1、2、3 名分别用金、银、铜色，第 4 名起用紫色。卡片随 GitHub 的亮色和暗色主题切换，点击进入对应榜页。历次刷新历史最佳的成绩保存在 `rankings.json` 的 `recordHistory` 中。

卡片有亮色、暗色两套，README 用 `<picture>` 按读者的 GitHub 主题切换。

## 数据从哪来

| 榜单 | 怎么更新 | 说明 |
|---|---|---|
| GitHub 主题榜（按 Star） | 本地监控导入或 `refresh` | 使用主题页按 Star 排序后的结果。新增主题时可在 `name` 补充 `zh`、`ja`、`ko`、`de`，缺失时使用英文名称。 |
| GitHub Trending 日榜 / 周榜 | 本地监控导入或 `refresh` | `refresh` 检查全语言和 `trendingLanguages` 配置中的语言，也支持月榜。 |
| Trendshift 日榜 / 周榜 | 本地监控导入或手工登记 | 从监控导入公开榜页的核验结果。手工登记时在 `recordHistory` 添加成绩。首屏趋势卡的候选成绩由 `trending` 提供。 |
| Trendshift 官方徽章 | 按成就页核验 | 把成就页 URL 的仓库编号填进 `trendshift.repositoryId`。核验 TypeScript 日榜 #1 后，将成就页的日期填进 `trendshift.officialDailyTypeScriptDate`。实时快照的日期和时间继续保存在 `recordHistory`。 |

`recordHistory` 中的条目示例

```json
{
  "date": "2026-11-26",
  "source": "trendshift",
  "period": "daily",
  "scope": "TypeScript",
  "rank": 3,
  "url": "https://trendshift.io/?language=TypeScript",
  "observedAt": "2026-11-26T06:23:50Z"
}
```

- 趋势榜的 `source` 为 `github` 或 `trendshift`，`period` 可为 `daily`、`weekly` 或 `monthly`。全语言用 `all`，语言榜使用语言名。
- 主题榜用 `source: "topic"`、`period: "stars"` 和主题标签作为 `scope`。通过 `url` 链接到按 Star 排序的主题页。
- `date` 和 `observedAt` 均按 UTC 填写。旧数据只核验到日期时，保留 `date` 即可。一天内多次刷新时，用 `observedAt` 保留先后顺序。

## 更新节奏

1. 检查监控记录中的榜单链接和核验时间，导入最新的 `readme-rankings.json`。导入会合并已有成绩，重复导入同一份数据不会增加条目。
2. 运行 `node scripts/readme-badges.mjs --check`，再检查 `docs/rankings.json`、各语言 README 和随排名更新的卡片。
