<div align="center">

# Tomado

**やることを決めて、再生を押す。1 日の終わりに、何をしたかが残る。**

ポモドーロタイマー・タスク・今日の計画を、小さな窓ひとつにまとめた Mac アプリ。

[インストール](#インストール) · [画面の見かた](#画面の見かた) · [ガイド](docs/guide.ja.md) · [English](README.md)

[![Latest release](https://img.shields.io/github/v/release/SeaPants/Tomado?color=e0533d)](https://github.com/SeaPants/Tomado/releases/latest)
[![Test](https://github.com/SeaPants/Tomado/actions/workflows/test.yml/badge.svg)](https://github.com/SeaPants/Tomado/actions/workflows/test.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-8a7f7a)](LICENSE)

```sh
brew install --cask SeaPants/tap/tomado
```

<sub>[Homebrew がないとき・初めて開くとき](#インストール)</sub>

<img src="docs/demo-ja.gif" width="720" alt="「明日 請求書を送る」と打つと締切つきのタスクになる。今日の計画に置き、タイマーを動かし、終えると紙吹雪が舞う">

</div>

## インストール

```sh
brew install --cask SeaPants/tap/tomado
```

[Homebrew](https://brew.sh/ja/) を使っていなければ、[最新のリリース](https://github.com/SeaPants/Tomado/releases/latest)から `Tomado.zip` をダウンロードして、Tomado をアプリケーションフォルダに移してください。

> [!IMPORTANT]
> **最初の 1 回は macOS に止められます。** まだ Apple の公証を受けていないためです。一度開いてから、システム設定 → プライバシーとセキュリティ で **「このまま開く」** を選んでください。

無料のオープンソースです。macOS 14 以降で動きます。アカウントは要りません。

## Tomado と過ごす 1 日

**朝、決める。** 頭にあることを、そのまま打ちます。`明日 請求書を送る` と書けば、明日が締切のタスクになります。大事なものは、会議の合間を見ながら今日の計画へドラッグします。

**昼、ひとつだけやる。** 再生を押したら、Tomado を小さなタイマーに縮めて作業に戻ります。別の用事を思い出したら ⌃⌥I。書き留めて、そのまま続けられます。メモは一覧で待っています。

<img src="docs/scene-focus-ja.png" width="720" alt="書類の横に浮かぶ小さなタイマーと、「図書館の本を返す」と打ったキャプチャの窓">

**区切りで、ちゃんと休む。** 休憩を全画面にすれば、立ち上がるきっかけになります。休憩が終わっても席にいなければ、戻るまで次の作業を始めずに待ちます。

**夕方、振り返る。** 再生を押し忘れても大丈夫です。自動記録をオンにしておけば、どのアプリをどれだけ使ったかが残ります。日や週ごとに眺めて、その時間をタスクに入れられます。

<img src="docs/scene-review-ja.png" width="720" alt="日ごと・タスクごとの時間が並ぶ週の振り返りと、全画面の休憩">

## 画面の見かた

<img src="docs/overview-ja.png" alt="Tomado の画面の説明図。タスクの入力欄、タイマー、今日の帯、作業ログ、タスク一覧、今日の計画、カレンダーの予定。下にミニマル表示、思いつきメモ、全画面の休憩、週の振り返り">

## ほかにも

- **2 つのリズム**: 🐇 取りかかりに 12 分、🐢 じっくり 35 分。長さは自由に変えられます。
- **時間割モード**: 授業の時限を入れておくと、時計に合わせて作業と休憩が切り替わります。[くわしく](docs/guide.ja.md#時間割モード-k)
- **通話中は静かに**: どこかのアプリがマイクを使っている間は、音を鳴らさず、画面も覆いません。
- **Markdown で出し入れ**: チェックリストを貼り付けて取り込み、一覧をコピーして書き出せます。
- **元に戻す**: 消したタスクも、動かした計画も ⌘Z で戻ります。
- **スクリプトや AI から使う**: `tomado` コマンド、Claude Code、MCP 対応アプリから、タスクの追加、1 日の計画、作業時間の確認ができます。オンにするまで動きません。[くわしく](docs/guide.ja.md#コマンドと-ai)
- **日本語と英語**に対応しています。

すべての機能とショートカットは[ガイド](docs/guide.ja.md)にあります。アプリの中では ⌘/ で一覧が出ます。

## データは Mac の中だけに

アカウントもクラウドも、利用状況の収集もありません。インターネットにつなぐのは次のときだけです。

- 新しい版があるかを、1 日 1 回 GitHub に問い合わせる（オフにできます）
- 自分で追加したカレンダーの URL を読み込む

自動記録は、自分でオンにするまで動きません。残すのはアプリの名前と時間です。ウィンドウのタイトルは、選んだアプリの分だけ残します。

ほかのツールや AI からの利用も、自分でオンにするまでできません。AI アプリをつないだ場合、読んだ内容はその提供元に送られることがあります。

## 更新と困ったとき

- **更新**: `brew upgrade --cask tomado`。新しい版が出ると Tomado が知らせます。
- **不具合や要望**: [Issue](https://github.com/SeaPants/Tomado/issues) に書いてください。
- **自分でビルド**: `Tomado.xcodeproj` を Xcode で開いて ⌘R。ロジックのテストは `sh Tests/run.sh` です。

---

<sub>**Tomado** = **Toma**to + To**do** + **ma**rk**do**wn · [MIT License](LICENSE)</sub>
