#!/bin/bash

# Kill any hanging sips processes
pkill -9 -f sips
pkill -9 -f iconutil

cd /Users/saitosatoshi/.gemini/antigravity/tetris
rm -rf AppIcon.iconset AppIcon.icns
mkdir AppIcon.iconset

IMG="/Users/saitosatoshi/.gemini/antigravity/brain/5028b9b3-4867-495b-be71-13cb3ebf0dd3/tetris_app_icon_1771661445807.png"

sips -s format png -z 16 16 "$IMG" --out AppIcon.iconset/icon_16x16.png
sips -s format png -z 32 32 "$IMG" --out AppIcon.iconset/icon_16x16@2x.png
sips -s format png -z 32 32 "$IMG" --out AppIcon.iconset/icon_32x32.png
sips -s format png -z 64 64 "$IMG" --out AppIcon.iconset/icon_32x32@2x.png
sips -s format png -z 128 128 "$IMG" --out AppIcon.iconset/icon_128x128.png
sips -s format png -z 256 256 "$IMG" --out AppIcon.iconset/icon_128x128@2x.png
sips -s format png -z 256 256 "$IMG" --out AppIcon.iconset/icon_256x256.png
sips -s format png -z 512 512 "$IMG" --out AppIcon.iconset/icon_256x256@2x.png
sips -s format png -z 512 512 "$IMG" --out AppIcon.iconset/icon_512x512.png
sips -s format png -z 1024 1024 "$IMG" --out AppIcon.iconset/icon_512x512@2x.png

iconutil -c icns AppIcon.iconset
cp AppIcon.icns MacTetris.app/Contents/Resources/
touch MacTetris.app
