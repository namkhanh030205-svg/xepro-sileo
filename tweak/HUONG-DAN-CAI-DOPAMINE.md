# Cài XePro trên Dopamine (rootless)

## 1. Lấy file .deb

Chọn một trong hai cách:

**Cách A — Không cần Mac (GitHub Actions):**
1. Tạo repo GitHub mới, đưa toàn bộ nội dung thư mục `XePro/` lên nhánh `main`
   (file `Makefile` phải nằm ở thư mục gốc của repo).
2. Vào tab **Actions** → **Build XePro (rootless)** → **Run workflow**.
3. Chạy xong, mở lần chạy đó và tải artifact **XePro-rootless**, giải nén lấy file
   `com.xepro.carplay_0.2.0_iphoneos-arm64.deb`.

**Cách B — Build trên Mac:** xem mục Build trong `README.md`.

## 2. Cài lên iPhone

1. Đảm bảo máy đang ở trạng thái jailbreak Dopamine và Sileo mở được.
2. Chuyển file `.deb` sang iPhone (AirDrop, iCloud Drive, Telegram/Zalo tự gửi cho mình...).
3. Mở file bằng **Sileo** (hoặc Filza → chạm file → Install).
4. Bấm **Queue/Install** → **Confirm**. Nếu Sileo hỏi respring, chọn **Restart SpringBoard**.
5. Vào **Settings → XePro**: thấy mục này là tweak đã cài đúng.
6. Kết nối CarPlay: bong bóng tốc độ hiện ở góc dưới màn hình xe, kéo thả được.
7. App Bridge: vào **Settings → XePro**, kiểm tra **Bật App Bridge** đang bật và
   danh sách bundle ID (mặc định YouTube + TikTok). Muốn hiện mọi app thì bật
   **Hiện mọi app (trừ app Apple)**. Đổi xong **respring** rồi cắm lại CarPlay,
   app đã chọn sẽ hiện trên lưới màn hình xe.

## 3. Nếu có lỗi

- **Không thấy Settings → XePro:** kiểm tra PreferenceLoader đã cài trong Sileo chưa,
  rồi respring lại.
- **Bong bóng không hiện:** ngắt CarPlay, kết nối lại. Kiểm tra công tắc
  **Bật XePro** và **Hiển thị bong bóng** đang bật.
- **Tốc độ hiện `--`:** GPS chưa có tín hiệu (trong nhà/hầm) hoặc quyền vị trí bị tắt.
  Ra ngoài trời, chạy xe một đoạn rồi xem lại.
- **CarPlay bị văng/safe mode:** gỡ XePro trong Sileo (Packages → XePro → Remove),
  respring, rồi gửi lại cho mình: model iPhone, iOS, và mô tả lỗi để sửa.

## 4. Gỡ cài đặt

Sileo → **Packages** → **XePro** → **Remove** → respring. Cấu hình cũ vẫn được giữ
trong máy, cài lại sẽ dùng tiếp vị trí bong bóng đã lưu.
