---
last_updated: 2026-12-13
update_schedule: 毎週日曜 00:00 (Windows タスクスケジューラによる自動更新)
update_script: ~/.claude/scripts/update-tech-versions.sh
sources: ~/.claude/tech-versions-sources.tsv
---

# 技術バージョン最新版リスト

> このファイルはモデル訓練時の知識を上書きする「最新版の真実」です。
> FW・ライブラリ・ランタイムのバージョンに言及／コード生成する際は必ず参照してください。
>
> **新規技術の追加**: `~/.claude/tech-versions-sources.tsv` に1行追加してスクリプト再実行。

## Frontend Framework

| 技術 | 最新版 |
|---|---|
| Next.js | 16.5.1 |
| React | 19.3.1 |
| Vue | 3.5.47 |
| Nuxt | 4.7.1 |
| SvelteKit | 3.5.2 |
| Vite | 8.4.2 |

## Styling

| 技術 | 最新版 |
|---|---|
| Tailwind CSS | 4.3.5 |

## Language / Runtime

| 技術 | 最新版 |
|---|---|
| TypeScript | 7.0.2 |
| Node.js (最新安定版) | 26.15.0 |
| Node.js (LTS) | 26.15.0 |
| Python (Stable) | 3.14.11 |
| Python (Latest) | 3.15.3 |
| Bun | 1.4.5 |
| pnpm | 12.29.0 |

## Backend / API

| 技術 | 最新版 |
|---|---|
| FastAPI | 0.168.0 |
| Hono | 5.0.2 |

## AI SDK

| 技術 | 最新版 |
|---|---|
| @anthropic-ai/sdk | 1.20.0 |
| @anthropic-ai/claude-agent-sdk | 0.3.346 |
| anthropic (Python) | 2.20.0 |
| openai | 7.74.0 |

## Anthropic Models

| 技術 | 最新版 |
|---|---|
| Claude Fable | 5.2 |
| Claude Opus | 5.5 |
| Claude Sonnet | 5.5 |
| Claude Haiku | 5.5 |
