# #82 Injection S5: ドキュメントとリリース手順チェックリスト（下書き）

- 対象: [#82](https://github.com/yancya/textbringer-tree-sitter/issues/82)（親 issue [#77](https://github.com/yancya/textbringer-tree-sitter/issues/77)）
- 確認日: 2026-12-31
- 比較した版: タグ `v3.1.0`（`e9440f2`）、`main`（`c6b80ae`）、[PR #107](https://github.com/yancya/textbringer-tree-sitter/pull/107)（S4）
- 性質: ドキュメントの追加と、リリース手順の下書き。バージョン bump、タグ、gem push、GitHub Release の編集はしていない。

## 結論

#82 の題にある v2.1.0 は、もう出せない番号である。
3.0.0 と 3.1.0 が公開済みで、言語注入のうち S1 と S2（Ruby heredoc）は 3.1.0 に入っている。
残りの S3（ERB）と S4（キャッシュ）を **v3.2.0** として出すのがよい。

利用者向けの説明は [docs/language-injection.md](../language-injection.md) にまとめ、README の節からリンクした。
記述は実パーサーでの実測と照合してある（後述）。

## 現行のリリース済みバージョンとの整合

| 項目 | #82 の記述 | 実際（2026-12-31） |
| --- | --- | --- |
| 次のバージョン | 2.1.0 | RubyGems の最新は 3.1.0。`version.rb` も `3.1.0` |
| 基準にする前回リリース | v2.0.0 | v3.1.0 |
| S1 エンジン（#78） | 未リリース | 3.1.0 で公開済み |
| S2 heredoc（#79） | 未リリース | 3.1.0 で公開済み |
| S3 ERB（#80） | 未リリース | `main` にマージ済み、未リリース |
| S4 キャッシュ（#81） | マージ済みが前提 | 未マージ。PR #107 が open（CI は 3 ジョブとも成功）。旧 PR #91 も open |
| `doctor`（#74） | リリースノートに含める | 3.1.0 で公開済み。次のノートには不要 |
| README の注入の節 | 新規に書く | 3.1.0 で追加済み。ERB の段落は `main` で追記済み |
| 日次の `compatibility-check.yml` が green | 前提 | ワークフローが `disabled_inactivity` で停止中。最後の実行は 2026-10-05 |

RubyGems の公開履歴は 2.0.0（2026-03-12）、3.0.0（2026-12-12）、3.1.0（2026-12-31）。
3.0.0 は Ruby 3.3 以上と Textbringer 25 以上を要求する破壊的変更だった。

### v3.1.0 以降に `main` へ入った未リリースの変更

- ERB のハイライト（S3）。`embedded-template` の NodeMap と InjectionMap、`erb` / `embedded_template` の別名、`.erb` 用モードの自動生成。
- C シンボル名がファイル名と違う文法の読み込み修正。`embedded-template`、`csharp`、`cobol` が対象で、CLI の `doctor` と `generate-map` にも効く。
- 依存の変更はない。Faveod は v5.5 のまま、`ruby_tree_sitter` は `~> 2.0` のまま。

### バージョン番号の選択肢

| 案 | 内容 | 評価 |
| --- | --- | --- |
| A. v3.2.0 | `main` から ERB と S4 を出す | 推奨。機能追加で互換性は保たれる |
| B. v3.1.1 | パッチとして出す | ERB は新機能なので不適 |
| C. v2.1.0 を 2.x 系に backport | Ruby 3.2 / Textbringer 22〜24 向け | 非推奨。3.0.0 でハイライトの入口を `Mode#highlight` に変えており、注入エンジンはその上に載っている |

## 判断が必要な点

1. **次のバージョンを v3.2.0 にするか。** 推奨は v3.2.0。採用するなら #82 と #77 の題と本文の `v2.1.0` を書き換える。
2. **S4（PR #107）を待つか。** 推奨は #107 をマージしてから出す。ERB は描画のたびに HTML と Ruby を解析し直すので、キャッシュと同時に出すほうが体感がよい。#107 が長引くなら ERB だけで v3.2.0、S4 は v3.2.1 でもよい。旧 PR #91 は #107 が置き換えるので close する。
3. **`compatibility-check.yml` を再開するか。** 推奨は再開。`gh workflow enable compatibility-check.yml` のあと `gh workflow run compatibility-check.yml` で一度流す。`update-ruby-versions.yml` も同じ理由で止まっている。
4. **gemspec の `changelog_uri`。** 存在しない `CHANGELOG.md` を指している。推奨は GitHub Releases の URL に差し替える。リリースとは独立の小さな修正なので、この PR には含めていない。

## リリース手順チェックリスト（v3.2.0 を想定）

バージョンが変わる場合は `3.2.0` を読み替える。

### 1. 事前確認

- [ ] `git fetch --tags origin` を実行する。ローカルにタグが無いと差分の基準を誤る（この作業中、`v3.1.0` がローカルに無かった）
- [ ] RubyGems の最新版が 3.1.0 のままか確認する: `gem search -r -e textbringer-tree-sitter`
- [ ] PR #107（S4）をマージし、#81 が close されたことを確認する
- [ ] PR #91 を close する
- [ ] `main` の CI（Ruby 3.3 / 3.4 / 4.0）が green
- [ ] `compatibility-check.yml` を再開して green を確認する
- [ ] 実パーサーを入れた環境で `bundle exec rake test` が skip 0 で通る。CI は SQL や HTML のパーサーを入れないので、統合テストは skip される

### 2. ドキュメント

- [ ] [docs/language-injection.md](../language-injection.md) の冒頭の表で、ERB を `3.2.0` に書き換える
- [ ] S4 で利用者に見える変化が増えていないか確認する。#107 の時点では設定項目は無く、上限（64 件、4 MiB）は定数
- [ ] README の「Language Injection」節とガイドが食い違っていないか読み直す

### 3. バージョン bump

- [ ] `lib/textbringer/tree_sitter/version.rb` を `3.2.0` にする。`Gemfile.lock` は追跡対象外なので変更不要
- [ ] bump だけの PR を作り、CI green でマージする

### 4. タグとリリース

- [ ] `main` を pull し、先頭が bump のマージコミットであることを確認する
- [ ] `git tag v3.2.0 && git push origin v3.2.0`
- [ ] `release.yml` が green。gem push は Trusted Publisher 経由で Actions が行う。手で `gem push` しない
- [ ] RubyGems に 3.2.0 が出ている

### 5. リリースノート

- [ ] Actions が自動生成した GitHub Release の本文を、下の下書きで置き換える。英語で統一する
- [ ] `Full changelog` のリンクが `v3.1.0...v3.2.0` になっている

### 6. クリーン環境でのスモークテスト

`HOME` と `GEM_HOME` を空のディレクトリに向けると、手元の `~/.textbringer` を汚さずに試せる。

- [ ] `gem install textbringer-tree-sitter -v 3.2.0` が通り、既定の 5 パーサーが入る
- [ ] `textbringer-tree-sitter get sql` のあと、`.rb` の `<<~SQL` の中が SQL として色付く
- [ ] `textbringer-tree-sitter get embedded-template` と `get html` のあと、`.erb` が色付く
- [ ] `textbringer-tree-sitter doctor --strict` が 0 で終わる

### 7. 後片付け

- [ ] #82 と #77 を close する
- [ ] この文書の手順で詰まった点があれば `AGENTS.md` の「リリース手順」に反映する

## リリースノートの下書き（v3.2.0）

S4 を含める前提。#107 を待たない場合は 2 項目めを削る。

```markdown
## Highlights

- **ERB highlighting.** `.erb` files are highlighted as Ruby inside the tags and HTML outside them. Control flow that spans several tags (`<% if %>` ... `<% else %>` ... `<% end %>`) and HTML tags split by `<%= %>` are read as a whole. Install the parsers with `textbringer-tree-sitter get embedded-template` and `textbringer-tree-sitter get html`.
- **Faster redisplay of embedded code.** Parsed trees of heredocs and ERB regions are cached, so unchanged regions are no longer parsed again on every redisplay.

## Fixes

- `embedded-template`, `csharp` and `cobol` parsers now load. Their C symbol names differ from their file names, which also made `doctor` and `generate-map` fail for them.

## Documentation

- New guide: [Language injection](https://github.com/yancya/textbringer-tree-sitter/blob/main/docs/language-injection.md). It covers the recognized heredoc tags, ERB, custom rules, limits and troubleshooting.

[Full changelog](https://github.com/yancya/textbringer-tree-sitter/compare/v3.1.0...v3.2.0)
```

## ドキュメントと実際の挙動の照合

`main`（`c6b80ae`）に対し、macOS arm64 で実パーサー（ruby、sql、html、json、javascript、embedded-template）を使って確認した。

| ガイドの記述 | 確認方法 | 結果 |
| --- | --- | --- |
| `<<~SQL` の中が SQL として色付く。`<<SQL`、`<<-SQL`、`<<~'SQL'` も同じ | 既存の `test_heredoc_injection_integration.rb` | 一致 |
| タグは大文字小文字を区別しない | 実測（`<<~sql`、`<<~Html`） | 一致 |
| `JS` などの別名が効く | 新規テスト | 一致 |
| `SQL_QUERY` は `sql` として扱わない | 新規テスト | 一致。文字列の色のまま |
| パーサーが無いタグは文字列の色のまま | 実測（`EOS`、`LUA`） | 一致 |
| `#{...}` は Ruby の色を保ち、後続のキーワードも認識される | 既存テスト | 一致 |
| ERB で制御構文とタグをまたぐ HTML が崩れない | 既存の `test_erb_injection_integration.rb` | 一致 |
| `<%graphql %>` は Ruby として塗らない | 既存テストと実測 | 一致 |
| `html` パーサーが無くても Ruby 部分は色付く | 既存テスト | 一致 |
| 無効化すると heredoc は文字列の色、ERB は区切りとコメントだけ残る | 新規テスト | 一致 |
| ハイライトレベルが埋め込み側にも効く | 新規テスト | 一致 |
| 独自ルールは同じ `node_type` の同梱ルールを置き換える | 既存の `test_injection_maps.rb` と新規テスト | 一致 |
| 同梱リゾルバを包んで独自タグを足すレシピ | 新規テスト | 一致 |
| 注入は 1 段だけ。ERB の中の `<<~SQL` は SQL にならない | 新規テスト | 一致 |
| パーサーの追加後は再起動が要る | コード（`get_injected_parser` が `nil` も保持する） | 一致 |
| デバッグログに `injected parser unavailable` が出る | 既存テスト | 一致 |

新規テストは `test/textbringer/test_injection_docs_examples.rb` にある。
README の既存の記述に、実際の挙動と食い違う箇所は見つからなかった。

確認していないこと:

- 実際の Textbringer の画面での見た目。テストは `Window#redisplay` と同じ順で on/off を再生した結果を見ている。
- Linux と、公開後の gem をクリーン環境に入れた場合の動作。チェックリストの 6 で行う。
- S4（PR #107）マージ後の挙動。ガイドに S4 固有の記述は無い。
