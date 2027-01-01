# #82 Injection S5: ドキュメントとリリース手順チェックリスト

- 対象: [#82](https://github.com/yancya/textbringer-tree-sitter/issues/82)（親 issue [#77](https://github.com/yancya/textbringer-tree-sitter/issues/77)）
- 確認日: 2027-01-01（初版は 2026-12-31、`main` が `c6b80ae` の時点）
- 比較した版: タグ `v3.1.0`（`e9440f2`）、`main`（`f41148b`、`version.rb` は 3.2.0）
- 性質: ドキュメントの追加と、リリース手順の記録。

> **追記（2027-01-01）: v3.2.0 は公開済み。** タグ `v3.2.0` は `f41148b` を指し、gem も RubyGems にある。
> 以下の表と「判断が必要な点」は公開前の時点の記録で、チェックリストだけ結果に合わせて更新した。
> ガイド（この PR）はリリースのあとにマージしたので、3.2.0 のリリースノートには載っていない。

## 結論

S1〜S4 は `main` に入り、`version.rb` も 3.2.0 に上がっている。
#82 で残っている作業は、この PR のマージと、タグ `v3.2.0` を打ってからの手順（下のチェックリストの 4 以降）だけである。

#82 の題にある v2.1.0 は、もう出せない番号である。
3.0.0 と 3.1.0 が公開済みで、言語注入のうち S1 と S2（Ruby heredoc）は 3.1.0 に入っている。

利用者向けの説明は [docs/language-injection.md](../language-injection.md) にまとめ、README の節からリンクした。
記述は実パーサーでの実測と照合してある（後述）。

## 現行のリリース済みバージョンとの整合

| 項目 | #82 の記述 | 実際（2027-01-01） |
| --- | --- | --- |
| 次のバージョン | 2.1.0 | RubyGems の最新は 3.1.0。`version.rb` は #109 で `3.2.0` に上げ済み。タグ `v3.2.0` は無い |
| 基準にする前回リリース | v2.0.0 | v3.1.0 |
| S1 エンジン（#78） | 未リリース | 3.1.0 で公開済み |
| S2 heredoc（#79） | 未リリース | 3.1.0 で公開済み |
| S3 ERB（#80） | 未リリース | #106 で `main` にマージ済み、未リリース |
| S4 キャッシュ（#81） | マージ済みが前提 | #107 で `main` にマージ済み、未リリース。旧 PR #91 は close 済み |
| `doctor`（#74） | リリースノートに含める | 3.1.0 で公開済み。次のノートには不要 |
| README の注入の節 | 新規に書く | 3.1.0 で追加済み。ERB の段落は `main` で追記済み |
| `ci.yml` が green | 前提 | `main`（`f41148b`）で成功 |
| 日次の `compatibility-check.yml` が green | 前提 | ワークフローが `disabled_inactivity` で停止中。最後の実行は 2026-10-05 |

RubyGems の公開履歴は 2.0.0（2026-03-12）、3.0.0（2026-12-12）、3.1.0（2026-12-31）。
3.0.0 は Ruby 3.3 以上と Textbringer 25 以上を要求する破壊的変更だった。

### v3.1.0 以降に `main` へ入った未リリースの変更

- ERB のハイライト（S3、#106）。`embedded-template` の NodeMap と InjectionMap、`erb` / `embedded_template` の別名、`.erb` 用モードの自動生成。
- 埋め込みコードの木のキャッシュ（S4、#107）。直近 64 件、本文の合計 4 MiB まで。設定項目は無い。
- C シンボル名がファイル名と違う文法の読み込み修正（#106）。`embedded-template`、`csharp`、`cobol` が対象で、CLI の `doctor` と `generate-map` にも効く。
- `get` が、同梱の NodeMap を持つ言語には NodeMap を生成しなくなった（#111）。判定を固定の一覧から同梱 NodeMap の一覧に変えた。
  3.1.0 との違いが出るのは `embedded-template` だけである。3.1.0 ではこのパーサーを読み込めず NodeMap も生成できなかったので、公開済みの挙動の修正にはあたらない。リリースノートでは ERB の項目に含め、Fixes には立てない。
- NodeMap 更新の自動化（#108）。開発側の仕組みで、利用者に見える変化は無い。
- 依存の変更はない。Faveod は v5.5 のまま、`ruby_tree_sitter` は `~> 2.0` のまま。

### バージョン番号の選択肢

| 案 | 内容 | 評価 |
| --- | --- | --- |
| A. v3.2.0 | `main` から ERB と S4 を出す | 推奨。機能追加で互換性は保たれる |
| B. v3.1.1 | パッチとして出す | ERB は新機能なので不適 |
| C. v2.1.0 を 2.x 系に backport | Ruby 3.2 / Textbringer 22〜24 向け | 非推奨。3.0.0 でハイライトの入口を `Mode#highlight` に変えており、注入エンジンはその上に載っている |

## 判断が必要な点

初版で挙げた「次のバージョン」と「S4 を待つか」は決着した。
#109 が `version.rb` を 3.2.0 に上げ、#107 がマージされ、#91 は close されている。

1. **#82 と #77 の `v2.1.0` を 3.2.0 に書き換えるか。** 推奨は書き換える。題と本文、受け入れ条件の `gem install ... -v 2.1.0` が対象である。issue の編集はしていない。
2. **heredoc の見た目の不具合 2 件を 3.2.0 の前に直すか。** 推奨は 3.2.0 を止めず、3.2.x で直す。どちらも 3.1.0 で公開済みの挙動で、3.2.0 で悪くなるものではない。ガイドには「Known issues」として書いた（閉じ tag の色抜け、heredoc の中の HTML と JSON の粗さ）。
3. **`compatibility-check.yml` を再開するか。** 推奨は再開。`gh workflow enable compatibility-check.yml` のあと `gh workflow run compatibility-check.yml` で一度流す。`update-ruby-versions.yml` も同じ理由で止まっている。
4. **gemspec の `changelog_uri`。** 存在しない `CHANGELOG.md` を指している。推奨は GitHub Releases の URL に差し替える。リリースとは独立の小さな修正なので、この PR には含めていない。

## リリース手順チェックリスト（v3.2.0 を想定）

バージョンが変わる場合は `3.2.0` を読み替える。

### 1. 事前確認

- [x] `git fetch --tags origin` を実行する。ローカルにタグが無いと差分の基準を誤る（この作業中、`v3.1.0` がローカルに無かった）
- [x] RubyGems の最新版が 3.1.0 のままか確認する: `gem search -r -e textbringer-tree-sitter`
- [x] PR #107（S4）がマージされ、#81 が close されている（2026-12-31）
- [x] PR #91 が close されている
- [x] `main` の CI（Ruby 3.3 / 3.4 / 4.0）が green。`f41148b` で成功
- [ ] `compatibility-check.yml` を再開して green を確認する
- [x] 実パーサーを入れた環境で `bundle exec rake test` が skip 0 で通る。CI は SQL や HTML のパーサーを入れないので、統合テストは skip される。2027-01-01 の時点では、`main` にこの PR を載せた状態で 261 runs、skip 0 だった

### 2. ドキュメント

- [x] [docs/language-injection.md](../language-injection.md) の冒頭の表で、ERB を `3.2.0` にする。`version.rb` が 3.2.0 になったので、この PR で書き換えた。別の番号で出す場合は、ガイドの `3.2.0`（2 か所）も直す
- [x] S4 で利用者に見える変化を確認する。設定項目は無く、上限（64 件、4 MiB）は定数。ガイドに「Caching」の節を足した
- [x] README の「Language Injection」節とガイドが食い違っていないか読み直す

### 3. バージョン bump

- [x] `lib/textbringer/tree_sitter/version.rb` を `3.2.0` にする（#109 でマージ済み）。`Gemfile.lock` は追跡対象外なので変更不要

### 4. タグとリリース

- [x] `main` の `version.rb` が `3.2.0` であることを確認する。bump のあとに #111 が載ったので、先頭は bump のコミットではない
- [x] タグ `v3.2.0` を打つ。GitHub の「Publish release」から作った
- [x] `release.yml` が green。gem push は Trusted Publisher 経由で Actions が行う。手で `gem push` しない
- [x] RubyGems に 3.2.0 が出ている

### 5. リリースノート

- [x] GitHub Release の本文を英語で書く。公開時に書いた本文を使い、下の下書きは使わなかった
- [x] `Full changelog` のリンクが `v3.1.0...v3.2.0` になっている

### 6. クリーン環境でのスモークテスト

`HOME` と `GEM_HOME` を空のディレクトリに向けると、手元の `~/.textbringer` を汚さずに試せる。
画面の色は [75-verify/pty_txtb.rb](75-verify/pty_txtb.rb) で読める。`txtb` を pty で起動し、端末に出た色番号と文字列の組を出力する。

- [x] `gem install textbringer-tree-sitter -v 3.2.0` が通り、既定の 5 パーサーが入る
- [x] `textbringer-tree-sitter get sql` のあと、`.rb` の `<<~SQL` の中が SQL として色付く
- [x] `textbringer-tree-sitter get embedded-template` と `get html` のあと、`.erb` が色付く
- [x] `get embedded-template` が `Using default node_map` と表示し、`~/.textbringer/tree_sitter/node_maps/` にファイルを作らない（#111）
- [ ] `textbringer-tree-sitter doctor --strict` が 0 で終わる。**3.2.0 では失敗する**（下記）

2027-01-01 に Linux（x64、Ruby 3.3.6）で、公開済みの 3.2.0 を空の環境に入れて流した。

`doctor` と `generate-map` は、Bundler を通さないと `undefined method 'Pathname'` で落ちた。
`ruby_tree_sitter` が `pathname` を require せずに使っているためで、3.1.0 でも同じである。
開発中は Bundler が `pathname` を読み込むので気付けなかった。`txtb` の中では Textbringer が読み込むので、ハイライトには影響しない。
CLI で `pathname` を require して直した（3.2.0 より後の版に入る）。

### 7. 後片付け

- [ ] #82 と #77 を close する
- [ ] この文書の手順で詰まった点があれば `AGENTS.md` の「リリース手順」に反映する

## リリースノートの下書き（v3.2.0、不採用）

公開した本文は [v3.2.0 のリリース](https://github.com/yancya/textbringer-tree-sitter/releases/tag/v3.2.0) にある。

```markdown
## Highlights

- **ERB highlighting.** `.erb` files are highlighted as Ruby inside the tags and HTML outside them. Control flow that spans several tags (`<% if %>` ... `<% else %>` ... `<% end %>`) and HTML tags split by `<%= %>` are read as a whole. Install the parsers with `textbringer-tree-sitter get embedded-template` and `textbringer-tree-sitter get html`.
- **Embedded code is no longer parsed again on every redisplay.** Parsed trees of heredocs and ERB regions are cached and reused while their text does not change.

## Fixes

- `embedded-template`, `csharp` and `cobol` parsers now load. Their C symbol names differ from their file names, which also made `doctor` and `generate-map` fail for them.

## Documentation

- New guide: [Language injection](https://github.com/yancya/textbringer-tree-sitter/blob/main/docs/language-injection.md). It covers the recognized heredoc tags, ERB, custom rules, limits, known issues and troubleshooting.

[Full changelog](https://github.com/yancya/textbringer-tree-sitter/compare/v3.1.0...v3.2.0)
```

## ドキュメントと実際の挙動の照合

初版は `main`（`c6b80ae`）に対して確認した。
2027-01-01 に `main`（`f41148b`）を取り込み、同じ環境で全テストを流し直した（261 runs、0 failures、0 skips）。
環境は macOS arm64 と実パーサー（ruby、sql、html、json、javascript、embedded-template）である。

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
| ERB のタグの外は、YAML のテンプレートでも HTML として読む | 新規テスト（2027-01-01） | 一致。`host:` も `5432` も HTML の地の文の色（文字列の色）になる |
| heredoc の閉じ tag は、式展開で終わらないと無色になる | 実測（2027-01-01） | 一致。`... id = 1` のあとの `SQL` は無色、`... FROM #{t}` のあとの `SQL` は文字列の色 |
| heredoc の中の HTML は `<p class=` が 1 色になり、属性に式展開があるとタグ名の色が付かない | 実測（2027-01-01） | 一致。同じ HTML を ERB に書くと `p` と `class` だけに色が付く |
| heredoc の中の JSON は `{` がキーの色になる | 実測（2027-01-01） | 一致 |
| 埋め込みコードの木は 64 件、4 MiB まで保持する | コード（`InjectedTreeCache`）と既存の `test_tree_sitter_injection.rb` | 一致 |

新規テストは `test/textbringer/test_injection_docs_examples.rb` にある。
README の既存の記述に、実際の挙動と食い違う箇所は見つからなかった。

確認していないこと:

- macOS での、公開後の gem のクリーン環境での動作。Linux ではチェックリストの 6 で確認した。
- キャッシュで描画がどれだけ速くなるか。#107 の計測では 50 件の heredoc で 7.1 ms → 5.7 ms で、残りは木を歩いて塗る時間だった。ここでは測り直していないので、ガイドとリリースノートには速さの主張を書いていない。
- 「Known issues」の 2 件を縛るテストは足していない。直す対象の挙動なので、固定しないでおく。
