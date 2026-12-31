# MeltypeOffline（macOS arm64 検証用）

既存の Meltype.Engine を直接呼び、変換中の第一候補を入力欄に表示する。
英単語は入力した綴りを使う。
固定語は propernouns.txt に1行1語で登録して再ビルドする。
Enter で確定、Esc で取り消す。
上流の候補一覧、履歴、設定アプリ、Zenzai、Mozcサーバーは組み込まない。
Mozc は辞書生成時のデータだけを使う。

## 隔離ゲスト内のビルド

Swift 6.1 以降のCommand Line Tools、.NET SDK 11.0.101、native/mozc/MOZC_COMMIT が指す google/mozc の src/data を用意する。
ネットワークを切る前に別環境で dotnet restore mac/Offline/Offline.csproj -r osx-arm64 を実行し、復元した nupkg だけをゲストのローカルフィードにまとめる。

```sh
MOZC_DATA="$HOME/mozc/src/data" FEED="$HOME/feed" mac/Offline/build.sh
```

出力先は毎回新しい build.* 配下。ビルドは入力ソースを登録しない。
配布用の署名や公証は行わない。
入力モードIDは io.github.riii111.inputmethod.MeltypeOffline.Japanese。

## 制限

Secure Event Input、認証アプリ、前景アプリとの不一致を検知したら処理を見送る。
端末のエコー停止やCSSで伏せた通常欄は識別できない。
機密入力には事前にOSのABCを選ぶ。
フォーカス移動前に確定する。未確定のまま移動すると入力が失われる場合がある。
明示的な履歴保存を行わなくても、プロセスメモリ、OSの診断情報、入力先アプリには文字が残る可能性がある。
