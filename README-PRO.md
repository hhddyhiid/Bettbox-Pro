# Bettbox Pro

魔改版 Bettbox（Android），以 [appshubcc/Bettbox](https://github.com/appshubcc/Bettbox)（GPL-3.0，
Flutter + Mihomo）為基礎，加入了「出口 IP 體質」與節點依 IP 類型／地區篩選。

## 加了什麼

1. **連線／切換節點即測出口 IP**
   連上代理或換節點時，儀表板 IP 卡片先顯示「正在測試…」，自動用當前出口查一次體質，
   測完直接顯示 **綜合評分（0–100）＋ 等級**、**IP 類型**、**原生／廣播**、**地區**。

2. **綜合評分與依據**
   主來源是 `ip.net.coffee`（`https://ipnet.coffee/api/v1/ip`，免費、免 Key）：
   回傳網路類型、代理／VPN／Tor／機房／行動網路旗標、網段登記國與 `native`（原生或廣播）、
   租用網段、黑名單命中數、0–100 純淨度分數與逐項扣分（`factors`）。
   主來源失敗時，App 會用各來源的旗標自行算分（扣分權重與來源一致）。

3. **各來源明細**
   點儀表板 IP 卡片 → 「出口 IP 體質」明細：評分圈、類型 chips、地區／ASN／ISP／PTR、
   評分依據、各來源原始欄位：
   - `ip.net.coffee`（主來源）
   - `IPLark`（`https://iplark.com/ipapi/public/ipinfo`，Cloudflare 會擋機房 IP，失敗就跳過）
   - `ip-api.com`（`hosting` / `proxy` / `mobile` / ASN）
   - `ipwho.is`、`ipinfo.io`（第二、第三份地理，用來交叉比對）

   另外附上 **IPLark / CleanIP / ip.net.coffee / ip-api** 的線上核對入口。
   CleanIP（`cleanip.io`）的 `/api/v2/{ip}` 需要站方 anti-bot token，無法在 App 內直接接，
   所以只提供線上核對連結。

4. **節點清單依 IP 類型／地區篩選**
   節點頁上方多一排 chips：**全部／教育網／家寬／商寬／機房／移動／代理**，第二排是地區碼 chips。
   資料來源：對節點做過「測 IP 體質」就用實測結果（可持久保存），沒測過就用節點名稱與標籤推測
   （旗幟 emoji、常見國家名、`edu`／`家宽`／`机房`／`5G` 等關鍵字）。
   節點選單（長按節點）新增 **「測 IP 體質」**，會透過該節點自己的出口查一次並寫入快取。

5. **核心能力確認（未改動核心）**
   內附 Mihomo（`core/Clash.Meta`，commit `5ddc7f0`，`Release v1.20.4`，2026-12-09）已支援
   **VLESS + XHTTP**（`network: xhttp`、`xhttp-opts`、`reuse-settings`／XMUX）與 **XUDP**
   （`xudp: true`），版本高於 v1.19.22，因此不需要升級核心。

## 下載安裝

最新 APK（Android 8.0+，arm64-v8a）：

<https://github.com/hhddyhiid/Bettbox-Pro/releases>

- 檔名：`Bettbox-1.20.4-android-arm64-v8a.apk`（約 46 MB）
- 簽章：debug 金鑰 + APK v2/v3 簽章，可直接側載安裝（Play Protect 可能提示未知來源）
- 版本號沿用上游 `1.20.4+2026120901`，只有 tag 用 `pro-*` 區分

## 建置

GitHub Actions → **build-pro2** → Run workflow（ABI 預設 `arm64`）；
推 `pro-*` tag 會自動建置並把 APK 掛上 Release。
建置腳本在 `ci/build-android.sh`（含 Maven 鏡像處理，避免 runner 被 Maven Central 429）。

本機建置：

```bash
flutter pub get
dart run build_runner build
dart setup.dart android --arch arm64 --env pre
```

## 授權

本專案沿用上游 **GPL-3.0**（見 `LICENSE`），所有修改同樣以 GPL-3.0 釋出。
上游著作權屬 appshubcc/Bettbox 的作者們；本 repo 只新增上述功能。
