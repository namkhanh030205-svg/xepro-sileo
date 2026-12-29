# XePro — tweak CarPlay cho iPhone jailbreak

Tên làm việc tạm thời. Sản phẩm viết từ đầu, lấy cảm hứng tính năng từ các tweak CarPlay hiện có; không chứa mã nguồn, hình ảnh hay hệ thống key của bên khác.

## Trạng thái: 0.6.0 (App Bridge + hình nền/QR/âm chào thử nghiệm)

Đã có:
- Tweak nạp vào SpringBoard + tiến trình CarPlay (`com.apple.CarPlayApp`), iOS 15-18, Rootless/RootHide.
- **App Bridge (mới, thử nghiệm):** đưa app thường do người dùng chọn lên lưới CarPlay. Mặc định bật, danh sách mặc định gồm YouTube + TikTok; sửa danh sách bundle ID hoặc bật "Hiện mọi app" trong Settings → XePro, rồi respring và cắm lại CarPlay. Xem `NGHIEN-CUU-APP-BRIDGE.md` để biết giới hạn đã biết.
- Bong bóng tốc độ GPS (km/h) kéo thả tự do trên màn hình xe, nhớ vị trí.
- Huy hiệu giới hạn tốc độ chỉnh tay, viền đỏ khi chạy quá giới hạn.
- Lớp phủ chỉ nhận chạm đúng vào bong bóng, không chặn thao tác CarPlay bên dưới.
- Trang cài đặt trong **Settings → XePro** (bật/tắt, kích thước, giới hạn, đặt lại vị trí), áp dụng ngay không cần respring.

- Danh sách chọn app kèm logo; hình nền màu/ảnh phủ mờ; QR nhận tiền VietQR (xem trước trong Settings, hiện trên màn xe, chạm đóng); âm chào tiếng Việt khi kết nối/ngắt CarPlay. Các mục mới mặc định tắt.

Chưa có (giai đoạn sau): chia màn hình, chuột, giọng nói điều khiển, dùng thử/key/thanh toán.

## Tương thích

- Mục tiêu: **iOS 15.0 – 18.x**, rootless (Dopamine) trước, RootHide sau.
- Gói `.deb` khai báo `firmware (>= 15.0), firmware (<< 19.0)` nên Sileo sẽ chặn cài ngoài dải này.
- Mã nguồn chỉ dùng API có từ iOS 15 trở xuống và deployment target 15.0, build bằng SDK 16.5.
- Lưu ý: có jailbreak hay không còn tùy chip máy. Với Dopamine, máy A14 trở lên thường chỉ tới iOS 17.3.1, còn iOS 18 chủ yếu là máy A13 trở xuống. Xem `TUONG-THICH.md` để test từng đời iOS.

## Build

Không có Mac vẫn build được bằng GitHub Actions (workflow có sẵn trong `.github/workflows/build.yml`); xem `HUONG-DAN-CAI-DOPAMINE.md`.

Cần máy Mac có Xcode + Theos kèm SDK đã vá private framework (bộ SDK của Theos) để build trang Settings; build `arm64e` cho tiến trình hệ thống hiện chỉ làm đúng bằng linker của Xcode trên macOS.

```sh
export THEOS=~/theos
cd XePro

# Rootless (Dopamine / palera1n rootless)
make clean
make package THEOS_PACKAGE_SCHEME=rootless FINALPACKAGE=1

# RootHide (cần bản Theos của RootHide)
make clean
make package THEOS_PACKAGE_SCHEME=roothide FINALPACKAGE=1
```

Gói `.deb` nằm trong `packages/`. Cài bằng Sileo/Filza hoặc:

```sh
make package install THEOS_PACKAGE_SCHEME=rootless THEOS_DEVICE_IP=<IP-iPhone>
```

Sau khi cài: mở **Settings → XePro** để kiểm tra, rồi kết nối CarPlay. Nếu bong bóng chưa hiện, ngắt và kết nối lại CarPlay; xem log bằng Console lọc từ khóa `[XePro]`.

## Kiểm thử trên máy thật (checklist)

- [ ] Cài `.deb` không lỗi, Settings hiện mục XePro.
- [ ] Kết nối CarPlay: bong bóng hiện, không che mất thao tác chạm xung quanh.
- [ ] Kéo bong bóng tới vị trí khác, ngắt/kết nối lại: vị trí được nhớ.
- [ ] Chạy xe: tốc độ GPS cập nhật, khớp đồng hồ xe trong sai số cho phép.
- [ ] Vượt giới hạn đã đặt: viền và số chuyển đỏ.
- [ ] Tắt trong Settings: bong bóng biến mất ngay.
- [ ] Khóa iPhone khi đang kết nối: CarPlay và bong bóng vẫn hoạt động.
- [ ] App Bridge: YouTube/TikTok hiện trên lưới CarPlay sau khi respring + cắm lại.
- [ ] Bấm icon app đã bridge: app mở được trên màn hình xe, chạm điều khiển được.
- [ ] Tắt App Bridge trong Settings, respring: icon app thường biến mất khỏi lưới.

## Cấu trúc

```
Makefile / control / XePro.plist   Khai báo gói tweak
Sources/Tweak.m                    Điểm nạp vào SpringBoard + CarPlayApp
Sources/XPAppBridge.*              App Bridge (hook đủ điều kiện CarPlay)
Sources/XPOverlayController.*      Cửa sổ phủ + GPS
Sources/XPSpeedBubbleView.*        Giao diện bong bóng
Sources/XPPreferences.*            Đọc/ghi cấu hình dùng chung
xeproprefs/                        Trang Settings → XePro
layout/                            Mục PreferenceLoader
```

## Lưu ý an toàn

Không xem video/thao tác phức tạp khi xe đang chạy. Các tính năng giải trí ở giai đoạn sau nên có chế độ chỉ dùng khi xe dừng hoặc dành cho hành khách.

## 0.6.0

Bản an toàn khẩn cấp: tắt quét runtime/SecTask/carplayd của 0.5.9 (có thể làm mất icon Home), chỉ giữ hook đích danh trên class thông tin app, constructor bọc try/catch.

## 0.5.9

- App Bridge đa lớp (entitlement injection, quét runtime eligibility, SecTask, carplayd) + trang Chẩn đoán gửi nhật ký diag.log.

## 0.5.8

- Bỏ bàn phím Telex khỏi app, Cài đặt và màn hình xe; con trỏ chuột giữ nguyên.

## 0.5.7

- Icon màu bo góc cho các mục Trang chủ/Cài đặt trong app điều khiển.

## 0.5.6

Chỉnh tỉ lệ từng app trên màn xe: chạm app trong tab Ứng dụng mở trang chi tiết (Hiện trên xe, thanh kéo Độ to nhỏ 40-120%, Về cỡ ban đầu), kéo là áp dụng ngay khi app đang mở trên xe, không cần respring. Riêng YouTube có Giao diện rộng như iPad (chỉ trên màn xe). Tỉ lệ áp trong tiến trình app trên màn hình ngoài; app chưa mở được trên xe thì chưa thấy hiệu quả.

## 0.5.5

Key bản quyền ký số ECDSA, dùng thử 7 ngày + ân hạn.

## 0.5.4

Sửa bố cục form bị chồng chữ (lưới biểu tượng, hình nền, bong bóng, màn chào, bản quyền).

## 0.5.3

Mục Cài đặt CarPlay của iPhone mở thẳng trang CarPlay trong Cài đặt iPhone.

## 0.5.2

Trang chi tiết: giọng nói, chia màn hình (bộ 2/3 ô, nút nổi, kéo thanh chia), bong bóng viên thuốc dọc/ngang + nguồn tốc độ (GPS/Vietmap Live/GOFA/WYN/Navitel/VML V2/AI Maps) + ngưỡng cảnh báo + chạy thử 30 giây, ngôn ngữ Tự động/Việt/English, lưới biểu tượng (ẩn tên, cỡ, cột, hàng, áp dụng ngay), màn chào + file âm thanh, âm chào Lên/Xuống Xe chọn tệp, quyền truy cập mạng, bản quyền dùng thử 7 ngày/key XEP-/quét QR/mua gói 1 năm 100.000đ, vĩnh viễn 300.000đ.
