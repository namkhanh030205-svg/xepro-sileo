# Nghiên cứu App Bridge (XePro 0.2.0)

Ngày: 30/12/2026. Mã nguồn viết gốc; chỉ dùng tên class/selector công khai
trong tài liệu và class-dump công khai, không sao chép mã của tweak thương mại.

## CarPlay quyết định app nào được hiện thế nào

- Apple yêu cầu app có **entitlement CarPlay theo hạng mục**
  (`com.apple.developer.carplay-audio`, `-maps`, `-communication`, ...)
  do Apple cấp, kèm scene CarPlay (`CPTemplateApplicationScene`) khai trong
  `UIApplicationSceneManifest`. Không có entitlement được hỗ trợ thì hệ
  thống không hiện app trong môi trường CarPlay.
  Nguồn: Apple Developer Documentation — "Preparing your iOS app for
  CarPlay development", "CarPlay" framework overview.
- App hệ thống của Apple dùng entitlement nội bộ `CARCapableApp`
  (và `CARAppHidden` cho app ẩn như chính CarPlayApp), thấy trong cơ sở
  dữ liệu entitlement công khai của iOS 13–18.
  Nguồn: codecolor.ist Entitlement Database (CarPlay.app, CarPlaySettings.app).
- Danh sách app trên màn hình xe do tiến trình **CarPlayApp**
  (`com.apple.CarPlayApp`) dựng, với thông tin app lấy qua SpringBoard/
  FrontBoard (`SBApplication`, `FBApplicationInfo`) và LaunchServices
  (`LSApplicationProxy`/`LSApplicationRecord`). Đây là các điểm mà tweak
  jailbreak lịch sử (CarPlayEnable iOS 14, CarBridge iOS 13–16 rootless)
  can thiệp để app thường hiện và mở được trên xe; nội dung DRM vẫn bị chặn.
  Nguồn: iDownloadBlog về CarPlayEnable (2021) và CarBridge rootless
  iOS 15/16 (2023); issue EthanArbuckle/carplay-cast #74 về filter nạp tweak
  vào CarPlay/CarPlayUI/SpringBoard.

## Cách XePro 0.2.0 làm

- Nạp vào **SpringBoard** (`com.apple.springboard`) và **CarPlayApp**.
- Swizzle có điều kiện các getter đủ-điều-kiện-CarPlay ứng viên
  (`isCarPlayEnabled`, `_isCarPlayEnabled`, `carPlayEnabled`,
  `isCarPlayCapable`, `supportsCarPlay`) trên `SBApplication`,
  `SBApplicationInfo`, `FBApplicationInfo`, `LSApplicationProxy`,
  `LSApplicationRecord` — **chỉ khi class/selector tồn tại** và trả về BOOL.
  App do người dùng chọn → trả `YES`; app khác → gọi implementation gốc.
- Ghi log `[XePro] App Bridge hook: ...` cho từng hook cài được, để lần
  test trên máy thật biết chính xác điểm nào tồn tại trên iOS 15.8.8.

## Giới hạn đã biết (chỉ máy thật mới kết luận được)

1. Hiện icon trên lưới CarPlay và **mở/render được giao diện app** là hai
   việc khác nhau: app thường không có scene CarPlay, nên hệ thống có thể
   hiện icon nhưng mở ra màn hình trống/đen hoặc quay về Home. Nếu vậy,
   giai đoạn sau cần thêm lớp chuyển scene/hiển thị (display bridging).
2. Tên selector đủ điều kiện có thể khác giữa iOS 15/16/17/18; hook nào
   không tồn tại sẽ tự bỏ qua, tính năng có thể chỉ hoạt động một phần
   trên đời iOS chưa test.
3. Video DRM (Netflix, Hulu...) dự kiến vẫn đen tiếng như các tweak trước.
4. Đổi danh sách app cần respring + kết nối lại CarPlay để danh sách
   launcher được dựng lại.
