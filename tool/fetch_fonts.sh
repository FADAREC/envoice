#!/usr/bin/env bash
set -euo pipefail
mkdir -p assets/fonts
# Static (not variable) Noto Sans — required by package:pdf Font.ttf()
# Naira (₦) and Yoruba/Igbo dot-below letters are in these files.
curl -fsSL -o assets/fonts/NotoSans-Regular.ttf \
  "https://raw.githubusercontent.com/notofonts/noto-fonts/main/hinted/ttf/NotoSans/NotoSans-Regular.ttf"
curl -fsSL -o assets/fonts/NotoSans-Bold.ttf \
  "https://raw.githubusercontent.com/notofonts/noto-fonts/main/hinted/ttf/NotoSans/NotoSans-Bold.ttf"
echo "Fonts ready under assets/fonts/"
ls -la assets/fonts/
