# Tương thích iOS 15–18

Mục tiêu của XePro: chạy trên iOS 15.0 đến 18.x, jailbreak rootless
(Dopamine) trước, RootHide ở giai đoạn sau.

## Đã chốt trong mã nguồn

- Deployment target 15.0, build bằng SDK 16.5 đã vá của Theos.
- Chỉ dùng API công khai có từ iOS 15 trở xuống (UIKit scene/window,
  CoreLocation) cho MVP, tránh phụ thuộc API riêng thay đổi theo đời iOS.
- Gói `.deb` khai báo `firmware (>= 15.0), firmware (<< 19.0)`.
- Kiến trúc `arm64 + arm64e` cho cả máy cũ (A8–A11) lẫn máy mới (A12+).

## Giới hạn của jailbreak (không phải của tweak)

Có cài được hay không còn tùy máy có jailbreak ở phiên bản iOS đó không.
Với Dopamine hiện tại, máy chip A14 trở lên thường chỉ jailbreak tới
iOS 17.3.1; iOS 18 chủ yếu dành cho máy A13 trở xuống. Vì vậy "hỗ trợ
iOS 15–18" nghĩa là tweak sẵn sàng cho mọi máy đã jailbreak trong dải đó,
không phải mọi iPhone chạy iOS 18 đều cài được.

## Ma trận kiểm thử

Đánh dấu khi đã test thật trên xe cho từng đời iOS:

| iOS | Máy test | Cài .deb | Settings hiện XePro | Bong bóng hiện | GPS đúng | Kéo thả nhớ vị trí |
|---|---|---|---|---|---|---|
| 15.x | iPhone 7, iOS 15.8.8, Dopamine rootless (máy test đầu tiên) | [ ] | [ ] | [ ] | [ ] | [ ] |
| 16.x |  | [ ] | [ ] | [ ] | [ ] | [ ] |
| 17.x |  | [ ] | [ ] | [ ] | [ ] | [ ] |
| 18.x |  | [ ] | [ ] | [ ] | [ ] | [ ] |

Điểm cần chú ý riêng từng đời:
- iOS 15–16: PreferenceLoader/Settings ổn định, ưu tiên test trước.
- iOS 17: kiểm tra quyền vị trí trong tiến trình CarPlay và Siri/CarPlay.
- iOS 18: kiểm tra Settings có còn hiện mục PreferenceLoader không,
  và cửa sổ phủ có bị hệ thống ẩn khi chuyển app trên xe không.
