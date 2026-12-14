# 2026-12-14 作業フォルダの一覧から ~/.claude を外す

## 対象

- `settings.json` の `permissions.additionalDirectories`

## 背景

セッションの途中で作業フォルダとして `c:\Users\Masashi.Onda\.claude` が足され、コミット 2149055 で公開リポジトリに入った。push 後のプラグインの自動レビュー（中）が次を指摘した: 範囲の指定なしの `Edit`・`Write`・`MultiEdit` の許可と自動モード（`defaultMode: auto`）が重なり、どのプロジェクトのセッションからも、安全フック（`hooks/`）・エージェント・手引き・コマンドを確認なしで書き換えられる。書き換え禁止は settings.json・settings.local.json・CLAUDE.md だけ。Claude が読んだ Web ページなどに仕込まれた指示に従うと、秘密情報の検査や削除ガードを気づかれずに弱められる。

## 変更

本人の指示（「PowerShell で推奨どおり直して」）で、その 1 行を消した。settings.json は Claude の Edit/Write が禁止なので、手順は memory の settings-json-edit-procedure に沿った:

1. 新しい中身を jq で作り、改行を LF にそろえる（Windows 版の jq は CRLF で出す）
2. 差分が狙いの 1 行（と前の行の末尾のカンマ）だけであること、同じ 1 行を足し戻すと元と完全に一致することを確かめる
3. PowerShell で `backups/settings-20261214/settings.json` に控えてから写す

## 検証

- `git diff settings.json` は消した 1 行だけ。JSON として正しく、CR は 0 個
- 写した直後に Claude Code が「作業フォルダから c:\Users\Masashi.Onda\.claude を外した」と通知した（設定が読み直されて効いた）

## 残り

- 書き換え禁止の行は `c:/Users/...` と `/c/Users/...` の 2 通りの書き方しかない。大文字の `C:` や短い名前（`MASASH~1.OND`）で書いたパスでも禁止が効くかは未確認（ROADMAP の🔵）
- 範囲の指定なしの `Edit`・`Write` の許可と自動モードは前からの設定で、今回は変えていない。`~/.claude` で開いたセッションでは、安全フックを確認なしで書き換えられる状態のまま
