# .claude — Global Claude Code Settings

Claude Code のグローバル設定（`~/.claude/`）を複数マシン間で同期するための個人リポジトリ。

## 目的

- 複数マシンで同一の Claude Code 動作を再現する
- CLAUDE.md の運用ルールを version 管理する
- 設定変更の差分・履歴を可視化する

## 構成

| パス | 役割 |
| :--- | :--- |
| [CLAUDE.md](CLAUDE.md) | 全プロジェクト共通のユーザー指示 |
| [settings.json](settings.json) | 権限・フック・有効プラグイン・環境変数 |
| [skills-catalog.md](skills-catalog.md) | 利用可能なスキル一覧 |
| [tech-versions.md](tech-versions.md) | FW・ライブラリ・ランタイムの最新版リスト（週次自動更新） |
| [tech-versions-sources.tsv](tech-versions-sources.tsv) | 上記の取得ソース定義 |
| [guides/](guides/) | Claude が場面に応じて読む手引き（計画モードの手順・MCP の置き場所・並列化の手段・NG ワード・ML 開発）。どれをいつ読むかは CLAUDE.md の表 |
| [hooks/](hooks/) | 各種イベントフック（`tests/hooks-test.sh` は安全フックの試験台本。フックを直したら流す） |
| [commands/](commands/) | カスタムスラッシュコマンド |
| [agents/](agents/) | カスタムサブエージェントの定義 |
| [scripts/](scripts/) | メンテナンススクリプト（`lib/` は週次集計の部品） |
| [plugins/](plugins/) | 有効プラグイン・ブロックリストのメタデータ |
| [ROADMAP.md](ROADMAP.md) | このリポジトリ自身の今後のタスク一覧 |
| [improvement_list/](improvement_list/) | 改修・調査の記録（1 計画 = 1 ファイル） |

詳細な運用ルール・各ファイルの内容は [CLAUDE.md](CLAUDE.md) および各ファイル冒頭のコメントを参照。

## 新規マシンでのセットアップ

```bash
# 既存の .claude をバックアップ（必要なら）
mv ~/.claude ~/.claude.bak

# リポジトリを clone
git clone https://github.com/OndaMasashi/.claude.git ~/.claude

# マシン固有ファイル（gitignore 対象）を自分で配置
#   - 機密トークン類（*.env）
#   - allowlist 等のマシン固有 JSON（*.example をコピーして編集）

# プラグインは Claude Code 起動時に自動再インストール
```

### 依存ツール

- git / bash / jq — フック実行に必須（Windows は Git Bash 推奨）
- gh — Dependabot の起動時通知と週次集計用
- npm / python — `tech-versions` 自動更新 / 一部フック用
- powershell — デスクトップ通知用（Windows のみ）

### 自動更新タスク（任意）

`tech-versions.md` の週次自動更新を有効化する場合、Windows タスクスケジューラから
`bash ~/.claude/scripts/update-tech-versions.sh` を毎週日曜 00:00 に実行するよう設定する。

このマシンでは、ほかに次の 2 つもタスクスケジューラで動かしている（新規マシンでも同様に登録する）:

| タスク名 | スクリプト | 間隔 |
| :--- | :--- | :--- |
| DependabotWeekly | `scripts/dependabot-weekly.sh`（全リポジトリのアラートを集計してメール） | 毎週土曜 09:00 |
| ClaudeMemoryBackup | `scripts/memory-backup.sh`（各プロジェクトの memory を非公開リポジトリへ退避） | 毎日 12:00 |

## 機密情報の取り扱い

[.gitignore](.gitignore) で除外済みのものは**絶対にコミットしないこと**:

- `**/.env` — API キー・トークン類
- `sessions/` — ランタイムメタデータ（PID・cwd）
- `bash-command-log.txt` — Bash 実行履歴
- その他マシン固有ファイル（各 `.example` から生成）

誤ってコミットした場合は `git filter-branch` で履歴から完全削除し `--force-with-lease` で push する。

## リポジトリの性質

**public repo**（GitHub で公開）。公開のまま運用する（2026-12-14 決定）。

- Windows ユーザー名・業務領域・内部プロジェクト名が各所に含まれる（公開を承知のうえで載せている）
- 絶対パス・マシン固有設定を含むため第三者が直接 clone しても動作しない
- 秘密情報（API キー・トークン・`.env`）は載せない。上の `.gitignore` で除外し、コミットと push の中身は `hooks/block-secrets.sh` が検査する
