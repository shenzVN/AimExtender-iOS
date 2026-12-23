# Aim Extender iOS (V1.9.0 + Live ReplayKit PiP) — Dành cho iPhone X (Không Jailbreak)

Phiên bản iOS độc lập (`.ipa`) được port đầy đủ lõi toán học **AimExtender v1.9.0-beta** và tích hợp thêm **ReplayKit + Picture-in-Picture (PiP)** tự động bắt tia ngắm trắng trên bàn Bi-a **StarMaker** mà **không cần Jailbreak** (giữ nguyên Face ID, mật khẩu và các app ngân hàng trên iOS 16.7.x).

---

## Cách dùng Live ReplayKit + PiP trong StarMaker (iPhone X)

### Bước 1: Căn khung bàn StarMaker 1 lần duy nhất
1. Chụp 1 ảnh màn hình lúc đang vào bàn Bi-a trong StarMaker.
2. Mở **Aim Extender** → chạm nút `◎` → bấm **`CHỌN ẢNH`** (hoặc `DÁN ẢNH`) để đưa ảnh bàn StarMaker vào nền.
3. Vào **`TÙY CHỈNH`** → bấm **`CĂN BÀN`**, kéo 2 nút `T` (góc trên-trái) và `R` (góc dưới-phải) khớp sát 4 mép nỉ xanh bên trong bàn → bấm **`KHÓA BÀN`** → bấm **`LƯU CÀI ĐẶT`**.
   *(Khung mặc định đã được căn sẵn gần khớp với bàn StarMaker dọc trên iPhone X, bạn chỉ cần tinh chỉnh nhẹ cho khít 100%.)*

### Bước 2: Bật Live PiP & Phát màn hình
1. Trong menu `◎` của Aim Extender, bấm **`PHÁT MÀN`** → chọn **AimExtender Live** → bấm **Bắt đầu truyền phát (Start Broadcast)** (đếm ngược 3 giây).
2. Bấm **`BẬT PiP`** để mở cửa sổ bàn bi thu nhỏ nổi trên màn hình.
3. Vuốt về màn hình chính và mở **StarMaker**.

### Bước 3: Kéo cửa sổ PiP lên vùng trống phía trên bàn
- Kéo cửa sổ PiP đặt ở **phần trên cùng màn hình** (khu vực ghế mic phía trên bàn bi — không che bàn).
- Xoay gậy ngắm bình thường trong StarMaker: cửa sổ PiP sẽ tự động bắt tia ngắm trắng (cả tia bi mục tiêu + tia bi cái) và vẽ kéo dài 0–5 băng đa màu kèm má lỗ V1.9!

---

## Bước build file `.ipa` tự động bằng GitHub Actions (từ Windows, không cần Mac)

1. Tạo một repo mới trên GitHub (ví dụ `AimExtender-iOS`).
2. Mở PowerShell tại `F:\VNFIVE\SOFT_AI\AimExtender_TOOL\AimExtender_iOS` và đẩy code lên:
   ```powershell
   git init
   git add .
   git commit -m "AimExtender iOS v1.9.0 + Live ReplayKit PiP"
   git branch -M main
   git remote add origin https://github.com/<TEN_GITHUB_CUA_BAN>/AimExtender-iOS.git
   git push -u origin main
   ```
3. Mở tab **Actions** trên GitHub → chờ workflow **Build AimExtender iOS (.ipa)** chạy xong (~2–3 phút, tự động chạy `swift test` kiểm thử cả lõi toán V1.9 và bộ bắt tia `AimLineDetector`).
4. Tải file **`AimExtender-iOS-v1.9.0.ipa`** trong mục **Artifacts**.

---

## Cài đặt lên iPhone X từ Windows (Sideloadly / SideStore / AltStore)

1. Cài **iTunes** (bản từ website Apple, không phải Microsoft Store) và **Sideloadly** trên Windows.
2. Cắm cáp iPhone X → mở Sideloadly → kéo file `AimExtender-iOS-v1.9.0.ipa` vào → nhập Apple ID → bấm **Start**.
   - *Lưu ý:* App gồm 1 App chính + 1 Broadcast Extension (`AimBroadcastExtension`), nên sẽ dùng **2 App ID** trong hạn mức 10 App ID/tuần của Apple ID miễn phí. Mã nguồn đã tự động nhận diện App Group sau khi Sideloadly/AltStore đổi mã định danh.
3. Trên iPhone X:
   - Vào **Cài đặt → Cài đặt chung → Quản lý VPN & Thiết bị** → bấm **Tin cậy** Apple ID của bạn.
   - Bật **Cài đặt → Quyền riêng tư & Bảo mật → Chế độ nhà phát triển (Developer Mode)** nếu chưa bật.
