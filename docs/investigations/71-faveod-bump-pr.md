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

**今回確認した範囲**　main の YAML を解析し、[v5.6 の配布一覧](https://github.com/Faveod/tree-sitter-parsers/releases/tag/v5.6) で上記2種の tar.gz を確認した。Ruby で表の4ファイルをメモリ上で v5.6 に置換すると各1行だけ変わり、再適用で変更はなかった。配布物の実行、workflow の起動、bot による PR 作成は未検証。

**実装時の受け入れ試験**

- 同版・旧版・不正タグ・API エラー・代入行の欠落や重複・配布物不足をテストし、不正な push がないことを確認する。
- 隔離した検証用リポジトリで手動実行の模擬タグを指定し、対象4行の PR が1件だけ開くこと、再実行で head SHA が変わらないこと、承認後に CI が候補版を解析することを確認する。
- PR 作成失敗を再現し、同版の issue が1件に収まり、復旧後は既存ブランチから PR を開けることを確認する。
- README と CI_PARSER_SETUP.md に更新元、CI の承認方法、失敗時の再実行手順を反映してから定期実行に切り替える。
