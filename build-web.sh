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
# بصمة لكل بناء في روابط index.html ← flutter_bootstrap.js ← main.dart.js: أسماؤها ثابتة، فيصل التحديث رغم تخزين Cloudflare والمتصفح
V=$(date +%Y%m%d%H%M%S)
sed -i.bak "s/\"mainJsPath\":\"main.dart.js\"/\"mainJsPath\":\"main.dart.js?v=$V\"/" "$WEB_DIR/public/staff/flutter_bootstrap.js"
sed -i.bak "s/src=\"flutter_bootstrap.js\"/src=\"flutter_bootstrap.js?v=$V\"/" "$WEB_DIR/public/staff/index.html"
rm -f "$WEB_DIR/public/staff/"*.bak
grep -q "main.dart.js?v=$V" "$WEB_DIR/public/staff/flutter_bootstrap.js" || { echo "✗ لم تُضف البصمة إلى main.dart.js"; exit 1; }
echo "✓ $WEB_DIR/public/staff"
