# Antigravity Tetris

画面の端に常駐する、細長いmacOS用テトリスアプリです。

![Antigravity Tetris](assets/screenshot.png)

## 特徴

- 🖥️ 画面の左右端にドッキング
- 🎮 WASD / 矢印キー対応
- 🌈 Classic / Neon / Pastel の3テーマ
- 🎵 合成BGMと効果音（Web Audio風に合成）
- 🔮 Tスピン判定・Back-to-Back・コンボボーナス
- 🔒 ロックディレイゲージ表示
- ✨ ライン消去パーティクルエフェクト
- 💾 ハイスコア永続保存（AppStorage）
- 🏁 ゲームオーバー後は任意のキーでリスタート
- ⏸️ 最小化で自動ポーズ
- 🔔 ゲームオーバー時にmacOS通知
- 📊 スコア履歴CSV自動保存 (`~/Documents/antigravity-tetris-scores.csv`)

## ビルド方法

```bash
git clone https://github.com/satoshi-0302/antigravity-tetris.git
cd antigravity-tetris
swift build -c release
```

## インストール

```bash
# アプリバンドルにコピー
cp .build/release/mac-tetris ~/Applications/Antigravity-Tetris.app/Contents/MacOS/Antigravity-Tetris
open ~/Applications/Antigravity-Tetris.app
```

## 操作方法

| キー | 操作 |
|------|------|
| A / ← | 左移動 |
| D / → | 右移動 |
| S / ↓ | ソフトドロップ |
| W / ↑ | 回転 |
| Space | ハードドロップ |
| C / Delete | ホールド |
| P / Esc | ポーズ |
| R | リスタート |

## 動作環境

- macOS 13 Ventura 以降
- Swift 5.9 以降

## ライセンス

MIT
