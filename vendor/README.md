# Vendored libraries (served from this site, not a CDN)

The app loads these from its own address so it keeps working when a public CDN is slow or blocked.
Pinned versions; update deliberately.

| File | Package | Version | Licence |
|---|---|---|---|
| supabase.js, 591.supabase.js | @supabase/supabase-js (UMD build) | 2.45.4 | MIT |
| qrcode.js | qrcode-generator | 1.4.4 | MIT |
| jsQR.js | jsqr | 1.4.0 | Apache-2.0 |
| xlsx.full.min.js | xlsx (SheetJS community edition) | 0.18.5 | Apache-2.0 |

jsQR.js and xlsx.full.min.js load only when the QR scanner or an Excel export is used.
Note: xlsx 0.18.5 has known issues when *parsing* untrusted spreadsheets. The app only writes spreadsheets.
