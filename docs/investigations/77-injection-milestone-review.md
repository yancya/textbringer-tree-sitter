# #77 Language injection: 全体の整合と残ギャップ

- 対象: [#77](https://github.com/yancya/textbringer-tree-sitter/issues/77) と、その子 issue #78〜#82
- 確認日: 2026-12-31（Linux 実パーサー検証および Python NodeMap `except_group_clause` 不整合の調査・修正案を 2027-01-01 に追記。同日、Linux arm64 の実環境で Markdown のテスト分離修正とソースビルドを再検証し、結果と追加修正 2 件を追記）
- 比較した版: `main`（`f41148b`、`version.rb` は 3.2.0）、タグ `v3.1.0`、[PR #110](https://github.com/yancya/textbringer-tree-sitter/pull/110)（`61d67de`）
- 性質: 照合の記録とテスト補強、および Linux 検証で見つかった `PYTHON` NodeMap の廃止ノード削除（ハイライト挙動の変化なし）。issue の起票、タグ、リリースはしていない。

検証に使ったスクリプトと入力は [77-verify/](77-verify/) にある。

## rebase 後の差分（main `4f011d7`）

以下は調査当時の記録で、検証に使ったコミット番号は rebase 前のもの。ガイドと CLI の `pathname` 読み込みは #115、バージョン 3.2.1 への更新は #116、Markdown のテスト分離は #117 で main に入った。#114 では CLI の回帰テストを残し、重複する修正は除いた。Python NodeMap の修正と Faveod のソースビルド対応は引き続き #114 に含む。

rebase 後の先頭を Linux arm64 の実環境（同じコンテナ構成、Debian 13、Ruby 3.4.13）でもう一度通した（2027-01-01）。

- 空の HOME: 286 runs, 1439 assertions, 0 failures, 0 errors, 47 skips。
- `get-all` と `get hcl` / `sql` / `markdown` が終了値 0、`doctor --strict` は `Result: OK`。
- 19 言語の実パーサー: seed 45046・1・3 とも 286 runs, 1679 assertions, 0 failures, 0 errors, 0 skips。macOS arm64（Ruby 4.0.10）も同数。
- #115 が `main` に足した `test_cli_loads_tree_sitter_without_bundler` は、`bundle exec` の下では効いていなかった。子プロセスの `RUBYOPT` だけを消していたが、`bundle exec` は `BUNDLER_SETUP` も設定し、RubyGems がそれを見て Bundler を読み込むので、子プロセスでも `pathname` が読まれる。Linux arm64 で CLI の `require "pathname"` を消してもこのテストは通った。`BUNDLER_SETUP` も消すようにすると `NoMethodError` で落ち、`require` を戻すと通る。テストの 1 行だけを直した（製品コードの変更なし）。

## 調査時点の結論

S1〜S4 は実装もマージも済んでいて、#77 の設計と食い違う点は無い。
残るのは S5（#82）だけで、中身は「#110 のマージ」と「v3.2.0 のタグ」の 2 つである。

リリースを止める不具合は見つからなかった。
ただし見た目の不具合が 2 つ残っていて、どちらも issue になっていない（後述の B1 と B2）。
#110 は書かれたあとに `main` が進んだので、記述が 5 か所古い（後述の A）。

設計メモの PR（#97〜#100）を書いた時点では S1〜S4 は未マージだったが、同じ日のうちに全部入った。

| 段 | issue | 取り込んだ PR | 状態 |
| --- | --- | --- | --- |
| S1 エンジン | #78 | #98（#86 の載せ直し） | closed。3.1.0 で公開済み |
| S2 heredoc | #79 | #98（#87 の載せ直し） | closed。3.1.0 で公開済み |
| S3 ERB | #80 | #104（#89 の置き換え） | closed。`main` にあり未リリース |
| S4 キャッシュ | #81 | #107（#91 の置き換え） | closed。`main` にあり未リリース |
| S5 文書とリリース | #82 | #110（draft） | open。`version.rb` は #109 で 3.2.0 に上げてある。タグ `v3.2.0` は無い |

旧 PR の #86、#87、#89、#91 と、S1 の補完だった #97 は、どれもマージせず close されている。
#97 の中身（パーサー欠落時のデバッグログ、バイト境界の回帰テスト）は `main` に入っている。
`test_missing_parser_logs_once_per_mode_only_in_debug_mode` と `test_highlight_preserves_host_and_uses_byte_offsets_before_and_inside_content` がそれである。

## #77 の設計と `main` の照合

| #77 の項目 | `main` | 補足 |
| --- | --- | --- |
| `InjectionMaps` レジストリ | 一致 | 同梱と利用者登録の 2 層。利用者の規則は同じ `node_type` の同梱規則を置き換える |
| エントリの形（`node_type` / `content` / `language`） | 拡張 | `combine`（`:ranges` / `:join_newline`）が増えた。ERB のために追加 |
| heredoc の言語は `heredoc_end` から決める | 一致 | 識別子の形をした tag だけを受ける |
| パーサーが無ければ黙って飛ばす | 一致 | デバッグ時だけ、モードと言語ごとに 1 回ログを出す |
| 内容ノードを切り出して解析する | 拡張 | 式展開は同じ長さの `x` で埋めて 1 本にする。ERB は全体を 1 本にまとめて解析する |
| `visit_node` と NodeMap を再利用する | 一部相違 | heredoc の経路は `visit_node`、ERB の経路は葉だけを歩く。B2 の原因 |
| 深さ 1 | 一致 | |
| `CONFIG[:tree_sitter_injection]`（既定 `true`） | 一致 | |
| ERB は `content` → html、`code` → ruby | 一致 | `graphql_directive` は対象外にしてある |

対象外としていた 3 点（HTML の `<script>` / `<style>`、再帰、`injections.scm`）は、どれも手を付けていない。

## 受け入れ条件の照合

### #77（マイルストーン）

| 条件 | 状態 | 根拠 |
| --- | --- | --- |
| 子 issue が 5 つとも closed | 未達 | #82 が open |
| `<<~SQL` と `.html.erb` が `txtb` で色付く | 達成 | 今回、本物の `txtb` を pty で起動して確認した。これまでの PR はどれも未確認としていた |
| `CONFIG[:tree_sitter_injection] = false` で挙動が変わらない | 達成 | `txtb` で heredoc 全体が文字列の色に戻ることを確認した |
| v2.1.0 を RubyGems に出す | 読み替えが要る | 2.1.0 はもう出せない。3.2.0 になる（#110 の判断 1） |

### 子 issue で、条件の文面どおりではない点

- **#81「再解析ゼロをカウンターかフックで検査する」。**
  カウンターは実装していない。
  テストは偽パーサーの呼び出し回数を数えていて、検査の中身は同じである。
- **#81「変更が無ければ再解析しない」。**
  保証は、異なる内容が 64 件まで、かつ合計 4 MiB までの範囲に限る。
  #100 がこの前提を明記していて、実測でも 300 件では毎回 300 件を解析し直した。
- **#80「既定の設定で HTML のタグ名に色が付く」。**
  実装は満たしているが、縛るテストが無かった。
  既定レベルのテストは #95 より前の前提のまま、タグ名を見ていなかった。
  この PR でタグ名の検査を足した。

## 設計メモの推奨は採られたか

| PR | 推奨 | 結果 |
| --- | --- | --- |
| #97 | 欠落ログはモードと言語ごとに初回だけ | 採用 |
| #98 | S1 と S2 はこの PR で入れる | 採用 |
| #98 | 式展開は `x` で埋める | 採用。HTML と JSON での確認は未実施のままだった（B2 で実測した） |
| #98 | 利用者の規則が同梱の規則を置き換える | 採用 |
| #98 | 閉じ tag の色抜けは許容し、別 issue にする | 許容はした。**issue は未起票**（B1） |
| #99 | HTML は `included_ranges=`、Ruby は改行連結 | 採用 |
| #99 | #95 を先に入れる | 採用 |
| #99 | `comment_directive` を外し、別名と C シンボル名をそろえる | 採用 |
| #99 | 非 HTML の ERB と `.rhtml` は別 issue にする | 対象外にはした。**issue は未起票**（D） |
| #100 | プロセス全体で 64 件を共有する | 採用。4 MiB の上限も足してあり、メモが挙げた「総量に上限が無い」は解消した |
| #100 | CI の合否は解析回数で見る。時間は参考値 | 採用 |

設計メモ 3 本（`79-ruby-heredoc-injection.md`、`80-erb-injection-design.md`、`docs/injection-s4.md`）は、マージ前の状態を前提に書かれている。
本文中の「未実装」「open」は当時の話で、今の状態はこの文書の表が正しい。

## 残ギャップ

### A. #110 の古い記述

#110 は `c6b80ae` を基準に書かれている。
そのあと #107、#108、#109、#111 が入った。
`main` との競合は無く、#110 が足したテスト 7 件は今の `main` でも通る。
直すのは次の 5 か所で、どれも #110 のブランチ側で直すのがよい。

| 場所 | 今の記述 | 直し方 |
| --- | --- | --- |
| PR 本文の判断 1 | 次のバージョンを決める | #109 が `version.rb` を 3.2.0 に上げたので決着済み。残るのは #82 と #77 の `v2.1.0` の書き換えだけ |
| PR 本文の判断 2 | #107 を待つか | #107 はマージ済み、#91 は close 済み。項目ごと消せる |
| `82-…checklist.md` の整合表 | `version.rb` は 3.1.0、S4 は未マージ | 3.2.0、マージ済み |
| 同チェックリストの 1 と 3 | #107 のマージ、#91 の close、bump の PR | 済みにする |
| リリースノートの下書き | Fixes が 1 項目 | #111 の修正を足す。`get embedded-template` のあと、生成された NodeMap が同梱のものを上書きしていた |

ガイド（`docs/language-injection.md`）の Limits には、B1 と D の非 HTML の ERB を 1 行ずつ足すとよい。
どちらも利用者が最初に気づく見た目である。

`compatibility-check.yml` の停止と `changelog_uri` は #110 が判断点に挙げていて、今も同じ状態である。

### B. 見た目の不具合（実測）

**B1. heredoc の閉じ tag が無色になる。**

```ruby
q = <<~SQL
  SELECT name FROM users WHERE id = 1
SQL        # ← 無色。開き側の <<~SQL は文字列の色
```

本物の `txtb` でも再現した。
注入したトークンの終わりで色が切れ、ホスト側は「親の文字列がまだ塗っている」とみなして閉じ tag を塗り直さない。
heredoc が式展開で終わる場合（`... FROM #{t}`）は、ホスト側が展開を塗ったあとなので閉じ tag に色が付く。
つまり同じファイルの中で、閉じ tag に色が付く heredoc と付かない heredoc が混ざる。
#98 が既知の制限として受け入れたものだが、追う issue が無い。

**B2. heredoc の中の HTML と JSON は、ERB より粗い。**

| 入力 | 実際の色 |
| --- | --- |
| heredoc の `<p class="x">` | `<p class=` がまとめてプロパティの色。記号に色がにじむ |
| ERB の `<p class="x">` | `p` と `class` だけがプロパティの色 |
| heredoc の `<p class="#{c}">` | `p` と `class` が無色。式展開に触れたノードを丸ごと落とすため |
| heredoc の `{"a": true}` | `{` がプロパティの色。`true` と `null` は無色（NodeMap がレベル 4 の `builtin` に置いている） |

heredoc の経路は入れ物のノードも塗り、ERB の経路は葉だけを塗る。
#104 が ERB で葉だけに切り替えた理由が、heredoc 側にもそのまま当てはまる。
SQL は入れ物をほとんど NodeMap に持たないので目立たない。

**B3. キャッシュの効きは小さい。**

| 入力 | キャッシュ空 | キャッシュあり | 注入を無効 |
| --- | --- | --- | --- |
| 異なる heredoc 50 件（2.6 KB） | 2.71 ms | 2.61 ms | 0.65 ms |
| 異なる heredoc 300 件（16.7 KB） | 16.88 ms | 17.19 ms | 4.45 ms |
| ERB 300 行（15.9 KB） | 23.16 ms | 20.89 ms | 9.13 ms |

15 回の中央値、macOS arm64。
解析を省いても差は 1 割に届かず、時間の大半は木を歩いて塗るところにある。
#107 も同じことを書いている。
不具合ではないが、#77 の「安くする」という狙いに対しては、歩く範囲を画面に見えている部分に絞るほうが効く。

### C. 検証の土台

- **CI は実パーサーを入れない。**
  `ci.yml` は `bundle exec rake test` だけを実行するので、heredoc と ERB の結合テストは CI では全部 skip になる。
  注入の回帰のうち CI が拾えるのは、偽パーサーで書いた部分だけである。
  手順は `CI_PARSER_SETUP.md` にあるが、`ci.yml` には入っていない。
- **Faveod v5.5 の `tree-sitter-python`（0.25.0）と `PYTHON` NodeMap の不整合（#77 外の既存問題 → 本 PR に修正案を反映）。**
  - **現象:** Linux x64（および macOS arm64 クリーン取得）で Faveod v5.5 を取得して全件テストを走らせると、`NodeMapValidatorTest#test_python_node_map_validity` が `except_group_clause` 不在で 1 件失敗していた。
  - **原因:** 上流 `tree-sitter/tree-sitter-python` v0.25.0（2025-09-11、commit `29e3bc2` "refactor!: simplify exceptions"）で `except_group_clause`（および匿名トークン `except*`）が削除され、`except_clause`（`'except', optional('*'), ...`）に統合された。Faveod では `v4.11` まで `python = "0.23.6"`（ABI 14）、`v5.0`（2026-02-23、`176df8b`）以降 `v5.5` まで `python = "0.25.0"`（ABI 15）を同梱している。`except_group_clause` は #50（`34e1b5a`、2026-02-12）で `PYTHON_FEATURES[:property]` に一括追加されたコンテナノードだったが、(1) `ci.yml` に実パーサーが無い、(2) `sync-upstream.yml` は追加された葉ノードのみ検出し削除ノードを検出しない、(3) macOS ローカルに Faveod v4.11 時の旧キャッシュ（`0.23.6`）が残っていた、の 3 条件が重なり未検出のまま残っていた。
  - **修正方針と影響:** `lib/textbringer/tree_sitter/node_maps/python.rb` の `PYTHON_FEATURES[:property]` から `except_group_clause` を削除し、`test/textbringer/tree_sitter/test_node_maps.rb` に回帰テストを追加した。`except_group_clause` は親 `try_statement` と同じ `:property` のコンテナノードだったため、`visit_node` の重複抑止により旧パーサー（`0.23.6`）でも元から yield されておらず、`except* ValueError as e:` のハイライトシミュレーション（`painted_faces` 相当）は旧（`0.23.6`）・新（`0.25.0`）の双方で削除前後と完全一致する（なお `0.25.0` では `except` が `:keyword` トークンとして独立するため、`except*` の `except` にキーワード色が付く）。
  - **補足（他言語・範囲外）:** Faveod v5.5 の全 prebuilt パーサーで同梱 NodeMap を点検したところ、`NodeMapValidatorTest` 対象の 6 言語（`ruby` / `hcl` / `bash` / `python` / `javascript` / `embedded-template`）で無効ノードを持っていたのは `python` のみ（`html`・`json` も 0 件）。一方 `NodeMapValidatorTest` 対象外の言語（`c`, `c-sharp`, `cobol`, `groovy`, `haml`, `java`, `pascal`, `php`, `rust`）には別途既存の無効ノード定義が残っているため、今回の修正範囲からは外した。
- **Markdown のカスタム NodeMap が後続テストに残る問題（#77 外、本 PR で修正）。**
  - `MarkdownIntegrationTest` と `PluginIntegrationTest` は各テストの開始時に登録を消す。各クラスの最後のテストが `:markdown` を登録し、次に登録を消す前に `TestLanguageConfig` が走ると、CLI の `get markdown` は `NodeMaps.available_languages` を見てマップ生成を省く。HOME を切り替えてもプロセス内の登録は残る。
  - 修正前の `8789396` で `bundle exec rake test TESTOPTS='--seed=45046 -v'` を実行すると、macOS arm64 では最後の登録元は `PluginIntegrationTest`。生成失敗を模擬する `test_get_exits_with_failure_when_map_generation_fails` は終了値が 1 から 0 になり、`test_get_preserves_edited_node_map_until_explicit_regeneration` は未生成の `markdown.rb` を読んで `ENOENT` になる。
  - パーサーなしでも次のコマンドで登録元ごとに再現できる。実行順は seed と読み込むテストに依存するため、`-v` で登録が先に走ることを確認する。

    ```sh
    for suite in markdown plugin; do
      bundle exec ruby -Ilib:test -rtest_language_config -rtextbringer/test_${suite}_integration \
        -e '' -- -v --seed=3 -n '/test_user_node_map_|test_get_exits_with_failure_when_map_generation_fails|test_get_preserves_edited/'
    done
    ```

  - 両クラスの `teardown` で `NodeMaps.clear_custom_maps` を呼び、登録した側で片付ける。CLI と `TestLanguageConfig` は変更しない。macOS arm64（Ruby 4.0.10）で上記の各 3 件は修正前の 1 failure / 1 error から全件成功。実パーサーありの全件テストは seed 45046・1・3 で各 254 件成功、skip なし。空の HOME では seed 45046 で 254 件中 39 件 skip、失敗なし。Linux arm64 の実環境（コンテナ、Debian 13、Ruby 3.4.13）でも、修正前の `8789396` は seed 45046 で同じ 1 failure / 1 error、`1ee7961` は seed 45046・1・3 で各 254 件成功、skip なし。上の登録元別コマンドも `markdown`・`plugin` の両方で 1 failure / 1 error から全件成功に変わった。
- **Faveod は `linux-arm64` 向け tarball を配布していない（#77 外の既存問題 → 本 PR に修正案を反映）。**
  - **現象:** Linux arm64 では `get-all` と `get ruby` などが `404 Not Found` の 1 行だけで失敗する。`gem install` も既定の 5 パーサーを入れられず、同じ 404 を出して成功扱いで終わる。次に何をすればよいかは出ない。
  - **原因:** Faveod の `cd.yml` はビルド対象を `linux-x64` と `macos-arm64` の 2 つに固定している。リリースの添付物は `v4.9`・`v4.11`・`v5.0`・`v5.5`・`v5.6` のどれも同じ 2 つで、`linux-arm64` は過去にも出ていない。`Platform.faveod_platform` は `macos-x64` も返すが、これも配布されていないので Intel Mac でも同じ 404 になる。上流に arm64 を求める issue や PR は無い。
  - **ソースからは作れる。** Faveod は各リリースに `parsers.toml`（ビルドに使う `tsdl` の設定）を添付していて、16 言語それぞれのリポジトリと ref が書いてある。`bash = "0.23.3"` の形は `tree-sitter/tree-sitter-bash` のタグ `v0.23.3`、`{ from = ..., ref = ... }` の形はそのリポジトリのコミットを指す。16 言語とも `src/parser.c` がコミット済みで、スキャナは C だけである。`php` だけ文法が `php/` の下にある。つまり `hcl` などと同じ `cc -shared` でビルドできる。
  - **修正案:** prebuilt の無いプラットフォームでは tarball を取りに行かず、`parsers.toml` を読んで同じ ref からビルドする（`get <lang>` と `get-all`）。`FAVEOD_VERSION` に対応する `parsers.toml` を実行時に取るので、バージョンを上げても ref の表を手で直す必要は無い。`gem install`（`extconf.rb`）はビルドせず、`get-all` を案内して終わる。`doctor` はプラットフォームの行に prebuilt が無いことを 1 行足す。prebuilt のあるプラットフォームの動きは変えていない。
  - **採らなかった案:** (1) 案内だけ出して手作業に任せる。利用者は 16 個のリポジトリと ref を自分で調べることになる。(2) `tsdl` を入れさせる。`tsdl` は `linux-arm64` のバイナリを配っているが、依存が 1 つ増え、出力ファイル名（`libtree-sitter-c-sharp`）がエディタの読む名前（`csharp`）と合わない。(3) このリポジトリで arm64 の tarball を作って配る。配布物の管理が増える。(4) ref の表を gem に持つ。`bump_faveod_version.sh` の書き換え対象が増える。
  - **Linux arm64 の実環境で通した（2027-01-01）。** `get ruby`・`get-all`・`doctor --strict`・`gem install` の案内・本物の `txtb` まで確認できた。数字は「検証したこと」にある。ただし実環境でしか出ない問題が 2 つ見つかり、どちらもこの PR で直した。
    - **`TestLanguageConfig` の 1 件が prebuilt のあるプラットフォームを前提にしていた（`1493778`）。** `test_get_all_reports_installation_and_checksum_and_extraction_failures` は tarball のダウンロードを差し替えて `get-all` を呼ぶ。Linux arm64 では `get-all` がソースビルドへ進むので差し替えた tarball に届かず、終了値が 0 ではなく 1 になる（`ff5a70a` で 276 件中 1 failure）。プラットフォーム名の偽装は `test_faveod_source_fallback.rb` の中だけだったので、macOS と CI（Ubuntu x64）では出なかった。`with_download` で `Platform.faveod_prebuilt?` を真に固定した。製品コードは変えていない。
    - **gem から入れた CLI が Ruby 3.4 で `tree_sitter` を読めない（`57375af`、既存の問題）。** `ruby_tree_sitter` 2.1.1 の `lib/tree_sitter/mixins/language.rb` は `require "pathname"` なしで `Pathname()` を呼ぶ。Bundler は自分で `pathname` を読むので `bundle exec` では出ず、Ruby 4.0 は `Pathname` が組み込みなので macOS の手元でも出ない。`gem install` した CLI を Ruby 3.4 で動かすと、パーサーを 1 つでも入れたあとの `doctor` と、`generate-map`（`get yaml` などマップを生成する `get` を含む）が `NoMethodError` で落ちる。プラットフォームには依らず、`main` にもある。エディタは Textbringer が `pathname` を読むので影響を受けない。CLI の先頭で `require "pathname"` するようにし、Bundler 抜きの別プロセスで確かめるテストを 1 件足した。上流（`Faveod/ruby-tree-sitter`）には報告していない。
  - **残る違い:** ソースからビルドしたパーサーは Faveod の tarball とバイト単位では一致しない（`tsdl` は `tree-sitter` 0.26.5 で生成し直している可能性がある）。文法のソースは同じ ref である。タグで指定された 10 言語は、タグが動かされると中身が変わる。`parsers.toml` 自体は既存の `checksums.json`（初回記録、以後照合）で守られる。
- **`txtb` の確認が手作業になっている。**
  今回は [75-verify/pty_txtb.rb](75-verify/pty_txtb.rb) を使い回して確認できた。
  リリース前のスモーク（#110 のチェックリスト 6）にそのまま使える。
- **`samples/` に ERB と heredoc の例が無い。**
  目視に使う入力は [77-verify/](77-verify/) に置いた。

### D. 対象外にしたまま issue が無いもの

- 非 HTML の ERB。`database.yml.erb` はタグの外が全部 HTML の地の文として文字列の色になる（実測）。
- `.rhtml`。
- HTML の `<script>` と `<style>`、再帰、`injections.scm`。#77 が将来の課題としているもの。
- パーサーを入れたあと、エディタを再起動するまで色が付かない。ガイドには書いてある。
- 言語名と一致しない tag（`SQL_QUERY`、`EOSQL`）。ガイドに独自規則のレシピがある。

## 起票案

起票はしていない。
3 件にまとめるのがよい。

1. **heredoc の注入を葉だけの走査にそろえ、閉じ tag の色を保つ**（B1 と B2）。
   同じ箇所の修正で両方直る見込みがある。3.2.x で出せる大きさである。
2. **CI に ruby / sql / html / json / embedded-template のパーサーを入れる**（C）。
   1 の修正を CI で守るために先にやる価値がある。実パーサー検証で見つかった Python の廃止ノードと Markdown のテスト分離漏れは本 PR に修正案を反映した。
3. **非 HTML の ERB を拡張子から解決する**（D）。
   `resolve_injection_language` にバッファを渡す変更が要るので、単独の issue にする。

B3 と、D の残りは #72 のロードマップに 1 行ずつ足せば足りる。

## 検証したこと

- **`PYTHON` NodeMap 修正後のテスト（macOS arm64、Ruby 4.0.10）:**
  - Faveod v5.5 `macos-arm64` 新規取得パーサー（`tree-sitter-python` 0.25.0 / ABI 15 + `hcl` / `sql` / `markdown`）: `bundle exec rake test` 254 runs, 1552 assertions, 0 failures, 0 errors, 0 skips（`NodeMapValidatorTest` 単体も 10 runs, 40 assertions, 0 failures）。修正前は同じ環境で `test_python_node_map_validity` が `except_group_clause` 不在で 1 件失敗することを再現済み。
  - 旧キャッシュ済みパーサー（`tree-sitter-python` 0.23.6 / ABI 14）: `bundle exec rake test`（`--seed=1`）254 runs, 1552 assertions, 0 failures, 0 errors, 0 skips（`test_node_maps.rb` 39 runs, 349 assertions / `test_node_map_validator.rb` 10 runs, 40 assertions）。
  - パーサーなし（空 `HOME`、CI 相当）: `bundle exec rake test` 254 runs, 1327 assertions, 0 failures, 0 errors, 39 skips。
  - `except* ValueError as e:` のハイライト出力シミュレーション: 旧（`0.23.6`）・新（`0.25.0`）双方で `except_group_clause` 削除前後のバイト単位の face 割り当てが完全一致。
- `bundle exec rake test`（`main` + 修正前の本 PR、macOS arm64、Ruby 4.0.10、旧キャッシュ実パーサーあり）: 253 runs, 1549 assertions, 0 failures, 0 skips。
- **Linux x64（Debian 13、Ruby 3.4.13、Faveod v5.5 `linux-x64` + `hcl` / `sql` / `markdown` ソースビルド）:**
  - `exe/textbringer-tree-sitter get-all` と `get hcl` / `get sql` / `get markdown` が成功し、`doctor` は `Result: OK`。
  - Language injection 関連テスト（`test_tree_sitter_injection.rb`・`test_heredoc_injection_integration.rb`・`test_erb_injection_integration.rb`）: 43 runs, 466 assertions, 0 failures, 0 errors, 0 skips。
  - `bundle exec rake test` 全件: 253 runs, 1549 assertions, 1 failure, 0 errors, 0 skips。失敗 1 件は #77 とは無関係の `NodeMapValidatorTest#test_python_node_map_validity`（Faveod v5.5 の `tree-sitter-python 0.25.0` に `except_group_clause` が無いため）。残り 252 件はすべて通過。
  - `sim.rb`: 各入力の face 判定は macOS arm64 と完全一致（B1・B2・`injection=false` とも再現）。15 回中央値（Apple Silicon 上の `amd64` コンテナ参考値）は 50 heredocs: cold 5.47 ms / warm 4.70 ms / off 1.17 ms、300 heredocs: cold 31.37 ms / warm 32.38 ms / off 8.06 ms、ERB 300 行: cold 42.40 ms / warm 38.55 ms / off 17.07 ms。
  - クリーン環境での `gem build` → `gem install`（`extconf.rb` によるデフォルト 5 パーサー自動取得 + `get html` / `get embedded-template` / `get sql`、チェックサム検証と同梱 NodeMap 適用を確認）のうえ、本物の `txtb`（Textbringer 28）を pty で起動し、`heredoc.rb`・`plain.rb`・`index.html.erb` および `CONFIG[:tree_sitter_injection] = false` の端末出力色が macOS と一致することを確認。
- **Linux arm64（Debian 13、Ruby 3.4.13）:**
  - Faveod v5.5 に `linux-arm64` 向け tarball が無いため `get-all` は 404。ソースビルド系の `hcl` / `sql` / `markdown` はビルド成功。
  - `markdown` パーサー導入状態での `bundle exec rake test`（`--seed 45046`）で、カスタム NodeMap が残り、`TestLanguageConfig` の 2 件が失敗した（修正前）。
- **Linux arm64 の実環境での再検証（2027-01-01。Apple Silicon 上の `container` 1.0.0 で `ruby:3.4-slim` を `--arch arm64` で起動。エミュレーションなし。Linux 6.18.15 aarch64、Debian 13、Ruby 3.4.13、gcc 14.2.0、`ruby_tree_sitter` 2.1.1 `aarch64-linux-gnu`）:**
  - Markdown のテスト分離:
    - 修正前（`8789396`、19 言語の実パーサーあり、seed 45046）: 254 runs, 1544 assertions, 1 failure, 1 error, 0 skips。失敗は `test_get_exits_with_failure_when_map_generation_fails`、エラーは `test_get_preserves_edited_node_map_until_explicit_regeneration` で、macOS と同じ 2 件。
    - 修正後（`1ee7961`）: seed 45046・1・3 で各 254 runs, 1552 assertions, 0 failures, 0 errors, 0 skips。
    - 登録元別のコマンド（パーサーなし、seed 3）: 修正前は `markdown`・`plugin` とも 3 runs, 1 failure, 1 error。修正後はどちらも 3 runs, 0 failures, 0 errors。
  - ソースビルド（修正前 `1ee7961`）: `get-all` と `get ruby` はどちらも `404 Not Found` で終了値 1。
  - ソースビルド（修正後、空の HOME）:
    - `get ruby`: `Faveod/tree-sitter-ruby` の固定コミットからビルドして終了値 0。同梱の NodeMap を使う。
    - `get-all`: 16 言語すべてをビルドして終了値 0（25 秒）。404 は出ない。できた `.so` は `ELF 64-bit LSB shared object, ARM aarch64`。`checksums.json` には `parsers.toml` の 1 件だけが記録される。2 回目は全件 `already installed` で終了値 0。
    - `doctor --strict`: 16 言語すべてが読み込めて `Result: OK`。`hcl` / `sql` / `markdown` を足した 19 言語でも `Result: OK`。
  - 全件テスト（先頭の `57375af`）:
    - ソースビルドした 16 言語だけ: 277 runs, 1613 assertions, 0 failures, 0 errors, 18 skips。
    - 19 言語: seed 45046・1・3 で各 277 runs, 1660 assertions, 0 failures, 0 errors, 0 skips。macOS arm64（Faveod の prebuilt、Ruby 4.0.10）の 277 runs, 1660 assertions と同数。
    - 空の HOME: 277 runs, 1435 assertions, 0 failures, 0 errors, 39 skips。
    - `ff5a70a` のままでは空の HOME で 276 runs, 1428 assertions, 1 failure（上記の `TestLanguageConfig` の 1 件）。`1493778` で解消。
  - クリーンな `gem build` → `gem install`（Bundler なし）:
    - `gem install` は終了値 0。`extconf.rb` は 404 を出さず、prebuilt が無いことと `get-all` / `get ruby` の案内を出す。パーサーは 0 個のまま。
    - 入れた CLI で `get-all`（23 秒）と `get sql` が終了値 0。`doctor --strict` は 17 言語で `Result: OK`、`generate-map ruby` も終了値 0。`57375af` の前は、この `doctor` と `generate-map` が `undefined method 'Pathname' for module TreeSitter` で落ちた。
    - 本物の `txtb`（Textbringer 28）を pty で起動。`heredoc.rb`・`plain.rb`・`index.html.erb` と、`CONFIG[:tree_sitter_injection] = false` での `heredoc.rb`・`index.html.erb` の端末出力は、起動時の警告文と終了時の 1 行を除いて macOS arm64 と色番号・文字列とも一致。
  - `sim.rb`: face の割り当ては macOS arm64 と全行一致。15 回中央値は 50 heredocs: cold 3.29 ms / warm 2.93 ms / off 0.88 ms、300 heredocs: cold 19.53 ms / warm 19.60 ms / off 5.02 ms、ERB 300 行: cold 26.07 ms / warm 24.19 ms / off 10.81 ms（同じ機械の macOS 側は 2.55 / 2.41 / 0.62、15.68 / 15.30 / 4.06、21.45 / 19.21 / 8.74）。
- **prebuilt の無いプラットフォーム向けのソースビルド（macOS arm64 上でプラットフォーム名だけ `linux-arm64` に偽装、Ruby 4.0.10）:**
  - 修正前の 404 は、配布物の一覧（`gh api repos/Faveod/tree-sitter-parsers/releases/tags/v5.5`）に `linux-arm64` と `macos-x64` が無いことで確認した。
  - `get-all`: 実際の上流リポジトリから 16 言語すべてをビルドして成功（約 23 秒、終了コード 0）。
  - `doctor --strict`: 16 言語すべてが読み込めて `Result: OK`。ABI は 14 が 11 言語、15 が 5 言語（`c-sharp` / `javascript` / `php` / `python` / `ruby`）で、Faveod の tarball と同じく読める。
  - ソースビルドした 16 個を実パーサーとして `bundle exec rake test`: 276 runs, 1611 assertions, 0 failures, 0 errors, 18 skips（skip は入れていない `hcl` / `sql` / `markdown` の分）。
  - 追加したテスト `test/test_faveod_source_fallback.rb` 22 件は、ローカルの git リポジトリを文法リポジトリに見立てて、ネットワークなしで取得からビルドまでを通す。`extconf.rb` は別プロセスで起動して確かめる。
- 本物の `txtb`（Textbringer 28）を pty で起動し、端末に出た色を読んだ。
  checkout から gem を作り、作業用のディレクトリだけに入れて使った。
  - `heredoc.rb`: SQL のキーワードと識別子に色が付き、`#{id}` は Ruby の色のまま。未知の tag `EOS` は全体が文字列の色。
  - `index.html.erb`: モード行が `(ERB)`。タグ名、属性名、`if` / `else` / `end`、区切り、`<%# %>` のコメントがそれぞれの色。
  - `plain.rb`: B1 と B2 の見え方。
  - `CONFIG[:tree_sitter_injection] = false`: heredoc は文字列の色、ERB は区切りだけ。
- `sim.rb` で、`Window#redisplay` と同じ順に on / off を再生した結果と、ハイライト 1 回の時間を取った。
- #110 のテスト 7 件を今の `main` で実行し、全部通ることを確認した。`git merge-tree` で競合が無いことも確認した。
- `v3.1.0..main` の差分から、未リリースの変更を洗い出した（S3、S4、C シンボル名の修正、#111 の修正。#108 は NodeMap 更新の自動化が中心で、リリースノートに書く利用者向けの変化は無い）。

確認していないこと:

- 公開後の gem を RubyGems からクリーンな環境に入れた場合の動作（#110 のチェックリスト 6。checkout からビルドした `.gem` のクリーン `gem install` は Linux x64 で確認済み）。
- Linux arm64 の物理機での動作。上の再検証は Apple Silicon 上の Linux arm64 コンテナ（軽量 VM、カーネルもユーザーランドも aarch64）で行った。Raspberry Pi などの実ボードや、glibc 以外（Alpine の musl）では試していない。
- Ruby 3.3 での `57375af` の確認。CI の Ruby 3.3 ジョブに任せている。
- Intel Mac（`macos-x64`）での動作。同じ経路を通るが、実機では試していない。
- 起票案 1 の修正が実際に 1 か所で済むか。見込みであり、試していない。

## 再現の手順

`$S` は作業用の空ディレクトリ、`$D` は既定の gem ディレクトリ（`gem env gemdir`）である。

```sh
# face の単位と時間（端末なし）
bundle exec ruby -Ilib:test docs/investigations/77-verify/sim.rb

# 本物の txtb
gem build textbringer-tree-sitter.gemspec -o $S/tts.gem
mkdir -p $S/home/.textbringer/parsers/darwin-arm64
cp ~/.textbringer/parsers/darwin-arm64/libtree-sitter-{ruby,sql,html,json,embedded-template}.dylib \
   $S/home/.textbringer/parsers/darwin-arm64/
HOME=$S/home TEXTBRINGER_TREE_SITTER_NO_DOWNLOAD=1 \
  gem install --install-dir $S/gems --ignore-dependencies --no-document $S/tts.gem
for f in heredoc.rb plain.rb index.html.erb; do
  ruby docs/investigations/75-verify/pty_txtb.rb $S/home $S/gems:$D docs/investigations/77-verify/$f
done
```

Linux arm64 は、Apple Silicon の Mac なら `container`（または Docker）で同じことができる。
`pty_txtb.rb` は `ruby` と同じディレクトリの `txtb` を起動するので、公式イメージでは symlink を 1 本張る。

```sh
container system start
container run --rm -it --arch arm64 -v "$PWD":/src ruby:3.4-slim bash
# 以下コンテナの中
apt-get update && apt-get install -y git build-essential libncurses-dev libyaml-dev libffi-dev
git config --global --add safe.directory '*'
git clone /src /work && cd /work && bundle install
bundle exec ruby exe/textbringer-tree-sitter get-all          # 16 言語をソースからビルド
for l in hcl sql markdown; do bundle exec ruby exe/textbringer-tree-sitter get $l; done
bundle exec ruby exe/textbringer-tree-sitter doctor --strict
bundle exec rake test TESTOPTS=--seed=45046                   # skip 0 で通る
gem build textbringer-tree-sitter.gemspec -o /tmp/tts.gem
(cd / && gem install --no-document /tmp/tts.gem && textbringer-tree-sitter doctor --strict)
ln -sf "$(gem env gemdir)/bin/txtb" /usr/local/bin/txtb
ruby docs/investigations/75-verify/pty_txtb.rb "$HOME" "$(gem env gemdir)" docs/investigations/77-verify/heredoc.rb
```

`pty_txtb.rb` の出力は、端末に出た色番号と文字列の組である。
既定のテーマでは 203 がキーワード、75 が変数とプロパティ、153 が文字列、231 が無色にあたる。
