# #93 Faveod/tree-sitter-parsers v5.6 への bump

- 対象: [#93](https://github.com/yancya/textbringer-tree-sitter/issues/93)、[PR #83](https://github.com/yancya/textbringer-tree-sitter/pull/83)（`feat/automate-faveod-bump-pr`、`c312718`）
- 比較した版: `main` の `2eb4c04`（v3.0.0）
- 確認日: 2026-12-31
- 性質: 読み取りの調査。bump の実施、PR #83 への push、マージ、リリースはしていない。

## 結論

- 対応は必要だが、急ぎではない。
- v5.5 から v5.6 への変更は C parser の更新 1 件だけである（tree-sitter-c 0.23.4 から 0.24.2）。
- C の node type に増減はなく、`samples/sample.c` の構文木は v5.5 と v5.6 で一致した。`node_maps/c.rb` の変更は要らない。
- bump だけのためのリリースは要らない。
- PR #83 をそのままマージしても、bump の自動 PR は作られない。`GITHUB_TOKEN` は workflow ファイルを含む push を拒否されるからである。
- #93 は手で 5 ファイルを上げる PR で閉じ、#83 の作り直しは切り離すのがよい。

## バージョンを固定している箇所

| ファイル | 定数 | 現在値 | 用途 |
| --- | --- | --- | --- |
| `ext/textbringer_tree_sitter/extconf.rb` | `FAVEOD_VERSION` | v5.5 | `gem install` 時の自動ダウンロード |
| `scripts/build_parsers.sh` | `FAVEOD_VERSION` | v5.5 | 開発用のビルド |
| `scripts/download_parsers.sh` | `RELEASE_VERSION` | v5.5 | 開発と CI 用のダウンロード |
| `.github/workflows/sync-upstream.yml` | `CURRENT` | v5.5 | 新リリース検知の基準 |
| `exe/textbringer-tree-sitter` | `FAVEOD_VERSION` | **v5.0** | CLI の `get` と `get-all` |

CLI だけが v5.0 に取り残されている。
過去の bump（#68、#73）は上の 4 ファイルしか触らず、CLI の定数が漏れていた。
PR #83 の `c312718` はこの漏れを直しているが、未マージである。

## upstream の差分

`parsers.toml` をリリースのアセットから取得して比べた。

| 区間 | 変更点 |
| --- | --- |
| v5.5 から v5.6 | `c`: 0.23.4 から 0.24.2 |
| v5.0 から v5.5 | `ada` の追加、`c-sharp` が公式 0.23.1 から `stackmystack/tree-sitter-c-sharp` の fork に変更 |

v5.5 から v5.6 のコミットは `444cdd6 parsers: bump c parser to latest` の 1 件で、変更ファイルは `parsers.toml` だけである。
アセットの命名規則と対応プラットフォーム（macos-arm64、linux-x64）は変わっていない。

## バイナリの実測

macos-arm64 の tarball を v5.0、v5.5、v5.6 の 3 版ぶん展開し、各 dylib の SHA256 と ABI を調べた。

- v5.5 と v5.6 でハッシュが変わったのは `libtree-sitter-c` だけである。linux-x64 でも `libtree-sitter-c.so` だけが変わっていた。
- v5.0 と v5.5 で変わったのは `c-sharp`（中身の差し替え）と `ada`（新規）だけである。
- C parser の ABI は新旧とも 15 である。
- `extconf.rb` が自動で入れる `ruby`、`python`、`javascript`、`json`、`bash` の 5 個は、3 版すべてでバイト単位で同一だった。
- v5.6 の tarball に含まれる dylib は 18 個で、CLI の `FAVEOD_PARSERS`（16 言語）に無い `ada` と `php_only` を含む（2026-12-31 に `tar -tzf` で再確認）。

ruby_tree_sitter 2.1.1 で v5.5 と v5.6 の C parser をロードし、`samples/sample.c` を解析した。
どちらもノード数は 1179、ERROR ノードは無く、node type と byte 範囲は全ノードで一致した。
tree-sitter-c の `src/node-types.json` も v0.23.4 と v0.24.2 で追加と削除が無かった。

## 影響範囲

| 経路 | 対象 | v5.6 にした場合の変化 |
| --- | --- | --- |
| `gem install`（extconf） | ruby、python、javascript、json、bash | なし（5 個とも同一バイナリ） |
| `scripts/build_parsers.sh`、引数なしの `scripts/download_parsers.sh`、`rake parsers:download` | ruby、hcl、markdown | なし |
| `scripts/download_parsers.sh c` のように言語を明示した実行 | 指定した言語 | C が 0.24.2 になる |
| CLI `get <lang>` | `FAVEOD_PARSERS` の 16 言語 | `exe` の定数を上げた場合に限り、C が 0.24.2 になり、C# が fork 版になる |
| CLI `get-all` | tarball 内の全 18 ファイル | 同上。ただし C# は下の理由で実行時から見えない |

通常の利用経路（`gem install` と CLI）で C parser の更新が届くのは、`exe` の定数を上げたときだけである。
4 ファイルだけを上げる従来の手順では、issue は閉じられるが配布物は実質的に変わらない。

`exe` を v5.0 から上げると、C# parser が fork 版に切り替わる。
これは v5.6 の差分ではなく、v5.0 に取り残されていた分の清算である。
C# の構文木と `node_maps/csharp.rb` の突き合わせはしていない。

checksum の記録は URL をキーにしている。
URL に版が入るので、bump 後は新しいキーとして初回記録され、既存の記録と衝突しない。

### `get-all` は C# のファイル名を正規化しない

`download_faveod_parser`（`get`）は `libtree-sitter-c-sharp.*` を `libtree-sitter-csharp.*` として保存する。
`get_all` は `File.basename(src)` のままコピーするので、`libtree-sitter-c-sharp.*` が置かれる。
実行時の `TreeSitterConfig.parser_path`、`get_parser`、`list` の `parser_installed?` はどれも正規化後の `csharp` しか探さない。
したがって `get-all` だけで入れた C# は、ディスクにあるのに `list` で未インストールと表示され、ハイライトも効かない。
`get c-sharp` で旧版が入っている環境で `get-all` を実行しても、別名のファイルが増えるだけで、実行時は旧版を読み続ける。

### インストール済みの parser は差し替わらない

`download_faveod_parser`、`build_parser_from_config`、`get_all`、`extconf.rb` は、保存先にファイルがあると "already installed" と表示して終了値 0 で抜ける。
`--force` に当たるオプションは無い。
さらに `CONFIG[:tree_sitter_parser_dir]` に旧版があると、そちらが優先してロードされる。

bump 後に `get c` を実行しても、すでに C parser が入っている環境では何も変わらない。
確認の手順では、この点を避ける必要がある。

## PR #83 をそのままマージしても自動 PR は作られない

PR #83 の `sync-upstream.yml` は、`scripts/bump_faveod_version.sh` で 5 ファイルを書き換え、`auto/faveod-<version>` ブランチへ push して PR を作る。
書き換える 5 ファイルに `.github/workflows/sync-upstream.yml` 自身（`CURRENT` の行）が含まれる。

`GITHUB_TOKEN` には `workflows` 権限を付けられず、`.github/workflows/` 以下の変更を含む push は拒否される。
このリポジトリの `update-ruby-versions.yml` にも「GITHUB_TOKEN cannot modify workflow files - this requires a PAT」という注記がある。
PR #83 上でも Codex のレビューが同じ点を P2 として指摘し、未解決のまま残っている。
bump のステップには `continue-on-error: true` が付いているので、実行のたびに push が失敗し、従来どおり issue が作られるだけになる見込みである。
実際に workflow を動かして確かめてはいない。

PR #83 にはほかに 2 つ問題がある。

- 固定のブランチ名に `git checkout -B` と `git push -f` をする。既存の bump PR に人がコミットを足した後で定期実行が走ると、そのコミットが消える。
- `LATEST="${{ steps.check-releases.outputs.latest_release }}"` と、タグ名をシェルに直接展開している。Codex のレビューが P1（タグ名によるコマンド注入）として指摘し、未解決である。

未解決のレビュースレッドは 3 件あり、残りの 1 件（bump 対象に CLI の定数が無い）は `c312718` で直っているが、スレッドは閉じられていない。

### 直し方

workflow が自分自身を書き換えない形にする。

1. `sync-upstream.yml` の `CURRENT` の直書きをやめ、`ext/textbringer_tree_sitter/extconf.rb`（または版だけを持つファイル）から現在の版を読む。`bump_faveod_version.sh` の対象から workflow を外せば、`GITHUB_TOKEN` のまま push と PR 作成ができる。
2. push の前に同じ版の PR かブランチがあるか調べ、あれば何もせず終わる。新規のときだけ通常の `git push -u` を使う。
3. タグ名は `env:` 経由で渡す。

PAT や GitHub App に `workflows` 権限を持たせれば今の構成のまま動くが、1 行を読むためにトークンの管理を増やす理由は薄い。

## 対応の案

### 案 A: #93 は手で bump し、#83 は切り離して直す（推奨）

1. 上の表の 5 ファイルを v5.6 に書き換える。`exe` を忘れない。
2. `bundle exec rake test` を通す。
3. 下の手順で C と C# を確認する。
4. PR に `Closes #93` を入れてマージする。
5. #83 は `main` に追従させ、上の 3 点を直してからマージする。

#83 と同じ行を触るので、#83 側に競合が出る。
#83 はどのみち書き直すので、ここで解消すればよい。

### 案 B: #83 を直してからマージし、自動 PR に任せる

#83 の 3 点を直してマージし、`workflow_dispatch` か月曜 9:00 JST の定期実行で `auto/faveod-v5.6` の PR を作らせる。
自動化の動作確認を兼ねられるが、#93 が閉じるのは #83 の書き直しの後になる。

元の調査では「#83 を先にマージして自動 PR に任せる」を勧めていた。
上の理由で、未修正の #83 ではこの案は成り立たない。

### C と C# の確認手順

`ci.yml` は `bundle exec rake test` を回すだけで parser を取得しないので、CI が緑でも新しい parser を検証したことにはならない。
手元で次のように確かめる。

1. 空の HOME を用意する。既存の環境で行う場合は、`textbringer-tree-sitter path` の場所から `libtree-sitter-c.*`、`libtree-sitter-csharp.*`、`libtree-sitter-c-sharp.*` を退避する。
2. bump したブランチの CLI で `get c` と `get c-sharp` を実行する。`get-all` は使わない。
3. 取得したバイナリの SHA256 を v5.6 の tarball 内のファイルと照合する。
4. `Textbringer::TreeSitterConfig.parser_path(:c)` と `parser_path(:csharp)` で、実際にロードされるパスを確かめる。
5. `samples/sample.c` と `samples/sample.cs` の表示を見る。

csharp は現状、実行時にロードできない可能性が高い（シンボルが `tree_sitter_c_sharp` で、実行時は `csharp` という名前でロードする。[#74 のメモ](74-doctor-cli-design.md) を参照）。
手順 5 で C# に色が付かなくても、bump が原因とは限らない。

### リリースの要否

`gem install` で入る 5 個の parser は変わらないので、次の機能リリースに同梱すれば足りる。
CLI 経由で新しい C と C# を早く配りたい場合だけ、パッチリリースを検討する。

## issue 本文の手順とのずれ

1. 「`scripts/build_parsers.sh` を更新」とあるが、更新する箇所は上の 5 ファイルである。
2. 「README.md のバージョンを更新」とあるが、README にも `CI_PARSER_SETUP.md` にも版の文字列は無い。
3. #93 を `CURRENT` を上げずに閉じると、次の定期実行で同じ issue がまた作られる。重複の確認は open の issue しか見ない。

## bump の外で見つかったこと

どれも issue は立てていない。

- `get_all` に `LanguageAliases.normalize` を適用する（上の C# の件）。コピーの対象は全件のままにし、名前だけ正規化するのが後方互換の面で無難である。
- `get` と `get-all` に `--force`（または更新用のサブコマンド）が無い。bump しても既存の利用者の parser は更新されない。
- `scripts/download_parsers.sh` は別名を正規化しない。`c-sharp` を指定すると `libtree-sitter-c-sharp.*` のまま保存し、`csharp` を指定すると tarball 内に見つからず失敗する。
- AGENTS.md の「ruby_tree_sitter 2.0.0 は LANGUAGE_VERSION 6-14 をサポート」は、手元の 2.1.1（6〜15）と合わない。Faveod の parser は v5.0 の時点で大半が ABI 15 である（pascal だけ 14）。gemspec の `~> 2.0` が許す 2.0.0 で ABI 15 が読めるかは確かめていない。
- `node_maps/c.rb` に、C の grammar に無い node type が 11 個ある（`block_comment`、`line_comment`、`void`、`binary_integer_literal`、`octal_integer_literal`、`decimal_integer_literal`、`hex_integer_literal`、`pointer_type`、`array_type`、`block_item`、`switch_block_statement_group`）。v0.23.4 でも同じで、害は無い。

## 確認していないこと

- C# parser の v5.0 と v5.5 の構文木の差。
- linux-x64 の parser の実ロード（ハッシュの比較だけ）。
- Textbringer 上での実際の表示。
- PR #83 の workflow の実行。
