# #79 Ruby heredoc injection（Injection S2）

- 対象: [#79](https://github.com/yancya/textbringer-tree-sitter/issues/79)、親の [#77](https://github.com/yancya/textbringer-tree-sitter/issues/77)
- 既存の実装: [PR #86](https://github.com/yancya/textbringer-tree-sitter/pull/86)（S1、`4db5111`）、[PR #87](https://github.com/yancya/textbringer-tree-sitter/pull/87)（S2、`b6afab5`、base は #86 のブランチ）
- 比較した版: `main` の `2eb4c04`（v3.0.0）
- 確認日: 2026-12-31
- 環境: Ruby 4.0.10、ruby_tree_sitter 2.1.1、textbringer 28、`~/.textbringer/parsers/darwin-arm64` の ruby / sql / html / json parser
- 性質: 作業ブランチ上の下書き。マージ、リリース、#86 と #87 への push はしていない。

## 結論

- #87 の設計は #77 の全体像と合っており、現行 `main` にもそのまま載る。
- ただし実パーサで動かすと、式展開（`#{}`）を含む heredoc は最初の断片しか色が付かない。SQL の heredoc ではよくある形なので、S2 の時点で直すべきと判断した。
- このブランチは `main` に S1 と S2 を cherry-pick し、その上に修正を 3 点積んだものである。
- 修正込みで `bundle exec rake test` は 181 runs、0 failures、0 skips。

## このブランチの中身

| commit | 内容 |
| --- | --- |
| `4db5111` の cherry-pick | S1: `InjectionMaps` と `highlight_injections`（#86 と同じ差分） |
| `b6afab5` の cherry-pick | S2: `injection_maps/ruby.rb` と 2 層レジストリ（#87 と同じ差分） |
| 修正 commit | 下の「見つけた問題と対処」の 3 点と、実パーサを使う結合テスト |
| この文書 | 調査メモ |

`docs/` を gem の同梱対象から外す変更は #96 にあり、このブランチでは触っていない。

`main` は #86 の分岐点（`e9e8a3b`）から 7 commit 進んでいる。
cherry-pick は 2 件とも競合なしで通り、その時点で 169 runs、0 failures だった。
`main` 側の変更（parser 不在時の `super(ctx)` へのフォールバック、レベル 4 の `:property`）と injection の差分は干渉しない。

## #77 の設計との照合

| #77 の項目 | 状態 | 補足 |
| --- | --- | --- |
| `InjectionMaps` レジストリ（`node_type` / `content` / `language`） | 実装済み | 既定と利用者登録の 2 層。`clear` は利用者登録だけを消す |
| `heredoc_end` の文字列から言語を決める | 実装済み | `heredoc_beginning` との対応付けは不要という #77 の見立てどおり |
| tag → downcase → `LanguageAliases.normalize` | 実装済み | `LanguageAliases.to_sym` に集約 |
| parser が無ければ黙って飛ばす | 実装済み | 解決側ではなくエンジンの `get_injected_parser` が判定する。#79 の本文とは置き場所が違うが、挙動は同じ |
| `visit_node` と NodeMap の再利用、オフセット加算 | 実装済み | 修正後は「内容の先頭バイト」を足す |
| 深さ 1 で打ち切る | 実装済み | 注入した木は再走査しない |
| `CONFIG[:tree_sitter_injection]`（既定 `true`） | 実装済み | `false` で injection の処理全体を通らない |
| ERB（S3）、キャッシュ（S4）、文書とリリース（S5） | 対象外 | #89、#91、#82。下の「後続 PR への影響」を参照 |

#77 はリリースを v2.1.0 としているが、`main` はすでに 3.0.0 である。
出すなら 3.1.0 になる（#82 で決める話）。

## #79 の受け入れ条件との照合

| 条件 | 結果 | 根拠 |
| --- | --- | --- |
| SQL / HTML / JSON の tag が正しい言語に解決される | 満たす | `test_injection_maps_ruby.rb` |
| `EOS` など未知の tag では注入しない | 満たす | 結合テスト `test_unknown_tag_keeps_the_host_string_face_only` |
| 引用符付きの tag（`<<~'SQL'`） | 満たす | 結合テスト。#87 は実パーサでの手動確認だけだった |
| `<<~` の字下げでオフセットがずれない | 満たす | 結合テスト。#87 には対応するテストが無かった |
| `CONFIG[:tree_sitter_injection] = false` で挙動が変わらない | 満たす | 単体テストと結合テスト |
| `bundle exec rake test` が通る | 満たす | 181 runs、900 assertions、0 failures |
| 手動確認: `txtb` で `.rb` を開いて目視 | **未実施** | 端末の画面は見ていない。モックの `HighlightContext` に実パーサの結果を流して、色が付く位置を確認したところまで |

## 実パーサで確認した構造

tree-sitter-ruby が返す木を、書き方ごとに確認した。

```
q = <<~SQL
  SELECT * FROM #{table} WHERE id = #{id}
SQL

heredoc_body [10,..]
  heredoc_content  "\n  SELECT * FROM "
  interpolation    "#{table}"
  heredoc_content  " WHERE id = "
  interpolation    "#{id}"
  heredoc_content  "\n"
  heredoc_end      "SQL"
```

- `<<~SQL`、`<<SQL`、`<<-SQL`、`<<~'SQL'`、`<<~"SQL"`、`` <<~`SH` `` のどれでも、`heredoc_end` は引用符なしの tag になる。
- `<<~` の字下げは `heredoc_content` に含まれたまま残る。parser は字下げを取り除かないので、内容のバイト位置はバッファ上の位置と一致する。
- `<<-SQL` では、閉じ tag の前の字下げも `heredoc_content` の末尾に入る。
- 1 行に heredoc が 2 つあるとき（`f(<<~SQL, <<~HTML)`）、`heredoc_body` は 2 つ並び、それぞれが自分の `heredoc_end` を持つ。
- 式展開があると `heredoc_content` は複数に割れる。
- 引用符付きの tag は任意の文字列を持てる（`<<~"../x y"` の `heredoc_end` は `../x y`）。

## 見つけた問題と対処

### 1. 式展開のある heredoc は最初の断片しか色が付かない

S1 の `find_child_by_type` は最初の `heredoc_content` だけを返す。
上の例では `SELECT` にだけ色が付き、`FROM` や `WHERE` は文字列の色のままだった。
#86 と #87 はこれを既知の制限としていた。

断片を 1 つずつ parse する案も試したが、結果が悪い。
tree-sitter-sql に断片を渡すと、3 つとも構文エラーになり、`FROM` は `ROWS_FROM` という別のノードになった。

採った方式は、断片を 1 本の文字列につないで parse するものである。
断片の間（式展開）は、同じバイト数の `x` で埋める。

| parse に渡す文字列 | 構文エラー | `WHERE` の扱い |
| --- | --- | --- |
| 断片ごと（` WHERE id = ` だけ） | あり | キーワード。ただし前後に空の `SELECT` と `NULL` が補われる |
| つないで空白で埋める | あり | 識別子（テーブル名と誤認） |
| つないで `x` で埋める | なし | キーワード |

`FROM #{table} WHERE` が `FROM xxxxxxxx WHERE` になり、SQL として成立する。
バイト数を変えないので、注入した木の位置に内容の先頭位置を足すだけでバッファ上の位置に戻る。
埋めた範囲に重なるハイライトは捨てる。
式展開の中（`table` など）には、ホスト側の Ruby のハイライトがそのまま残る。

ruby_tree_sitter には `Parser#included_ranges=` もある。
ただし範囲の外は「無いもの」として読まれるので、空白で埋める場合と同じ結果になると見て採らなかった（実測はしていない）。

HTML や JSON でも `x` の並びは大きく壊さない見込みだが、確認したのは SQL だけである。

### 2. tag の文字列がそのまま parser のファイル名になる

解決した言語名は `libtree-sitter-<名前>.dylib` の探索と `Language.load` に渡る。
`<<~"../x y"` のような tag もそのまま Symbol になり、ファイルの存在確認に使われていた。
現状の探索パスの組み立てでは別のファイルを読み込ませる経路は見つからなかったが、開いただけのファイルの中身がパスに混ざる形は避けたい。

`/\A[A-Za-z][A-Za-z0-9_-]*\z/` に合う tag だけを解決するようにした。
`C_SHARP` や `embedded-template` は通り、空白、スラッシュ、非 ASCII を含む tag は `nil` になる。

### 3. 既定の規則と利用者の規則が同じノードで二重に発火する

#87 の `InjectionMaps.for` は、既定と利用者登録を単純に連結していた。
利用者が `:ruby` に `heredoc_body` の規則を登録すると、既定の規則も残るので、同じ heredoc を 2 回 parse する。
S1 のテストは `:ruby` に規則を登録しており、S2 を載せた時点で実際に 2 回 parse していた（テストは結果が同じなので通っていた）。

同じ `node_type` については、利用者の規則が既定の規則を置き換えるようにした。
これで、tag と言語の対応を利用者が差し替えられる（`GQL` を graphql に向ける、など）。

## 残る制限

- **閉じ tag と行末の色が抜ける。**
  Textbringer の描画は「開始位置で face を入れ、終了位置で切る」だけで、入れ子を戻さない（`highlight_context.rb` と `window.rb` で確認）。
  注入したトークンが終わると、ホスト側の文字列の色には戻らない。
  その結果、SQL のトークンの間と、最後のトークンから閉じ tag の `SQL` までが無色になる。
  開き側の `<<~SQL` は文字列の色のままなので、開きと閉じで色が揃わない。
  未知の tag（`EOS`）の heredoc は全体が文字列の色のままである。
- **注入した木はキャッシュしない。**
  ハイライト 1 回ごとに、heredoc の数だけ parse し直す。
  heredoc 300 個、約 25KB のバッファで、ハイライト 1 回が 5〜6ms から 19〜23ms になった（モックの描画コンテキストでの計測）。
  対処は S4（#81、#91）。
- **parser の有無は Mode のインスタンスごとに 1 回だけ調べる。**
  `nil` もキャッシュするので、起動後に `textbringer-tree-sitter get sql` しても、エディタを再起動するまで色は付かない。
- **tag は言語名と一致するものだけ。**
  `SQL_QUERY` や `EOSQL` は注入しない。
- **深さは 1。**
  HTML の heredoc の中の `<script>` は JavaScript として色付けしない（#77 の対象外）。
- **HTML と JSON の見え方は NodeMap 次第。**
  レベル 3 では `<p>x</p>` のタグ名に色が付かず、JSON の `true` と `null` も無色だった。
  injection の問題ではなく、既存の `node_maps/html.rb` と `json.rb` の対応の問題である（#95 が関係する）。

## 後続 PR への影響

#86、#87、#89、#91 は 1 本のスタックで、どれも 2026-07 の `main` が基準である。

- #89（S3、ERB）は `highlight_single_injection` に「`content == node_type` ならノード自身を注入する」分岐を足している。
  このブランチは同じメソッドを書き換えたので、#89 は載せ直しが要る。
- ERB でも HTML は `content` ノードごとに細切れになる。
  `template` を親にして `content` をつなぐ形にすれば、今回の方式をそのまま使える見込みである（未検証）。
- #91（S4）のキャッシュは、parse に渡す文字列をキーにしていれば方式の変更に影響されない（差分は未確認）。

## 再現の手順

```bash
bundle exec rake test
bundle exec ruby -Ilib:test test/textbringer/test_heredoc_injection_integration.rb
```

結合テストは ruby と sql の parser が無い環境では skip する。
CI（`ci.yml`）には parser を入れる手順が無いので、CI では skip になるはずである。
手元では ruby と sql の parser があり、skip は 0 件だった。

RuboCop は実行していない。
bundle に入っておらず、リポジトリに設定ファイルも無いので、既定の設定では基準にならない。
