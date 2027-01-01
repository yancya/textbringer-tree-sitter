# Faveod の更新を PR で受け取る（#71）

**条件付き採用可。** 週次検知で配布版を参照する4ファイルだけを更新し、レビュー用 PR を開く。通常の通知は PR に集約し、作成に失敗したときだけ issue を使う。マージは人が判断する。

## 現行の検知と通知

[main の調査時点](https://github.com/yancya/textbringer-tree-sitter/blob/2eb4c04/.github/workflows/sync-upstream.yml#L163-L224) では毎週月曜 9 時（日本時間）と手動実行で、同一ジョブ内の NodeMap 調査に続いて Faveod の releases/latest から tag_name を取得する。CURRENT は v5.5 固定。文字列が一致すれば終了し、不一致なら旧版でも通知候補になる。

通知先は open かつ upstream-sync ラベル付きの一覧の先頭ページから、件名に固定の接頭辞を含むものを探す。版を区別せず、既存なら何もしない。なければ upstream-sync と dependencies を付けて起票する。別の版の issue が次の通知を抑えることがある。前段の新規ノード検知は既存 issue にコメントする独立した用途なので維持する。

## 決めたいこと

1. **#71 の「4ファイル」の内訳を変更する。** [過去の更新](https://github.com/yancya/textbringer-tree-sitter/commit/a25be1d) の CURRENT を CLI に入れ替える。初回の実装で CURRENT を廃止し、extconf の代入行をテキストとして読む。インストール処理を伴うため require しない。
2. **標準の GITHUB_TOKEN と手動の CI 承認を使う。** 自動生成する差分から workflow を外し、追加の認証情報を持たない。完全無人の CI 起動が必要になったら GitHub App を再検討する。

| 自動更新するファイル | 定数・変数 | main | 用途 |
| --- | --- | --- | --- |
| `ext/textbringer_tree_sitter/extconf.rb` | FAVEOD_VERSION | v5.5 | gem インストール時、比較基準 |
| `scripts/build_parsers.sh` | FAVEOD_VERSION | v5.5 | ビルド |
| `scripts/download_parsers.sh` | RELEASE_VERSION | v5.5 | ダウンロード |
| `exe/textbringer-tree-sitter` | FAVEOD_VERSION | v5.0 | CLI の get と get-all |

[実装 PR #83](https://github.com/yancya/textbringer-tree-sitter/pull/83) の c312718 は CLI を対象に追加済み。生成差分は workflow を含む5ファイルで、既定のトークンでの workflow 更新、タグの直接展開、PR 照会前の強制 push が残る。実装時は同 PR に修正を集約する。#92 は #83 をベースに同じ workflow を編集するため、NodeMap 側との境界も確認する。

## 移行後の処理

1. Faveod の検知を NodeMap から別ジョブに分ける。定期・手動とも既定ブランチを基準にし、同じ concurrency group で直列化する。検知は読み取り専用。API の成功とタグの形式（v に続く数字2〜3組をドットで区切る）を出力前に検証し、Ruby の Gem::Version で数値比較する。同版は無操作、旧版は警告して終了。取得失敗や形式不正はジョブを失敗させる。外部値はシェルや github-script のソースに埋め込まず環境変数で渡す。
2. 新版なら linux-x64 と macos-arm64 の tar.gz が release にあることを確認する。Ruby で表の各代入がちょうど1件あることを全件検証してから書き換える。初回の CLI の遅れは許容し、更新後に4値の一致と対象外差分ゼロを確認する。空差分なら終了する。書き込みジョブでは配布バイナリを実行しない。
3. PR 作成ジョブだけに contents と pull-requests の write を与える。自リポジトリの head `auto/faveod-<tag>` と base main で全状態の PR を照会する。open なら URL を返す。却下済みなら自動で再提案せず、マージ済みなら main を再確認する。新規の場合だけ対象4パスを明示して commit し、通常の push 後に PR を開く。本文には新旧版、配布元、実行ログ、CI 承認手順を載せる。
4. push 済みで PR がなければ、既存ブランチのツリーが今回の生成結果と一致するときだけ PR 作成を再試行する。相違時は上書きしない。競合や API タイムアウト時は再照会し、作成済みの PR を重複通知しない。
5. 新版確定後の生成・push・PR 作成失敗は issues: write の別ジョブで通知する。版別の固定マーカーで全ページを検索し、PR を除いた open issue を1件だけ作成または更新する。失敗箇所と実行 URL を残し、通知成功でも元の失敗は保持する。切り戻すときは Faveod の通知先を従来の issue に戻し、既存 PR やブランチは保全する。

## 検証と導入条件

調査時に Actions の PR 作成許可は有効だった。[GitHub の起動条件](https://docs.github.com/en/actions/concepts/security/github_token#when-github_token-triggers-workflow-runs) により、標準トークンで開いた PR の CI は書き込み権限者が承認する。現行 CI は Ubuntu の Ruby 3.3、3.4、4.0 で rake test を実行する。parser 不在時にスキップするテストがあるため、候補版の Ruby parser を空の配置先に取得し、ロードと短いコードの解析を必須にする。これは書き込み権限のない CI で行う。

**設計時（#102）に確認した範囲**　main の YAML を解析し、[v5.6 の配布一覧](https://github.com/Faveod/tree-sitter-parsers/releases/tag/v5.6) で上記2種の tar.gz を確認した。Ruby で表の4ファイルをメモリ上で v5.6 に置換すると各1行だけ変わり、再適用で変更はなかった。配布物の実行、workflow の起動、bot による PR 作成は未検証。

**実装時の受け入れ試験**

- 同版・旧版・不正タグ・API エラー・代入行の欠落や重複・配布物不足をテストし、不正な push がないことを確認する。
- 隔離した検証用リポジトリで手動実行の模擬タグを指定し、対象4行の PR が1件だけ開くこと、再実行で head SHA が変わらないこと、承認後に CI が候補版を解析することを確認する。
- PR 作成失敗を再現し、同版の issue が1件に収まり、復旧後は既存ブランチから PR を開けることを確認する。
- README と CI_PARSER_SETUP.md に更新元、CI の承認方法、失敗時の再実行手順を反映してから定期実行に切り替える。

## 試作と模擬更新ドライラン結果（`main` `f41148b` 基準）

設計メモ作成（#102）後、`main`（`f41148b`）では #83（`bump_faveod_version.sh` と `exe/textbringer-tree-sitter` の `v5.5` 化）、#102（本設計メモ）、#108（`sync-upstream.yml` の `sync-node-maps` / `check-faveod-releases` ジョブ分離）がマージ済みとなった。一方、`.github/workflows/sync-upstream.yml` の `check-faveod-releases` には #83 由来の未解決課題（`CURRENT="v5.5"` 固定、workflow ファイルの `git add` による `GITHUB_TOKEN` push 拒否、タグ値のシェル/JS 直接展開、PR 照会前の `git push -f`、配布アセット未検証）が残っている。

本設計に基づき、`.github/workflows/` を変更せずに PR 自動作成の仕組みをスクリプト層で試作した。

### 試作ファイル

- `scripts/faveod_bump_pr.rb`: Ruby 標準ライブラリのみで以下 4 サブコマンドを実装。
  - `check`: `ext/textbringer_tree_sitter/extconf.rb` から現行版をテキスト読取し、Faveod API（または `--release-json`）の `tag_name` 形式検証・`Gem::Version` 数値比較・`linux-x64` / `macos-arm64` tarball 存在確認を行う。
  - `bump <tag> [--dry-run]`: workflow を除外した対象 4 ファイルのみ、各代入行がちょうど 1 件であることを全件検証してから書き換え、更新後の 4 値一致を確認する。
  - `open-pr [--dry-run]`: `check` → `gh pr list --state all`（open / merged / closed 分岐、fork 除外）→ 4 ファイル限定 commit → 非 force `git push`（既存リモートブランチはツリー SHA 一致時のみ push 省略で PR 作成再試行、不一致時は強制上書きせず中止）→ `gh pr create`（失敗時は再照会でタイムアウト/競合時の作成済み PR を回収）。
  - `notify-failure`: `gh api --paginate` で全ページ検索し PR を除外、版別固定マーカー `<!-- faveod-bump-failure:<tag> -->` で open issue を 1 件に収めて作成またはコメント追記する。
- `scripts/bump_faveod_version.sh`: 対象から `.github/workflows/sync-upstream.yml` を外し、`scripts/faveod_bump_pr.rb bump` へ委譲する形に更新。
- `test/test_bump_faveod_version.rb` / `test/test_faveod_bump_pr.rb`: 単体テストおよびローカル bare リポジトリ + stub `gh` による模擬実行テスト。

### 模擬更新のドライラン結果

1. **実リポジトリに対する読み取り専用ドライラン（`v5.5` → live `v5.6`）**
   - `ruby scripts/faveod_bump_pr.rb check --json`: `extconf.rb` から `v5.5` を読み取り、Faveod `releases/latest` の `v5.6` と `tree-sitter-parsers-5.6-linux-x64.tar.gz` / `tree-sitter-parsers-5.6-macos-arm64.tar.gz` の存在を確認（`action=bump`）。
   - `ruby scripts/faveod_bump_pr.rb open-pr --dry-run`: 既存 PR なし・リモートブランチ `auto/faveod-v5.6` なしを確認し、対象 4 ファイルのみ各 1 行（計 4 行置換）の unified diff と PR タイトル・本文プレビューを出力。`.github/workflows/sync-upstream.yml` は無変更、作業ツリーへの副作用ゼロを確認。
   - `ruby scripts/faveod_bump_pr.rb notify-failure --tag v5.6 --current v5.5 --stage pr-create --dry-run`: 読み取り専用で `<!-- faveod-bump-failure:v5.6 -->` 付き issue 起票計画を確認。
2. **ローカル bare リポジトリ + stub `gh` での自動テスト**
   - `test/test_bump_faveod_version.rb`（5 runs, 55 assertions）と `test/test_faveod_bump_pr.rb`（17 runs, 165 assertions）が全件通過。
   - 検証済みケース: 同版 noop、旧版警告終了、`Gem::Version` 数値比較（`v5.10 > v5.5`）、不正タグ/シェル注入文字列拒否、HTTP 500/不正 JSON エラー、配布アセット欠落、代入行欠落/重複時の無変更失敗、CLI `v5.0` 遅れからの 4 ファイル一括更新、dry-run 無副作用、新規 PR 作成と再実行時の head SHA 不変、closed/merged PR 時の非再提案、push 済み・PR 未作成からのツリー一致復旧とツリー不一致時の上書き拒否、`gh pr create` タイムアウト後の再照会回収、作業ツリー汚れ時の拒否、フォールバック issue のページネーション検索・PR 除外・版別 1 件集約。

### 候補版の解析と失敗からの復旧（#113）

**単独でのマージは保留する。** [現行ジョブ](https://github.com/yancya/textbringer-tree-sitter/blob/f41148b/.github/workflows/sync-upstream.yml#L203-L257) はすでに変更対象の `bump_faveod_version.sh` を呼ぶ。4 ファイル化すると workflow 自体の差分はなくなるが、比較元は v5.5 固定のまま、既存 PR を調べる前に強制 push する経路が残る。現行の手動実行で `dry_run=true` を選ぶと Faveod ジョブ全体がスキップされるため、それだけでは試作の検証にならない。

- 実 API で `check --github-output` の出力（current_release=v5.5、latest_release=v5.6、new_release=true、action=bump）を確認。`open-pr --simulate-tag v5.6 --dry-run` でも対象は同じ 4 ファイル。Actions の既定権限は read、PR 作成・承認の設定は有効で、通知用ラベル upstream-sync と dependencies は存在した。実ジョブの書き込み権限は未検証。
- [v5.6](https://github.com/Faveod/tree-sitter-parsers/releases/tag/v5.6) の tar.gz を取得し、GitHub API の digest と SHA-256 が一致した。macos-arm64 は `3270aef65ae5a6a0b6e9acb77b114d4496a93dd298ec4630355984f0a7d1105b`、linux-x64 は `b9db2c6bb4d36c143fdfbb9a3a09d4170bd1a90098905736da43fbbdc37a9306`。これは今回の手動照合で、試作の check はファイル名だけを検証する。
- 空の配置先を持つ一時コピーで `bash scripts/bump_faveod_version.sh v5.6` → `bash scripts/download_parsers.sh ruby` を実行。macOS arm64 で取得した dylib は上記配布物内のファイルと一致。Ruby 4.0.10、ruby_tree_sitter 2.1.1 で絶対パスを指定してロードし、ABI 15、`def answer; 42; end` の構文木が program → method、has_error? が false であることを確認。Linux は libtree-sitter-ruby.so が ELF x86-64 であることまで確認した。
- ローカル bare リポジトリと模擬 gh を使い、毎回 depth 1 の detached HEAD から開始。push 失敗時は PR 作成を呼ばず、次の試行では push 成功後に PR 作成が失敗した。両方とも非ゼロ終了し、通知は同版の issue 1 件とコメント 1 件に集約。復旧と再実行でリモート SHA は不変、PR は 1 件。関連 22 件・220 assertions、全体 `bundle exec rake test` は 272 件・1730 assertions。いずれも失敗・エラー・スキップ 0。

導入前には隔離環境で手動実行から bot の PR 作成、CI 承認、Linux x64 での候補版ロードと同じ解析までを通す。今回これらの外部操作は行っていない。

### CI でスキップした 39 件の内訳

[CI run 52984297990](https://github.com/yancya/textbringer-tree-sitter/actions/runs/52984297990)（`e9b09f3`）では、Ubuntu の Ruby 3.3、3.4、4.0 がいずれも 272 件・1509 assertions、失敗・エラー 0、スキップ 39 件だった。CI は parser をインストールしない。ログに個々の名前は出ないため、以下は macOS arm64・Ruby 4.0.10 で同じ集計を再現して特定した。

依存 gem を用意し、ユーザーの parser を参照しないようにして実行する。リポジトリ内にも parser バイナリがない状態で比較した。

```sh
HOME="$(mktemp -d)" bundle exec rake test TESTOPTS=-v
```

| コミット | parser | テスト数 | assertions | スキップ |
| --- | --- | ---: | ---: | ---: |
| main `f41148b` | なし | 253 | 1324 | 39 |
| #113 `e9b09f3` | なし | 272 | 1509 | 39 |
| #113 `e9b09f3` | ローカルに導入済み | 272 | 1730 | 0 |
| main `4f011d7`（#117 取り込み後） | なし | 262 | 1328 | 47 |
| #113 に main `4f011d7` をマージ | なし | 281 | 1513 | 47 |
| #113 に main `4f011d7` をマージ | ローカルに導入済み | 281 | 1749 | 0 |

いずれも失敗・エラーは 0 件。main と #113 の `Skipped` 欄をクラス名・メソッド名・理由でソートして照合すると、39 件すべてが一致した。Faveod 関連の 22 件は parser なしでも全件成功した。CI で候補版の動作を保証するには、別途 Linux x64 でのロードと解析が必要になる。

main が `4f011d7` まで進んだ後（#115〜#117）の再照合でも結果は変わらない。スキップは 47 件に増えたが、増えた 8 件はすべて main 側で追加された `InjectionDocsExamplesTest`（parser 依存）で、main 単体とマージ後の一覧は 47 件すべて一致した。テスト隔離の修正（`8f28b8e`）は #117 の `8c31922` と同一パッチのため、マージ後の #113 の差分からは消える。

<details>
<summary>スキップした全メソッドと、最初にスキップを決めた条件</summary>

**`ERBInjectionIntegrationTest`（10 件）**

- `embedded-template parser not installed`
  - `test_additional_delimiters_and_graphql_directive`
  - `test_default_level_3_highlights_erb_ruby_and_html_text_without_property`
  - `test_erb_comment_directive_preserves_comment_body_face`
  - `test_graceful_degradation_when_html_parser_unavailable`
  - `test_html_range_clipping_preserves_highlights_around_embedded_erb`
  - `test_mode_registered_with_erb_or_embedded_template_alias_works`
  - `test_no_injected_highlights_when_injection_disabled`
  - `test_ruby_control_flow_keywords_across_tags_highlight_as_keyword`
  - `test_ruby_line_comment_does_not_swallow_following_erb_tag`
  - `test_split_html_tags_and_attributes_highlight_intact`

**`HeredocInjectionIntegrationTest`（6 件）**

- `ruby parser not installed`
  - `test_interpolated_heredoc_highlights_keywords_after_the_interpolation`
  - `test_no_injected_highlights_when_disabled`
  - `test_offsets_survive_multibyte_text_before_and_inside_the_heredoc`
  - `test_plain_dash_and_quoted_heredocs_highlight_sql_keywords`
  - `test_squiggly_heredoc_highlights_sql_keywords_at_host_offsets`
  - `test_unknown_tag_keeps_the_host_string_face_only`

**`MarkdownIntegrationTest`（4 件）**

- `Markdown parser not installed`
  - `test_markdown_custom_highlight_produces_highlights`
  - `test_markdown_heading_is_highlighted`
  - `test_markdown_mode_can_use_tree_sitter`
  - `test_markdown_parser_available`

**`NodeMapValidatorTest`（10 件）**

- `Parser not available`
  - `test_anonymous_vs_named_nodes`
  - `test_embedded_template_essential_nodes_exist`
  - `test_hcl_essential_nodes_exist`
  - `test_ruby_essential_nodes_exist`
- `Parser not available on this platform`
  - `test_bash_node_map_validity`
  - `test_embedded_template_node_map_validity`
  - `test_hcl_node_map_validity`
  - `test_javascript_node_map_validity`
  - `test_python_node_map_validity`
  - `test_ruby_node_map_validity`

**`PluginIntegrationTest`（7 件）**

- `embedded-template parser not installed`
  - `test_erb_mode_gets_tree_sitter_enabled`
- `Markdown parser not installed`
  - `test_existing_highlight_gets_overridden`
  - `test_existing_mode_without_tree_sitter_gets_enabled`
  - `test_mode_instance_can_highlight_after_setup`
  - `test_multibyte_markdown_highlight`
  - `test_tree_sitter_enabled_on_existing_mode`
  - `test_window_highlight_calls_mode_highlight`

**`TreeSitterAdapterTest`（2 件）**

- `Ruby parser not installed`
  - `test_custom_highlight_uses_byte_offsets_for_multibyte`
- `HTML parser not installed`
  - `test_html_tag_and_attribute_names_are_painted_by_default`

</details>

### 導入時の workflow 接続案（このドラフトでは `.github/workflows/` 未変更）

導入承認後は `.github/workflows/sync-upstream.yml` の `check-faveod-releases` を以下の最小構成に差し替える（外部値はすべて `env:` 経由で渡し、`${{ ... }}` をシェル/JS 本文に展開しない）:

1. `check-faveod-releases`（`permissions: contents: read`、同版の重複実行を防ぐため workflow 全体に concurrency group を設定）: `ruby scripts/faveod_bump_pr.rb check --github-output "$GITHUB_OUTPUT"`
2. `open-faveod-bump-pr`（check が bump のときだけ latest_release を TARGET_TAG に渡す。`permissions: contents: write, pull-requests: write`）: `ruby scripts/faveod_bump_pr.rb open-pr --simulate-tag "$TARGET_TAG"`
3. `notify-faveod-bump-failure`（check と open の両方に依存し、候補確定後の open 失敗時のみ実行。スクリプト取得用に contents: read、通知用に issues: write）: `ruby scripts/faveod_bump_pr.rb notify-failure --tag "$TARGET_TAG" --current "$CURRENT_TAG" --stage open-faveod-bump-pr`
