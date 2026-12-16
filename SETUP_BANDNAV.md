# Hướng dẫn Setup `BandNav` từ A–Z (Windows + iPhone + Huawei Band 11 Pro)

> **Tóm tắt nhanh:** `BandNav` chạy **song song với Huawei Health 24/7** (không cần tắt Bluetooth, không cần tắt Health, không sợ firmware HarmonyOS `6.1+`), chỉ dùng **1 App ID duy nhất** (không App Extensions / không App Groups) nên cài mượt bằng Apple ID miễn phí.

---

## Bước 1 — Build file `BandNav-unsigned.ipa` tự động trên GitHub (không cần máy Mac)

1. Đăng nhập GitHub (tài khoản miễn phí là đủ) → tạo **1 repo trống** mới (ví dụ tên **`bandnav-ios`**, chọn **Private** hay **Public** đều chạy được GitHub Actions miễn phí; **không** tích chọn thêm README/`.gitignore`).
2. Mở **PowerShell** trên Windows tại thư mục dự án và đẩy code lên repo vừa tạo *(thay `<ten-github>` bằng tên tài khoản GitHub của bạn)*:

```powershell
cd E:\Project-AG\Huawei\band_nav_ios
git init
git branch -M main
git add .
git commit -m "Initial BandNav iOS app"
git remote add origin https://github.com/<ten-github>/bandnav-ios.git
git push -u origin main
```

3. Vào repo trên GitHub → chọn tab **Actions**:
   - Workflow **`Build unsigned IPA`** sẽ **tự động chạy ngay sau lệnh `git push`** (chạy `swift test` kiểm tra toàn bộ logic `BandNavCore` → tạo project bằng XcodeGen → build `BandNav-unsigned.ipa` trên `macos-15`).
   - *(Nếu muốn đổi Bundle ID riêng, vào **Actions → Build unsigned IPA → Run workflow** và nhập `bundle_id` ví dụ `com.tenban.bandnav`.)*
4. Đợi khoảng 2–4 phút cho tới khi dấu tích xanh hiện lên → bấm vào lần chạy đó → cuộn xuống mục **Artifacts** → tải **`BandNav-unsigned-ipa`** → giải nén lấy file **`BandNav-unsigned.ipa`**.

---

## Bước 2 — Cài `BandNav-unsigned.ipa` lên iPhone (chọn Cách A hoặc Cách B)

### Cách A (Khuyên dùng — Tự gia hạn Wi-Fi, không cần cắm cáp mỗi tuần): dùng `SideStore` + `WireGuard` (EMProxy)

> *Cập nhật quan trọng:* **`LocalDevVPN` / `StosVPN` đã bị Apple gỡ khỏi App Store**, nên từ 2026 cộng đồng SideStore dùng chính **ứng dụng `WireGuard` chính chủ trên App Store** kết hợp tính năng **EMProxy** tích hợp sẵn trong SideStore (hoặc nếu trước đây bạn từng tải `LocalDevVPN` thì vào App Store → Ảnh đại diện → Ứng dụng → Không có trên iPhone này để tải lại).
> *Lưu ý:* Apple ID miễn phí chạy tối đa **3 app sideload cùng lúc** (`SideStore` + `BandNav` + `HuaSideload` vừa khít 3 slot; thậm chí bạn có thể gỡ `HuaSideload` sau khi nạp mặt đồng hồ xong vì mặt đồng hồ vẫn nằm vĩnh viễn trên Band). Nên dùng **Apple ID phụ** cho SideStore.

1. **Trên iPhone:** Vào App Store tải **`WireGuard`** (app chính chủ miễn phí, còn đầy đủ trên App Store Việt Nam).
2. **Trên Windows (cắm cáp USB đúng 1 lần duy nhất này):**
   - Tải **`iloader`** (bản Windows 64-bit) tại: https://docs.sidestore.io/docs/installation/prerequisites  
     *(Máy bạn đã cài sẵn driver Apple từ đợt Sideloadly nên không cần cài lại iTunes/iCloud).*
   - Cắm cáp nối iPhone với PC → mở khóa iPhone → bấm **Tin cậy (Trust)** nếu hỏi.
   - Mở **`iloader`** → đăng nhập Apple ID → chọn iPhone → cài **SideStore (Stable)** (`iloader` sẽ tự cài app và tự nạp file pairing luôn).
3. **Cấu hình WireGuard + EMProxy trong SideStore (chỉ làm 1 lần):**
   - Vào iPhone **Cài đặt → Cài đặt chung → Quản lý VPN & Thiết bị** → bấm **Tin cậy (Trust)** Apple ID vừa dùng.
   - Mở **SideStore → Settings → User Customizations** → bật **`EMProxy (WireGuard) Server`**.
   - Bấm **`Export WireGuard Config`** → Chia sẻ / Mở bằng **`WireGuard`** để nhập tunnel SideStore.
   - Quay lại **SideStore → Settings → Connection Config**:
     - Bật **`Use Local VPN`**
     - *Device IP:* `10.7.0.1`
     - *Bind Host / IP:* `127.0.0.1` · *Bind Port:* `51820` → bấm **Confirm**.
   - Bật công tắc tunnel trong app **`WireGuard`**, đăng nhập Apple ID trong **SideStore → Settings**, rồi vào tab **My Apps** bấm **Refresh All** để xác nhận lên `7 days` qua Wi-Fi không cần cáp!
   - Gửi file `BandNav-unsigned.ipa` sang iPhone (Telegram / iCloud Drive / Zalo) → lưu vào **Tệp (Files)** → mở **SideStore → My Apps → `+`** → chọn `BandNav-unsigned.ipa` để cài.
4. **Tự động hóa gia hạn mỗi sáng (quên hẳn 7 ngày):**
   - Mở app **Phím tắt (Shortcuts)** trên iPhone → tab **Tự động hóa (Automation)** → **`+`** → **Thời gian trong ngày** (`06:00` hằng ngày, chọn **Chạy ngay lập tức**).
   - Thêm 3 hành động: **Bật VPN WireGuard (tunnel SideStore)** → **Refresh All Apps (SideStore)** → **Tắt VPN WireGuard**.

### Cách B (Nhanh nhất & ít thao tác nhất nếu đã cài sẵn `Sideloadly` trên Windows — CÓ TỰ GIA HẠN WI-FI!)

1. Cắm cáp USB iPhone vào Windows → mở **Sideloadly**.
2. Kéo thả **`BandNav-unsigned.ipa`** vào ô IPA → nhập Apple ID → bấm **Start**.
3. **Bật Tự động gia hạn Wi-Fi (không cần cắm cáp nữa!):** Trong Sideloadly (hoặc biểu tượng Sideloadly Daemon ở khay hệ thống Windows góc dưới phải), bật **Wi-Fi Sync / Auto-Refresh** (và bật *Sync with this iPhone over Wi-Fi* trong Apple Devices / iTunes 1 lần duy nhất). Từ đó cứ lúc nào PC Windows bật cùng mạng Wi-Fi ở nhà là Sideloadly tự gia hạn `BandNav` ngầm trước khi hết hạn 7 ngày!
4. Trên iPhone: **Cài đặt → Cài đặt chung → Quản lý VPN & Thiết bị** → **Tin cậy (Trust)** Apple ID (nếu chưa tin cậy).

---

## Bước 3 — Checklist 5 công tắc BẮT BUỘC để Band 11 Pro luôn rung chuẩn

Mở app **`BandNav`** lần đầu, bấm cấp quyền GPS & Thông báo, sau đó kiểm tra đủ **5 điểm này** (90% lỗi "không rung / mất chữ" nằm ở đây):

1. **GPS nền trên iPhone:**  
   `Cài đặt → Quyền riêng tư & Bảo mật → Dịch vụ định vị → BandNav` → chọn **`Luôn luôn (Always)`** + bật **`Vị trí chính xác`**.
2. **Hiển thị đầy đủ chữ khi khóa máy (CỰC QUAN TRỌNG):**  
   `Cài đặt → Thông báo → BandNav`:
   - Bật **Cho phép thông báo**, tích đủ **Màn hình khóa**, **Trung tâm thông báo**, **Biểu ngữ**, **Âm thanh**.
   - Mục **Hiển thị bản xem trước (Show Previews):** BẮT BUỘC chọn **`Luôn luôn (Always)`** *(nếu để "Khi mở khóa", lúc cất iPhone vào túi Band sẽ chỉ hiện chữ "Thông báo" mà mất tiêu mũi tên & tên đường!).*
3. **Chia sẻ thông báo hệ thống sang Band:**  
   `Cài đặt → Bluetooth` → bấm chữ **`(i)`** cạnh **HUAWEI Band 11 Pro** → bật **`Chia sẻ thông báo hệ thống (Share System Notifications)`**.
4. **Bật trong Huawei Health:**  
   Mở **Huawei Health (Huawei Sức khỏe)** → **Thiết bị → HUAWEI Band 11 Pro → Thông báo** → kéo xuống bật **`BandNav`** *(nếu chưa thấy BandNav trong danh sách, hãy bấm nút **Test rung (sau 3s)** trong BandNav một lần rồi mở lại Huawei Health).*  
   *(Nếu định dùng tùy chọn **Nút hỏi đường trên Band `⏭`/`⏮`/`⏯`**, bật thêm mục **Điều khiển phát nhạc** trong Huawei Health).*
5. **Ngoại lệ Chế độ Tập trung khi lái xe (nếu bạn có dùng Driving Focus):**  
   `Cài đặt → Tập trung (Focus) → Lái xe (Driving) → Ứng dụng` → thêm **`BandNav`** vào danh sách **Cho phép thông báo từ**.

> **Mẹo đi đường im lặng:** Gạt nút **tắt chuông vật lý** bên hông iPhone → iPhone trong túi quần hoàn toàn im lặng, nhưng **Huawei Band 11 Pro vẫn rung mạnh và bật sáng màn hình bình thường**!

---

## Bước 4 — Test ngay tại nhà trong 2 phút (trước khi ra đường)

1. Mở **`BandNav → Cài đặt (⚙️)`** → cuộn tới mục **Kiểm tra ngay trên cổ tay**:
   - Bấm **`Test bộ ký tự trên Band (sau 3s)`** → **khóa màn hình iPhone ngay**. Xem Band 11 Pro hiển thị mũi tên chuẩn `↑ → ← ↺ ◎` có rõ đẹp không (nếu thích Emoji màu thì đổi sang `➡️ Emoji màu` rồi test lại).
   - Bấm **`Test rung 1 nhịp Quẹo phải (sau 3s)`** và **`Test rung 2 nhịp Quẹo trái (sau 3s)`** → khóa màn hình iPhone để cảm nhận độ khác biệt rõ rệt giữa 1 nhịp và 2 nhịp (cách nhau `1.3s`).
2. Quay ra màn hình chính **`BandNav`**, gõ thử một địa điểm cách nhà 2–3 km → chọn tuyến → bấm **`⚡ Chạy thử lộ trình tua nhanh 4x`** → khóa iPhone ngồi ngay trên ghế sofa xem Band 11 Pro rung mượt từng ngã rẽ (`Trên: ... / Ra: ...`), cua kép và báo tới đích!

---

## Bước 5 — Tạo Apple Shortcut 3 bước để Share 1 chạm từ Google Maps

Cơ chế này giúp **BandNav giữ nguyên 1 App ID** (không cần Share Extension / App Groups) mà vẫn Share 1 chạm siêu mượt:

1. Mở ứng dụng **Phím tắt (Shortcuts)** có sẵn trên iPhone → bấm dấu **`+`** góc trên phải → đặt tên **`Chỉ đường Band`**.
2. Bấm nút **`(i)`** ở đáy màn hình → bật **`Hiển thị trong bảng chia sẻ (Show in Share Sheet)`** → bấm **Xong**.
3. Chạm vào dòng đầu tiên *"Nhận [Bất kỳ] đầu vào từ Bảng chia sẻ"* → chỉ tích chọn **`URL`** và **`Văn bản (Text)`**.
4. Thêm **2 hành động** theo đúng thứ tự:
   - **Hành động 1:** Tìm và chọn **`Mã hóa URL (URL Encode)`** → chọn đầu vào là **`Đầu vào phím tắt (Shortcut Input)`** (chế độ `Mã hóa / Encode`).
   - **Hành động 2:** Tìm và chọn **`Mở URL (Open URLs)`** → gõ chính xác `bandnav://go?input=` rồi chọn biến **`Văn bản đã mã hóa URL (URL Encoded Text)`** nối liền ngay phía sau (không dấu cách):
     ```text
     bandnav://go?input=[Văn bản đã mã hóa URL]
     ```
5. Bấm **Xong**! Từ giờ bạn mở **Google Maps** → tìm địa điểm → bấm **Chia sẻ → Chỉ đường Band** → BandNav bật ra ngay với 1–3 tuyến đường sẵn sàng!

> **Bonus 1 chạm từ Màn hình khóa / Siri:** Bạn có thể tạo thêm Shortcut 1 dòng **Mở URL** `bandnav://place?name=Nhà` (đặt tên **"Về nhà"**) để gọi *"Hey Siri, về nhà"* hoặc gắn lên nút Action Button / Lock Screen!

---

## Bước 6 — *(Tùy chọn)* Bật Google Routes `TWO_WHEELER` (Chế độ Xe máy hẻm VN — Free 1.000 lượt/tháng, 0đ)

Mặc định `BandNav` chạy ngay bằng **Apple MapKit** miễn phí (đã bật sẵn Tránh cao tốc + Tránh thu phí). Khi nào muốn đường **chuẩn xe máy & hẻm nhỏ Việt Nam 100%** như Google Maps:

1. Vào https://console.cloud.google.com → tạo Project mới (ví dụ `BandNav-Personal`).
2. Vào **APIs & Services → Library** → tìm **`Routes API`** → bấm **Enable**.
3. **Đặt khóa trần cứng (Quota Cap) chống mất tiền tuyệt đối:**
   - Vào **APIs & Services → Enabled APIs & services → Routes API → Quotas & System Limits**.
   - Tìm mục **`Compute routes requests per day`** (hoặc tạo hạn mức theo tháng/ngày, ví dụ đặt giới hạn cứng **`30 requests / day`** ≈ `900 requests / tháng`, thấp hơn mức miễn phí `1.000 lượt/tháng` của gói Enterprise `TWO_WHEELER`).
   - Song song đó, `BandNav` đã có sẵn **trần mềm `850 lượt/tháng`** ngay trong app — chạm 850 lượt tự chuyển mượt sang Apple MapKit miễn phí!
4. Vào **APIs & Services → Credentials → Create Credentials → API key**:
   - Bấm vào Key vừa tạo → mục **API restrictions** chọn **Restrict key** → chỉ tích chọn duy nhất **`Routes API`** → bấm **Save**.
5. Mở **`BandNav → Cài đặt`** → dán Key vào ô **Google Routes API Key** → chuyển **Nguồn tính đường** sang **`Google Xe máy VN`**.

---

## Xử lý nhanh các tình huống thường gặp

| Tình huống | Cách xử lý |
|---|---|
| Bấm Test rung nhưng Band không rung | Đảm bảo **đã khóa màn hình iPhone** trong vòng 3 giây sau khi bấm; kiểm tra đủ 5 công tắc ở **Bước 3** (đặc biệt `Show Previews = Always` và `Huawei Health → Thông báo → BandNav`). |
| Band rung nhưng chỉ hiện *"Thông báo"* không có mũi tên | Vào iPhone `Cài đặt → Thông báo → BandNav → Hiển thị bản xem trước` đổi thành **`Luôn luôn (Always)`**. |
| Band hiện ô vuông `□` thay vì mũi tên | Vào `BandNav → Cài đặt → Kiểu ký tự mũi tên` đổi sang **`➡️ Emoji màu`** hoặc **`Thuần chữ VN`** rồi bấm **Test bộ ký tự**. |
| Bật "Nút hỏi đường trên Band" làm dừng Spotify | Bình thường do cơ chế `MPRemoteCommandCenter` của iOS — nếu bạn muốn nghe Spotify song song khi chạy xe, chỉ cần **TẮT** công tắc **Nút hỏi đường trên Band** trong Cài đặt (ANCS rung từng khúc cua và giọng nói tai nghe vẫn hoạt động 100% song song với Spotify!). |
