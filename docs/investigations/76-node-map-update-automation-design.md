# #76 Automate node-map update PRs 調査・設計メモ

- 対象: [#76](https://github.com/yancya/textbringer-tree-sitter/issues/76)（Automate node-map update PRs when new upstream node types are detected）
- 関連 issue / PR: [PR #92](https://github.com/yancya/textbringer-tree-sitter/pull/92)（`feat/node-map-sync-pr`、`67654ff`）、[#71](https://github.com/yancya/textbringer-tree-sitter/issues/71) / [PR #83](https://github.com/yancya/textbringer-tree-sitter/pull/83)（`feat/automate-faveod-bump-pr`、`c312718`）、[#35](https://github.com/yancya/textbringer-tree-sitter/issues/35)・[#60](https://github.com/yancya/textbringer-tree-sitter/issues/60)・[#61](https://github.com/yancya/textbringer-tree-sitter/issues/61)、[PR #96](https://github.com/yancya/textbringer-tree-sitter/pull/96)（#93 / PR #83 調査メモ）
- 比較した版: `main` の `2eb4c04`（v3.0.0）、PR #83（`c312718`）、PR #92（`67654ff`）
- 確認日: 2026-12-31
- 性質: 現行の node-map 更新手順、`sync-upstream.yml`、および PR #92 の読み取り調査と設計メモの整理。自動化の本番導入、PR #92 / PR #83 への書き込み、マージ、リリースは行っていない。

コード参照はファイル名とメソッド名・ステップ名で示す（`main` と各 PR で行番号が異なるため）。

---

## #101 マージ後の試作と検証（2026-12-31）

設計メモは #101、自動化本体は #108 でマージされた。以下の「結論」以降は設計時の記録。今回の試作は `main` の `f41148b` を基に、手動実行の既定値を `dry_run: true` に変更した。定期実行の条件は維持した。

ドライランは現在のチェックアウトにコメントを書き込み、差分を表示してテストを実行する。既存 PR の検索、ブランチ切り替え、ステージング、push、PR・Issue 作成は行わない。既存 PR 上の手編集との突き合わせは通常実行時に限る。

### 再現手順

依存 gem を導入した使い捨てのクローンで実行する。生成したコメントは作業ツリーに残る。上流を確認するときは別のクローンで、先頭の模擬入力を省いて実行する。

```bash
SIMULATE_LANG=ruby SIMULATE_NODES='defined? new_string new_string mystery' ruby scripts/check_node_maps.rb &&
  if test -s tmp/grammars/changed.txt; then DRY_RUN=true bash scripts/open_node_map_pr.sh; fi
```

- 模擬入力では `ruby.rb` だけに `new_string`（string）と `mystery`（未分類）をコメントとして追記した。既知の `defined?` と重複を除外し、再実行後もファイルの内容は同一だった。
- 上流17言語のうち13言語を取得した。差分は `csharp.rb` だけで、候補は `directive_kind`、`directive_name`、`directive_separator`、`directive_value`、`documentation_comment` の5件。配布版での有効化は保留した。cobol、groovy、haml、php は取得できず、差分の有無は不明。参照先の更新は §4.5 の別作業とする。
- macOS arm64、Ruby 4.1.0 で模擬入力の初回・再実行・上流取得後にそれぞれ 258 tests、1,577 assertions、失敗・エラー・スキップ 0。ステージされた変更はなかった。途中で seed 52781 により Markdown のカスタム登録が CLI テストへ残る問題を再現し、テスト開始時の初期化後に同じ seed で成功した。
- ShellCheck は PR 用スクリプトで成功。actionlint は Faveod ジョブの既存の SC2086 が4件で、基準版と同じ。GitHub Actions 上の実行、更新 PR への追補、Issue フォールバックは未検証。

## 結論

- **#76 の自動化構想自体は実現可能であり、条件付き採用可**。
  - #71（Faveod バージョン bump 自動化、PR #83）とは異なり、node-map 更新 PR が変更するのは `lib/textbringer/tree_sitter/node_maps/*.rb` のみで `.github/workflows/` を触らない。したがって **既定の `GITHUB_TOKEN` 単体でブランチ push と PR 作成まで完結できる**（同リポジトリの `update-ruby-versions.yml` と API 設定で実証済み）。
  - issue #76 本文は「#71 merged first」を前提にしているが、実際には **#71（PR #83）を待つ必要はなく、PR #83 の不具合から切り離して `main` ベースで独立導入するほうが安全**である。
- **既存のオープン PR [#92](https://github.com/yancya/textbringer-tree-sitter/pull/92) はそのままマージせず、`main` ベースで作り直す（または大幅修正する）必要がある**。実測とコード精査により、以下の 6 点の課題が確認された。
  1. **PR #83 へのスタック依存**: `baseBranch` が `feat/automate-faveod-bump-pr` のため、そのまま取り込むと `GITHUB_TOKEN` で動かない Faveod bump と未解決の P1（タグ名シェル展開）を引き込む（PR #96 で指摘済み）。
  2. **`git push -f` による人間コミット破壊と毎週のノイズ更新**: `auto/node-map-sync` の PR が open のまま翌週を迎えると、`main` から切り直して新日付（`auto-YYYY-MM-DD`）で `git push -f` する。レビュー途中に人間が積んだコミット（コメント解除や Face 調整）が上書き消失し、誰も触っていなくても毎週 force-push される。
  3. **外部 `node-types.json` 由来テキストの未検証による Ruby コード注入リスク**: `scripts/append_node_map_suggestions.rb` に改行を含むノード名を渡すと、改行以降が `#` なしの実行可能 Ruby コードとして `lib/textbringer/tree_sitter/node_maps/<lang>.rb` に書き出されることを実測で確認した。
  4. **ブランチ実行耐性とジョブ分離の欠如**: feature ブランチからの `workflow_dispatch`（`actions/checkout@v4` の既定 `fetch-depth: 1`）ではローカル `main` が存在せず `git checkout main` が即失敗する。また Faveod bump と同一ジョブを共有するため作業ツリー汚染リスクが残る。
  5. **冪等性・境界条件・受け入れ条件の抜け**: 空ノード配列で空ヘッダだけ追記する、同日 2 回目実行で別ノードが無言で落ちる、`guess_face` が `exe/textbringer-tree-sitter` と二重管理、`workflow_dispatch` の模擬差分（simulated diff）入力が無い、`GITHUB_TOKEN` PR では `ci.yml` が自動発火しないのにワークフロー内テスト実行が無い。
  6. **現行 `sync-upstream.yml` 自体の前提崩れ**: 17 言語中 4 言語（`php`・`cobol`・`groovy`・`haml`）が毎実行 404 で取得失敗しており、同梱 21 言語中 4 言語（`crystal`・`elixir`・`sql`・`swift`）が未登録、`csharp` は上流参照先が Faveod の配布フォークと不一致、かつワークフロー自体が現在 `disabled_inactivity` 状態にある。

---

## 1. 現行の node-map 構造と更新手順

### 1.1 同梱 NodeMap（21 言語）の構造

`lib/textbringer/tree_sitter/node_maps/` には 21 ファイルが同梱されており、全 21 ファイルを走査して以下の完全な統一形式を確認した。

- 全ファイルが `<LANG>_FEATURES = { <face>: %i[...], ... }.freeze` と `<LANG> = <LANG>_FEATURES.flat_map { |face, nodes| nodes.map { |node| [node, face] } }.to_h.freeze` で構成されている。
- `=>` 記法や `[:sym]` 配列リテラルを使っているファイルは 0 件、末尾改行の欠落も 0 件。
- `lib/textbringer/tree_sitter/node_maps.rb` の `default_maps` と `exe/textbringer-tree-sitter` の `run` 内の `default_node_map_languages` が、同じ 21 言語（`bash`, `c`, `cobol`, `crystal`, `csharp`, `elixir`, `groovy`, `haml`, `hcl`, `html`, `java`, `javascript`, `json`, `pascal`, `php`, `python`, `ruby`, `rust`, `sql`, `swift`, `yaml`）を列挙している。
- 実行時の Face は `TreeSitterAdapter::HIGHLIGHT_LEVELS` の 12 種（Level 1: `comment`, `string` / Level 2: `keyword`, `type`, `constant` / Level 3 [既定]: `function_name`, `variable`, `number` / Level 4: `operator`, `punctuation`, `builtin`, `property`）。

### 1.2 現行の更新手順（2 経路）

#### 経路 A: 新言語・ユーザーカスタム向け（CLI `get` / `generate-map`）

- `exe/textbringer-tree-sitter` の `generate_node_map` が、ローカルにインストール済みのパーサー（`~/.textbringer/parsers/<platform>/libtree-sitter-<lang>.{dylib,so}`）を `TreeSitter::Language.load` で読み込み、`symbol_count` / `symbol_name` を走査する。
- `_` 始まり・1 文字・非英字始まりを除外し、`TextbringerTreeSitterCLI.guess_face` で 10 種の Face に分類したうえで、`~/.textbringer/tree_sitter/node_maps/<lang>.rb` に雛形を出力する（同梱 21 言語は `get` 時に生成をスキップし、`generate-map` でのみ上書き生成）。
- 出力形式は `*_FEATURES` の `%i[...]` と、未分類ノードのインデント付きコメント（`        #   <node>`）。

#### 経路 B: 既存同梱 NodeMap の上流追従（現行 `sync-upstream.yml` → Issue → 手動 PR）

1. **定期検知**: `.github/workflows/sync-upstream.yml` が毎週月曜 00:00 UTC（09:00 JST）または `workflow_dispatch` で起動する。
2. **上流取得**: `GRAMMAR_REPOS`（17 言語）それぞれについて `https://raw.githubusercontent.com/<repo>/{master,main}/src/node-types.json` を `curl` で取得する（取得失敗時は Warning のみで `continue`）。
3. **ノード抽出**: `jq` で以下をすべて満たす **named leaf node** のみ抽出する（#60 の 2 段階修正 `120d580`・`1901ed3` により記号・抽象ノード・コンテナノードの誤検知を除外済み）:
   - `.named == true`
   - `.type` が `_` で始まらない
   - `(.subtypes // []) | length == 0`
   - `(.children // null) == null`
   - `(.fields // {}) | length == 0`
4. **差分計算**: 対象 `lib/textbringer/tree_sitter/node_maps/<lang>.rb` から `%i[...]` 内のトークンを Ruby ワンライナーで抽出し、`comm -23` で上流にのみ存在するノードを列挙する。
5. **Issue 作成/更新**: 差分が 1 件以上あれば `upstream-sync` ラベルの open Issue（タイトルに `[Auto] New upstream node types` を含む）を探し、無ければ新規 Issue 作成、あればコメント追記する（過去実績: #2、#35 → PR #50、#60 → `1901ed3`、#61 → `c291d52`）。
6. **手動反映と検証**: 人間（またはエージェント）が Issue の一覧を見て各ノードの適切な Face を判断し、`*_FEATURES` の `%i[...]` へ追加、`bundle exec rake test` を通してマージする。なお `test/textbringer/tree_sitter/test_node_map_validator.rb` はパーサーがローカルにある場合に存在しないノードを検出するが、対象は 5 言語（`ruby`, `hcl`, `bash`, `python`, `javascript`）のみで、`ci.yml` はパーサーをダウンロードしないため CI 上ではスキップされる。

---

## 2. 自動化の前提条件と実測結果

### 2.1 GitHub Actions 権限・トークン制約・CI 発火挙動

| 項目 | 実測値 / 仕様 | #76 への影響 |
| --- | --- | --- |
| リポジトリ Actions 権限（`gh api .../actions/permissions/workflow`） | `default_workflow_permissions: "read"`, `can_approve_pull_request_reviews: true` | ワークフロー側で `contents: write` / `pull-requests: write` を明示すれば `GITHUB_TOKEN` で PR 作成可能 |
| `GITHUB_TOKEN` での PR 作成実績 | `update-ruby-versions.yml` が `GITHUB_TOKEN` で `auto/update-ruby-versions` の PR #1・#66 を作成・マージ済み | **#76 は `.github/workflows/` を変更しないため PAT 不要**（PR #83 が詰まっている原因に当たらない） |
| `GITHUB_TOKEN` 作成 PR での `ci.yml` 発火 | PR #66 の `statusCheckRollup` は `[]`（GitHub の再帰防止仕様により `on: pull_request` が起動しない） | push 前にワークフロー自身で `bundle exec rake test` を実行すべき。人間が昇格コミットを push すれば `ci.yml` も通常発火する |
| ワークフロー稼働状態（`gh workflow list --all`） | `Sync Upstream Grammars` は **`disabled_inactivity`**（最終実行 2026-10-05、run `37258222232`） | 本番導入時は Actions UI または `gh workflow enable` での再有効化（あるいは default branch への更新）が必要 |
| `.gitignore` の `/tmp/` | `/tmp/` は無視対象 | `tmp/grammars/` や `tmp/report.md` が git 差分へ混入しにくい（ただし `peter-evans/create-pull-request` を使う場合は明示的削除が安全） |

### 2.2 上流 `node-types.json` 取得の実測（全 21 言語）

最終実ラン（run `37258222232`）のログおよび 2026-12-31 時点の読み取りドライランで、現行 `sync-upstream.yml` の 17 言語と未登録 4 言語、さらに Faveod `parsers.toml` の実参照先を照合した。

| 区分 | 言語 | 現行 `sync-upstream.yml` の参照先 | 2026-12-31 取得結果 | 未マップ葉ノード数 | 実態・備考 |
| --- | --- | --- | --- | ---: | --- |
| 現行・稼働中 | `bash`, `c`, `hcl`, `html`, `java`, `javascript`, `json`, `pascal`, `python`, `ruby`, `rust`, `yaml`（12 言語） | 各公式 / grammars リポ | 成功 | 0 | 現行 NodeMap と差分なし |
| 現行・差分あり | `csharp` | `tree-sitter/tree-sitter-c-sharp` | 成功（`master`） | **5** | `directive_kind`, `directive_name`, `directive_separator`, `directive_value`, `documentation_comment`。**ただし Faveod 実参照先は別フォーク（後述）** |
| 現行・404 失敗 | `php` | `tree-sitter/tree-sitter-php`（`src/node-types.json`） | **404 失敗** | （正パスで **22**） | モノレポ構造。実パスは `php/src/node-types.json`（`php_only/src/node-types.json` は 21 件） |
| 現行・404 失敗 | `cobol` | `Faveod/tree-sitter-cobol` | **404 失敗**（リポ不在） | （正リポで **269**） | Faveod `parsers.toml` の実参照先は `yutaro-sakamoto/tree-sitter-cobol`（`main`） |
| 現行・404 失敗 | `groovy` | `tree-sitter-grammars/tree-sitter-groovy` | **404 失敗**（リポ不在） | （正リポで **11**） | Faveod `parsers.toml` の実参照先は `murtaza64/tree-sitter-groovy`（`main`） |
| 現行・404 失敗 | `haml` | `tree-sitter-grammars/tree-sitter-haml` | **404 失敗**（リポ不在） | （正リポで **22**） | Faveod `parsers.toml` の実参照先は `vitallium/tree-sitter-haml`（`main`） |
| 同梱だが未登録 | `crystal` | 未登録 | `crystal-lang-tools/tree-sitter-crystal` で取得可 | **12** | `BUILD_PARSERS` と同梱 NodeMap に存在 |
| 同梱だが未登録 | `elixir` | 未登録 | `elixir-lang/tree-sitter-elixir` で取得可 | **5** | 同上 |
| 同梱だが未登録 | `sql` | 未登録 | `m-novikov/tree-sitter-sql` で取得可 | **27** | 同上 |
| 同梱だが未登録 | `swift` | 未登録 | `alex-pinkus/tree-sitter-swift` で取得可 | **38** | 同上（CLI は `0.7.1-with-generated-files` ブランチ固定） |

#### 上流 HEAD と配布バイナリの乖離（実測で確認された構造的リスク）

- Faveod `parsers.toml`（v5.5 / v5.6）は `c-sharp` に **`stackmystack/tree-sitter-c-sharp`**（`ref = 7ae57acf...`）を採用している。
- `stackmystack/tree-sitter-c-sharp` の `src/node-types.json` を照合すると、未マップ葉ノードは **`preproc_string_literal` の 1 件のみ**であり、本家 `tree-sitter/tree-sitter-c-sharp` で検出された 5 件（`directive_kind` 等）は存在しない。
- さらにローカルの `~/.textbringer/parsers/darwin-arm64/libtree-sitter-csharp.dylib`（v5.0）を `TreeSitter::Language.load("c_sharp", path)` で実ロードして確認したところ、上記 5 件・`preproc_string_literal` とも **`false`（パーサー内に存在しない）** だった。
- 同様に Faveod の `ruby` も `Faveod/tree-sitter-ruby` フォークを参照しており、他の言語も特定リリース版にピン留めされている。
- **設計上の帰結**: 上流 `master`/`main` HEAD の新ノードは配布バイナリより先行するため、自動化で無条件有効化すると `NodeMapValidatorTest` と矛盾したり、実在しないノードを登録したりする。**「自動 PR は必ずコメントアウトで提案し、人間がパーサー版と照らし合わせて昇格する」という #76 の原則は技術的にも必須**である。

### 2.3 `guess_face` ヒューリスティックの実測精度

過去の実際の対応コミット `c291d52`（issue #61、4 言語・計 22 ノード）に対し、現行 `TextbringerTreeSitterCLI.guess_face` を実行して人間の最終判断と比較した。

- **一致: 0 / 22**
- **誤分類: 2 / 22**
  - Pascal `kString`: `guess_face` → `:string`（実際は `:keyword`）
  - Python `type_conversion`: `guess_face` → `:type`（実際は `:string`）
- **未分類（`nil`）: 20 / 22**（Pascal 演算子 `kAdd` 等 15 件・`kDot`・`literalChar`、Python `positional_separator`、Rust `shebang`、JavaScript `jsx_text`）
- 2026-12-31 時点で検出された C# 5 件に対しては、`documentation_comment` → `:comment`、`directive_name` → `:variable`、他 3 件（`directive_kind`, `directive_separator`, `directive_value`）→ `nil`。

`guess_face` は `:builtin` と `:property` の 2 Face を一切返さず、言語固有命名（Pascal の `k*` 等）にも弱い。これも「提案は必ずコメントアウトにとどめる」方針の妥当性を裏付ける一方、初期段階でヒューリスティックを過剰に作り込むより、まず安全な PR 配管と共有モジュール化を固めるべきことを示している。

---

## 3. 既存 PR #92（`feat/node-map-sync-pr`）の評価

`git merge-tree --write-tree origin/main origin/feat/node-map-sync-pr` はコンフリクト無しで仮想マージでき、そのツリー上で `bundle exec rake test`（Ruby 4.0.10）を実行すると **154 runs, 891 assertions, 0 failures, 0 errors, 0 skips** となった。

### 3.1 引き継ぐべき良い設計

- 追記処理を `scripts/append_node_map_suggestions.rb` に分離し、Minitest（`test/test_append_node_map_suggestions.rb`）で単体テスト可能にしている点。
- 全提案行をコメントアウトし、ランタイムの `*_FEATURES` / `NodeMaps` に一切副作用を与えない点。
- 既存 PR 確認に `gh pr view`（マージ済み・クローズ済み PR もヒットする）ではなく `gh pr list --head "$BRANCH" --state open` を選んだ点。
- 既知ノードの抽出対象に未昇格の提案コメントを含めることで、人間が一部ノードを保留したままマージした場合の無限再提案を防ぐ発想。

### 3.2 そのままマージできない問題点（6 件）

1. **PR #83 へのスタック依存（最優先）**
   - `baseBranch` が `feat/automate-faveod-bump-pr`（PR #83）。PR #96 で確認済みのとおり、PR #83 は `.github/workflows/sync-upstream.yml` を `GITHUB_TOKEN` で push しようとして拒否される構造欠陥と、タグ名のシェル展開（Codex P1）および `git push -f` を抱えている。PR #92 をそのまま進めるとこれらを道連れにする。
2. **`git push -f` による人間コミット破壊と毎週のノイズ更新**
   - PR #92 の `Append node-map suggestions and open PR` ステップは、既存 open PR の有無に関わらず毎回 `main` に対して検出・追記し、`git checkout -B auto/node-map-sync` → `git push -f origin auto/node-map-sync` を実行する。
   - 1 週目に開いた PR が未マージのまま 2 週目を迎えると、`main` 上にはまだ提案が無いため同じノードが再検出され、日付だけ `auto-YYYY-MM-DD` が変わったコミットで **force-push 上書き** される。人間がレビュー中にそのブランチへ昇格コミットを積んでいた場合、月曜朝に無言で消失する。
3. **ノード名の入力未検証によるコメント脱出（Ruby コード注入リスク）**
   - `scripts/append_node_map_suggestions.rb` は `ARGV[2..]` をそのまま `"#   #{node} => :#{face}\n"` へ展開する。
   - 仮想マージツリー上で `ruby scripts/append_node_map_suggestions.rb hcl auto-2026-12-31 $'evil\nputs :UNCOMMENTED_CODE'` を実行したところ、ファイル末尾に以下が書き込まれ、`#` なしの実行可能 Ruby 行が混入することを実測確認した:
     ```ruby
     # NEW in auto-2026-12-31 (auto-suggested, review before enabling):
     #   evil
     puts :UNCOMMENTED_CODE => :comment
     ```
   - 17 言語の実 `node-types.json` の named leaf node を全件走査したところ、文字種はすべて `/\A[A-Za-z0-9_]+\z/`（例外 0 件）だった。外部リポジトリの JSON を入力にする以上、改行・空白・制御文字を含むノード名は厳格に拒否すべきである。
4. **ブランチ実行での失敗と同一ジョブ共有の脆さ**
   - `git checkout main` を前提としているが、feature ブランチから `workflow_dispatch` を実行した場合、`actions/checkout@v4` の既定 `fetch-depth: 1` ではローカル `main` ブランチが存在せず失敗する。
   - また Faveod bump ステップと同一ジョブで作業ツリーを共有しており、`append_node_map_suggestions.rb` がファイルを変更した後に途中失敗すると dirty な作業ツリーが後続ステップに影響するリスクが残る。
5. **冪等性・境界条件・受け入れ条件の抜け**
   - **空ノード配列**: 引数にノードを 1 つも渡さないと、exit 0 で空の `# NEW in <release> ...:` ヘッダだけ追記する（実測確認済み）。
   - **同日再実行の取りこぼし**: `content.include?("# NEW in #{release}")` でファイル全体をスキップするため、同日に `node_a` を追記した後で `node_b` を渡すと `node_b` が無言で無視される（実測確認済み）。
   - **既知コメント正規表現の制約**: `content.scan(/^#\s+(\S+)\s*(?:=>|\()/)` は行頭 `#` のみ認識するため、インデントされたコメント（`generate_node_map` が生成する形式など）を認識できない。
   - **受け入れ条件の未実装**: #76 が要求する「`workflow_dispatch` with a simulated node-type diff」を行うための `inputs` が無い。またワークフロー内での `bundle exec rake test` 実行も無い（`GITHUB_TOKEN` PR では `ci.yml` が自動実行されないため、構文検証が抜ける）。
6. **`guess_face` のコピー重複**
   - `scripts/append_node_map_suggestions.rb` が `exe/textbringer-tree-sitter` の `guess_face`（28 行）をそのまま複製しており、片方だけ更新されると乖離する。

---

## 4. 推奨アーキテクチャ設計

### 4.1 ワークフロー構成: PR #83 と分離し、ジョブを分割する

`.github/workflows/sync-upstream.yml` を以下の 2 つの独立ジョブに分割する（#76 では `sync-node-maps` のみ PR 化し、`check-faveod-releases` は現行の Issue 作成のまま残して #71 側で別途対応する）。

- `sync-node-maps`: `permissions: { contents: write, issues: write, pull-requests: write }`
- `check-faveod-releases`: `permissions: { contents: read, issues: write }`（#71 対応時に独立変更）

ジョブ分離により、以下が一挙に解消される:

- PR #83 のマージを待たずに `main` ベースで #76 を単独リリースできる。
- 両ジョブが独立したチェックアウトを持つため、ブランチ切替や dirty tree が相互に干渉しない。
- Actions UI でどちらが成功・失敗したか一目で分かる。

### 4.2 ブランチ運用・既存 PR 保護（`git push -f` の廃止）

固定ブランチ `auto/node-map-sync` を使いつつ、**`git push -f` を一切使わない**設計にする。候補は次の 2 案がある。

| 案 | open PR があるときの挙動 | メリット | デメリット |
| --- | --- | --- | --- |
| **案 A（推奨）: 既存ブランチへの追補（非 force-push）** | `gh pr list --head auto/node-map-sync --state open` で open PR があれば `git fetch origin auto/node-map-sync` して**そのブランチ上で**差分判定・新規分だけ追加コミットし、通常 `git push`（fast-forward のみ）。差分 0 なら何もしない。push 競合・失敗時は PR コメントまたは Issue にフォールバック | 人間のコミットを絶対に消さない。翌週以降に同じ提案で重複コミットしない。新たな言語の差分が出たら同一 PR に安全に追記される | 既存ブランチが `main` から大きく乖離した場合は人間側で rebase が必要（通常運用では許容範囲） |
| 案 B: open PR 存在時はコメント追記のみ | open PR があればブランチへは一切 push せず、追加差分があるときだけ PR コメントに追記 | 実装が最も単純で人間の作業ブランチに一切触らない | 後発の差分は PR diff に入らず、人間がコメントから手動転記する手間が残る |

open PR が**存在しない**場合:

- リモートに過去（クローズ・マージ済み）の `auto/node-map-sync` ブランチが残っていると通常 push が non-fast-forward で拒否されるため、PR マージ時の自動ブランチ削除を使うか、open PR が 0 件のときだけリモートブランチを削除してから新規作成する（open PR が無いことを確認済みなので、レビュー中コミットを消す恐れがない）。
- ベースブランチの参照はハードコードの `git checkout main` ではなく、`default_branch`（`github.event.repository.default_branch`）または `workflow_dispatch` 実行時の現在ブランチを使い、feature ブランチからのテスト実行でも壊れないようにする。

### 4.3 スクリプト設計・入力検証・`guess_face` 共通化

1. **共通モジュールの抽出**:
   - `exe/textbringer-tree-sitter` の `guess_face` を `lib/textbringer/tree_sitter/face_guesser.rb`（例: `Textbringer::TreeSitter::FaceGuesser.guess(node_name)`）へ移し、CLI と `scripts/append_node_map_suggestions.rb` の双方から `require` する。
2. **厳格な入力検証**:
   - ノード名は `/\A[A-Za-z0-9_?!-]+\z/`（改行・空白・制御文字・非 ASCII を拒否）で検証し、不正値が 1 つでも含まれたら非ゼロ終了して Issue フォールバックへ落とす（`ruby.rb` に `defined?` があるため `?` を許容、実測上 17 言語の named leaf はすべて `[A-Za-z0-9_]+`）。
   - ノード配列が空の場合はファイル変更せず正常終了（exit 0、ヘッダも書かない）。
3. **ノード単位の冪等性**:
   - ファイル内の既存ノードを `%i[...]` 定義済みノード ＋ コメント提案済みノード（インデント有無を問わず `/^\s*#\s+([A-Za-z0-9_?!-]+)\s*(?:=>|\()/`）の和集合として抽出する。
   - 渡された `new_nodes` から既知ノードを除外し、残りが空ならファイルを変更しない（同日再実行でも新規ノードだけ安全に追加できる）。
   - 提案のフォーマットは以下で統一し、人間が「意図的にマップしない」と判断したノードは `#   <node> (ignored)` として残せば次回以降も再提案されない運用が可能:
     ```ruby
     # NEW in auto-2026-12-31 (auto-suggested, review before enabling):
     #   documentation_comment => :comment
     #   directive_kind (unmapped)
     ```
4. **push 前の自己検証（CI 未発火対策）**:
   - `sync-node-maps` ジョブ内で `bundle install`（またはキャッシュ付き `ruby/setup-ruby` `bundler-cache: true`）を有効にし、追記後に `bundle exec rake test` を実行してからコミット・push する。
   - これにより `GITHUB_TOKEN` PR で `ci.yml` が起動しなくても、追記したコメントが Ruby 構文・ランタイム NodeMap・既存テストを壊していないことを保証できる。

### 4.4 `workflow_dispatch` 模擬差分・ドライラン入力

#76 の受け入れ条件（「`workflow_dispatch` with a simulated node-type diff produces a PR touching only the affected node map files」）を本番ファイルや外部リポジトリを汚さずに検証できるよう、`workflow_dispatch` に任意入力を設ける設計を推奨する。

```yaml
on:
  schedule:
    - cron: '0 0 * * 1'
  workflow_dispatch:
    inputs:
      dry_run:
        description: 'Run detection and append locally without pushing or opening PR/Issue'
        type: boolean
        default: false
      simulate_lang:
        description: 'Optional: language name to simulate a new node type diff (e.g. ruby)'
        type: string
        default: ''
      simulate_nodes:
        description: 'Optional: comma-separated fake node types to inject for simulate_lang'
        type: string
        default: ''
```

- `simulate_lang` / `simulate_nodes` が指定された場合は上流フェッチをスキップ（または対象言語に模擬ノードを注入）して `git diff` とテスト結果を確認できる。
- `dry_run: true` の場合は push・PR 作成・Issue 作成を行わず、ログと `git diff` のみ出力する。
- 入力値はすべて `env:` 経由で渡し、`${{ inputs.* }}` のシェル直接展開は行わない。

### 4.5 段階導入ロードマップ（`GRAMMAR_REPOS` 修正の切り離し）

現行 `sync-upstream.yml` の 404 言語（4 言語）と未登録言語（4 言語）を PR 自動化と同時に有効化すると、初回 PR だけで 300 行超のコメント（うち `cobol` が 269 件）が吐き出されてレビュー不能になる。以下のように段階を分けるのが現実的である。

1. **Phase 1（#76 本体・最小安全版）**:
   - 現行稼働中の 13 言語を対象に、ジョブ分離・非 `push -f`・入力検証・`FaceGuesser` 共通化・ジョブ内 `rake test`・`workflow_dispatch` 模擬入力を備えた実装を `main` ベースで導入する（PR #92 は閉じるか `main` ベースへ作り直す）。
   - `Sync Upstream Grammars` ワークフローを GitHub Actions 上で再有効化し、`workflow_dispatch`（`dry_run: true` → 実模擬 PR → クローズ）で #76 の受け入れ条件を確認する。
2. **Phase 2（`GRAMMAR_REPOS` の整備・別 PR）**:
   - 404 の 4 言語のうち、差分が小さい `php`（`php/src/node-types.json`、22 件）・`groovy`（`murtaza64/tree-sitter-groovy`、11 件）・`haml`（`vitallium/tree-sitter-haml`、22 件）の参照先を修正する。
   - `csharp` の参照先を本家 `tree-sitter/tree-sitter-c-sharp` のままにするか、Faveod `parsers.toml` の実体（`stackmystack/tree-sitter-c-sharp`）へ合わせるかを決める（Faveod 配布バイナリと整合させるなら `stackmystack`、将来の本家追従を重視するなら `tree-sitter` 本家）。
   - `cobol`（`yutaro-sakamoto/tree-sitter-cobol`、269 件）および未登録 4 言語（`crystal` 12 件・`elixir` 5 件・`sql` 27 件・`swift` 38 件）は、既存 NodeMap の棚卸しと併せて段階的に `GRAMMAR_REPOS` へ追加する。
3. **Phase 3（将来の拡張・任意）**:
   - `NodeMapValidatorTest` の対象言語拡大や、PR レビューの実績を踏まえた `FaceGuesser` の精度改善（`:builtin` / `:property` 対応等）。

---

## 5. 検証したこと・未検証事項

### 検証したこと

- `bundle exec rake test`（本ブランチ、Ruby 4.0.10）: 145 runs, 834 assertions, 0 failures, 0 errors, 0 skips。
- `git merge-tree --write-tree origin/main origin/feat/node-map-sync-pr`: コンフリクトなし（exit 0）。仮想マージツリーを `Dir.mktmpdir` へ展開して `bundle exec rake test` を実行し、154 runs, 891 assertions, 0 failures, 0 errors, 0 skips を確認。
- 仮想マージツリー上の `scripts/append_node_map_suggestions.rb` に対する境界条件・安全性実測:
  - 空ノード引数で空ヘッダのみ追記されることを確認。
  - 改行を含むノード名 `"evil\nputs :UNCOMMENTED_CODE"` で `#` なしの Ruby 行 `puts :UNCOMMENTED_CODE => :comment` が書き出されることを確認。
  - 同日 2 回目実行で新規ノード `node_b` がスキップされることを確認。
- `lib/textbringer/tree_sitter/node_maps/*.rb` 全 21 ファイルの形式走査（`%i[...]` 統一、`=>`・配列リテラル 0 件、末尾改行あり、PR #92 正規表現との誤一致 0 件）。
- 2026-12-31 時点の全 21 言語に対する上流 `node-types.json` 読み取りドライランおよび `Faveod/tree-sitter-parsers` の `parsers.toml` 照合:
  - 現行 17 言語のうち 12 言語が差分 0、`csharp` が 5 件、`php` / `cobol` / `groovy` / `haml` の 4 言語が 404 失敗（実ラン `37258222232` のログとも完全一致）。
  - 17 言語すべての実 named leaf node 名が `/\A[A-Za-z0-9_]+\z/` に収まることを確認。
- ローカル `~/.textbringer/parsers/darwin-arm64/libtree-sitter-csharp.dylib` を `TreeSitter::Language.load("c_sharp", path)` でロードし、上流 `tree-sitter-c-sharp` 検出の 5 ノードおよび `stackmystack` の 1 ノードがいずれも未存在であることを確認。
- `TextbringerTreeSitterCLI.guess_face` を #61（`c291d52`）の 22 ノードおよび C# 5 ノードに対して実行し、0/22 一致・2 誤分類・20 未分類を実測。
- GitHub API / `gh` CLI（読み取り専用）による確認:
  - `repos/yancya/textbringer-tree-sitter/actions/permissions/workflow`: `default_workflow_permissions: "read"`, `can_approve_pull_request_reviews: true`。
  - PR #66（`auto/update-ruby-versions`、`app/github-actions` 作成）の `statusCheckRollup: []` を確認。
  - `gh workflow list --all` で `Sync Upstream Grammars` が `disabled_inactivity` であることを確認。
- `Gem::Specification.load("textbringer-tree-sitter.gemspec").files` に `docs/` が含まれないことを確認（変更後に再確認）。

### 未検証事項

- GitHub Actions 上での `sync-upstream.yml` の実際の `workflow_dispatch` 実行（本番ワークフロー変更・実行禁止のため未実施）。
- `bundle exec rubocop`（`Gemfile` / `gemspec` に含まれていないため未実行）。
- Linux（`.so`）環境でのパーサーロード検証。
