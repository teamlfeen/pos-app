#!/bin/sh
# يبني نسخة الويب من تطبيق الموظف ويضعها في public/staff بمستودع الموقع (تُفتح من /staff/ على سيرفر الكاشير)
# مسار مستودع الموقع: WEB_DIR (الافتراضي ../cashier بجوار هذا المستودع)
set -e
cd "$(dirname "$0")"
FLUTTER="${FLUTTER:-flutter}"
WEB_DIR="${WEB_DIR:-../cashier}"
[ -f "$WEB_DIR/artisan" ] || { echo "✗ لم يُعثر على مستودع الموقع في $WEB_DIR (حدّده بـ WEB_DIR=...)"; exit 1; }
"$FLUTTER" build web --release --base-href /staff/ --no-web-resources-cdn --pwa-strategy=none --no-wasm-dry-run
rm -rf "$WEB_DIR/public/staff"
cp -R build/web "$WEB_DIR/public/staff"
echo "✓ $WEB_DIR/public/staff"
